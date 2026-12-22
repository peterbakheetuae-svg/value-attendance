import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { harness, cast, asLead, type Harness } from './helpers.ts';
import { vaPagePhoto, vaPhotoUrls } from '../src/modules/integrations.ts';

/**
 * Owner 2026-12-22 («اكسيس»): a Value Aqar mall comes in by itself, with its units and its picture, and what changes there
 * follows — only what changed: the office's edits and the units it reserved stay. Runs on one database and under the split.
 */
const MEDIA = 'https://lhdwawmqcqnfyhyyurcj.supabase.co/storage/v1/object/sign/media/';
const PNG = (n: number) => Buffer.concat([Buffer.from('89504e470d0a1a0a0000000d49484452', 'hex'), Buffer.alloc(64, n)]);
let h: Harness; let c: Awaited<ReturnType<typeof cast>>; let key: string;
const realFetch = globalThis.fetch;
/** what the public pages show now, and every address asked for outside this machine */
const page: Record<string, string> = {}; const files: Record<string, Buffer> = {}; const asked: string[] = [];
before(async () => {
  h = await harness('2026-12-22T14:00:00Z'); c = await cast(h);
  await h.db.query(`UPDATE employees SET position_key = 'admin_officer' WHERE id = $1`, [c.ids.acc]);
  key = (await h.call(c.t.acc, 'POST', '/integrations/valueaqar/key', {})).body.key;
  globalThis.fetch = (async (u: any, i?: RequestInit) => {
    const s = String(u?.url ?? u), x = new URL(s);
    if (['127.0.0.1', 'localhost'].includes(x.hostname)) return realFetch(u, i);
    if (x.hostname === 'valueaqar.com') { asked.push(s); return new Response(page[s] ?? '', { status: page[s] ? 200 : 404 }); }
    if (s.startsWith(MEDIA)) { asked.push(s); return new Response(new Uint8Array(files[s] ?? Buffer.alloc(0)), { status: files[s] ? 200 : 404, headers: { 'content-type': 'image/png' } }); }
    return realFetch(u, i);
  }) as typeof fetch;
});
after(async () => { globalThis.fetch = realFetch; await h.close(); });

const hook = async (type: string, table: string, record: Record<string, unknown>) => {
  const r = await h.call(null, 'POST', '/public/hooks/valueaqar', { type, table, [type === 'DELETE' ? 'old_record' : 'record']: record }, { 'x-value-key': key });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  return r.body;
};
const rows = async (sql: string, v: unknown[] = []) => (await h.db.query(sql, v)).rows as any[];
const project = async (ext: string) => (await rows(`SELECT p.* FROM partner_projects pp JOIN commission_projects p ON p.id = pp.project_id WHERE pp.external_id = $1`, [ext]))[0];
const unit = async (ext: string) => (await rows(`SELECT * FROM ex_inventory WHERE external_ref = $1`, [`valueaqar:${ext}`]))[0];
const sent = async () => Number((await rows(`SELECT count(*)::int AS n FROM partner_changes`))[0].n);
const og = (img: string) => `<html><head><meta property="og:image" content="${img.replaceAll('&', '&amp;')}"/></head></html>`;
const AXIS = { id: 'ax', name: 'اكسيس ( AXIS)', kind: 'mall', mall_kind: 'commercial', url: 'https://valueaqar.com/malls/ax' };
const G = (id: string, no: string, more: Record<string, unknown> = {}) => ({ id, project_id: 'ax', title: `محل ${no}`, code: `VA-${id}`, floor: 'الأرضي', type: 'محل تجاري', area_m2: 29.5, price: 3835000, status: 'available', ...more });

test('only Value Aqar\'s own addresses are photos of it; the site\'s default picture is not one', () => {
  assert.equal(vaPagePhoto(og(`${MEDIA}a.webp?token=1&x=2`)), `${MEDIA}a.webp?token=1&x=2`);
  for (const bad of ['https://pub-1.r2.dev/default.png', 'https://valueaqar.com/demo/p2.jpg', 'http://lhdwawmqcqnfyhyyurcj.supabase.co/a.png', 'https://evil.example/a.png']) assert.equal(vaPagePhoto(og(bad)), '', bad);
  assert.deepEqual(vaPhotoUrls({ images: ['https://evil.example/a.png', 'https://valueaqar.com.evil.example/a.png', 'https://10.0.0.1/a.png', `${MEDIA}b.png`] }), [`${MEDIA}b.png`]);
});

test('a new mall comes in by itself with its units and picture; the same events again change nothing; nothing is sent back', async () => {
  page[AXIS.url] = og(`${MEDIA}axis.png?token=1`); files[`${MEDIA}axis.png?token=1`] = PNG(1);
  const m = await hook('INSERT', 'malls', AXIS);
  assert.deepEqual([m.adopted, m.photo], [true, true]);
  const p = await project('ax');
  assert.deepEqual([p.name, p.kind, p.status], [AXIS.name, 'marketing', 'active']);
  await Promise.all(['G2', 'G3', 'G6'].map((no, i) => hook('INSERT', 'properties', G(`g${i}`, no))));
  const inv = async () => rows(`SELECT unit_no, unit_price::float AS price, floor, active FROM ex_inventory WHERE project_id = $1 ORDER BY unit_no`, [p.id]);
  const first = await inv();
  assert.deepEqual(first.map((x) => x.unit_no), ['محل G2', 'محل G3', 'محل G6']);
  assert.deepEqual([first[0].price, first[0].floor, first[0].active], [3835000, 'الأرضي', true]);
  const img = await h.call(c.t.owner, 'GET', `/exclusive/projects/${p.id}/image`);
  assert.ok(String(img.body.image).startsWith('data:image/png;base64,'), 'the picture, from R2');
  const at = (await rows(`SELECT updated_at, updated_by FROM project_images WHERE project_id = $1`, [p.id]))[0];
  assert.equal(at.updated_by, null);
  // twice
  assert.equal((await hook('INSERT', 'malls', AXIS)).photo, false, 'the same picture is not stored again');
  await hook('INSERT', 'properties', G('g0', 'G2'));
  assert.deepEqual(await inv(), first);
  assert.equal((await rows(`SELECT count(*)::int AS n FROM commission_projects WHERE name = $1`, [AXIS.name]))[0].n, 1);
  assert.equal(await sent(), 0, 'no loop');
});

test('an edit there changes only what it changed; the office\'s edits and its reserved units stay', async () => {
  const p = await project('ax');
  const g0 = await unit('g0'), g1 = await unit('g1');
  assert.equal((await h.call(c.t.owner, 'PATCH', `/exclusive/inventory/${g0.id}`, { unitPrice: 4000000, activity: 'صيدلية' })).status, 200);
  const n = await sent();
  assert.ok(n > 0, 'the office\'s edit goes to Value Aqar');
  await hook('UPDATE', 'properties', G('g2', 'G6', { price: 3200000 }));           // another unit of the mall
  await hook('UPDATE', 'properties', G('g0', 'G2', { floor: 'الأول' }));            // the unit itself, another field
  let u = await unit('g0');
  assert.deepEqual([Number(u.unit_price), u.floor, u.activity], [4000000, 'الأول', 'صيدلية']);
  assert.equal(Number((await unit('g2')).unit_price), 3200000);
  await hook('UPDATE', 'properties', G('g0', 'G2', { floor: 'الأول', price: 4100000 }));
  assert.equal(Number((await unit('g0')).unit_price), 4100000, 'the price changed there: the last change wins');
  // reserved here: its data stays, whatever comes
  const r = await h.call(c.t.e1, 'POST', '/exclusive/units', await asLead(h, c.ids.e1, { projectId: p.id, inventoryId: g1.id, clientName: 'عميل اكسيس',
    clientPhone: '01055501277', unitPrice: 3835000, depositAmount: 50000 }));
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const m = await sent();
  await hook('UPDATE', 'properties', G('g1', 'G3', { price: 9999999, status: 'hidden' }));
  u = await unit('g1');
  assert.deepEqual([Number(u.unit_price), u.active], [3835000, true]);
  assert.equal(await sent(), m, 'nothing Value Aqar sent goes back to it');
});

test('a unit missed earlier comes in with the next event of its project; a removed one is switched off', async () => {
  await h.db.query(`INSERT INTO partner_units (source, external_id, external_project_id, data) VALUES ('valueaqar', 'g8', 'ax', $1)`, [JSON.stringify(G('g8', 'G8'))]);
  await hook('UPDATE', 'properties', G('g2', 'G6', { price: 3300000 }));
  assert.equal((await unit('g8')).unit_no, 'محل G8');
  await hook('DELETE', 'properties', G('g8', 'G8'));
  assert.equal((await unit('g8')).active, false);
});

test('the picture follows a new one there, never over one put here by hand', async () => {
  const p = await project('ax');
  page[AXIS.url] = og(`${MEDIA}axis2.png`); files[`${MEDIA}axis2.png`] = PNG(2);
  assert.equal((await hook('UPDATE', 'malls', AXIS)).photo, true);
  assert.equal((await h.call(c.t.owner, 'PUT', `/exclusive/projects/${p.id}/image`, { mime: 'image/png', image: PNG(3).toString('base64') })).status, 200);
  page[AXIS.url] = og(`${MEDIA}axis.png?token=1`);
  assert.equal((await hook('UPDATE', 'malls', AXIS)).photo, false);
  assert.equal((await h.call(c.t.owner, 'GET', `/exclusive/projects/${p.id}/image`)).body.image, `data:image/png;base64,${PNG(3).toString('base64')}`);
});

test('a name that is ours already joins that project and keeps its units; an archived one waits for a person', async () => {
  const mk = async (name: string, status: string) => (await rows(`INSERT INTO commission_projects (name, total_pct, sales_pct, manager_pct, company_pct, created_by, status)
      VALUES ($1, 3, 0.2, 0.1, 2.7, $2, $3) RETURNING id`, [name, c.ids.owner, status]))[0].id;
  const mine = await mk('مول قديم عندنا', 'active'); await mk('مول مؤرشف', 'archived');
  await h.db.query(`INSERT INTO ex_inventory (project_id, unit_no, unit_price) VALUES ($1, 'A1', 777000)`, [mine]);
  await hook('INSERT', 'properties', { id: 'a1', project_id: 'mine', title: 'A1', price: 500000, status: 'available' });   // before its mall
  await hook('INSERT', 'malls', { id: 'mine', name: 'مول قديم عندنا' });
  assert.equal((await project('mine')).id, mine);
  assert.equal(Number((await unit('a1')).unit_price), 777000, 'typed by the office: linked, not overwritten');
  assert.equal((await hook('INSERT', 'malls', { id: 'arch', name: 'مول مؤرشف' })).adopted, false);
  assert.equal((await rows(`SELECT status FROM partner_projects WHERE external_id = 'arch'`))[0].status, 'new');
});

test('removed there → archived here and back with it; never a project with a reservation', async () => {
  await hook('INSERT', 'malls', { id: 'gone', name: 'مول رايح' });
  const id = (await project('gone')).id;
  await hook('DELETE', 'malls', { id: 'gone', name: 'مول رايح' });
  assert.equal((await project('gone')).status, 'archived');
  await hook('INSERT', 'malls', { id: 'gone', name: 'مول رايح' });
  assert.deepEqual([(await project('gone')).id, (await project('gone')).status], [id, 'active']);
  await hook('DELETE', 'malls', AXIS);
  assert.equal((await project('ax')).status, 'active', 'it has a reservation');
});

test('«مزامنة دلوقتي»: what waits comes in, for who sets projects up only', async () => {
  await h.db.query(`INSERT INTO partner_projects (source, external_id, name, data, status) VALUES ('valueaqar', 'w', 'مول مستني', $1, 'new')`, [JSON.stringify({ url: 'https://valueaqar.com/malls/w' })]);
  await h.db.query(`INSERT INTO partner_units (source, external_id, external_project_id, data) VALUES ('valueaqar', 'w1', 'w', '{"title":"W1","price":100000}')`);
  page['https://valueaqar.com/malls/w'] = og(`${MEDIA}w.png`); files[`${MEDIA}w.png`] = PNG(4);
  assert.equal((await h.call(c.t.e1, 'POST', '/integrations/valueaqar/resync', {})).status, 403);
  const r = await h.call(c.t.acc, 'POST', '/integrations/valueaqar/resync', {});
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual([r.body.projects, r.body.units, r.body.photos, r.body.left], [1, 1, 1, 0]);
  const again = await h.call(c.t.acc, 'POST', '/integrations/valueaqar/resync', {});
  assert.deepEqual([again.body.projects, again.body.units, again.body.photos], [0, 0, 0]);
});

test('01:00–09:00 Cairo: Value Aqar\'s polling reaches no database; a mall a person adds there still comes in', async () => {
  const was = h.now.value;
  try {
    h.now.value = new Date('2026-12-23T01:00:00Z');
    const r = await h.call(null, 'GET', '/public/hooks/valueaqar/changes?after=0', undefined, { 'x-value-key': key });
    assert.deepEqual(r.body.changes, []);
    assert.equal((await hook('INSERT', 'malls', { id: 'night', name: 'مول بالليل' })).adopted, true);
  } finally { h.now.value = was; }
  assert.ok(asked.every((u) => u.startsWith('https://valueaqar.com/') || u.startsWith(MEDIA)));
});
