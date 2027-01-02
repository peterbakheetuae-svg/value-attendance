// Owner 2027-01-02: a company links its own Value Aqar account by a code, and its salesmen theirs (migration 150).
// Value Aqar's own side (docs/value-aqar/company-links.sql) is played here by a small server with the same answers.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer, type Server } from 'node:http';
import { harness, cast, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let srv: Server;
let key = '', refuse = false; const calls: [string, any][] = [];
const MEMBER = '11111111-1111-4111-8111-111111111111', OWN = '22222222-2222-4222-8222-222222222222';
const own = (m: string, u: string, b?: unknown) => h.call(c.t.owner, m, `/integrations/valueaqar${u}`, b);
const hook = (k: string, table: string, record: Record<string, unknown>) => h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'INSERT', table, record }, { 'x-value-key': k });
const assigned = async (lead: string) => (await h.db.query(`SELECT assigned_to FROM leads WHERE id = $1`, [lead])).rows[0].assigned_to;

before(async () => {
  h = await harness('2027-01-02T09:00:00Z'); c = await cast(h);
  srv = createServer(async (rq, rs) => {
    let b = ''; for await (const x of rq) b += x;
    const a = JSON.parse(b), fn = rq.url!.split('/').pop()!; calls.push([fn, a]);
    const say = (x: unknown, s = 200) => rs.writeHead(s).end(JSON.stringify(x));
    if (refuse) return say({ code: 'P0001', message: 'مفيش حساب شغال بالرقم ده على فاليو عقار' }, 400);
    if (fn === 'valunivo_connect_finish' && a._code === '123456') { key = a._key; return say({ ok: true, id: OWN.replace(/2/g, '9'), company: 'شركة' }); }
    if (fn.endsWith('_finish')) return say(a._code === '123456' ? { ok: true, id: OWN, name: 'مستقل' } : { ok: false });
    if (fn === 'valunivo_team') return say({ people: [{ id: MEMBER, name: 'عضو', phone: '201000000011', kind: 'member', role: 'sales', properties: 2 }] });
    return say(fn === 'valunivo_connect_start' ? { company: 'شركة' } : { name: 'مستقل', ok: true });
  }).listen(0);
  await new Promise((r) => srv.once('listening', r));
  process.env.VALUEAQAR_API_URL = `http://127.0.0.1:${(srv.address() as any).port}`;
  await h.db.query(`UPDATE employees SET phone = '+201000000011' WHERE id = $1`, [c.ids.e3]);
});
after(async () => { srv.close(); delete process.env.VALUEAQAR_API_URL; await h.close(); });

test('the company: management only; a wrong code changes nothing; after the right one both keys work for ten minutes', async () => {
  const old = (await own('POST', '/key', {})).body.key;
  assert.equal((await h.call(c.t.e1, 'POST', '/integrations/valueaqar/connect', { phone: '01000000001' })).status, 403);
  refuse = true;
  const no = await own('POST', '/connect', { phone: '01000000001' });
  assert.equal(no.status, 400); assert.match(JSON.stringify(no.body), /مفيش حساب شغال/);
  refuse = false;
  assert.equal((await own('POST', '/people', { phone: '01000000005' })).status, 400, 'the company first');
  assert.equal((await own('POST', '/connect', { phone: '01000000001' })).body.company, 'شركة');
  assert.equal((await own('POST', '/connect/confirm', { phone: '01000000001', code: '000000' })).status, 400);
  assert.equal((await hook(old, 'properties', { id: 'a' })).status, 200);
  assert.equal((await own('POST', '/connect/confirm', { phone: '01000000001', code: '123456' })).status, 200);
  assert.notEqual(key, old);
  assert.equal((await hook(key, 'properties', { id: 'a' })).status, 200);
  assert.equal((await hook(old, 'properties', { id: 'a' })).status, 200, 'what was on its way');
  h.now.value = new Date('2027-01-02T09:11:00Z');
  assert.equal((await hook(old, 'properties', { id: 'a' })).status, 401);
  assert.equal((await hook(key, 'properties', { id: 'a' })).status, 200);
  const all = await h.call(c.t.owner, 'GET', '/integrations');
  assert.equal(all.body.valueaqar.company, 'شركة');
  assert.ok(!JSON.stringify(all.body).includes(key), 'the key is never shown');
});

test('the team: a member with one press, one with his own account by his code; what each posts is in his name', async () => {
  let t = (await own('GET', '/team')).body;
  const m = t.people.find((x: any) => x.externalId === MEMBER);
  assert.deepEqual([t.company.name, m.kind, m.employee, m.suggest.id], ['شركة', 'member', null, c.ids.e3]);
  assert.equal((await own('PUT', '/agents', { externalId: MEMBER, employeeId: c.ids.e3 })).status, 200);
  assert.equal((await own('POST', '/people', { phone: '01000000005' })).body.name, 'مستقل');
  assert.equal((await own('POST', '/people/confirm', { phone: '01000000005', code: '111111', employeeId: c.ids.e2 })).status, 400);
  assert.equal((await own('POST', '/people/confirm', { phone: '01000000005', code: '123456' })).status, 400, 'whose is it');
  assert.equal((await own('POST', '/people/confirm', { phone: '01000000005', code: '123456', employeeId: c.ids.e2 })).status, 200);
  t = (await own('GET', '/team')).body;
  assert.deepEqual(t.people.map((x: any) => [x.externalId, x.employee?.id, x.suggest]).sort(), [[MEMBER, c.ids.e3, null], [OWN, c.ids.e2, null]].sort());
  // the office's ad posted by its member is the member's, and so are its lead and the request the member writes
  assert.equal((await h.call(c.t.owner, 'PUT', '/integrations/routes', { target: 'default', mode: 'one', assignees: [c.ids.e1] })).status, 200);
  await hook(key, 'properties', { id: 'p1', broker_id: 'office', broker_name: 'المكتب', member_id: MEMBER, member_name: 'عضو', purpose: 'بيع' });
  await hook(key, 'properties', { id: 'p2', broker_id: 'office', broker_name: 'المكتب', purpose: 'بيع' });
  // a developer whose properties come in too is nobody's salesman: not in the team
  await hook(key, 'properties', { id: 'p3', broker_id: 'developer', broker_name: 'مطور', purpose: 'بيع' });
  assert.ok(!(await own('GET', '/team')).body.people.some((x: any) => x.externalId === 'developer'));
  assert.equal(await assigned((await hook(key, 'leads', { id: 'l1', name: 'عميل', phone: '01020000001', kind: 'inquiry', property_id: 'p1' })).body.lead), c.ids.e3);
  assert.equal(await assigned((await hook(key, 'leads', { id: 'l2', name: 'عميل', phone: '01020000002', kind: 'inquiry', property_id: 'p2' })).body.lead), c.ids.e1);
  await hook(key, 'leads', { id: 'l3', name: 'عميل', phone: '01020000003', kind: 'request', member_id: MEMBER, property_type: 'فيلا' });
  assert.equal((await h.db.query(`SELECT posted_by FROM lead_requests WHERE external_ref = 'valueaqar:l3'`)).rows[0].posted_by, c.ids.e3);
});

test('unlinking one tells Value Aqar first; when it does not answer nothing changes here', async () => {
  refuse = true;
  assert.equal((await own('PUT', '/agents', { externalId: OWN, employeeId: null })).status, 400);
  const who = async () => (await h.db.query(`SELECT employee_id FROM partner_agent_links WHERE external_id = $1`, [OWN])).rows[0].employee_id;
  assert.equal(await who(), c.ids.e2);
  refuse = false;
  assert.equal((await own('PUT', '/agents', { externalId: OWN, employeeId: null })).status, 200);
  assert.equal(await who(), null);
  assert.deepEqual(calls.at(-1), ['valunivo_person_unlink', { _key: key, _account: OWN }]);
});

test('a lead of Value Aqar: each action here is told there once, and who has it; nothing when the link is off', async () => {
  const V = '33333333-3333-4333-8333-333333333333', ref = `valueaqar:${V}`;
  const told = async () => (await h.db.query(`SELECT data FROM partner_changes WHERE kind = 'lead' AND NOT data ? 'event' AND ref = $1 ORDER BY id`, [ref])).rows.map((x) => x.data);
  const lead = (await hook(key, 'leads', { id: V, name: 'عميل المزامنة', phone: '01020000009', kind: 'inquiry' })).body.lead;
  assert.deepEqual((await told()).map((x) => [x.first, x.stage, x.sales]), [[true, 'new', 'موظف ١']]);
  const act = (b: unknown) => h.call(c.t.e1, 'POST', `/leads/${lead}/actions`, b);
  const next = (d: string) => `2027-01-0${d}T10:00:00Z`;
  h.now.value = new Date('2027-01-02T10:00:00Z');
  const r = await act({ stage: 'following', answered: true, comment: 'كلمته وهيرد', nextAt: next('3') });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const t = await told();
  assert.deepEqual([t.length, t[1].stage, t[1].by, t[1].comment, t[1].first], [2, 'following', 'موظف ١', 'كلمته وهيرد', undefined]);
  // given to another: told apart (151, valueaqar-lead-assignment.test.ts), never with a stage; asking again tells nothing
  await h.db.query(`UPDATE leads SET assigned_to = $2, updated_at = now() + interval '1 day' WHERE id = $1`, [lead, c.ids.e2]);
  const { pushPartnerLeads } = await import('../src/modules/partner_leads.ts');
  await h.db.tx((q) => pushPartnerLeads(q, null)); await h.db.tx((q) => pushPartnerLeads(q, null));
  assert.equal((await told()).length, 2);
  // the same client again: both numbers hear
  const V2 = V.replace(/3/g, '4');
  await hook(key, 'leads', { id: V2, name: 'عميل المزامنة', phone: '01020000009', kind: 'inquiry', details: 'تاني' });
  assert.equal((await h.db.query(`SELECT partner_refs FROM leads WHERE id = $1`, [lead])).rows[0].partner_refs.length, 2);
  // one sent before its number was kept
  const old = (await hook(key, 'leads', { id: 'x', name: 'قديم', phone: '01020000010', kind: 'inquiry' })).body.lead;
  assert.equal((await h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'UPDATE', table: 'leads', record: { id: V.replace(/3/g, '5'), phone: '01020000010', kind: 'known' } }, { 'x-value-key': key })).body.known, true);
  assert.equal((await h.db.query(`SELECT partner_refs FROM leads WHERE id = $1`, [old])).rows[0].partner_refs.length, 1);
});

test('«مش شغالين عليه»: gone from the salesmen here, kept for the management, nothing told to Value Aqar', async () => {
  const P = '66666666-6666-4666-8666-666666666666';
  await hook(key, 'properties', { id: P, broker_id: 'z', broker_name: 'شركة تانية', purpose: 'بيع', title: 'شقة مخفية', price: 1000000, area_m2: 90, finishing: 'full', city: 'برج العرب' });
  const list = async (t: string) => ((await h.call(t, 'GET', '/brokerage/listings')).body.listings as any[]).filter((x) => x.title === 'شقة مخفية');
  const l = (await list(c.t.owner))[0];
  assert.deepEqual([l.listedBy.name, l.can.hide, (await list(c.t.e1)).length, (await list(c.t.e1))[0].can.hide], ['شركة تانية', true, 1, false]);
  assert.equal((await h.call(c.t.e1, 'POST', `/brokerage/listings/${l.id}/hide`, {})).status, 403);
  const n = (await h.db.query(`SELECT count(*)::int n FROM partner_changes`)).rows[0].n;
  assert.equal((await h.call(c.t.owner, 'POST', `/brokerage/listings/${l.id}/hide`, {})).status, 200);
  assert.deepEqual([(await list(c.t.e1)).length, (await list(c.t.owner))[0].hidden, (await list(c.t.owner))[0].can.sell], [0, true, false]);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM partner_changes`)).rows[0].n, n);
  // its news there does not bring it back; the office does
  await hook(key, 'properties', { id: P, broker_id: 'z', broker_name: 'شركة تانية', purpose: 'بيع', title: 'شقة مخفية', price: 1100000, area_m2: 90, finishing: 'full', city: 'برج العرب' });
  assert.equal((await list(c.t.e1)).length, 0);
  assert.equal((await h.call(c.t.owner, 'POST', `/brokerage/listings/${l.id}/hide`, { undo: true })).status, 200);
  assert.equal((await list(c.t.e1))[0].price, 1100000);
});

test('the approvals: المالك / المدير العام only, and the decision goes with his name', async () => {
  assert.equal((await h.call(c.t.e1, 'GET', '/integrations/valueaqar/approvals')).status, 403);
  assert.equal((await own('POST', '/approvals/7', {})).status, 400);
  assert.equal((await own('POST', '/approvals/7', { ok: true })).status, 200);
  const [fn, a] = calls.at(-1)!;
  assert.deepEqual([fn, a._id, a._ok, !!a._by], ['valunivo_decide', 7, true, true]);
  assert.equal((await hook(key, 'valunivo_approval', { event: 'waiting', label: 'وحدة 5', company: 'شركة تانية' })).status, 200);
  const told = (await h.db.query(`SELECT recipient_id, title FROM notifications WHERE type = 'valueaqar_approval'`)).rows;
  assert.ok(told.length && told.every((x) => /وحدة 5/.test(x.title)) && told.some((x) => x.recipient_id === c.ids.owner) && !told.some((x) => x.recipient_id === c.ids.e1));
});
