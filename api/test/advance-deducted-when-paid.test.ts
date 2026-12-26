// 2026-12-26 (owner): an approved advance that was not handed over yet takes nothing off the salary; it is deducted from
// the moment it is paid — and when its month's salary was settled before that, from the next open month (never lost).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, approvedRequest, type Harness } from './helpers.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => {
  h = await harness('2026-03-28T10:00:00Z'); c = await cast(h);
  for (const id of [c.ids.e1, c.ids.e2, c.ids.e3]) {
    await h.db.query(`INSERT INTO employee_salaries (employee_id, base_salary, updated_by) VALUES ($1, 9000, $2)`, [id, c.ids.owner]);
    await h.db.query(`UPDATE employees SET attendance_exempt = true, joining_date = '2026-01-01' WHERE id = $1`, [id]);
  }
});
after(async () => { await h.close(); });

const pay = async (id: string, m: string) => (await h.call(c.t.hr, 'GET', `/payroll/employee/${id}?month=${m}`)).body.payroll;
const items = async (id: string, m: string) => (await h.call(c.t.hr, 'GET', `/payroll/employee/${id}/items?month=${m}`)).body;
const payAdvance = (employeeId: string, amount: number, advanceId: string) =>
  h.call(c.t.hr, 'POST', '/payouts', { employeeId, kind: 'advance', amount, month: '2026-03', advanceId });

test('approved, not paid: nothing off the salary, no item; paid: deducted; payment cancelled: not deducted again', async () => {
  const clean = await pay(c.ids.e1, '2026-03');
  const adv = await approvedRequest(h, c.ids.e1, 'advance', 2000, '2026-03', c.ids.owner);
  const p = await pay(c.ids.e1, '2026-03');
  assert.deepEqual([p.advances, p.net], [0, clean.net]);
  assert.ok(!JSON.stringify(await items(c.ids.e1, '2026-03')).includes('2000'));
  const po = await payAdvance(c.ids.e1, 2000, adv);
  assert.equal(po.status, 201, JSON.stringify(po.body));
  const q = await pay(c.ids.e1, '2026-03');
  assert.deepEqual([q.advances, q.net], [2000, clean.net - 2000]);
  assert.ok(JSON.stringify(await items(c.ids.e1, '2026-03')).includes('2000'));
  await h.db.query(`UPDATE payouts SET status = 'cancelled', cancelled_at = now() WHERE id = $1`, [po.body.payout.id]);
  assert.equal((await pay(c.ids.e1, '2026-03')).advances, 0);
});

test('hand-set stages wait for the payment too', async () => {
  const adv = await approvedRequest(h, c.ids.e2, 'advance', 1000, '2026-03', c.ids.owner);
  for (const month of ['2026-03', '2026-04']) {
    assert.equal((await h.call(c.t.hr, 'POST', `/advances/${adv}/deductions`, { month, amount: 500 })).status, 201);
  }
  assert.equal((await pay(c.ids.e2, '2026-03')).advances, 0);
  // March's salary is paid first (without the stage), then the advance: March's stage moves to May, April's stays
  const s = await h.call(c.t.hr, 'POST', '/payouts/salary', { employeeId: c.ids.e2, month: '2026-03' });
  assert.equal(s.status, 201, JSON.stringify(s.body));
  assert.equal((await payAdvance(c.ids.e2, 1000, adv)).status, 201);
  assert.deepEqual([(await pay(c.ids.e2, '2026-03')).advances, (await pay(c.ids.e2, '2026-04')).advances, (await pay(c.ids.e2, '2026-05')).advances], [0, 500, 500]);
});

test('paid after its month was settled: the whole advance comes off the next month', async () => {
  const adv = await approvedRequest(h, c.ids.e3, 'advance', 700, '2026-03', c.ids.owner);
  assert.equal((await h.call(c.t.hr, 'POST', '/payouts/salary', { employeeId: c.ids.e3, month: '2026-03' })).status, 201);
  const before = await pay(c.ids.e3, '2026-03');
  assert.equal((await payAdvance(c.ids.e3, 700, adv)).status, 201);
  const march = await pay(c.ids.e3, '2026-03');
  assert.deepEqual([march.advances, march.net, march.remaining], [0, before.net, before.remaining]);
  assert.equal((await pay(c.ids.e3, '2026-04')).advances, 700);
});
