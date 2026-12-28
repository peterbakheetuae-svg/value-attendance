import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, asLead, type Harness } from './helpers.ts';

/**
 * 149 (owner 2026-12-28) «تيم ليدر»: a salesperson who also sees his team's leads (looks only), his promotion kept in the
 * career history, his commission — a % of the salesperson's, off the office's share, 0 until written — and the managers'
 * fields: the direct manager is a sales manager only, the general managers one or more.
 */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let pid = ''; let co = '';
const patch = (id: string, b: Record<string, unknown>, t = c.t.owner) => h.call(t, 'PATCH', `/employees/${id}`, b);
before(async () => {
  h = await harness('2026-12-10T10:00:00Z'); c = await cast(h);
  co = (await h.db.query(`INSERT INTO marketing_companies (name, kind, monthly_fee, created_by) VALUES ('ميديا بمرتب', 'fixed', 1, $1) RETURNING id`, [c.ids.owner])).rows[0].id;
  pid = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'مشروع أ', kind: 'marketing', developerName: 'مطور', totalPct: 1 })).body.project.id;
});
after(async () => { await h.close(); });

let seq = 0;
const reserve = async (seller: 'e1' | 'e2' | 'e3', campaign = false) => {
  const no = `T-${++seq}`;
  const body = await asLead(h, c.ids[seller], { projectId: pid, unitNo: no, clientName: `عميل ${no}`, unitPrice: 1_000_000, ...(campaign ? { marketingCompanyId: co } : {}) });
  const r = await h.call(c.t[seller], 'POST', '/exclusive/units', body);
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.unit.id as string;
};
const pct = async (id: string) => { const u = (await h.db.query(`SELECT sales_pct s, manager_pct m, leader_pct l FROM ex_units WHERE id = $1`, [id])).rows[0];
  return [u.s, u.m, u.l].map((x) => Math.round(Number(x) * 10_000)); };
const contract = async (id: string) => {
  const d = await h.call(c.t.owner, 'POST', `/exclusive/units/${id}/contract`, { paymentType: 'cash' });
  assert.equal(d.status, 200, JSON.stringify(d.body));
  return (await h.db.query(`SELECT cr.*, (SELECT json_object_agg(role, json_build_object('to', employee_id, 'amount', amount_egp)) FROM commission_entitlements ce WHERE ce.request_id = cr.id) AS pay
    FROM commission_requests cr WHERE ex_unit_id = $1`, [id])).rows[0];
};

test('promotion: the position, its history, and who may lead a team', async () => {
  assert.equal((await patch(c.ids.e1, { teamLeaderId: c.ids.e2 })).status, 400, 'a salesperson leads nobody');
  assert.equal((await patch(c.ids.e2, { position: 'team_leader' }, c.t.e1)).status, 404, 'not by a colleague');
  assert.equal((await patch(c.ids.e2, { position: 'team_leader' })).status, 200);
  assert.equal((await patch(c.ids.e1, { teamLeaderId: c.ids.e2 })).status, 200);
  assert.equal((await patch(c.ids.e2, { teamLeaderId: c.ids.e2 })).status, 400);
  const e = (await h.call(c.t.owner, 'GET', `/employees/${c.ids.e1}`)).body.employee;
  assert.deepEqual([e.team_leader_id, typeof e.team_leader_name], [c.ids.e2, 'string']);
  const { items } = (await h.call(c.t.owner, 'GET', `/employees/${c.ids.e2}/positions`)).body;
  assert.deepEqual(items.map((x: any) => [x.from, x.to]), [['سيلز', 'تيم ليدر'], [null, 'سيلز']]);
  assert.ok(items[0].byName && items[0].at);
  assert.equal((await h.call(c.t.e2, 'GET', `/employees/${c.ids.e2}/positions`)).status, 200, 'his own');
  assert.equal((await h.call(c.t.e1, 'GET', `/employees/${c.ids.e2}/positions`)).status, 404, 'not a colleague\'s');
});

test('he sees his team\'s leads and changes none of them', async () => {
  const mk = async (to: string, phone: string) => (await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to, assigned_at, created_by) VALUES ('عميل فريق', $2, $2, $1, now(), $1) RETURNING id`, [to, phone])).rows[0].id;
  const his = await mk(c.ids.e1, '01000000001'), other = await mk(c.ids.e3, '01000000003'), own = await mk(c.ids.e2, '01000000002');
  const ids = (await h.call(c.t.e2, 'GET', '/leads?size=200')).body.leads.map((l: any) => l.id);
  assert.ok(ids.includes(his) && ids.includes(own) && !ids.includes(other));
  const one = await h.call(c.t.e2, 'GET', `/leads/${his}`);
  assert.equal(one.status, 200);
  assert.deepEqual([one.body.can.act, one.body.can.assign, one.body.can.edit, one.body.can.reply], [false, false, false, false]);
  assert.equal((await h.call(c.t.e2, 'GET', `/leads/${other}`)).status, 404);
  const no = async (m: string, path: string, b: Record<string, unknown>) => { const r = await h.call(c.t.e2, m, path, b); assert.ok([400, 403, 404].includes(r.status), `${path} ${r.status}`); };
  await no('PATCH', `/leads/${his}`, { rating: 'hot' });
  await no('POST', `/leads/${his}/actions`, { stage: 'no_answer', comment: 'x', nextAt: '2026-12-12T10:00:00Z' });
  await no('POST', `/leads/bulk`, { ids: [his], assignees: [c.ids.e2] });
  await no('POST', `/leads/assign`, { ids: [his], assignees: [c.ids.e2] });
  await no('POST', `/leads/${his}/contact`, { via: 'call' });
  await no('POST', `/leads/${his}/refer`, { to: [c.ids.e3] });
  await no('POST', `/tasks`, { title: 'مهمة', leadId: his });
  assert.equal((await h.db.query(`SELECT assigned_to FROM leads WHERE id = $1`, [his])).rows[0].assigned_to, c.ids.e1);
  assert.equal((await h.call(c.t.e1, 'GET', `/leads/${own}`)).status, 404, 'the salesperson does not see his leader\'s');
  const cfg = (await h.call(c.t.e2, 'GET', '/leads/options')).body?.can ?? null;
  if (cfg) assert.deepEqual([cfg.team, cfg.assign], [true, false]);
  assert.equal((await h.call(c.t.e2, 'GET', `/employees/${c.ids.e1}`)).status, 404, 'no other power over his people');
});

test('the commission: 0 until written, then a % of the salesperson\'s, off the office\'s share', async () => {
  assert.deepEqual(await pct(await reserve('e1')), [2000, 500, 0]);
  assert.equal((await h.call(c.t.owner, 'PATCH', `/commissions/projects/${pid}`, { totalPct: 1, leaderOfSales: 101 })).status, 400);
  const p = await h.call(c.t.owner, 'PATCH', `/commissions/projects/${pid}`, { totalPct: 1, leaderOfSales: 10 });
  assert.equal(p.status, 200, JSON.stringify(p.body)); assert.equal(p.body.project.leaderOfSales, 10);
  assert.equal((await h.call(c.t.owner, 'PATCH', `/commissions/projects/${pid}`, { totalPct: 1 })).body.project.leaderOfSales, 10, 'an older app leaves it');
  assert.deepEqual(await pct(await reserve('e3')), [2000, 500, 0], 'no team leader');
  assert.deepEqual(await pct(await reserve('e2')), [2000, 500, 0], 'selling himself: the salesperson\'s only');
  const u = await reserve('e1'); assert.deepEqual(await pct(u), [2000, 500, 200]);
  const cr = await contract(u);
  assert.deepEqual([cr.sales_amount, cr.manager_amount, cr.leader_amount, cr.company_amount].map(Number), [2000, 500, 200, 7300]);
  assert.deepEqual([cr.pay.leader.to, Number(cr.pay.leader.amount), cr.pay.sales.to], [c.ids.e2, 200, c.ids.e1]);
  const mine = (await h.call(c.t.e2, 'GET', '/commissions/summary')).body;
  assert.ok(mine.due.items.some((x: any) => x.role === 'leader' && x.amount === 200));
});

test('a channel\'s own number: first deal and the later ones', async () => {
  const rule = (b: Record<string, unknown>) => h.call(c.t.owner, 'PUT', '/leads/channels/campaign/commission', { salesAdj: 0, managerAdj: 0, ...b });
  assert.equal((await rule({ salesFirst: 60, managerOfSales: 40, leaderOfSales: 40 })).status, 400, 'together over the commission');
  assert.equal((await rule({ salesFirst: 20, salesNext: 28, managerOfSales: 40, leaderOfSales: 25 })).status, 200);
  assert.equal((await rule({ salesFirst: 20, salesNext: 28, managerOfSales: 40 })).body.channel.leaderOfSales, 25, 'an older app leaves it');
  assert.deepEqual(await pct(await reserve('e1', true)), [2000, 800, 500]);
  const second = await reserve('e1', true);
  assert.deepEqual(await pct(second), [2800, 1120, 700]);
  // his team leader left before the contract: that part is the office's
  assert.equal((await patch(c.ids.e1, { teamLeaderId: null })).status, 200);
  const cr = await contract(second);
  assert.deepEqual([cr.leader_amount, cr.company_amount].map(Number), [0, 6080]);
  assert.equal(cr.pay.leader, undefined);
});

test('a filed deal commission carries it too', async () => {
  assert.equal((await patch(c.ids.e1, { teamLeaderId: c.ids.e2 })).status, 200);
  const r = await h.call(c.t.e1, 'POST', '/commissions/requests', { projectId: pid, unitNo: 'F-1', pricePerM2: 10_000, areaM2: 100 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const ok = await h.call(c.t.owner, 'POST', `/commissions/requests/${r.body.request.id}/decision`, { decision: 'approve', month: '2026-12' });
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  assert.deepEqual([ok.body.request.salesAmount, ok.body.request.leaderAmount, ok.body.request.companyAmount], [2000, 200, 7300]);
});

test('the managers: a sales manager only, and more than one general manager', async () => {
  const hid = c.ids.owner;
  assert.equal((await patch(c.ids.e3, { salesManagerId: hid })).status, 400, 'the owner is not a direct manager');
  await h.db.query(`UPDATE employees SET sales_manager_id = $2 WHERE id = $1`, [c.ids.e3, hid]);
  assert.equal((await patch(c.ids.e3, { salesManagerId: hid, phone: '01012345678' })).status, 200, 'who had him keeps him');
  assert.equal((await patch(c.ids.e3, { salesManagerId: c.ids.sm1 })).status, 200);
  assert.equal((await patch(c.ids.e3, { generalManagerIds: [c.ids.sm1] })).status, 400, 'a sales manager is not a general manager');
  const o2 = (await h.db.query(`INSERT INTO employees (code, full_name, role_key, password_hash) VALUES ('OW2', 'مالك تاني', 'owner', 'x') RETURNING id`)).rows[0].id;
  assert.equal((await patch(c.ids.e3, { generalManagerIds: [hid, o2] })).status, 200);
  assert.equal((await patch(c.ids.e3, { generalManagerId: hid })).status, 200, 'an older app');
  const e = (await h.call(c.t.owner, 'GET', `/employees/${c.ids.e3}`)).body.employee;
  assert.deepEqual(e.general_managers.map((x: any) => x.id), [hid, o2]);
  const { gmRecipients } = await import('../src/modules/notify.ts');
  assert.deepEqual(await gmRecipients(h.db, c.ids.e3), [hid, o2]);
});

test('back to «سيلز»: his people wait for another, the history keeps both', async () => {
  assert.equal((await patch(c.ids.e2, { position: 'sales_employee' })).status, 200);
  assert.equal((await h.call(c.t.owner, 'GET', `/employees/${c.ids.e1}`)).body.employee.team_leader_id, null);
  assert.equal((await h.call(c.t.owner, 'GET', `/employees/${c.ids.e2}/positions`)).body.items.length, 3);
});
