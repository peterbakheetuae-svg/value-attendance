// «دمج» (owner 2026-12-28): two leads of the same salesman become one, by the management only; the main phone, the channel
// and the project are chosen where they differ; everything else of both stays.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let p1 = '', p2 = ''; let channels: any[];
before(async () => {
  h = await harness('2026-12-28T08:00:00Z'); c = await cast(h);
  await h.db.query(`UPDATE employees SET position_key = 'admin_officer' WHERE id = $1`, [c.ids.acc]);
  const project = async (name: string) => (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name, ownerName: 'أ. سامي', ownerPhone: '0100' })).body.project.id;
  p1 = await project('برج أ'); p2 = await project('برج ب');
  channels = (await h.call(c.t.owner, 'GET', '/leads/meta')).body.channels;
});
after(async () => { await h.close(); });

let n = 0;
const add = async (t: string, o: Record<string, unknown> = {}) => {
  const r = await h.call(t, 'POST', '/leads', { fullName: `عميل ${++n}`, phone: `0112000${1000 + n}`, projectId: p1, ...o });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.lead.id as string;
};
const act = async (t: string, id: string, comment: string, o: Record<string, unknown> = {}) =>
  assert.equal((await h.call(t, 'POST', `/leads/${id}/actions`, { stage: 'following', answered: true, comment, nextAt: '2026-12-29T10:00:00Z', ...o })).status, 201);
const row = async (id: string) => (await h.db.query(`SELECT * FROM leads WHERE id = $1`, [id])).rows[0];
const merge = (t: string, id: string, b: Record<string, unknown>) => h.call(t, 'POST', `/leads/${id}/merge`, b);

test('the management only, and only two leads of the same salesman', async () => {
  const a = await add(c.t.e1), b = await add(c.t.e1), other = await add(c.t.e3);
  assert.equal((await h.call(c.t.e1, 'GET', `/leads/${a}`)).body.can.merge, false);
  for (const t of [c.t.owner, c.t.acc]) assert.equal((await h.call(t, 'GET', `/leads/${a}`)).body.can.merge, true);
  assert.equal((await merge(c.t.e1, a, { otherId: b, phone: 'this' })).status, 403);
  assert.equal((await merge(c.t.owner, a, { otherId: other, phone: 'this' })).status, 409, 'another salesman');
  assert.equal((await merge(c.t.owner, a, { otherId: a, phone: 'this' })).status, 400);
  assert.ok(await row(b) && await row(other), 'nothing went');
});

test('what differs is asked; the phones, the channel and the project as chosen; comments, requests, reservations and deals of both stay', async () => {
  const [ch1, ch2] = channels;
  const a = await add(c.t.e1, { channelId: ch1.id, notes: 'ملاحظة أ' });
  const b = await add(c.t.e1, { channelId: ch2.id, projectId: p2, notes: 'ملاحظة ب', extraPhones: ['01230000001'] });
  await act(c.t.e1, a, 'تعليق أ'); h.now.value = new Date(h.now.value.getTime() + 60_000); await act(c.t.e1, b, 'تعليق ب', { nextAt: '2026-12-30T10:00:00Z' });
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${b}/request`, { purpose: 'buy', unitType: 'شقة' })).status, 200);
  await h.db.query(`INSERT INTO ex_units (project_id, unit_no, client_name, unit_price, deposit_amount, sales_id, total_pct, contract_pct, sales_pct, manager_pct, status, payment_type, lead_id)
      VALUES ($1, 'M1', 'عميل', 300000, 10000, $2, 2, 2, 1, 0, 'reserved', 'cash', $3)`, [p2, c.ids.e1, b]);
  await h.db.query(`INSERT INTO brokerage_deals (kind, property, owner_name, client_name, price_egp, arrangement, owner_commission_egp, contributor_id, closer_id, proposed_by, lead_id)
      VALUES ('rental', 'شقة', 'مالك', 'مستأجر', 10000, 'owner_month', 10000, $1, $1, $1, $2)`, [c.ids.e1, b]);
  const ra = await row(a), rb = await row(b);
  for (const [body, field] of [[{}, 'phone'], [{ phone: 'other' }, 'channel'], [{ phone: 'other', channel: 'other' }, 'project']] as const) {
    const r = await merge(c.t.acc, a, { otherId: b, ...body });
    assert.deepEqual([r.status, r.body.error.details.field], [400, field]);
  }
  const m = await merge(c.t.acc, a, { otherId: b, phone: 'other', channel: 'other', project: 'this' });
  assert.equal(m.status, 200, JSON.stringify(m.body));
  const x = await row(a);
  assert.equal(await row(b), undefined);
  assert.deepEqual([x.phone, x.phone_norm, x.extra_phones], [rb.phone, rb.phone_norm, [ra.phone, '01230000001']]);
  assert.deepEqual([x.channel_id, x.project_id, x.assigned_to, x.full_name, Number(x.ref_no)], [ch2.id, p1, c.ids.e1, ra.full_name, Number(ra.ref_no)]);
  assert.equal(x.notes, 'ملاحظة أ\nملاحظة ب');
  assert.deepEqual([x.last_comment, new Date(x.next_at).toISOString()], ['تعليق ب', '2026-12-30T10:00:00.000Z'], 'the newest follow-up');
  const texts = (await h.db.query(`SELECT comment FROM lead_actions WHERE lead_id = $1`, [a])).rows.map((r) => r.comment);
  assert.ok(texts.includes('تعليق أ') && texts.includes('تعليق ب'));
  for (const t of ['lead_requests', 'ex_units', 'brokerage_deals']) assert.equal((await h.db.query(`SELECT count(*)::int n FROM ${t} WHERE lead_id = $1`, [a])).rows[0].n, 1, t);
  // either number finds him now
  assert.equal((await h.call(c.t.owner, 'GET', `/leads?q=${ra.phone}`)).body.leads[0]?.id, a);
  // written down whole, and the salesman is told
  const kept = (await h.db.query(`SELECT before, after FROM audit_log WHERE action = 'lead.merge' AND entity_id = $1`, [a])).rows[0];
  assert.equal(kept.before.joined.phone, rb.phone);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM notifications WHERE recipient_id = $1 AND title LIKE 'ليدين اتدمجوا%'`, [c.ids.e1])).rows[0].n, 1);
  assert.equal((await merge(c.t.acc, a, { otherId: b, phone: 'this' })).status, 404, 'once');
});

test('nothing to ask when nothing differs; a reservation wins over the last comment; a repeat joining is a lead of its own', async () => {
  const a = await add(c.t.e1), b = await add(c.t.e1, { phone: '01199999999' });
  await h.db.query(`UPDATE leads SET stage = 'reservation', channel_id = NULL, project_id = NULL WHERE id = $1`, [a]);
  await h.db.query(`UPDATE leads SET phone = (SELECT phone FROM leads WHERE id = $2), phone_norm = (SELECT phone_norm FROM leads WHERE id = $2) WHERE id = $1`, [b, a]);
  await h.db.query(`UPDATE leads SET duplicate_of = $2 WHERE id = $1`, [a, b]);
  await act(c.t.e1, b, 'لسه بيفكر');
  const m = await merge(c.t.owner, a, { otherId: b });
  assert.equal(m.status, 200, JSON.stringify(m.body));
  const x = await row(a);
  assert.deepEqual([x.stage, x.project_id, x.duplicate_of, x.extra_phones], ['reservation', p1, null, []]);
});
