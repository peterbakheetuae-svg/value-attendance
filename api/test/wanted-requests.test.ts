// «مطلوب» (144): one request of a client, whether it was written on his page, in the tab or on Value Aqar.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';
import { leadsSweep } from '../src/modules/leads.ts';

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
  await h.db.query(`UPDATE leads SET stage = 'cancelled', stage_changed_at = $2 WHERE id = $1`, [mine, h.now.value]);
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
  // the same number again: another request beside it, even on a lead that was cancelled («ده رقمي»); the same one resent: once
  await h.db.query(`UPDATE leads SET stage = 'cancelled', stage_changed_at = $2 WHERE id = $1`, [b, new Date(h.now.value.getTime() + 1000)]);
  await va({ id: 'v5', name: 'عميل موقع ٢', phone: '01012340002', kind: 'request', purpose: 'sale', property_type: 'فيلا', budget: 3500000, details: 'طلب عقار تاني' });
  await va({ id: 'v5', name: 'عميل موقع ٢', phone: '01012340002', kind: 'request', purpose: 'sale', property_type: 'فيلا', details: 'طلب عقار تاني' });
  const two = (await list(c.t.owner)).filter((r) => r.leadId === b);
  assert.deepEqual(two.map((r) => [r.unitType, r.closed]).sort(), [['أرض', false], ['فيلا', false]].sort());
  // every salesman is told once: what and with whom, never who
  const told = (await h.db.query(`SELECT recipient_id, title, body FROM notifications WHERE type = 'wanted_new' AND title LIKE '%فيلا%'`)).rows;
  assert.ok([c.ids.e1, c.ids.e3].every((id) => told.filter((x) => x.recipient_id === id).length === 1));
  assert.equal(told[0].title, 'مطلوب جديد: فيلا');
  assert.match(told[0].body, /شراء · لحد 3,500,000 جنيه · مع موظف/);
  assert.ok(!told.some((x) => /عميل موقع|0101234/.test(x.title + x.body)));
  // one changes alone, by its id
  assert.equal((await h.call(c.t.owner, 'POST', `/leads/${b}/request`, { id: two.find((r) => r.unitType === 'أرض').id, purpose: 'buy', unitType: 'دوبلكس' })).status, 200);
  assert.deepEqual((await list(c.t.owner)).filter((r) => r.leadId === b).map((r) => r.unitType).sort(), ['دوبلكس', 'فيلا'].sort());
  // one from before the link, sent with its number: taken in quietly
  const n = (await h.db.query(`SELECT count(*)::int n FROM notifications`)).rows[0].n;
  const old = await h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'UPDATE', table: 'leads', record: { id: 'v0', kind: 'request', phone: '01012340002', purpose: 'sale', property_type: 'مخزن', area: 'الصناعية', budget: null, open: true, details: 'قديم', created_at: '2026-11-09T10:00:00Z' } }, { 'x-value-key': key });
  assert.equal(old.body.added, true, JSON.stringify(old.body));
  const o = (await list(c.t.owner)).find((r) => r.unitType === 'مخزن');
  assert.deepEqual([o.closed, o.createdAt.slice(0, 10)], [false, '2026-11-09']);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM notifications`)).rows[0].n, n);
});

test('145 both ways: Value Aqar is told what is wanted (never who), each change once; its changes come back without an echo', async () => {
  const changes = async () => (await h.call(null, 'GET', '/public/hooks/valueaqar/changes?after=0', undefined, { 'x-value-key': key })).body.changes.filter((x: any) => x.kind === 'request') as any[];
  const start = (await changes()).length;
  const id = (await h.call(c.t.e1, 'POST', '/leads', { fullName: 'هالة سامي', phone: '01066666666', projectLater: true })).body.lead.id;
  const body = { fromTab: true, purpose: 'rent', unitType: 'مكتب', place: 'الحي التالت', maxPrice: 9000, notes: 'سر العميل' };
  await h.call(c.t.e1, 'POST', `/leads/${id}/request`, body);
  await h.call(c.t.e1, 'POST', `/leads/${id}/request`, { ...body, fromTab: false });
  let got = (await changes()).slice(start);
  assert.equal(got.length, 1, 'the same again tells nothing');
  assert.match(got[0].ref, /^valunivo:[0-9a-f-]{36}$/);
  const no = (await h.db.query(`SELECT ref_no FROM leads WHERE id = $1`, [id])).rows[0].ref_no;
  assert.deepEqual(got[0].data, { no: Number(no), purpose: 'rent', property_type: 'مكتب', area: 'الحي التالت', budget: 9000, size_m2: null, open: true });
  assert.ok(!/هالة|0106|سر العميل/.test(JSON.stringify(got[0])), 'nothing about the client');
  // the lead ends → closed there; comes back → open
  await h.db.query(`UPDATE leads SET stage = 'cancelled', stage_changed_at = $2 WHERE id = $1`, [id, h.now.value]);
  await leadsSweep(h.db, h.now.value);
  await h.db.query(`UPDATE leads SET stage = 'following' WHERE id = $1`, [id]);
  await leadsSweep(h.db, h.now.value);
  assert.deepEqual((await changes()).filter((x) => x.ref === got[0].ref).map((x) => x.data.open), [true, false, true]);

  // one that came from there: nothing sent back; changed and closed there → the same here; changed here → told
  const n = (await changes()).length;
  const lead = (await va({ id: 'aa1', name: 'زائر', phone: '01012340099', kind: 'request', purpose: 'sale', property_type: 'شقة', area: 'الحي الأول', budget: 1000000, details: 'طلب عقار' })).body.lead;
  const upd = (record: Record<string, unknown>, type = 'UPDATE') => h.call(null, 'POST', '/public/hooks/valueaqar', { type, table: 'leads', record: { id: 'aa1', kind: 'request', ...record } }, { 'x-value-key': key });
  assert.equal((await upd({ purpose: 'sale', property_type: 'فيلا', area: 'الحي الأول', budget: 1500000, open: true })).status, 200);
  const row = async () => (await list(c.t.owner)).find((x) => x.leadId === lead);
  assert.deepEqual([(await row()).unitType, (await row()).maxPrice, (await row()).closed], ['فيلا', 1500000, false]);
  await upd({ purpose: 'sale', property_type: 'فيلا', area: 'الحي الأول', budget: 1500000, open: false });
  assert.equal((await row()).closed, true);
  assert.equal((await changes()).length, n, 'no echo');
  assert.equal((await h.call(c.t.e1, 'POST', `/leads/${lead}/request/status`, { open: true })).status, 200);
  const last = (await changes()).at(-1);
  assert.deepEqual([last.ref, last.data.open], ['valueaqar:aa1', true]);
  await upd({}, 'DELETE');
  assert.equal((await row()).closed, true);

  // an offer there on a request made here: the salesman of that client is told
  await va({ id: 'of1', name: 'صاحب مكتب', phone: '01012340077', kind: 'inquiry', details: `استفسار — صفحة المطلوب — عرض على طلب VA-${900000 + Number(no)}: مكتب 90 متر` });
  const told = (await h.db.query(`SELECT title, body FROM notifications WHERE recipient_id = $1 AND entity_id = $2 AND title LIKE 'حد عنده عقار%'`, [c.ids.e1, id])).rows;
  assert.equal(told.length, 1);
  assert.match(told[0].body, /صاحب مكتب — 01012340077/);
});

test('a second request for the same client from the tab is another one; the others are told, not the writer', async () => {
  const id = (await h.call(c.t.e1, 'POST', '/leads', { fullName: 'ليلى', phone: '01088888888', projectLater: true })).body.lead.id;
  for (const unitType of ['روف', 'بدروم']) assert.equal((await h.call(c.t.e1, 'POST', `/leads/${id}/request`, { fromTab: true, unitType })).status, 200);
  assert.deepEqual((await list(c.t.e1)).filter((r) => r.leadId === id).map((r) => r.unitType).sort(), ['بدروم', 'روف'].sort());
  const to = (await h.db.query(`SELECT recipient_id FROM notifications WHERE title = 'مطلوب جديد: روف'`)).rows.map((x) => x.recipient_id);
  assert.ok(to.includes(c.ids.e3) && !to.includes(c.ids.e1));
});

test('145: a repeated client whose lead goes: his requests stay with the original, or close there with it', async () => {
  const mk = async (t: string, x: Record<string, unknown> = {}) => (await h.call(t, 'POST', '/leads', { fullName: 'مكرر', phone: '01077777777', projectLater: true, ...x })).body.lead.id as string;
  const o = await mk(c.t.e3), r = await mk(c.t.e1, { confirmDuplicate: true });
  await h.call(c.t.e3, 'POST', `/leads/${o}/request`, { unitType: 'أرض' });
  await h.call(c.t.e1, 'POST', `/leads/${r}/request`, { unitType: 'فيلا' });
  const pid = (await h.db.query(`SELECT public_id FROM lead_requests WHERE lead_id = $1`, [r])).rows[0].public_id;
  assert.equal((await h.call(c.t.owner, 'POST', `/leads/${r}/duplicate-resolve`, { decision: 'keep_old' })).status, 200);
  assert.equal((await list(c.t.owner)).filter((x) => x.leadId === o).length, 2);
  const r2 = await mk(c.t.e1, { confirmDuplicate: true });
  assert.equal((await h.call(c.t.owner, 'POST', `/leads/${r2}/duplicate-resolve`, { decision: 'move_fresh' })).status, 200);
  const last = (await h.db.query(`SELECT data FROM partner_changes WHERE ref = $1 ORDER BY id DESC LIMIT 1`, [`valunivo:${pid}`])).rows[0];
  assert.equal(last.data.open, false);
});
