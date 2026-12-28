import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, asLead, type Harness } from './helpers.ts';

/**
 * 148 (owner 2026-12-28) العمولات حسب القنوات — with a commission of 10,000: a campaign's lead pays the salesperson 2,000 on
 * the first deal of the month and 2,800 from the second on, the sales manager 40% of it (800 / 1,120); «معارف الشركة» pays
 * 500 / 200 on every deal. Counted by reservation over all projects; a cancelled one gives its place back.
 */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let acq = ''; let co = ''; let p1 = ''; let p2 = '';
const project = async (name: string) => {
  const r = await h.call(c.t.owner, 'POST', '/exclusive/projects', { name, kind: 'marketing', developerName: 'مطور', totalPct: 1 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.project.id as string;
};
before(async () => {
  h = await harness('2026-12-10T10:00:00Z'); c = await cast(h);
  co = (await h.db.query(`INSERT INTO marketing_companies (name, kind, monthly_fee, created_by) VALUES ('ميديا بمرتب', 'fixed', 1, $1) RETURNING id`, [c.ids.owner])).rows[0].id;
  acq = (await h.db.query(`INSERT INTO lead_channels (name) VALUES ('معارف الشركة') RETURNING id`)).rows[0].id;
  p1 = await project('مشروع أ'); p2 = await project('مشروع ب');
});
after(async () => { await h.close(); });

let seq = 0;
const reserve = async (o: { pid?: string; campaign?: boolean; channel?: string; seller?: 'e1' | 'e2' } = {}) => {
  const seller = o.seller ?? 'e1', no = `K-${++seq}`;
  const body = await asLead(h, c.ids[seller], { projectId: o.pid ?? p1, unitNo: no, clientName: `عميل ${no}`, unitPrice: 1_000_000,
    ...(o.campaign ? { marketingCompanyId: co } : {}) });
  if (o.channel) await h.db.query(`UPDATE leads SET channel_id = $2 WHERE id = $1`, [body.leadId, o.channel]);
  const r = await h.call(c.t[seller], 'POST', '/exclusive/units', body);
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.unit.id as string;
};
/** what the salesperson and the manager get of the unit's 1,000,000 */
const pays = async (id: string) => {
  const u = (await h.db.query(`SELECT sales_pct, manager_pct FROM ex_units WHERE id = $1`, [id])).rows[0];
  return [Number(u.sales_pct), Number(u.manager_pct)].map((x) => Math.round(x * 10_000));
};
const cancel = async (id: string) => {
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/units/${id}/cancel`, { reason: 'العميل رجع في كلامه' })).status, 200);
  assert.equal((await h.call(c.t.owner, 'POST', `/exclusive/units/${id}/cancel/decision`, { decision: 'approve' })).status, 200);
};
const rule = (id: string, b: Record<string, unknown>, t = c.t.owner) => h.call(t, 'PUT', `/leads/channels/${id}/commission`, { salesAdj: 0, managerAdj: 0, ...b });

test('who sets it, what is refused, and an empty rule is the project\'s own split', async () => {
  assert.deepEqual(await pays(await reserve({ campaign: true, seller: 'e2' })), [2000, 500], 'no rule yet: 20% / 5% of the project');
  assert.equal((await rule('campaign', { salesFirst: 20 }, c.t.e1)).status, 403);
  assert.equal((await rule('campaign', { salesFirst: 101 })).status, 400);
  assert.equal((await rule('campaign', { salesFirst: null, salesNext: 28 })).status, 400);
  assert.equal((await rule('campaign', { salesFirst: 80, managerOfSales: 40 })).status, 400, 'together over the commission');
  assert.equal((await rule('campaign', { salesFirst: 20, salesNext: 28, managerOfSales: 40 })).status, 200);
  assert.equal((await rule(acq, { salesFirst: 5, salesNext: null, managerOfSales: 40 })).status, 200);
  const cfg = (await h.call(c.t.owner, 'GET', '/leads/config')).body;
  assert.deepEqual(cfg.campaignCommission, { salesFirst: 20, salesNext: 28, managerOfSales: 40, leaderOfSales: null });
  assert.ok(!cfg.channels.some((x: any) => x.name === 'عمولة ليدز الكامبين'), 'the campaigns\' rule is not a channel');
  assert.equal(cfg.channels.find((x: any) => x.id === acq).salesFirst, 5);
  // an older app sends the points only: the rule stays
  assert.equal((await rule(acq, {})).body.channel.salesFirst, 5);
});

test('the first campaign deal 2,000 / 800, the later ones 2,800 / 1,120 in any project; معارف الشركة always 500 / 200', async () => {
  const a = await reserve({ campaign: true });
  const b = await reserve({ campaign: true, pid: p2 });
  const d = await reserve({ campaign: true, channel: acq });
  assert.deepEqual([await pays(a), await pays(b), await pays(d)], [[2000, 800], [2800, 1120], [2800, 1120]]);
  const k1 = await reserve({ channel: acq }), k2 = await reserve({ channel: acq });
  assert.deepEqual([await pays(k1), await pays(k2)], [[500, 200], [500, 200]]);
  assert.deepEqual(await pays(await reserve()), [2000, 500], 'a lead of no channel: the project\'s own');
  assert.deepEqual(await pays(await reserve({ campaign: true, seller: 'e2' })), [2000, 800], 'the one reserved before the rule is not counted');

  // the first is cancelled: the second takes its place, the third stays a later deal
  await cancel(a);
  assert.deepEqual([await pays(b), await pays(d)], [[2000, 800], [2800, 1120]]);
  // contracted: its commission is made out and never changes; cancelling the other later leaves it
  const k = await h.call(c.t.owner, 'POST', `/exclusive/units/${d}/contract`, {});
  assert.equal(k.status, 200, JSON.stringify(k.body));
  const cr = (await h.db.query(`SELECT sales_amount, manager_amount, sales_manager_id FROM commission_requests WHERE ex_unit_id = $1`, [d])).rows[0];
  assert.deepEqual([Number(cr.sales_amount), Number(cr.manager_amount)], [28000 / 10, cr.sales_manager_id ? 1120 : 0]);
  await cancel(b);
  assert.deepEqual(await pays(d), [2800, 1120]);
});

test('a new month starts again; a cancellation months later still gives the place back; a new rule is for new reservations', async () => {
  await h.db.query(`UPDATE ex_units SET created_at = created_at - interval '2 months' WHERE sales_id = $1`, [c.ids.e2]);
  const old1 = (await h.db.query(`SELECT id FROM ex_units WHERE sales_id = $1 AND split_key = 'campaign'`, [c.ids.e2])).rows[0].id;
  const now1 = await reserve({ campaign: true, seller: 'e2' });
  assert.deepEqual(await pays(now1), [2000, 800], 'first of its own month');
  const old2 = await reserve({ campaign: true, seller: 'e2' });
  assert.deepEqual(await pays(old2), [2800, 1120]);
  assert.equal((await rule('campaign', { salesFirst: 30, salesNext: 35, managerOfSales: 40 })).status, 200);
  await cancel(now1);
  assert.deepEqual(await pays(old2), [2000, 800], 'the percentages it was reserved with');
  assert.deepEqual(await pays(old1), [2000, 800]);
});
