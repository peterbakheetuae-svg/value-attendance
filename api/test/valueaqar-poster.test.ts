// Owner 2026-12-28: what a salesman posted on Value Aqar is in his name, and every lead that comes on it is his.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let key: string;
const post = (table: string, record: Record<string, unknown>) => h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'INSERT', table, record }, { 'x-value-key': key });
const has = async (id: string) => (await h.db.query(`SELECT assigned_to FROM leads WHERE id = $1`, [id])).rows[0].assigned_to;
const list = async (t: string) => (await h.call(t, 'GET', '/leads/requests')).body.requests as any[];
before(async () => {
  h = await harness('2026-12-28T08:00:00Z'); c = await cast(h);
  key = (await h.call(c.t.owner, 'POST', '/integrations/valueaqar/key', {})).body.key;
  assert.equal((await h.call(c.t.owner, 'PUT', '/integrations/routes', { target: 'default', mode: 'one', assignees: [c.ids.e1] })).status, 200);
  assert.equal((await h.call(c.t.owner, 'PUT', '/integrations/valueaqar/agents', { externalId: 'acc-3', employeeId: c.ids.e3 })).status, 200);
  await post('properties', { id: 'p3', code: 'VA-134', broker_id: 'acc-3', title: 'شقة', status: 'available' });
  await post('properties', { id: 'p9', code: 'VA-210', broker_id: 'acc-9', title: 'عيادة', status: 'available' });
});
after(async () => { await h.close(); });

test('a lead on his ad is his: by the property, or by its code in the WhatsApp text; an ad of nobody of ours keeps the rule', async () => {
  assert.equal(await has((await post('leads', { id: 'i1', name: 'عميل', phone: '01020000001', kind: 'inquiry', property_id: 'p3', details: 'استفسار' })).body.lead), c.ids.e3);
  assert.equal(await has((await post('wa_messages', { id: 'w1', phone: '201020000002', name: 'واتس', direction: 'in', sender: 'customer', body: 'مرحبًا، أستفسر عن العقار كود VA-134:\nشقة' })).body.lead), c.ids.e3);
  assert.equal(await has((await post('leads', { id: 'i3', name: 'عميل', phone: '01020000003', kind: 'request', details: 'طلب عقار — رسالة واتساب: عن العقار كود VA-134: شقة' })).body.lead), c.ids.e3);
  assert.equal(await has((await post('leads', { id: 'i4', name: 'عميل', phone: '01020000004', kind: 'request', details: 'طلب عقار — رسالة واتساب: عيادة — كود VA-210' })).body.lead), c.ids.e1, 'not linked to a salesman');
  assert.equal(await has((await post('leads', { id: 'i5', name: 'عميل', phone: '01020000005', kind: 'inquiry', details: 'استفسار' })).body.lead), c.ids.e1);
  // a rule made for that very property still comes first
  assert.equal((await h.call(c.t.owner, 'PUT', '/integrations/routes', { target: 'property', externalId: 'p3', label: 'شقة', mode: 'one', assignees: [c.ids.e2] })).status, 200);
  assert.equal(await has((await post('leads', { id: 'i6', name: 'عميل', phone: '01020000006', kind: 'inquiry', property_id: 'p3', details: 'استفسار' })).body.lead), c.ids.e2);
});

test('a client who is already with a salesman stays with him; one nobody has goes to the poster', async () => {
  const id = (await post('leads', { id: 'j1', name: 'قديم', phone: '01030000001', kind: 'inquiry', details: 'استفسار' })).body.lead;
  const ask = (n: string) => post('wa_messages', { id: n, phone: '201030000001', direction: 'in', sender: 'customer', body: 'العقار كود VA-134' });
  await ask('w2');
  assert.equal(await has(id), c.ids.e1);
  await h.db.query(`UPDATE leads SET assigned_to = NULL WHERE id = $1`, [id]);
  await ask('w3');
  assert.equal(await has(id), c.ids.e3);
});

test('a request he wrote is in his name (his account, or his phone) even on a lead of another; he changes it, and offers on it are his', async () => {
  const phone = '01040000001';
  const lead = (await post('leads', { id: 'k0', name: 'Dunia', phone, kind: 'inquiry', details: 'كود الدخول' })).body.lead;
  assert.equal(await has(lead), c.ids.e1);
  await post('leads', { id: 'k1', name: 'دنيا', phone, kind: 'request', broker_id: 'acc-3', property_type: 'بيت', details: 'طلب عقار — شراء — بيت' });
  let x = (await list(c.t.e3)).find((r) => r.unitType === 'بيت');
  assert.deepEqual([x.salesName, x.bySales, x.sees, x.canWork, 'clientName' in x], ['موظف ٣', true, false, true, false]);
  assert.equal(await has(lead), c.ids.e1, 'the lead itself stays where it is');
  const told = (await h.db.query(`SELECT recipient_id, body FROM notifications WHERE type = 'wanted_new' AND title LIKE '%بيت%'`)).rows;
  assert.ok(told.length > 0 && told.every((n) => n.recipient_id !== c.ids.e3 && /مع موظف ٣/.test(n.body)));
  assert.equal((await h.call(c.t.e3, 'POST', `/leads/${lead}/request`, { id: x.id, purpose: 'buy', unitType: 'فيلا' })).status, 200);
  assert.equal((await h.call(c.t.e3, 'POST', `/leads/${lead}/request/status`, { id: x.id, open: false })).status, 200);
  x = (await list(c.t.e3)).find((r) => r.id === x.id);
  assert.deepEqual([x.unitType, x.closed], ['فيلا', true]);
  assert.equal((await h.call(c.t.e2, 'POST', `/leads/${lead}/request/status`, { id: x.id, open: true })).status, 404, 'not his');
  assert.equal((await h.call(c.t.e3, 'POST', `/leads/${lead}/request`, { fromTab: true, unitType: 'أرض' })).status, 404, 'his request only, not the lead');
  // an offer on it
  assert.equal(await has((await post('leads', { id: 'k2', name: 'صاحب عقار', phone: '01040000002', kind: 'inquiry', wanted_request: 'k1', details: 'صفحة المطلوب — عرض على طلب VA-000060' })).body.lead), c.ids.e3);
  // no account sent: his phone in the employees
  await h.db.query(`UPDATE employees SET phone = '+201050000001' WHERE id = $1`, [c.ids.e2]);
  await post('leads', { id: 'k3', name: 'اسلام', phone: '01050000001', kind: 'request', property_type: 'مخزن', details: 'طلب عقار — شراء — مخزن' });
  assert.deepEqual((await list(c.t.owner)).filter((r) => r.unitType === 'مخزن').map((r) => [r.salesName, r.bySales]), [['موظف ٢', true]]);
  // a client's request: as before
  await post('leads', { id: 'k4', name: 'عميل', phone: '01060000001', kind: 'request', property_type: 'محل', details: 'طلب عقار — شراء — محل' });
  assert.deepEqual((await list(c.t.owner)).filter((r) => r.unitType === 'محل').map((r) => [r.salesName, r.bySales, r.clientName]), [['موظف ١', false, 'عميل']]);
});
