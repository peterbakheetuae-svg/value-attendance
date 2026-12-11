import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { harness, cast, type Harness } from './helpers.ts';
import { vaUnitNo } from '../src/modules/integrations.ts';

/**
 * 2026-12-11 (owner): a Value Aqar unit's «رقم الوحدة» is its number, never its listing code (VA-80). The shapes are
 * Value Aqar's own (production): a residential unit sends unit_no; a mall's unit (craft zone, alamein spot) has its
 * number only in the title (F1, G-1-1); a clinic / shop sends no number at all — only a description title — so its code
 * stays (the number has to be added on Value Aqar).
 */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => { h = await harness('2026-12-11T10:00:00Z'); c = await cast(h); });
after(async () => { await h.close(); });

test('the number Value Aqar sends: unit_no, else a title that is a number, else (no number there) the code', () => {
  assert.equal(vaUnitNo({ unit_no: 'شقة 10A01 SV', code: 'VA-1', title: 'x' }, 'e1'), 'شقة 10A01 SV');
  assert.equal(vaUnitNo({ code: 'VA-100', listing_no: '100', title: 'F1' }, 'e2'), 'F1');
  assert.equal(vaUnitNo({ code: 'VA-106', title: 'G-1-1' }, 'e3'), 'G-1-1');
  assert.equal(vaUnitNo({ code: 'VA-107', title: 'Duplex 4G1 + 4F1' }, 'e4'), 'Duplex 4G1 + 4F1');
  assert.equal(vaUnitNo({ code: 'VA-26', title: 'عيادة 42 م² — الدور الأرضي' }, 'e5'), 'VA-26', 'a description is no number');
  assert.equal(vaUnitNo({ code: 'VA-37', title: 'شقة سكنية 194.9 م² — الدور الثاني — مشروع جميرا السكني الكبير' }, 'e6'), 'VA-37');
  assert.equal(vaUnitNo({}, 'e7'), 'e7');
});

test('adopting a Value Aqar mall project: its units come in by number (F1), not by code (VA-100)', async () => {
  await h.db.query(`INSERT INTO partner_projects (source, external_id, name, status) VALUES ('valueaqar', 'cz', 'craft zone', 'new')`);
  await h.db.query(`INSERT INTO partner_units (source, external_id, external_project_id, data) VALUES
    ('valueaqar', 'u100', 'cz', '{"code":"VA-100","title":"F1","area":40,"price":900000}'),
    ('valueaqar', 'u26', 'cz', '{"code":"VA-26","title":"عيادة 42 م² — الدور الأرضي","price":500000}')`);
  const pp = (await h.db.query(`SELECT id FROM partner_projects WHERE external_id = 'cz'`)).rows[0].id;
  const r = await h.call(c.t.owner, 'POST', `/integrations/projects/${pp}/adopt`, { as: 'marketing' });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const inv = (await h.db.query(`SELECT unit_no FROM ex_inventory WHERE project_id = $1 ORDER BY unit_no`, [r.body.projectId])).rows.map((x) => x.unit_no);
  assert.deepEqual(inv, ['F1', 'VA-26']);
});

test('119: units already stored by their code take their number from the title; reserved / described / taken ones stay', async () => {
  const p = (await h.db.query(`INSERT INTO commission_projects (name, total_pct, sales_pct, manager_pct, company_pct, created_by)
    VALUES ('مول قديم', 3, 0.6, 0.15, 2.25, $1) RETURNING id`, [c.ids.owner])).rows[0].id;
  await h.db.query(`INSERT INTO partner_units (source, external_id, external_project_id, data) VALUES
    ('valueaqar', 'o1', 'old', '{"code":"VA-1","title":"G2"}'),
    ('valueaqar', 'o2', 'old', '{"code":"VA-2","title":"عيادة 45 م² — الدور الأول"}'),
    ('valueaqar', 'o3', 'old', '{"code":"VA-3","title":"G5"}'),
    ('valueaqar', 'o4', 'old', '{"code":"VA-4","title":"G7"}')`);
  await h.db.query(`INSERT INTO ex_inventory (project_id, unit_no, active, external_ref) VALUES
    ($1, 'VA-1', true, 'valueaqar:o1'), ($1, 'VA-2', true, 'valueaqar:o2'), ($1, 'VA-3', true, 'valueaqar:o3'), ($1, 'VA-4', true, 'valueaqar:o4'),
    ($1, 'G7', true, NULL)`, [p]);
  // VA-3 has a reservation: it keeps its name
  await h.db.query(`INSERT INTO ex_units (project_id, unit_no, client_name, unit_price, deposit_amount, sales_id, total_pct, contract_pct, sales_pct, manager_pct)
    VALUES ($1, 'VA-3', 'عميل', 1000000, 0, $2, 3, 3, 0.6, 0.15)`, [p, c.ids.e1]);
  const sql = readFileSync(new URL('../../db/migrations/119_valueaqar_unit_number.sql', import.meta.url), 'utf8');
  await h.db.tx(async (q) => { await q.query(sql); });
  const rows = (await h.db.query(`SELECT external_ref, unit_no FROM ex_inventory WHERE project_id = $1 ORDER BY external_ref NULLS LAST`, [p])).rows;
  assert.deepEqual(rows.map((x) => [x.external_ref, x.unit_no]), [
    ['valueaqar:o1', 'G2'], ['valueaqar:o2', 'VA-2'], ['valueaqar:o3', 'VA-3'], ['valueaqar:o4', 'VA-4'], [null, 'G7'],
  ], 'G2 from its title; a description stays; a reserved one stays; G7 already taken in the project stays');
  const sent = (await h.db.query(`SELECT count(*)::int AS n FROM partner_changes WHERE ref = 'valueaqar:o1'`).catch(() => ({ rows: [{ n: 0 }] }))).rows[0].n;
  assert.equal(sent, 0, 'our correction is not sent back to Value Aqar');
  await h.db.tx(async (q) => { await q.query(sql); });   // safe to re-run
  assert.equal((await h.db.query(`SELECT unit_no FROM ex_inventory WHERE external_ref = 'valueaqar:o1'`)).rows[0].unit_no, 'G2');
});
