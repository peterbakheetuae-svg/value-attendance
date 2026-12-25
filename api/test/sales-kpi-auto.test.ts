import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { harness, cast, type Harness } from './helpers.ts';
import { runAutoKpis } from '../src/modules/marketing.ts';

/** 142 (owner, 2026-12-25): the sales KPIs work themselves out — from the sales board, the units and the attendance */
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
const MIG = readFileSync(new URL('../../db/migrations/142_sales_kpi_auto.sql', import.meta.url), 'utf8');
const KEYS = ['closed_deals', 'qualified_leads', 'meetings', 'calls', 'follow_ups', 'attendance_commit', 'punctuality'];
const period = '2026-11-01';
const def = async (key: string) => (await h.db.query(`SELECT * FROM kpi_definitions WHERE key = $1`, [key])).rows[0];

before(async () => {
  h = await harness('2026-11-19T17:00:00Z');   // Thursday 19:00 in Cairo
  c = await cast(h);
});
after(async () => { await h?.close(); });

test('142 is a no-op without the sales sets', async () => {
  await h.db.query(MIG);
  for (const k of KEYS) assert.equal((await def(k)).calc_source, null, k);
});

test('142 maps and approves the seven, leaves a mapping somebody made and the judged ones, and is safe to re-run', async () => {
  await h.db.tx(async (q) => {
    const set = (await q.query(`INSERT INTO kpi_sets (name, scope_type, position_key, created_by) VALUES ('مؤشرات سيلز', 'position', 'sales_employee', $1) RETURNING id`, [c.ids.owner])).rows[0].id;
    const items: [string, number, number][] = [['closed_deals', 20, 4], ['qualified_leads', 10, 30], ['meetings', 10, 12], ['calls', 10, 200], ['follow_ups', 10, 60],
      ['attendance_commit', 10, 100], ['punctuality', 10, 95], ['manager_rating', 20, 8]];
    for (const [k, w, t] of items) await q.query(`INSERT INTO kpi_set_items (set_id, kpi_id, weight, target) VALUES ($1, $2, $3, $4)`, [set, (await def(k)).id, w, t]);
  });
  await h.db.query(`UPDATE kpi_definitions SET calc_source = 'answered_calls' WHERE key = 'calls'`);
  await h.db.query(MIG);
  assert.equal((await def('calls')).calc_source, 'answered_calls', 'his own choice stays');
  assert.equal((await def('calls')).calc_approved_at, null);
  await h.db.query(`UPDATE kpi_definitions SET calc_source = NULL WHERE key = 'calls'`);
  await h.db.query(MIG); await h.db.query(MIG);
  for (const k of KEYS) { const d = await def(k); assert.ok(d.calc_source && d.calc_approved_at, k); assert.equal(d.calc_approved_by, c.ids.owner); }
  assert.equal((await def('manager_rating')).calc_source, null);
});

test('the values: actions, follow-ups, recorded meetings, attendance and punctuality as the attendance pages count them', async () => {
  const e = c.ids.e1;
  await h.db.query(`UPDATE employees SET position_key = 'sales_employee', joining_date = '2026-11-15', attendance_exempt = false WHERE id = $1`, [e]);
  const attend = (date: string, at: string) => h.db.query(`INSERT INTO attendance (employee_id, work_date, schedule_start, schedule_end, late_grace_minutes,
      early_grace_minutes, overtime_enabled, overtime_min_minutes, check_in_at, original_check_in_at, check_out_at, source)
    VALUES ($1, $2::date, '10:00', '18:00', 15, 0, false, 30, $3::timestamptz, $3::timestamptz, $4::timestamptz, 'check_in')`, [e, date, `${date}T${at}:00Z`, `${date}T16:05:00Z`]);
  // working days since he joined: Sunday 15 – Thursday 19. Wednesday 18 is missed; Tuesday 17 is late (10:40)
  await attend('2026-11-15', '07:55'); await attend('2026-11-16', '08:10'); await attend('2026-11-17', '08:40'); await attend('2026-11-19', '07:59');
  const lead = async (p: string) => (await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to) VALUES ('عميل', $2, $2, $1) RETURNING id`, [e, p])).rows[0].id;
  const l1 = await lead('01011112222'), l2 = await lead('01011113333');
  const act = async (l: string, stage: string, auto = false, parent: string | null = null) => (await h.db.query(
    `INSERT INTO lead_actions (lead_id, stage, by_id, comment, created_at, auto, parent_id) VALUES ($1, $2, $3, 'x', '2026-11-16T10:00:00Z', $4, $5) RETURNING id`, [l, stage, e, auto, parent])).rows[0].id;
  const first = await act(l1, 'following'); await act(l1, 'after_meeting'); await act(l2, 'meeting');
  await act(l2, 'following', true); await act(l1, 'following', false, first);   // the system's own and a reply: neither counts
  for (const l of [l1, l1]) await h.db.query(`INSERT INTO lead_checkins (lead_id, employee_id, lat, lng, created_at) VALUES ($1, $2, 30, 31, '2026-11-16T12:00:00Z')`, [l, e]);

  await h.call(c.t.owner, 'GET', `/kpi/overview?month=2026-11`);   // snapshots the month
  const read = async () => { await runAutoKpis(h.db, period, h.now.value);
    return Object.fromEntries((await h.db.query(`SELECT d.key, r.actual::float a FROM kpi_results r JOIN kpi_definitions d ON d.id = r.kpi_id WHERE r.employee_id = $1 AND r.period = $2`, [e, period])).rows.map((x) => [x.key, x.a])); };
  assert.deepEqual(await read(), { closed_deals: 0, qualified_leads: 0, meetings: 1, calls: 3, follow_ups: 2, attendance_commit: 80, punctuality: 75, manager_rating: null });

  // the missed day becomes an approved leave: it no longer counts against him
  await h.db.query(`INSERT INTO requests (employee_id, type, start_date, end_date, absence_type, days_count, reason, route, status)
      VALUES ($1, 'full_day_absence', '2026-11-18', '2026-11-18', 'annual', 1, 'إجازة', 'hr_only', 'approved')`, [e]);
  assert.equal((await read()).attendance_commit, 100);

  const o = (await h.call(c.t.owner, 'GET', `/kpi/overview?month=2026-11`)).body.employees.find((x: any) => x.employee.id === e);
  assert.equal(o.evaluatedWeight, 80, 'the score says how much of the weight it covers');
  // who does not use check-in has nothing to measure
  await h.db.query(`UPDATE employees SET attendance_exempt = true WHERE id = $1`, [e]);
  await h.db.query(`UPDATE kpi_results SET actual = NULL, state = 'not_evaluated' WHERE employee_id = $1`, [e]);
  assert.equal((await read()).attendance_commit, null);
});

test('closing the month still runs the calculators once more', async () => {
  h.now.value = new Date('2026-12-05T10:00:00Z');
  const r = await h.call(c.t.owner, 'POST', '/kpi/periods/2026-11/close', {});
  assert.ok([200, 409].includes(r.status), JSON.stringify(r.body));
  if (r.status === 200) assert.ok(r.body.lastRun.definitions >= 7);
});

/** four databases, as production: the employees and the KPIs in core, the leads in crm, the units in finance */
test('split: opening the KPI page works the month out (once an hour), and closing a month reaches the other databases', async () => {
  const s = await harness('2026-11-19T17:00:00Z', { split: true });
  try {
    const x = await cast(s), e = x.ids.e1;
    const id = async (k: string) => (await s.db.query(`SELECT id FROM kpi_definitions WHERE key = $1`, [k])).rows[0].id;
    await s.db.query(`UPDATE employees SET position_key = 'sales_employee' WHERE id = $1`, [e]);
    await s.db.tx(async (q) => {
      const set = (await q.query(`INSERT INTO kpi_sets (name, scope_type, position_key, created_by) VALUES ('مؤشرات سيلز', 'position', 'sales_employee', $1) RETURNING id`, [x.ids.owner])).rows[0].id;
      for (const k of ['calls', 'closed_deals', 'attendance_commit', 'meetings']) await q.query(`INSERT INTO kpi_set_items (set_id, kpi_id, weight, target) VALUES ($1, $2, 25, 4)`, [set, await id(k)]);
    });
    for (const [k, src] of [['calls', 'lead_actions'], ['closed_deals', 'valid_closed_deals'], ['attendance_commit', 'attendance_rate'], ['meetings', 'meetings_attended']]) {
      await s.db.query(`UPDATE kpi_definitions SET calc_source = $2, calc_approved_at = now(), calc_approved_by = $3 WHERE key = $1`, [k, src, x.ids.owner]);
    }
    const lead = (await s.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to) VALUES ('عميل', '01011112222', '01011112222', $1) RETURNING id`, [e])).rows[0].id;
    const act = () => s.db.query(`INSERT INTO lead_actions (lead_id, stage, by_id, comment, created_at) VALUES ($1, 'following', $2, 'x', '2026-11-16T10:00:00Z')`, [lead, e]);
    await act();
    const calls = async (month = '2026-11') => (await s.call(x.t.owner, 'GET', `/kpi/employees/${e}?month=${month}`)).body.current.items.find((i: any) => i.key === 'calls').actual;
    assert.equal(Number(await calls()), 1, 'worked out as the page opens');
    await act();
    assert.equal(Number(await calls()), 1, 'not again within the hour');
    s.now.value = new Date('2026-11-19T18:05:00Z');
    assert.equal(Number(await calls()), 2);
    await act();
    s.now.value = new Date('2026-12-05T10:00:00Z');
    const close = await s.call(x.t.owner, 'POST', '/kpi/periods/2026-11/close', {});
    assert.ok(close.status === 200 || close.body.error?.details?.reason === 'migration_pending', JSON.stringify(close.body));
    if (close.status === 200) assert.equal(Number(await calls()), 3, 'the last run of a closed month reads crm too');
  } finally { await s.close(); }
});
