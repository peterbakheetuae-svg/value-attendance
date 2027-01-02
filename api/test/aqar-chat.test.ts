// Owner 2027-01-02: a Value Aqar client's conversation there, read and answered from his lead. Nothing of it is stored here.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer, type Server } from 'node:http';
import { randomUUID } from 'node:crypto';
import { harness, cast, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let srv: Server; let key = ''; let id = '', other = '';
const V = randomUUID(); const calls: [string, any][] = []; let closed = false;
const hook = (table: string, record: unknown) => h.call(null, 'POST', '/public/hooks/valueaqar', { type: 'INSERT', table, record }, { 'x-value-key': key });
const chat = (t: string, m = 'GET', b?: unknown, q = '') => h.call(t, m, `/leads/${id}/aqar-chat${q}`, b);
before(async () => {
  h = await harness('2027-01-02T09:00:00Z'); c = await cast(h);
  srv = createServer(async (rq, rs) => {
    let b = ''; for await (const x of rq) b += x;
    const a = JSON.parse(b), fn = rq.url!.split('/').pop()!; calls.push([fn, a]);
    const say = (x: unknown, s = 200) => rs.writeHead(s).end(JSON.stringify(x));
    if (fn === 'valunivo_connect_finish') { key = a._key; return say({ ok: true, id: randomUUID(), company: 'شركة' }); }
    if (fn === 'valunivo_chat_send') return closed ? say({ code: 'P0001', message: 'المحادثة دي اتقفلت من فاليو عقار' }, 400) : say({ ok: true, masked: /010/.test(a._body) });
    return say({ available: true, lead: V, closed, masking: true, messages: a._after ? [] : [{ id: randomUUID(), side: 'customer', label: 'عميل', body: 'السعر كام؟', masked: false, file: null, at: '2027-01-02T08:00:00Z' }] });
  }).listen(0);
  await new Promise((r) => srv.once('listening', r));
  process.env.VALUEAQAR_API_URL = `http://127.0.0.1:${(srv.address() as any).port}`;
  await h.call(c.t.owner, 'POST', '/integrations/valueaqar/connect/confirm', { phone: '01000000001', code: '123456' });
  await h.call(c.t.owner, 'PUT', '/integrations/routes', { target: 'default', mode: 'one', assignees: [c.ids.e1] });
  await h.db.query(`UPDATE employees SET phone = '01000000011' WHERE id = $1`, [c.ids.e1]);
  id = (await hook('leads', { id: V, name: 'عميل', phone: '01020000001', kind: 'inquiry' })).body.lead;
  other = (await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to) VALUES ('مش من هناك', '01020000002', '01020000002', $1) RETURNING id`, [c.ids.e1])).rows[0].id;
});
after(async () => { srv.close(); delete process.env.VALUEAQAR_API_URL; await h.close(); });

test('its salesman reads and answers; only what is newer is asked for; the same press keeps its id', async () => {
  assert.equal((await h.call(c.t.e1, 'GET', `/leads/${id}`)).body.lead.aqarChat, true);
  const r = await chat(c.t.e1);
  assert.deepEqual([r.status, r.body.canWrite, r.body.messages[0].body], [200, true, 'السعر كام؟'], JSON.stringify(r.body));
  assert.deepEqual([calls.at(-1)![1]._leads, calls.at(-1)![1]._after, calls.at(-1)![1]._phone], [[V], null, '01000000011']);
  await chat(c.t.e1, 'GET', undefined, '?after=2027-01-02T08:00:00Z');
  assert.equal(calls.at(-1)![1]._after, '2027-01-02T08:00:00Z');
  const mid = randomUUID();
  const s = await chat(c.t.e1, 'POST', { id: mid, body: ' أهلاً، كلمني 01012345678 ' });
  assert.deepEqual([s.status, s.body.masked, calls.at(-1)![1]._id, calls.at(-1)![1]._body], [201, true, mid, 'أهلاً، كلمني 01012345678']);
  // two requests joined in one lead: answered in the one he was shown; someone else's request is never written to
  const V2 = randomUUID();
  await h.db.query(`UPDATE leads SET partner_refs = partner_refs || $2::text WHERE id = $1`, [id, `valueaqar:${V2}`]);
  for (const [lead, goes] of [[r.body.lead, V], [V2, V2], [randomUUID(), V2]]) {
    await chat(c.t.e1, 'POST', { body: 'تمام', lead });
    assert.equal(calls.at(-1)![1]._lead, goes);
  }
  closed = true;
  assert.equal((await chat(c.t.e1)).body.canWrite, false);
  const no = await chat(c.t.e1, 'POST', { body: 'لسه' });
  assert.equal(no.status, 400); assert.match(JSON.stringify(no.body), /اتقفلت/);
  closed = false;
});

test('nobody else: another salesman, or a lead that is not from there, never reaches Value Aqar', async () => {
  const n = calls.length;
  assert.equal((await chat(c.t.e2)).status, 404);
  assert.equal((await chat(c.t.e2, 'POST', { body: 'x' })).status, 404);
  assert.equal((await h.call(c.t.e1, 'GET', `/leads/${other}`)).body.lead.aqarChat, false);
  assert.equal((await h.call(c.t.e1, 'GET', `/leads/${other}/aqar-chat`)).status, 404);
  assert.equal(calls.length, n);
  assert.ok(!JSON.stringify((await chat(c.t.e1)).body).includes(key), 'the key is never sent to the app');
});

test('a customer\'s message rings his salesman once in ten minutes, opens the lead, and is not stored', async () => {
  const size = async () => (await h.db.query(`SELECT (SELECT count(*) FROM lead_whatsapp) + (SELECT count(*) FROM lead_actions) AS n`)).rows[0].n;
  const n = await size();
  for (const t of ['مساء الخير', 'فينك؟']) assert.equal((await hook('valunivo_chat', { id: randomUUID(), lead_id: V, text: t })).body.chat, true);
  const told = (await h.db.query(`SELECT recipient_id, title, entity_id FROM notifications WHERE type = 'lead_aqar_in'`)).rows;
  assert.deepEqual(told, [{ recipient_id: c.ids.e1, title: 'رسالة على فاليو عقار من عميل', entity_id: id }]);
  assert.equal(await size(), n);
  assert.equal((await hook('valunivo_chat', { id: randomUUID(), lead_id: randomUUID(), text: 'x' })).body.skipped, 'no lead');
});
