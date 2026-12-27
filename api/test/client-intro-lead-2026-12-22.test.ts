// 2026-12-22 (owner): the client introduction's template can take everything known about the client in the leads (project,
// channel, campaign …) — read when printed, matched by the lead it was opened from or by the phone, and only for who sees the lead.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, type Harness } from './helpers.ts';
import { APP_DOC_BY_KEY } from '../src/lib/app-doc-types.ts';

let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
let lead = ''; let form = '';
before(async () => {
  h = await harness('2026-03-10T08:00:00Z'); c = await cast(h);
  const pid = (await h.db.query(`INSERT INTO commission_projects (name, total_pct, sales_pct, manager_pct, company_pct, created_by)
    VALUES ('برج النخيل', 3, 1, 0.5, 1.5, $1) RETURNING id`, [c.ids.owner])).rows[0].id;
  const ch = (await h.db.query(`SELECT id, name FROM lead_channels WHERE active ORDER BY name LIMIT 1`)).rows[0];
  const r = await h.call(c.t.owner, 'POST', '/leads', { fullName: 'خالد', phone: '01012345678', projectId: pid, channelId: ch.id, budget: 3000000, notes: 'دور أول' });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  lead = (await h.db.query(`UPDATE leads SET assigned_to = $1, assigned_at = now() WHERE phone_norm = '01012345678' RETURNING id`, [c.ids.e1])).rows[0].id;
});
after(async () => { await h.close(); });

const save = async (t: string, phone: string, x: Record<string, unknown> = {}) => {
  const r = await h.call(t, 'POST', '/forms/client-intros', { data: { date: '2026-03-10', clientName: 'خالد', phone }, ...x });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.form.id as string;
};
const leadOf = async (t: string, id: string) => (await h.call(t, 'GET', `/forms/client-intros/${id}/lead`)).body.lead;

test('the lead is found by the number, however it is written; its values are the template\'s fields', async () => {
  form = await save(c.t.e1, '+201012345678');
  const l = await leadOf(c.t.e1, form);
  assert.deepEqual([l.lead_project, l.lead_budget, l.lead_notes, l.lead_sales, l.lead_kind], ['برج النخيل', 3000000, 'دور أول', 'موظف ١', 'جديد']);
  assert.ok(l.lead_channel && l.lead_ref && /^\d{4}-\d{2}-\d{2}$/.test(l.lead_created));
  const known = new Set(APP_DOC_BY_KEY.get('client_intro')!.fields.filter((f) => f.group === 'lead').map((f) => f.key));
  assert.deepEqual(new Set(Object.keys(l)), known, 'every value has its field and every field its value');
  assert.equal(await leadOf(c.t.e1, await save(c.t.e1, '01099999999')), null, 'a client who is not in the leads');
});

test('only who sees the lead gets its details; a form he may not read is not found', async () => {
  const other = await save(c.t.e3, '01012345678', { leadId: lead });
  assert.equal(await leadOf(c.t.e3, other), null, 'another salesman wrote the number (or the id): nothing');
  assert.equal((await h.call(c.t.e3, 'GET', `/forms/client-intros/${form}/lead`)).status, 404);
  assert.equal((await leadOf(c.t.owner, other)).lead_project, 'برج النخيل');
});

test('opened from a lead: that lead, even when a newer one has the number', async () => {
  const twin = (await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, assigned_to, assigned_at, notes) VALUES ('خالد', '01012345678', '01012345678', $1, now(), 'الأحدث') RETURNING id`, [c.ids.e1])).rows[0].id;
  await h.db.query(`UPDATE leads SET created_at = now() + interval '1 day' WHERE id = $1`, [twin]);
  assert.equal((await leadOf(c.t.e1, form)).lead_notes, 'الأحدث');
  assert.equal((await leadOf(c.t.e1, await save(c.t.e1, '01012345678', { leadId: lead }))).lead_notes, 'دور أول');
});

test('the editor offers the fields; a template with them prints the values', async () => {
  const g = (await h.call(c.t.owner, 'GET', '/doc-templates/client_intro')).body;
  assert.ok(g.groups.some((x: any) => x.key === 'lead') && ['lead_project', 'lead_channel', 'lead_campaign'].every((k) => g.fields.some((x: any) => x.key === k)));
  const s = await h.call(c.t.owner, 'PUT', '/doc-templates/client_intro/draft', { rev: g.template.draftRev, page: g.template.draftPage,
    html: g.template.draftHtml + '<p>المشروع: <span class="va-field" data-field="lead_project" contenteditable="false">المشروع</span></p>' });
  assert.equal(s.status, 200, JSON.stringify(s.body));
  assert.equal((await h.call(c.t.owner, 'POST', '/doc-templates/client_intro/publish', { rev: s.body.template.draftRev })).status, 200);
  const p = await h.call(c.t.e1, 'POST', '/doc-templates/client_intro/issue', { engine: 'native', sourceKey: `client_intro:${form}`,
    values: { client_name: 'خالد', ...(await leadOf(c.t.e1, form)), lead_project: 'برج النخيل' } });
  assert.equal(p.status, 200, JSON.stringify(p.body));
  assert.ok(p.body.html.replace(/<[^>]+>/g, '').includes('المشروع: برج النخيل'));
});

test('143 «ترشيح من عميل»: who recommended him is kept with the lead and printed beside the channel', async () => {
  const ch = (await h.db.query(`SELECT id FROM lead_channels WHERE name = 'ترشيح من عميل'`)).rows[0].id;
  const pid = (await h.db.query(`SELECT id FROM commission_projects LIMIT 1`)).rows[0].id;
  const r = await h.call(c.t.owner, 'POST', '/leads', { fullName: 'سمير', phone: '01055555555', projectId: pid, channelId: ch, referredBy: ' محمد البيه ' });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const id = r.body.lead.id;
  assert.equal((await h.call(c.t.owner, 'GET', `/leads/${id}`)).body.lead.referredBy, 'محمد البيه');
  const f = await save(c.t.owner, '01055555555', { leadId: id });
  assert.equal((await leadOf(c.t.owner, f)).lead_channel, 'ترشيح من عميل بواسطة محمد البيه');
  // the source is the distributor's to change; another channel takes the name away
  await h.db.query(`UPDATE leads SET assigned_to = $1 WHERE id = $2`, [c.ids.e1, id]);
  assert.equal((await h.call(c.t.e1, 'PATCH', `/leads/${id}`, { referredBy: 'غيره' })).status, 403);
  assert.equal((await h.call(c.t.owner, 'PATCH', `/leads/${id}`, { referredBy: '' })).body.lead.referredBy, null);
  assert.equal((await leadOf(c.t.owner, f)).lead_channel, 'ترشيح من عميل');
  // before 143: a lead without a name is added as ever; a name is refused, not lost
  await h.db.query(`ALTER TABLE leads DROP COLUMN referred_by`);
  assert.equal((await h.call(c.t.owner, 'POST', '/leads', { fullName: 'سامي', phone: '01055555556', projectId: pid, channelId: ch, referredBy: '' })).status, 201);
  assert.equal((await h.call(c.t.owner, 'PATCH', `/leads/${id}`, { referredBy: '', notes: 'x' })).status, 200);
  assert.equal((await h.call(c.t.owner, 'POST', '/leads', { fullName: 'سامح', phone: '01055555557', projectId: pid, channelId: ch, referredBy: 'علي' })).body.error.details.reason, 'migration_143_missing');
});
