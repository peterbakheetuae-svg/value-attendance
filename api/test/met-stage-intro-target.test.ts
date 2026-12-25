// 2026-12-25 (owner): «تم الاجتماع» — only by «تسجيل الحضور»; «استمارة تعارف» moves it to «متابعة بعد الاجتماع»; the target's
// «اجتماعات» count the clients whose attendance was recorded; and «استمارات تعارف» the clients who had the form; a cold call is never in «جديد».
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { harness, cast, type Harness } from './helpers.ts';
import { KPI_CALCULATORS } from '../src/modules/marketing.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
before(async () => { h = await harness('2026-12-10T08:00:00Z'); c = await cast(h); });
after(async () => { await h.close(); });

const lead = async (phone: string, to = c.ids.e1, kind = 'fresh', stage = 'new') => (await h.db.query(
  `INSERT INTO leads (full_name, phone, phone_norm, assigned_to, assigned_at, kind, stage) VALUES ('عميل', $1, $1, $2, now(), $3, $4) RETURNING id`, [phone, to, kind, stage])).rows[0].id as string;
const stage = async (id: string) => (await h.db.query(`SELECT stage FROM leads WHERE id = $1`, [id])).rows[0].stage;
const act = (t: string, id: string, s: string) => h.call(t, 'POST', `/leads/${id}/actions`, { stage: s, comment: 'تعليق', nextAt: '2027-01-05T13:00:00Z' });
const checkin = (t: string, id: string) => h.call(t, 'POST', `/leads/${id}/checkins`, { lat: 30.1, lng: 31.2 });
const intro = (t: string, phone: string, leadId?: string) => h.call(t, 'POST', '/forms/client-intros', { leadId, data: { date: '2026-12-10', clientName: 'عميل', phone } });

test('«تم الاجتماع» sits after «اجتماع» and is not offered in «إضافة أكشن»', async () => {
  const st = (await h.call(c.t.e1, 'GET', '/leads/meta')).body.stages as any[];
  const i = st.findIndex((s) => s.key === 'met');
  assert.equal(st[i - 1].key, 'meeting'); assert.equal(st[i + 1].key, 'after_meeting');
  assert.equal(st[i].name, 'تم الاجتماع'); assert.equal(st[i].action, false);
});

test('meeting → check-in → «تم الاجتماع» → the form → «متابعة بعد الاجتماع»', async () => {
  const id = await lead('01000000001');
  assert.equal((await act(c.t.e1, id, 'meeting')).status, 201);
  assert.equal((await act(c.t.e1, id, 'met')).status, 400, 'never by hand');
  assert.equal((await act(c.t.e1, id, 'after_meeting')).status, 409, 'not before the check-in and the form');
  assert.equal((await checkin(c.t.e1, id)).status, 201);
  assert.equal(await stage(id), 'met');
  assert.equal((await act(c.t.e1, id, 'after_meeting')).status, 409, 'the form first');
  assert.equal((await intro(c.t.e3, '01000000001', id)).status, 201, 'another salesman may file a form …');
  assert.equal(await stage(id), 'met', '… it does not move a lead he does not see');
  assert.equal((await intro(c.t.e1, '+201000000001')).status, 201, 'opened from the forms page: found by the number');
  assert.equal(await stage(id), 'after_meeting');
  const d = (await h.call(c.t.owner, 'GET', `/leads/${id}`)).body;
  assert.ok(d.actions.some((x: any) => x.auto && x.stage === 'after_meeting') && d.lead.nextAt);
  assert.equal(d.logs.filter((g: any) => g.kind === 'intro').length, 1);
  assert.equal((await act(c.t.e1, id, 'following')).status, 201);
  assert.equal((await act(c.t.e1, id, 'after_meeting')).status, 201, 'he may come back to it');
});

test('a form made before the check-in: the check-in goes straight to «متابعة بعد الاجتماع»; a form alone moves nothing', async () => {
  const id = await lead('01000000002');
  await act(c.t.e1, id, 'meeting');
  await intro(c.t.e1, '01000000002', id);
  assert.equal(await stage(id), 'meeting');
  await checkin(c.t.e1, id);
  assert.equal(await stage(id), 'after_meeting');
});

test('the target counts each client whose attendance was recorded, once — a meeting only set counts nothing', async () => {
  const id = await lead('01000000003', c.ids.e2);
  await act(c.t.e2, id, 'meeting');
  const mine = async () => ((await h.call(c.t.owner, 'GET', '/leads/targets?month=2026-12')).body.people as any[]).find((p) => p.id === c.ids.e2).actual.meetings;
  assert.equal(await mine(), 0);
  await checkin(c.t.e2, id); await checkin(c.t.e2, id);
  assert.equal(await mine(), 1);
  await h.db.query(`INSERT INTO lead_targets (employee_id, month, calls, meetings, reservations, deals, deals_value) VALUES ($1,'2026-12-01',0,2,0,0,0)`, [c.ids.e2]);
  assert.equal(Number((await h.db.query(KPI_CALCULATORS.sales_target_achievement.sql, [c.ids.e2, '2026-12-01'])).rows[0].n), 50, 'the KPI counts like the dashboard');
});

test('the target «استمارات تعارف»: clients, not papers — set, shown, in «تحقيق التارجت», kept when an older app saves', async () => {
  const id = await lead('01000000004', c.ids.e2);
  const save = (x: object) => h.call(c.t.owner, 'POST', '/leads/targets', { month: '2026-12', items: [{ employeeId: c.ids.e2, ...x }] });
  const mine = async () => ((await h.call(c.t.owner, 'GET', '/leads/targets?month=2026-12')).body.people as any[]).find((p) => p.id === c.ids.e2);
  assert.equal((await save({ intros: 4 })).status, 200);
  assert.deepEqual([(await mine()).actual.intros, (await mine()).target.intros], [0, 4]);
  await intro(c.t.e2, '01000000004', id); await intro(c.t.e2, '01000000004', id);
  assert.deepEqual([(await mine()).actual.intros, (await mine()).pct.intros], [1, 25]);
  assert.equal(Number((await h.db.query(KPI_CALCULATORS.sales_target_achievement.sql, [c.ids.e2, '2026-12-01'])).rows[0].n), 25);
  assert.equal((await save({ calls: 5 })).status, 200);
  assert.equal((await mine()).target.intros, 4, 'not sent: not wiped');
  assert.equal((await save({ calls: 5, intros: 0 })).status, 200);
  assert.equal((await mine()).target.intros, 0);
});

test('import: «مكالمات باردة» never shows in «جديد»', async () => {
  const run = (kind: string, phone: string) => h.call(c.t.owner, 'POST', '/leads/import', { kind, projectLater: true, importKey: randomUUID(), rows: [{ fullName: 'مستورد', phone }] });
  const dash = async () => (await h.call(c.t.owner, 'GET', '/leads/dashboard')).body;
  const a = await dash();
  assert.equal((await run('cold', '01088888881')).status, 201);
  const b = await dash();
  assert.deepEqual([b.counts.fresh - a.counts.fresh, b.counts.cold - a.counts.cold, (b.stages.new ?? 0) - (a.stages.new ?? 0)], [0, 1, 0]);
  assert.equal((await run('fresh', '01088888882')).status, 201);
  const e = await dash();
  assert.deepEqual([e.counts.fresh - b.counts.fresh, e.counts.cold - b.counts.cold, e.stages.new - (b.stages.new ?? 0)], [1, 0, 1]);
  const list = async (q: string) => (await h.call(c.t.owner, 'GET', `/leads?${q}`)).body;
  assert.ok((await list('stage=new&size=200')).leads.every((l: any) => l.kind === 'fresh'));
  const cold = await list('tab=cold'); assert.equal(cold.total, 1); assert.equal(cold.leads[0].stageAr, 'مكالمات باردة');
  assert.equal((await list('tab=cold&stage=new')).total, 1);
});
