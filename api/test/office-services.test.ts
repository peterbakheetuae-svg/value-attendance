import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, insertEmployee, PW, type Harness } from './helpers.ts';
import { buildRouter } from '../src/app.ts';

/** «خدمات مكتبية» (139): attendance and leave only — every other route is refused, also the ones that need no permission. */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let id = ''; let tok = '';
before(async () => {
  h = await harness('2026-03-10T08:00:00Z'); c = await cast(h);
  id = await insertEmployee(h.db, { code: 'OFF1', name: 'موظف خدمات', role: 'sales_employee' });
  await h.db.query(`UPDATE employees SET position_key = 'office_services' WHERE id = $1`, [id]);
  tok = await h.login('OFF1', PW);
});
after(async () => { await h.close(); });
const st = async (m: string, p: string, b?: unknown) => (await h.call(tok, m, p, b)).status;

test('the position exists with no permission, and an employee can be created in it', async () => {
  assert.equal((await h.db.query(`SELECT 1 FROM role_permissions WHERE role_key = 'office_services'`)).rowCount, 0);
  const me = await h.call(tok, 'GET', '/me');
  assert.equal(me.body.employee.position_key, 'office_services');
  assert.deepEqual(me.body.permissions, []);
  await h.db.query(`UPDATE company_settings SET require_employee_documents = false`);
  const r = await h.call(c.t.owner, 'POST', '/employees', { code: 'OFF2', fullName: 'موظف خدمات ٢', position: 'office_services' });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const e = (await h.db.query(`SELECT role_key, position_key, attendance_exempt FROM employees WHERE code = 'OFF2'`)).rows[0];
  assert.deepEqual(e, { role_key: 'sales_employee', position_key: 'office_services', attendance_exempt: false });
});

test('attendance, leave and his own file work', async () => {
  for (const p of ['/attendance/today', '/attendance?month=2026-03', '/requests', '/outings', '/outings/today', '/notifications', '/me/profile',
    '/tracking/config', '/dashboard', '/company', '/holiday-periods', '/payouts', `/employees/${id}/documents`, `/employees/${id}/custody`, `/leave-balances/${id}`]) {
    assert.equal(await st('GET', p), 200, p);
  }
  const leave = await h.call(tok, 'POST', '/requests', { type: 'full_day_absence', absenceType: 'annual', startDate: '2026-03-16', endDate: '2026-03-16', reason: 'ظرف عائلي' });
  assert.equal(leave.status, 201, JSON.stringify(leave.body));
  // the punch reaches the attendance rules (device / place) — it is not refused by the position
  const punch = await h.call(tok, 'POST', '/attendance/check-in', {});
  assert.notEqual(punch.body?.error?.message, 'حسابك للحضور والإجازات بس');
});

test('everything else is refused, even with a permission granted by mistake', async () => {
  await h.db.query(`INSERT INTO employee_permissions (employee_id, perm_key, allow) VALUES ($1, 'exclusive.reserve', true)`, [id]);
  for (const [m, p] of [['GET', '/commissions/projects'], ['GET', '/exclusive/projects'], ['GET', '/wallet/summary'], ['GET', '/wallet/people'], ['GET', '/advances/mine'],
    ['POST', '/advances'], ['POST', '/commissions/requests'], ['GET', '/leads'], ['GET', '/teams'], ['GET', '/employees'], ['GET', `/employees/${c.ids.e1}`],
    ['GET', `/leave-balances/${c.ids.e1}`], ['GET', `/payroll/employee/${c.ids.e1}`]]) {
    assert.equal(await st(m, p, m === 'POST' ? {} : undefined), 403, `${m} ${p}`);
  }
  await h.db.query(`DELETE FROM employee_permissions WHERE employee_id = $1`, [id]);
});

test('no route outside the list answers him 2xx', async () => {
  const open = /^(\/(me|auth|attendance|outings|requests|tracking|notifications|payouts|dashboard|company|settings|holidays|holiday-periods|media|documents|healthz|readyz|public|f|employees|leave-balances|payroll)(\/|$))/;
  const bad: string[] = [];
  for (const r of buildRouter({ db: h.db, clock: () => new Date() }).list()) {
    const [m, path] = r.split(' ');
    if (open.test(path)) continue;
    const s = await st(m, path.replace(/:[a-zA-Z]+/g, c.ids.e1), m === 'GET' ? undefined : {});
    if (s < 400) bad.push(`${r} → ${s}`);
  }
  assert.deepEqual(bad, []);
});

test('other sales employees are untouched', async () => {
  assert.equal((await h.call(c.t.e1, 'GET', '/commissions/projects')).status, 200);
});
