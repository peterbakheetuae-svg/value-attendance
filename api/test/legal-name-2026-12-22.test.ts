// 2026-12-22 (owner): «الاسم القانوني» — every printed / issued document carries it, the display name stays on the screens;
// empty (or 138 not applied yet): the display name, never a blank. ذكر / أنثى: optional, the employee's page only.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, approvedRequest, confirmPayout, type Harness } from './helpers.ts';

const LEGAL = 'أحمد محمد عبد الرحمن السيد الشرقاوي';
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => { h = await harness('2026-03-10T08:00:00Z'); c = await cast(h); });
after(async () => { await h.close(); });

const emp = async (id: string, t = c.t.owner) => (await h.call(t, 'GET', `/employees/${id}`)).body.employee;
const conf = (employeeName: string) => ({ employeeName, signDate: '2026-03-10' });

test('who may set it: whoever edits the employee; the employee himself and a team manager may not; audited; validated', async () => {
  const url = `/employees/${c.ids.e1}`;
  assert.equal((await h.call(c.t.e1, 'PATCH', url, { legalName: LEGAL })).status, 403);
  assert.equal((await h.call(c.t.e1, 'PATCH', url, { gender: 'male' })).status, 403);
  assert.notEqual((await h.call(c.t.sm1, 'PATCH', url, { legalName: LEGAL })).status, 200);
  assert.equal((await h.call(c.t.hr, 'PATCH', url, { gender: 'x' })).status, 400);
  assert.equal((await h.call(c.t.hr, 'PATCH', url, { legalName: 'أ'.repeat(121) })).status, 400);
  assert.equal((await emp(c.ids.e1)).legal_name, null, 'nothing was saved');

  const r = await h.call(c.t.hr, 'PATCH', url, { legalName: `  ${LEGAL} `, gender: 'male' });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const e = await emp(c.ids.e1);
  assert.deepEqual([e.full_name, e.legal_name, e.gender], ['موظف ١', LEGAL, 'male']);
  const log = (await h.db.query(`SELECT before FROM audit_log WHERE action = 'employee.update' AND entity_id = $1 ORDER BY at DESC LIMIT 1`, [c.ids.e1])).rows[0].before;
  assert.deepEqual([log.legal_name, log.gender], [{ from: null, to: LEGAL }, { from: null, to: 'male' }]);
  // a team manager's card of him carries neither
  const card = await emp(c.ids.e1, c.t.sm1);
  assert.ok(card && !('legal_name' in card) && !('gender' in card));
  // other edits leave them alone
  assert.equal((await h.call(c.t.hr, 'PATCH', url, { phone: '01000000001' })).status, 200);
  assert.equal((await emp(c.ids.e1)).legal_name, LEGAL);
});

test('a new employee may be created with them', async () => {
  const r = await h.call(c.t.hr, 'POST', '/employees', { code: 'NEW1', fullName: 'منى', role: 'sales_employee', legalName: 'منى إبراهيم حسن', gender: 'female' });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const e = await emp(r.body.id);
  assert.deepEqual([e.full_name, e.legal_name, e.gender], ['منى', 'منى إبراهيم حسن', 'female']);
});

test('payslip and monthly report: the legal name for the paper, the display name for the screen; empty falls back', async () => {
  const pay = async (id: string) => (await h.call(c.t.owner, 'GET', `/payroll/employee/${id}?month=2026-03`)).body.employeeNameOnDocs;
  assert.equal(await pay(c.ids.e1), LEGAL);
  assert.equal(await pay(c.ids.e2), 'موظف ٢');
  const rows = (await h.call(c.t.owner, 'GET', '/reports/payroll?month=2026-03')).body.rows.map((x: any) => x.employee);
  const [a, b] = [c.ids.e1, c.ids.e2].map((id) => rows.find((x: any) => x.id === id));
  assert.deepEqual([a.fullName, a.fullNameOnDocs, b.fullName, b.fullNameOnDocs], ['موظف ١', LEGAL, 'موظف ٢', 'موظف ٢']);
});

test('custody receipt and confidentiality: filled with the legal name (the manager\'s too); lists keep the display name', async () => {
  await h.db.query(`UPDATE employees SET legal_name = 'مدير قانوني' WHERE id = $1`, [c.ids.sm1]);
  const p = (await h.call(c.t.hr, 'GET', `/forms/custody-receipt/prefill/${c.ids.e1}`)).body.prefill;
  assert.deepEqual([p.employeeName, p.directManager], [LEGAL, 'مدير قانوني']);
  const q = (await h.call(c.t.hr, 'GET', `/forms/confidentiality/prefill/${c.ids.e1}`)).body.prefill;
  assert.equal(q.employeeName, LEGAL);
  assert.equal((await h.call(c.t.hr, 'GET', `/forms/confidentiality/prefill/${c.ids.e2}`)).body.prefill.employeeName, 'موظف ٢');

  const saved = await h.call(c.t.hr, 'POST', '/forms/confidentiality', { employeeId: c.ids.e1, data: conf(q.employeeName) });
  assert.equal(saved.status, 201, JSON.stringify(saved.body));
  assert.deepEqual([saved.body.form.data.employeeName, saved.body.form.data.signEmployeeName], [LEGAL, LEGAL]);
  const listed = (await h.call(c.t.hr, 'GET', '/forms/confidentiality')).body.forms.find((x: any) => x.id === saved.body.form.id);
  assert.equal(listed.employeeName, 'موظف ١');

  // the longest legal name goes through the forms it fills
  const long = 'أ'.repeat(120);
  assert.equal((await h.call(c.t.hr, 'POST', '/forms/confidentiality', { employeeId: c.ids.e1, data: conf(long) })).status, 201);
  const cr = await h.call(c.t.hr, 'POST', '/forms/custody-receipts', { employeeId: c.ids.e1, device: 'mobile', data: { ...p, employeeName: long, directManager: long,
    receiptDate: '2026-03-10', signDate: '2026-03-10', phoneBrand: 'Samsung', imei: '35', condition: 'new', accessories: [] } });
  assert.equal(cr.status, 201, JSON.stringify(cr.body));

  // a form already saved stays as it was when the name changes later
  await h.db.query(`UPDATE employees SET legal_name = 'اسم تاني' WHERE id = $1`, [c.ids.e1]);
  const again = (await h.call(c.t.hr, 'GET', '/forms/confidentiality')).body.forms.find((x: any) => x.id === saved.body.form.id);
  assert.equal(again.data.employeeName, LEGAL);
  await h.db.query(`UPDATE employees SET legal_name = $2 WHERE id = $1`, [c.ids.e1, LEGAL]);
});

test('client introduction: the record keeps both names of the sales person', async () => {
  const r = await h.call(c.t.e1, 'POST', '/forms/client-intros', { data: { date: '2026-03-10', clientName: 'عميل', phone: '01011112222' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.deepEqual([r.body.form.data.salesName, r.body.form.data.salesNameOnDocs], ['موظف ١', LEGAL]);
});

test('advance voucher (the ledger\'s payout): the legal name beside the display name', async () => {
  for (const [id, t] of [[c.ids.e1, c.t.e1], [c.ids.e2, c.t.e2]] as const) {
    const x = await h.call(c.t.hr, 'POST', '/payouts', { employeeId: id, kind: 'advance', amount: 300, month: '2026-03',
      advanceId: await approvedRequest(h, id, 'advance', 300, '2026-03', c.ids.owner) });
    assert.equal(x.status, 201, JSON.stringify(x.body));
    assert.equal((await confirmPayout(h, t, c.t.hr, x.body.payout.id)).status, 200);
  }
  const rows = (await h.call(c.t.owner, 'GET', '/cash/ledger?cashbox=hr')).body.entries.filter((x: any) => x.payoutKind === 'advance');
  assert.deepEqual(rows.map((x: any) => [x.toName, x.toNameOnDocs]).sort(), [['موظف ١', LEGAL], ['موظف ٢', 'موظف ٢']].sort());
});

test('receipts and vouchers of the owners: the payer, the recipient and the draw', async () => {
  await h.db.query(`UPDATE employees SET legal_name = 'مالك قانوني' WHERE id = $1`, [c.ids.owner]);
  assert.equal((await h.call(c.t.owner, 'POST', '/cash/injections', { target: 'office', amount: 1000 })).status, 201);
  const x = (await h.call(c.t.owner, 'GET', '/cash/receipts')).body.receipts[0];
  assert.deepEqual([x.payerName, x.payerNameOnDocs, x.actualRecipientName, x.actualRecipientNameOnDocs], ['المالك', 'مالك قانوني', 'المالك', 'مالك قانوني']);
  await h.db.query(`INSERT INTO cash_expenses (cashbox, amount_egp, category, reason, beneficiary, occurred_at, recorded_by, status, payment_method, owner_draw_id)
    VALUES ('office', 10, 'مسحوبات الملاك', 'سحب أرباح — المالك', 'المالك', now(), $1, 'pending_approval', 'cash', $1)`, [c.ids.owner]);
  const e = (await h.call(c.t.owner, 'GET', '/cash/expenses')).body.expenses.find((v: any) => v.category === 'مسحوبات الملاك');
  assert.deepEqual([e.beneficiary, e.beneficiaryOnDocs, e.reason, e.reasonOnDocs],
    ['المالك', 'مالك قانوني', 'سحب أرباح — المالك', 'سحب أرباح — مالك قانوني']);
});

test('a lead\'s price quote: the salesperson\'s legal name comes with the lead', async () => {
  const r = await h.call(c.t.owner, 'POST', '/leads', { fullName: 'عميل عرض السعر', phone: '01033334444', assignedTo: c.ids.e1 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  await h.db.query(`UPDATE leads SET assigned_to = $1, assigned_at = now() WHERE phone = '01033334444'`, [c.ids.e1]);
  const l = (await h.call(c.t.owner, 'GET', '/leads?q=01033334444')).body.leads[0];
  assert.deepEqual([l.assignedTo.name, l.assignedTo.nameOnDocs], ['موظف ١', LEGAL]);
});

test('cleared → the documents go back to the display name', async () => {
  assert.equal((await h.call(c.t.hr, 'PATCH', `/employees/${c.ids.e1}`, { legalName: '', gender: null })).status, 200);
  const e = await emp(c.ids.e1);
  assert.deepEqual([e.legal_name, e.gender], [null, null]);
  assert.equal((await h.call(c.t.hr, 'GET', `/forms/confidentiality/prefill/${c.ids.e1}`)).body.prefill.employeeName, 'موظف ١');
});

test('a database without 138: everything answers with the display name; only setting the new fields is refused', async () => {
  await h.db.query(`ALTER TABLE employees DROP COLUMN legal_name, DROP COLUMN gender`);
  assert.equal((await emp(c.ids.e1)).legal_name, null);
  assert.equal((await h.call(c.t.owner, 'GET', '/employees')).status, 200);
  assert.equal((await h.call(c.t.hr, 'GET', `/forms/custody-receipt/prefill/${c.ids.e1}`)).body.prefill.employeeName, 'موظف ١');
  assert.equal((await h.call(c.t.owner, 'GET', `/payroll/employee/${c.ids.e1}?month=2026-03`)).body.employeeNameOnDocs, 'موظف ١');
  assert.equal((await h.call(c.t.owner, 'GET', '/cash/ledger?cashbox=all')).status, 200);
  // the app's save sends both, empty: accepted
  assert.equal((await h.call(c.t.hr, 'PATCH', `/employees/${c.ids.e1}`, { phone: '01000000002', legalName: null, gender: null })).status, 200);
  const no = await h.call(c.t.hr, 'PATCH', `/employees/${c.ids.e1}`, { legalName: LEGAL });
  assert.deepEqual([no.status, no.body.error.details.reason], [422, 'migration_138_missing']);
  assert.equal((await h.call(c.t.hr, 'POST', '/employees', { code: 'NEW2', fullName: 'سارة', role: 'sales_employee', gender: 'female' })).status, 422);
  assert.equal((await h.call(c.t.hr, 'POST', '/employees', { code: 'NEW2', fullName: 'سارة', role: 'sales_employee' })).status, 201);
});
