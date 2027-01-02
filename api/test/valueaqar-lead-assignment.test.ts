// Owner 2027-01-02: Value Aqar hears who has each of its leads (migration 151). The same on one database and on the four
// (TEST_SPLIT=1): the trigger on leads is crm's, the feed realestate's.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { harness, cast, type Harness } from './helpers.ts';
import { assignWaiting } from '../src/modules/lead_routing.ts';
import { tellCurrentAssignments } from '../src/modules/partner_leads.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let key: string;
const PH = { e1: '201000000001', e2: '201000000002', e3: '201000000003' };
const own = (m: string, u: string, b?: unknown) => h.call(c.t.owner, m, u, b);
const hook = (table: string, record: Record<string, unknown>) => h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'INSERT', table, record }, { 'x-value-key': key });
const feed = async (after = 0) => (await h.call(null, 'GET', `/public/hooks/valueaqar/changes?after=${after}&limit=500`, undefined, { 'x-value-key': key })).body.changes as any[];
/** who has it, as told for this ref, in order */
const told = async (ref: string) => (await feed()).filter((x) => x.kind === 'lead' && x.data.event && x.ref === ref);
const lead = async (phone: string, more: Record<string, unknown> = {}) => {
  const id = randomUUID();
  const r = await hook('leads', { id, name: 'عميل', phone, kind: 'inquiry', details: 'استفسار', ...more });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  return { ref: `valueaqar:${id}`, lead: r.body.lead as string };
};
const give = (id: string, to: string) => own('POST', '/leads/assign', { ids: [id], to: [to], mode: 'same', keepStage: true });
const rule = (mode: string, assignees: string[]) => own('PUT', '/integrations/routes', { target: 'default', mode, assignees });
before(async () => {
  h = await harness('2027-01-02T09:00:00Z'); c = await cast(h);
  key = (await own('POST', '/integrations/valueaqar/key', {})).body.key;
  for (const k of ['e1', 'e2', 'e3'] as const) await h.db.query(`UPDATE employees SET phone = $2 WHERE id = $1`, [c.ids[k], `0${PH[k].slice(2)}`]);
  assert.equal((await rule('one', [c.ids.e1])).status, 200);
});
after(async () => { await h.close(); });

test('1, 3, 4, 8. given by the rule, moved by the manager, saved again, taken away; the account there when he has one', async () => {
  const x = await lead('01020000001');
  let t = await told(x.ref);
  assert.equal(t.length, 1);
  assert.equal(t[0].state, null);
  assert.deepEqual(t[0].data, { event: 'assigned', sales: 'موظف ١', sales_phone: PH.e1, phone: '201020000001', by: '' });
  await own('PUT', '/integrations/valueaqar/agents', { externalId: 'acc-2', employeeId: c.ids.e2 });
  const g = await give(x.lead, c.ids.e2);
  assert.equal(g.status, 200, JSON.stringify(g.body));
  t = await told(x.ref);
  assert.equal(t.length, 2);
  assert.deepEqual([t[1].data.sales_phone, t[1].data.sales_ref, !!t[1].data.by, 'stage' in t[1].data], [PH.e2, 'acc-2', true, false]);
  await give(x.lead, c.ids.e2);
  assert.equal((await told(x.ref)).length, 2, 'the same one again');
  await h.db.query(`UPDATE leads SET assigned_to = NULL WHERE id = $1`, [x.lead]);
  t = await told(x.ref);
  assert.deepEqual([t.length, t[2].data.event, Object.keys(t[2].data).some((k) => k.startsWith('sales'))], [3, 'unassigned', false]);
  // twice in a row, in one transaction: both, in order
  await h.db.tx(async (q) => { for (const e of [c.ids.e3, c.ids.e1]) await q.query(`UPDATE leads SET assigned_to = $2 WHERE id = $1`, [x.lead, e]); });
  assert.deepEqual((await told(x.ref)).slice(3).map((y) => y.data.sales_phone), [PH.e3, PH.e1]);
});

test('2. nobody online: nothing; the first one who opens has it', async () => {
  await rule('online', [c.ids.e3]);
  const before = h.now.value;
  h.now.value = new Date('2027-01-02T20:00:00Z');   // everybody's last look is hours old
  await h.db.query(`UPDATE sessions SET last_seen_at = $1::timestamptz - interval '5 hours'`, [h.now.value]);
  const x = await lead('01020000002');
  assert.deepEqual(await told(x.ref), []);
  await h.db.query(`UPDATE sessions SET last_seen_at = $2 WHERE employee_id = $1`, [c.ids.e3, h.now.value]);
  await h.db.tx((q) => assignWaiting(q, h.now.value));
  const t = await told(x.ref);
  assert.deepEqual(t.map((y) => [y.data.event, y.data.sales_phone, y.data.by]), [['assigned', PH.e3, '']]);
  h.now.value = before; await rule('one', [c.ids.e1]);
});

test('5. the same client again: the new number hears who has him, the old one nothing new', async () => {
  const a = await lead('01020000003');
  const b = await lead('01020000003', { details: 'سؤال تاني' });
  assert.equal(a.lead, b.lead);
  assert.deepEqual([(await told(a.ref)).length, (await told(b.ref)).map((y) => y.data.sales_phone)], [1, [PH.e1]]);
  await give(a.lead, c.ids.e3);
  assert.deepEqual([(await told(a.ref)).at(-1).data.sales_phone, (await told(b.ref)).at(-1).data.sales_phone], [PH.e3, PH.e3]);
});

test('6. a WhatsApp client: by his phone, until his number there is known', async () => {
  const r = await hook('wa_messages', { id: randomUUID(), phone: '201020000004', name: 'واتس', direction: 'in', sender: 'customer', body: 'السلام عليكم' });
  const ref = 'valueaqar:phone:201020000004';
  assert.deepEqual((await told(ref)).map((y) => [y.data.event, y.data.sales_phone, y.data.phone]), [['assigned', PH.e1, '201020000004']]);
  const x = await lead('01020000004');
  assert.equal(x.lead, r.body.lead);
  await give(x.lead, c.ids.e2);
  assert.deepEqual([(await told(x.ref)).map((y) => y.data.sales_phone), (await told(ref)).length], [[PH.e1, PH.e2], 1]);
  assert.ok(!(await feed()).some((y) => y.ref === ref && !y.data.event), 'by phone only who has it, never the stages');
});

test('7. a lead from anywhere else: not one change, however it moves', async () => {
  const n = (await feed()).length;
  // typed by hand, even on the same channel
  const id = (await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to, created_by, channel_id)
      SELECT 'عميل يدوي', '01020000005', '01020000005', $1, $2, id FROM lead_channels WHERE name = 'فاليو عقار' RETURNING id`, [c.ids.e1, c.ids.owner])).rows[0].id;
  await give(id, c.ids.e2);
  await h.db.query(`UPDATE leads SET assigned_to = NULL WHERE id = $1`, [id]);
  assert.equal((await feed()).length, n);
});

test('two leads merged: every number hears who has the one that stays', async () => {
  const a = await lead('01020000006'), b = await lead('01020000007');
  const m = await own('POST', `/leads/${b.lead}/merge`, { otherId: a.lead, phone: 'this', channel: 'this', project: 'this' });
  assert.equal(m.status, 200, JSON.stringify(m.body));
  const kept = (await h.db.query(`SELECT id, partner_refs FROM leads WHERE id = ANY($1)`, [[a.lead, b.lead]])).rows;
  assert.deepEqual([kept.length, kept[0].partner_refs.length], [1, 2]);
  await give(kept[0].id, c.ids.e2);
  for (const x of [a, b]) assert.deepEqual((await told(x.ref)).map((y) => y.data.sales_phone), [PH.e1, PH.e2]);
});

test('a failure in the feed never stops the lead', async () => {
  if (h.split) return;   // the four: it fails in realestate, after the lead is committed
  await h.db.query(`ALTER FUNCTION va_lead_apply(jsonb) RENAME TO va_lead_apply_off`);
  try {
    const x = await lead('01020000008');
    assert.equal((await h.db.query(`SELECT assigned_to FROM leads WHERE id = $1`, [x.lead])).rows[0].assigned_to, c.ids.e1);
  } finally { await h.db.query(`ALTER FUNCTION va_lead_apply_off(jsonb) RENAME TO va_lead_apply`); }
});

test('once by hand: the open ones of the last 90 days, by number or by phone; counting writes nothing; twice tells nothing more', async () => {
  const ids = (await h.db.query(`SELECT id FROM leads WHERE phone_norm LIKE '%1020000008'`)).rows.map((x) => x.id);
  const n = (await feed()).length;
  await h.db.query(`UPDATE leads SET partner_refs = '{}' WHERE phone_norm LIKE '%1020000004'`);
  const dry = await tellCurrentAssignments(h.db, h.now.value, false);
  assert.deepEqual([dry.sent, dry.byPhone, (await feed()).length], [false, 1, n]);
  const sent = await tellCurrentAssignments(h.db, h.now.value, true);
  assert.equal(sent.leads, dry.leads);
  if (!h.split) assert.ok(ids.length);
  const after1 = (await feed()).length;
  assert.ok(after1 > n);
  await tellCurrentAssignments(h.db, h.now.value, true);
  assert.equal((await feed()).length, after1);
});

test('9. the link stopped: the feed is empty, as before', async () => {
  await own('PATCH', '/integrations/valueaqar', { active: false });
  assert.deepEqual(await feed(), []);
  await own('PATCH', '/integrations/valueaqar', { active: true });
  assert.ok((await feed()).length > 0);
});
