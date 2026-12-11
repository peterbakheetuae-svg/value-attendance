import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, asLead, type Harness } from './helpers.ts';

/**
 * 2026-12-11 (owner): a project's name and developer are edited (either kind); a project is archived («حذف» = أرشفة —
 * out of every list, kept in the records, restorable); a project — e.g. one adopted from Value Aqar — is merged into one
 * that already exists (its units, leads, campaigns and Value Aqar link move; Value Aqar's data joins the same unit
 * number; the merged one is archived). Never a project with reservations or money on it.
 */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => { h = await harness('2026-12-11T10:00:00Z'); c = await cast(h); });
after(async () => { await h.close(); });

const project = async (name: string, extra: Record<string, unknown> = {}) => {
  const r = await h.call(c.t.owner, 'POST', '/exclusive/projects', { name, kind: 'marketing', developerName: 'مطور أ', ...extra });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.project;
};
const listed = async (token: string, q = '') =>
  (await h.call(token, 'GET', `/exclusive/projects?kind=all${q}`)).body.projects.map((p: any) => p.id) as string[];

test('the name and the developer of either kind of project are edited (who sets projects up only)', async () => {
  const p = await project('مشروع الاسم القديم');
  const ex = await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'حصري للتعديل', ownerName: 'أ. سامي', ownerPhone: '0100' });
  await project('اسم محجوز');
  assert.equal((await h.call(c.t.e1, 'PATCH', `/exclusive/projects/${p.id}/info`, { name: 'x y' })).status, 403);
  assert.equal((await h.call(c.t.owner, 'PATCH', `/exclusive/projects/${p.id}/info`, { name: ' اسم محجوز ' })).status, 400, 'a name in use');
  const r = await h.call(c.t.owner, 'PATCH', `/exclusive/projects/${p.id}/info`, { name: 'مشروع الاسم الجديد', developerName: 'مطور جديد ب', developerPhone: '0111' });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.project.name, 'مشروع الاسم الجديد');
  const dev = (await h.db.query(`SELECT d.name FROM commission_projects p JOIN developers d ON d.id = p.developer_id WHERE p.id = $1`, [p.id])).rows[0];
  assert.equal(dev.name, 'مطور جديد ب');
  // a حصري project: its owner follows the developer picked
  const devId = (await h.db.query(`SELECT id FROM developers WHERE name = 'مطور جديد ب'`)).rows[0].id;
  const r2 = await h.call(c.t.owner, 'PATCH', `/exclusive/projects/${ex.body.project.id}/info`, { developerId: devId });
  assert.equal(r2.status, 200, JSON.stringify(r2.body));
  assert.deepEqual([r2.body.project.ownerName, r2.body.project.ownerPhone], ['مطور جديد ب', '0111']);
  const log = await h.db.query(`SELECT before FROM audit_log WHERE action = 'exclusive.project.info' AND entity_id = $1`, [p.id]);
  assert.equal(log.rows[0].before.name, 'مشروع الاسم القديم');
});

test('archive («حذف»): out of every list, kept, restorable; never a project with reservations', async () => {
  const p = await project('مشروع للأرشفة');
  assert.equal((await h.call(c.t.e1, 'POST', `/exclusive/projects/${p.id}/archive`, {})).status, 403);
  const r = await h.call(c.t.owner, 'POST', `/exclusive/projects/${p.id}/archive`, {});
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.project.status, 'archived');
  assert.ok(!(await listed(c.t.owner)).includes(p.id), 'not in the projects');
  assert.ok((await listed(c.t.owner, '&archived=1')).includes(p.id), 'in «المؤرشفة»');
  assert.ok(!(await h.call(c.t.owner, 'GET', '/commissions/projects')).body.projects.some((x: any) => x.id === p.id), 'not in the commissions');
  assert.ok(!(await h.call(c.t.owner, 'GET', '/project-forms/projects')).body.projects.some((x: any) => x.id === p.id), 'not in the forms');
  const lc = (await h.call(c.t.owner, 'GET', '/leads/meta')).body;
  if (lc?.projects) assert.ok(!lc.projects.some((x: any) => x.id === p.id), 'not a lead\'s project to pick');
  assert.notEqual((await h.call(c.t.e1, 'POST', '/exclusive/units', await asLead(h, c.ids.e1, { projectId: p.id, unitNo: 'Z-1', clientName: 'عميل',
    unitPrice: 1_000_000 }))).status, 201, 'no reservation on it');
  const back = await h.call(c.t.owner, 'POST', `/exclusive/projects/${p.id}/archive`, { undo: true });
  assert.equal(back.body.project.status, 'active');
  assert.ok((await listed(c.t.owner)).includes(p.id));
  // with a reservation — even only a cancelled one: not deleted
  const p2 = await project('مشروع حجزه اتلغى');
  const c1 = await h.call(c.t.e1, 'POST', '/exclusive/units', await asLead(h, c.ids.e1, { projectId: p2.id, unitNo: 'Y-1', clientName: 'عميل لغى',
    unitPrice: 1_000_000 }));
  assert.equal(c1.status, 201, JSON.stringify(c1.body));
  await h.db.query(`UPDATE ex_units SET status = 'cancelled' WHERE id = $1`, [c1.body.unit.id]);
  const no2 = await h.call(c.t.owner, 'POST', `/exclusive/projects/${p2.id}/archive`, {});
  assert.equal(no2.status, 409, JSON.stringify(no2.body));
  // with a live reservation: not archived
  const u = await h.call(c.t.e1, 'POST', '/exclusive/units', await asLead(h, c.ids.e1, { projectId: p.id, unitNo: 'Z-2', clientName: 'عميل محجوز',
    unitPrice: 1_000_000 }));
  assert.equal(u.status, 201, JSON.stringify(u.body));
  const no = await h.call(c.t.owner, 'POST', `/exclusive/projects/${p.id}/archive`, {});
  assert.equal(no.status, 409);
  assert.equal(no.body.error.details.reason, 'project_in_use');
});

test('merge a Value Aqar project into the same project typed by hand: units joined / moved, leads and the link follow', async () => {
  const mine = await project('Jumira');
  const va = await project('جميرا');
  await h.db.query(`INSERT INTO ex_inventory (project_id, unit_no, unit_price, active) VALUES ($1, 'A-12', 1000000, true), ($1, 'M-1', 500000, true)`, [mine.id]);
  await h.db.query(`INSERT INTO ex_inventory (project_id, unit_no, unit_type, area_m2, unit_price, active, external_ref)
    VALUES ($1, 'a-12', 'تجاري', 40, 1200000, true, 'valueaqar:u-12'), ($1, 'B-7', 'إداري', 60, 900000, true, 'valueaqar:u-7')`, [va.id]);
  const pp = (await h.db.query(`INSERT INTO partner_projects (source, external_id, name, status, project_id)
    VALUES ('valueaqar', 'p-jum', 'جميرا', 'adopted', $1) RETURNING id`, [va.id])).rows[0].id;
  const lead = await asLead(h, c.ids.e1, { projectId: va.id, clientName: 'ليد جميرا' });
  const camp = (await h.db.query(`INSERT INTO lead_campaigns (name, project_id) VALUES ('حملة جميرا', $1) RETURNING id`, [va.id])).rows[0].id;

  assert.equal((await h.call(c.t.e1, 'POST', `/exclusive/projects/${va.id}/merge`, { intoId: mine.id })).status, 403);
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${va.id}/merge`, { intoId: va.id })).status, 400, 'not into itself');
  const m = await h.call(c.t.owner, 'POST', `/exclusive/projects/${va.id}/merge`, { intoId: mine.id });
  assert.equal(m.status, 200, JSON.stringify(m.body));
  assert.deepEqual([m.body.counts.unitsMoved, m.body.counts.unitsJoined, m.body.counts.leads, m.body.counts.campaigns, m.body.counts.valueAqar], [1, 1, 1, 1, 1]);

  const inv = (await h.db.query(`SELECT unit_no, unit_type, area_m2, unit_price, active, external_ref FROM ex_inventory WHERE project_id = $1 ORDER BY unit_no`, [mine.id])).rows;
  assert.deepEqual(inv.map((x) => [x.unit_no, x.unit_type, Number(x.unit_price), x.external_ref]),
    [['A-12', 'تجاري', 1200000, 'valueaqar:u-12'], ['B-7', 'إداري', 900000, 'valueaqar:u-7'], ['M-1', '', 500000, null]],
    'A-12 kept its row with Value Aqar\'s data and link; B-7 moved; M-1 untouched');
  assert.equal((await h.db.query(`SELECT project_id FROM leads WHERE id = $1`, [lead.leadId])).rows[0].project_id, mine.id);
  assert.equal((await h.db.query(`SELECT project_id FROM lead_campaigns WHERE id = $1`, [camp])).rows[0].project_id, mine.id);
  assert.equal((await h.db.query(`SELECT project_id FROM partner_projects WHERE id = $1`, [pp])).rows[0].project_id, mine.id, 'Value Aqar now feeds the existing project');
  const gone = (await h.db.query(`SELECT name, status FROM commission_projects WHERE id = $1`, [va.id])).rows[0];
  assert.deepEqual([gone.status, gone.name], ['merged', 'جميرا (اتدمج في Jumira)']);
  assert.ok(!(await listed(c.t.owner)).includes(va.id));
  // 118 (owner): a merged project is not in «المؤرشفة» (only what was deleted), never brought back nor merged again
  assert.ok(!(await listed(c.t.owner, '&archived=1')).includes(va.id), 'not in «المؤرشفة»');
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${va.id}/archive`, { undo: true })).status, 404, 'not restored');
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${va.id}/merge`, { intoId: mine.id })).status, 409, 'not merged twice');
  assert.equal((await h.db.query(`SELECT name FROM commission_projects WHERE id = $1`, [va.id])).rows[0].name, 'جميرا (اتدمج في Jumira)', 'one suffix');
  const log = await h.db.query(`SELECT after FROM audit_log WHERE action = 'exclusive.project.merge' AND entity_id = $1`, [va.id]);
  assert.equal(log.rows[0].after.into, mine.id);

  // an archived project is no merge target; a project with a reservation is not merged away
  const busy = await project('مشروع عليه حجز');
  assert.equal((await h.call(c.t.e1, 'POST', '/exclusive/units', await asLead(h, c.ids.e1, { projectId: busy.id, unitNo: 'Q-1', clientName: 'عميل حجز',
    unitPrice: 1_000_000 }))).status, 201);
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${busy.id}/merge`, { intoId: mine.id })).status, 409);
  const other = await project('مشروع تالت');
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${other.id}/merge`, { intoId: va.id })).status, 400, 'not into a merged one');
  // a deleted (archived) project is not merged — it is brought back first
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${other.id}/archive`, {})).status, 200);
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/projects/${other.id}/merge`, { intoId: mine.id })).status, 409);
});
