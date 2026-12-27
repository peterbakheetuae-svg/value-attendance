// «مطلوب» (144): one request of a client, whether it was written on his page, in the tab or on Value Aqar.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let key: string; let mine = '';
before(async () => {
  h = await harness('2026-12-27T08:00:00Z'); c = await cast(h);
  key = (await h.call(c.t.owner, 'POST', '/integrations/valueaqar/key', {})).body.key;
  assert.equal((await h.call(c.t.owner, 'PUT', '/integrations/routes', { target: 'default', mode: 'one', assignees: [c.ids.e1] })).status, 200);
});
after(async () => { await h.close(); });
const list = async (t: string) => (await h.call(t, 'GET', '/leads/requests')).body.requests as any[];
const va = (record: Record<string, unknown>) => h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'INSERT', table: 'leads', record }, { 'x-value-key': key });

test('written for a client: in the tab and on his page; another salesman sees what is wanted, not who wants it', async () => {
  mine = (await h.call(c.t.e1, 'POST', '/leads', { fullName: 'سمير فؤاد', phone: '01055555555', projectLater: true })).body.lead.id;
  const r = await h.call(c.t.e1, 'POST', `/leads/${mine}/request`, { fromTab: true, purpose: 'rent', unitType: 'شقة', place: 'برج العرب', maxPrice: 6000, notes: 'رقم مراته 0111' });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const [x] = await list(c.t.e1);
  assert.deepEqual([x.leadId, x.purpose, x.unitType, x.place, x.maxPrice, x.source, x.closed, x.clientName, x.canWork], [mine, 'rent', 'شقة', 'برج العرب', 6000, 'tab', false, 'سمير فؤاد', true]);
  const [o] = await list(c.t.e3);
  assert.deepEqual([o.unitType, o.salesName, o.sees, o.canWork], ['شقة', 'موظف ١', false, false]);
  for (const k of ['clientName', 'phone', 'notes', 'refNo']) assert.equal(k in o, false, k);
  assert.equal((await list(c.t.owner))[0].phone, '01055555555');
  const page = (await h.call(c.t.e1, 'GET', `/leads/${mine}/extra`)).body.request;
  assert.deepEqual([page.purpose, page.place, page.closed], ['rent', 'برج العرب', false]);
  assert.equal((await h.db.query(`SELECT budget FROM leads WHERE id = $1`, [mine])).rows[0].budget, null, 'a monthly rent is not his budget');
});

test('changed on his page, closed and opened again: the same request; a lead that ended closes it', async () => {
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${mine}/request`, { purpose: 'buy', unitType: 'فيلا', place: 'الساحل' })).status, 200);
  let rows = await list(c.t.e1);
  assert.equal(rows.length, 1);
  assert.deepEqual([rows[0].unitType, rows[0].source], ['فيلا', 'tab']);
  assert.equal((await h.call(c.t.e3, 'POST', `/leads/${mine}/request/status`, { open: false })).status, 404, 'not his client');
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${mine}/request/status`, { open: false })).status, 200);
  assert.equal((await list(c.t.e1))[0].closed, true);
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${mine}/request/status`, { open: true })).status, 200);
  assert.equal((await list(c.t.e1))[0].closed, false);
  await h.db.query(`UPDATE leads SET stage = 'cancelled' WHERE id = $1`, [mine]);
  assert.deepEqual([(await list(c.t.e1))[0].closed, (await list(c.t.e1))[0].closedByStage], [true, true]);
});

test('from Value Aqar: its request comes in by itself, as text or as fields; a WhatsApp message is not a request', async () => {
  const a = (await va({ id: 'v1', name: 'عميل موقع', phone: '01012340001', kind: 'request', details: 'طلب عقار — إيجار — شقة — برج العرب — الميزانية 7,500 ج.م' })).body.lead;
  const b = (await va({ id: 'v2', name: 'عميل موقع ٢', phone: '01012340002', kind: 'request', purpose: 'sale', property_type: 'أرض', area: 'الحي السادس', budget: 2000000, details: 'طلب عقار' })).body.lead;
  await va({ id: 'v3', name: 'واتساب', phone: '01012340003', kind: 'request', details: 'طلب عقار — رسالة واتساب: السلام عليكم' });
  await va({ id: 'v4', name: 'استفسار', phone: '01012340004', kind: 'inquiry', details: 'استفسار — شراء' });
  const rows = (await list(c.t.owner)).filter((x) => x.source === 'valueaqar');
  assert.deepEqual(rows.map((x) => x.leadId).sort(), [a, b].sort());
  const x = rows.find((r) => r.leadId === a), y = rows.find((r) => r.leadId === b);
  assert.deepEqual([x.purpose, x.maxPrice], ['rent', 7500]);
  assert.deepEqual([y.purpose, y.unitType, y.place, y.maxPrice], ['buy', 'أرض', 'الحي السادس', 2000000]);
  // sent again: the newest; once a salesman wrote on it, his words stay
  await va({ id: 'v5', name: 'عميل موقع ٢', phone: '01012340002', kind: 'request', purpose: 'sale', property_type: 'فيلا', details: 'طلب عقار تاني' });
  assert.equal((await list(c.t.owner)).find((r) => r.leadId === b).unitType, 'فيلا');
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${b}/request`, { purpose: 'buy', unitType: 'دوبلكس' })).status, 200);
  await va({ id: 'v6', name: 'عميل موقع ٢', phone: '01012340002', kind: 'request', purpose: 'sale', property_type: 'محل', details: 'طلب عقار تالت' });
  assert.equal((await list(c.t.owner)).find((r) => r.leadId === b).unitType, 'دوبلكس');
});
