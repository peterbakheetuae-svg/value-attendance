import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, asLead, confirmPayout, type Harness } from './helpers.ts';

/** «العمولات»: المحتملة (the salesperson's and his manager's shares of the open reservations) المستحقة (approved, not received yet) and المستلمة. */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let pid = '';
before(async () => {
  h = await harness('2026-12-10T10:00:00Z'); c = await cast(h);
  // تسويق 3%: السيلز 20% → 0.6% of the price, مدير المبيعات 5% → 0.15%
  pid = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'كمبوند الملخص', kind: 'marketing', developerName: 'مطور' })).body.project.id;
});
after(async () => { await h.close(); });

const sum = async (t: string) => {
  const r = await h.call(t, 'GET', '/commissions/summary');
  assert.equal(r.status, 200, JSON.stringify(r.body));
  return r.body;
};
const reserve = async (t: string, id: string, no: string, price: number) => {
  const r = await h.call(t, 'POST', '/exclusive/units', await asLead(h, id, { projectId: pid, unitNo: no, clientName: `عميل ${no}`, unitPrice: price, depositAmount: 10_000 }));
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.unit.id as string;
};
const set = (id: string, status: string) => h.db.query(`UPDATE ex_units SET status = $2 WHERE id = $1`, [id, status]);

test('المحتملة: every reservation\'s shares, each person within his own view; a cancelled one is out', async () => {
  const u1 = await reserve(c.t.e1, c.ids.e1, 'S-1', 1_000_000);
  await reserve(c.t.e3, c.ids.e3, 'S-2', 2_000_000);
  const all = await sum(c.t.owner);
  assert.equal(all.scope, 'all');
  assert.equal(all.potential.total, 22500, '6,000 + 1,500 and 12,000 + 3,000');
  assert.equal(all.due.total, 0);
  const e1 = await sum(c.t.e1);
  assert.deepEqual([e1.scope, e1.potential.total, e1.potential.items.map((x: any) => x.unitNo)], ['mine', 6000, ['S-1']]);
  // e1's sales manager: his own share of e1's reservation — never e1's share, nor another team's
  const sm = await sum(c.t.sm1);
  assert.deepEqual([sm.scope, sm.potential.items.map((x: any) => [x.unitNo, x.role, x.amount])], ['mine', [['S-1', 'manager', 1500]]]);
  await set(u1, 'cancelled');
  assert.equal((await sum(c.t.owner)).potential.total, 15000);
  assert.equal((await sum(c.t.sm1)).potential.total, 0);
  await set(u1, 'reserved');
});

test('at the contract it moves from المحتملة to المستحقة, and leaves it once it is paid', async () => {
  const id = (await h.db.query(`SELECT id FROM ex_units WHERE unit_no = 'S-1'`)).rows[0].id;
  const k = await h.call(c.t.owner, 'POST', `/exclusive/units/${id}/contract`, { paymentType: 'cash' });
  assert.ok([200, 201].includes(k.status), JSON.stringify(k.body));
  const all = await sum(c.t.owner);
  assert.equal(all.potential.total, 15000, 'only S-2 is still a reservation');
  assert.equal((await sum(c.t.sm1)).potential.total, 0, 'the manager\'s share moved too');
  assert.deepEqual(all.due.items.map((x: any) => [x.role, x.amount]).sort(), [['manager', 1500], ['sales', 6000]]);
  assert.equal(all.due.total, 7500);
  assert.equal((await sum(c.t.e1)).due.total, 6000, 'his own only');
  assert.deepEqual((await sum(c.t.sm1)).due.items.map((x: any) => [x.role, x.amount]), [['manager', 1500]], 'the manager: his share, not e1\'s');
  assert.equal((await sum(c.t.e3)).due.total, 0);
  await h.db.query(`UPDATE commission_entitlements SET status = 'cancelled', cancelled_at = now() WHERE role = 'manager'`);
  assert.equal((await sum(c.t.owner)).due.total, 6000, 'a cancelled commission is not owed');
  const s = all.due.items.find((x: any) => x.role === 'sales');
  const fund = await h.call(c.t.owner, 'POST', '/payouts', { employeeId: c.ids.hr, kind: 'fund', amount: 100000 });
  assert.equal(fund.status, 201, JSON.stringify(fund.body));
  await confirmPayout(h, c.t.hr, c.t.owner, fund.body.payout.id);
  const paid = await h.call(c.t.hr, 'POST', '/payouts', { kind: 'commission', employeeId: c.ids.e1, amount: 6000, month: '2026-12', entitlementId: s.id });
  assert.equal(paid.status, 201, JSON.stringify(paid.body));
  const handed = await sum(c.t.owner);
  assert.deepEqual([handed.due.total, handed.due.items[0].payment, handed.received.total], [6000, 'handed', 0], 'handed over but not confirmed: still due');
  const done = await confirmPayout(h, c.t.e1, c.t.hr, paid.body.payout.id);
  assert.equal(done.status, 200, JSON.stringify(done.body));
  for (const t of [c.t.owner, c.t.e1]) {
    const s2 = await sum(t);
    assert.deepEqual([s2.due.total, s2.received.total, s2.received.items.length], [0, 6000, 1], 'confirmed: due → received');
  }
  assert.equal((await sum(c.t.sm1)).received.total, 0, 'his own only');
});

test('a reservation whose deal commission was approved early is due, not potential too', async () => {
  const before = await sum(c.t.owner);
  await h.db.query(`INSERT INTO commission_requests (project_id, employee_id, unit_no, price_per_m2, area_m2, unit_value, total_pct, sales_pct, manager_pct, company_pct,
      sales_amount, manager_amount, company_amount, note, status, period, decided_by, decided_at)
    VALUES ($1, $2, ' s-2 ', 2000000, 1, 2000000, 3, 0.6, 0.15, 2.25, 12000, 3000, 45000, '', 'approved', '2026-12-01', $3, now())`, [pid, c.ids.e3, c.ids.owner]);
  assert.equal((await sum(c.t.owner)).potential.total, before.potential.total - 15000);
});
