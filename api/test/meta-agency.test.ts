import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { harness, cast, regrantAppRole, type Harness } from './helpers.ts';
import { migrate } from '../src/migrate-core.ts';
import { setFileStorageForTests } from '../src/lib/files.ts';
import { R2Client } from '../src/lib/r2.ts';

/**
 * Multi-agency Meta (122, modules/meta_agency.ts) end to end, with two independent marketing companies (A and B), each
 * connecting its OWN Meta identity. Meta is an in-memory fake behind the real code paths (OAuth exchange, debug_token,
 * Graph reads and writes); R2 is an in-memory fake behind the real signed client. Nothing reaches the network, and
 * nothing here claims anything about the real Meta API — only that this code does what it says with Meta's documented
 * request / answer shapes.
 */
const realFetch = globalThis.fetch;
const KEYS = ['SECRETS_KEY', 'META_APP_ID', 'META_APP_SECRET', 'META_OAUTH_REDIRECT_URI', 'META_APP_SECRETS'] as const;
const saved: Record<string, string | undefined> = {};
const APP = '1234567890'; const SECRET = 'app-secret-0123456789abcdef';
const ALL = ['pages_show_list', 'pages_read_engagement', 'pages_manage_metadata', 'pages_manage_ads', 'leads_retrieval', 'ads_management', 'business_management', 'ads_read'];

// ------------------------------------------------------------------ the fake Meta
interface Identity { userId: string; granted: string[]; valid: boolean; businesses: string[]; owned: string[]; client: string[]; pending: string[];
  ownedPages: string[]; clientPages: string[]; personalAccounts: string[]; pageAdmin: string[]; expiresAt: number }
const ids: Record<string, Identity> = {};
const codes = new Map<string, string>();
const objects = new Map<string, any>();   // id → { type, account, parent, ...fields }
const posts: { path: string; params: Record<string, string>; token: string }[] = [];
const leads = new Map<string, any>();
const insights = new Map<string, any[]>();   // `${cid}:${level}` → rows
let seq = 900000;
let loseAnswerOnce: RegExp | null = null;   // the object is created, the answer is lost (a 500)
let failOnce: { re: RegExp; code: number; message: string } | null = null;
const accountName: Record<string, string> = { '3001': 'A Ads', '3002': 'A Client Ads', '3003': 'A Pending', '3101': 'B Ads' };
const TA = 'TOKEN_A_long_lived_0123456789'; const TB = 'TOKEN_B_long_lived_0123456789';
const pageTokenOf = (page: string, holder: string) => `PAGE-${page}-${holder}-pagetoken0123`;

function canAccount(tok: string, acct: string) { const i = ids[tok]; return !!i && [...i.owned, ...i.client, ...i.personalAccounts].includes(acct); }
function pageHolder(tok: string): string | null { const m = /^PAGE-(\d+)-(\w+)-pagetoken0123$/.exec(tok); return m ? m[1] : null; }

before(async () => {
  for (const k of KEYS) saved[k] = process.env[k];
  delete process.env.META_APP_SECRETS;
  Object.assign(process.env, { SECRETS_KEY: Buffer.alloc(32, 9).toString('base64'), META_APP_ID: APP, META_APP_SECRET: SECRET,
    META_OAUTH_REDIRECT_URI: 'https://api.example.com/public/meta/oauth/callback' });
  globalThis.fetch = (async (url: any, init: any) => {
    const u = new URL(String(url));
    if (u.hostname !== 'graph.facebook.com') return realFetch(url, init);
    const j = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { 'content-type': 'application/json' } });
    const err = (code: number, message: string, s = 400) => j({ error: { code, message } }, s);
    const path = u.pathname.replace(/^\/v[0-9]+\.0\//, '');
    const tok = u.searchParams.get('access_token') ?? '';
    const method = String(init?.method ?? 'GET');
    const params: Record<string, string> = method === 'POST' && init?.body ? Object.fromEntries(new URLSearchParams(String(init.body))) : {};
    if (failOnce && failOnce.re.test(`${method} ${path}`)) { const f = failOnce; failOnce = null; return err(f.code, f.message); }
    // --- OAuth
    if (path === 'oauth/access_token' && u.searchParams.get('code')) {
      const long = codes.get(u.searchParams.get('code')!);
      if (!long) return err(100, 'This authorization code has been used.');
      codes.delete(u.searchParams.get('code')!);
      return j({ access_token: `SHORT-${long}` });
    }
    if (path === 'oauth/access_token') return j({ access_token: String(u.searchParams.get('fb_exchange_token')).replace(/^SHORT-/, ''), expires_in: 5_184_000 });
    if (path === 'debug_token') {
      assert.equal(tok, `${APP}|${SECRET}`, 'debug_token with the app token, server side');
      const i = ids[u.searchParams.get('input_token') ?? ''];
      return j({ data: i ? { is_valid: i.valid, app_id: APP, type: 'USER', user_id: i.userId, expires_at: i.expiresAt, scopes: i.granted } : { is_valid: false } });
    }
    const me = ids[tok];
    if (path === 'me/permissions' && method === 'DELETE') { if (me) me.valid = false; return j({ success: true }); }
    if (path === 'me/permissions' && me) return j({ data: ALL.map((p) => ({ permission: p, status: me.granted.includes(p) ? 'granted' : 'declined' })) });
    if (me && !me.valid) return err(190, 'Error validating access token: the user has not authorized application');
    // --- discovery
    const acct = (a: string) => ({ account_id: a, id: `act_${a}`, name: accountName[a] ?? a, currency: 'EGP', timezone_name: 'Africa/Cairo', account_status: a === '3002' ? 1 : 1 });
    if (path === 'me/businesses' && me) return j({ data: me.businesses.map((b) => ({ id: b, name: `Biz ${b}`, verification_status: 'verified' })) });
    let m = /^(\d+)\/(owned_ad_accounts|client_ad_accounts|pending_client_ad_accounts|owned_pages|client_pages)$/.exec(path);
    if (m && me) {
      const list = { owned_ad_accounts: me.owned, client_ad_accounts: me.client, pending_client_ad_accounts: me.pending, owned_pages: me.ownedPages, client_pages: me.clientPages }[m[2]]!;
      if (m[2].endsWith('pages')) return j({ data: list.map((p) => ({ id: p, name: `Page ${p}` })) });
      return j({ data: list.map((a) => (m![2] === 'pending_client_ad_accounts' ? { ad_account: acct(a) } : acct(a))) });
    }
    if (path === 'me/adaccounts' && me) return j({ data: me.personalAccounts.map(acct) });
    if (path === 'me/accounts' && me) {
      return j({ data: me.pageAdmin.map((p) => ({ id: p, name: `Page ${p}`, access_token: pageTokenOf(p, me.userId), tasks: ['ADVERTISE', 'ANALYZE'],
        instagram_business_account: p === '5001' ? { id: '6001', username: 'client_ig' } : undefined })) });
    }
    m = /^(\d+)\/subscribed_apps$/.exec(path);
    if (m) return pageHolder(tok) === m[1] ? j({ success: true }) : err(200, 'Permissions error');
    // --- the advertising objects
    m = /^act_(\d+)(?:\/(campaigns|adsets|adcreatives|ads|adimages))?$/.exec(path);
    if (m) {
      const a = m[1];
      if (!canAccount(tok, a)) return err(10, 'Application does not have permission for this action');
      if (!m[2]) return j({ id: `act_${a}`, account_status: 1, currency: 'EGP' });
      if (method === 'POST') {
        posts.push({ path, params, token: tok });
        if (m[2] === 'adimages') return j({ images: { bytes: { hash: 'abc123def4567890', url: 'https://x' } } });
        const id = String(++seq);
        const type = { campaigns: 'campaign', adsets: 'adset', adcreatives: 'creative', ads: 'ad' }[m[2]]!;
        const parent = type === 'adset' ? params.campaign_id : type === 'ad' ? params.adset_id : null;
        objects.set(id, { type, account: a, parent, id, ...params, created_time: new Date().toISOString(), updated_time: '2026-12-12T09:00:00+0000',
          effective_status: params.status });
        if (loseAnswerOnce && loseAnswerOnce.test(path)) { loseAnswerOnce = null; return j({ error: { message: 'Service temporarily unavailable' } }, 500); }
        return j({ id });
      }
      // a list on the account (with an optional exact-name filter)
      const type = { campaigns: 'campaign', adcreatives: 'creative', ads: 'ad', adsets: 'adset' }[m[2]]!;
      const f = u.searchParams.get('filtering'); const name = f ? JSON.parse(f).find((x: any) => x.field === 'name')?.value : null;
      return j({ data: [...objects.values()].filter((o) => o.type === type && o.account === a && (!name || o.name === name)).map(shape) });
    }
    m = /^(\d+)\/(adsets|ads|leads|insights)$/.exec(path);
    if (m) {
      const o = objects.get(m[1]);
      if (m[2] === 'leads') {
        if (!o || !canAccount(tok, o.account)) return err(10, 'Permission');
        return j({ data: [...leads.values()].filter((l) => l.ad_id === m![1]) });
      }
      if (!o || !canAccount(tok, o.account)) return err(100, 'Unsupported get request. Object does not exist or cannot be loaded due to missing permissions');
      if (m[2] === 'insights') return j({ data: insights.get(`${m[1]}:${u.searchParams.get('level')}`) ?? [] });
      const f = u.searchParams.get('filtering'); const name = f ? JSON.parse(f).find((x: any) => x.field === 'name')?.value : null;
      const kids = [...objects.values()].filter((x) => (m![2] === 'adsets' ? x.type === 'adset' && x.parent === m![1]
        : x.type === 'ad' && (x.parent === m![1] || objects.get(x.parent)?.parent === m![1])) && (!name || x.name === name));
      return j({ data: kids.map(shape) });
    }
    m = /^(\d+)$/.exec(path);
    if (m) {
      const l = leads.get(m[1]);
      if (l) return pageHolder(tok) === l.page || (me && me.pageAdmin.includes(l.page)) ? j(l) : err(10, 'Permission');
      const o = objects.get(m[1]);
      if (!o || !canAccount(tok, o.account)) return err(100, 'Unsupported get request. Object does not exist or cannot be loaded due to missing permissions');
      if (method === 'POST') {
        posts.push({ path, params, token: tok });
        Object.assign(o, params, { updated_time: new Date(Date.now() + seq++).toISOString() });
        if (params.status) o.effective_status = params.status;
        return j({ success: true });
      }
      return j(shape(o));
    }
    return err(100, `unexpected ${method} ${path}`);
  }) as typeof fetch;
});
const shape = (o: any) => ({ ...o, account_id: o.account, adset_id: o.type === 'ad' ? o.parent : undefined, daily_budget: o.daily_budget, targeting: o.targeting ? JSON.parse(o.targeting) : undefined });

// ------------------------------------------------------------------ R2 fake (creative images live in R2, never in PostgreSQL)
const r2 = new Map<string, { data: Uint8Array; type: string; sha: string }>();
const r2Fetch = (async (url: string, init: RequestInit) => {
  const key = new URL(url).pathname; const h = init.headers as Record<string, string>;
  if (init.method === 'PUT') { r2.set(key, { data: new Uint8Array(init.body as Uint8Array), type: h['content-type'], sha: h['x-amz-meta-sha256'] }); return new Response(null, { status: 200, headers: { etag: '"e"' } }); }
  const o = r2.get(key); if (!o) return new Response(null, { status: 404 });
  if (init.method === 'HEAD') return new Response(null, { status: 200, headers: { 'content-length': String(o.data.length), 'content-type': o.type, 'x-amz-meta-sha256': o.sha } });
  return new Response(o.data as unknown as BodyInit, { status: 200, headers: { 'content-type': o.type } });
}) as unknown as typeof fetch;

// ------------------------------------------------------------------ the two companies
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
const PASS = 'Start#2026x';
const A: any = {}; const B: any = {};
let project = ''; let project2 = '';
async function company(name: string, phone: string) {
  const id = (await h.call(c.t.owner, 'POST', '/marketing-companies', { name, kind: 'commission', defaultPct: 1 })).body.company.id;
  assert.equal((await h.call(c.t.owner, 'PATCH', `/leads/partners/${id}/login`, { phone, password: PASS })).status, 200);
  await h.db.query(`UPDATE marketing_companies SET must_change_password = false, device_lock = false WHERE id = $1`, [id]);
  const lg = await h.call(null, 'POST', '/auth/login', { identifier: phone, password: PASS, deviceId: `agency-${phone}-0000` });
  assert.equal(lg.status, 200, JSON.stringify(lg.body));
  return { id, t: lg.body.token as string };
}
async function member(co: string, role: 'manager' | 'media_buyer', phone: string) {
  const u = await h.call(c.t.owner, 'POST', `/marketing-companies/${co}/users`, { name: `${role} ${phone.slice(-3)}`, role, phone, password: PASS });
  assert.equal(u.status, 200, JSON.stringify(u.body));
  await h.db.query(`UPDATE marketing_company_users SET must_change_password = false WHERE id = $1`, [u.body.user.id]);
  const lg = await h.call(null, 'POST', '/auth/login', { identifier: phone, password: PASS, deviceId: `agency-${phone}-0000` });
  assert.equal(lg.status, 200, JSON.stringify(lg.body));
  return { id: u.body.user.id as string, t: lg.body.token as string };
}
const call = (t: string, method: string, path: string, body?: unknown) => h.call(t, method, path, body);

before(async () => {
  h = await harness('2026-12-12T10:00:00Z'); c = await cast(h);
  await migrate(h.db); await regrantAppRole(h);   // the releases the template leaves out (091 R2 among them)
  setFileStorageForTests(new R2Client({ accountId: 'a'.repeat(32), accessKeyId: 'AKID', secretAccessKey: 'SECRET', bucket: 'valunivo-files', jurisdiction: 'eu' }, r2Fetch));
  await h.db.query(`UPDATE employees SET position_key = 'admin_officer' WHERE id = $1`, [c.ids.acc]);
  Object.assign(A, await company('وكالة أ', '01200000301'));
  Object.assign(B, await company('وكالة ب', '01200000402'));
  A.mgr = await member(A.id, 'manager', '01200000311');
  A.buyer = await member(A.id, 'media_buyer', '01200000322');
  B.mgr = await member(B.id, 'manager', '01200000411');
  project = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'مشروع النيل', ownerName: 'أ. سامي', ownerPhone: '0100' })).body.project.id;
  project2 = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'مشروع الساحل', ownerName: 'أ. سامي', ownerPhone: '0100' })).body.project.id;
  // A's identity: its own business 7001 (owned 3001, a client's 3002, a pending 3003), the client's page 5001 (+ Instagram 6001)
  ids[TA] = { userId: '81001', granted: ALL, valid: true, businesses: ['7001'], owned: ['3001'], client: ['3002'], pending: ['3003'],
    ownedPages: [], clientPages: ['5001'], personalAccounts: [], pageAdmin: ['5001'], expiresAt: 1_900_000_000 };
  // B's identity: its own 3101 — and it is also granted A's 3001 (an ad account is ONE company's) and the same client page 5001
  ids[TB] = { userId: '82002', granted: ALL, valid: true, businesses: ['7002'], owned: ['3101'], client: ['3001'], pending: [],
    ownedPages: [], clientPages: ['5001'], personalAccounts: [], pageAdmin: ['5001'], expiresAt: 1_900_000_000 };
});
after(async () => {
  globalThis.fetch = realFetch; setFileStorageForTests(undefined);
  for (const k of KEYS) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; }
  await h.close();
});

async function connect(t: string, code: string, token: string) {
  const s = await call(t, 'POST', '/partner/meta-ads/connection/start', {});
  assert.equal(s.status, 200, JSON.stringify(s.body));
  const state = new URL(s.body.url).searchParams.get('state')!;
  codes.set(code, token);
  return { state, r: await h.call(null, 'GET', `/public/meta/oauth/callback?code=${code}&state=${encodeURIComponent(state)}`) };
}
const conn = async (co: string) => (await h.db.query(`SELECT * FROM meta_connections WHERE company_id = $1`, [co])).rows[0];
const assetId = async (co: string, kind: string, ext: string) => (await h.db.query(`SELECT id FROM meta_assets WHERE company_id = $1 AND kind = $2 AND external_id = $3`, [co, kind, ext])).rows[0]?.id;

// ================================================================== connection
test('OAuth: only who may manage the connection starts it; the state is single-use and bound to the company', async () => {
  assert.equal((await call(A.buyer.t, 'POST', '/partner/meta-ads/connection/start', {})).status, 403, 'a media buyer does not connect Meta');
  assert.equal((await call(c.t.acc, 'POST', '/partner/meta-ads/connection/start', {})).status, 401, 'an employee token is not a company');
  // a declined dialog keeps nothing
  const s0 = await call(A.mgr.t, 'POST', '/partner/meta-ads/connection/start', {});
  const st0 = new URL(s0.body.url).searchParams.get('state')!;
  assert.match(s0.body.url, /^https:\/\/www\.facebook\.com\/v\d+\.0\/dialog\/oauth/);
  assert.ok(!s0.body.url.includes(SECRET), 'never the app secret');
  const d = await h.call(null, 'GET', `/public/meta/oauth/callback?error=access_denied&error_reason=user_denied&state=${encodeURIComponent(st0)}`);
  assert.equal(d.status, 400); assert.equal(await conn(A.id), undefined);
  // a tampered state (another company's id spliced into A's payload) is refused by its signature
  const s1 = await call(A.mgr.t, 'POST', '/partner/meta-ads/connection/start', {});
  const st1 = new URL(s1.body.url).searchParams.get('state')!;
  const [payload, sig] = st1.split('.');
  const forged = Buffer.from(Buffer.from(payload, 'base64url').toString().replace(A.id, B.id)).toString('base64url');
  codes.set('CODE-FORGED-0001', TA);
  assert.equal((await h.call(null, 'GET', `/public/meta/oauth/callback?code=CODE-FORGED-0001&state=${encodeURIComponent(`${forged}.${sig}`)}`)).status, 400);
  assert.equal(await conn(B.id), undefined, 'nothing reaches company B');
  // missing a required permission: not kept
  ids[TA].granted = ALL.filter((p) => p !== 'ads_management');
  const inc = await connect(A.mgr.t, 'CODE-A-INCOMPLETE-1', TA);
  assert.equal(inc.r.status, 400); assert.equal(await conn(A.id), undefined);
  ids[TA].granted = ALL;
  // success: sealed token on A's own connection, assets discovered; the same state again is refused (single use)
  const okA = await connect(A.mgr.t, 'CODE-A-0000000001', TA);
  assert.equal(okA.r.status, 200, okA.r.raw.toString());
  const ca = await conn(A.id);
  assert.equal(ca.status, 'active'); assert.match(ca.access_token, /^enc:v1:/, 'sealed at rest'); assert.ok(!ca.access_token.includes(TA));
  codes.set('CODE-A-REPLAY-0001', TA);
  assert.equal((await h.call(null, 'GET', `/public/meta/oauth/callback?code=CODE-A-REPLAY-0001&state=${encodeURIComponent(okA.state)}`)).status, 400, 'replay');
  const okB = await connect(B.mgr.t, 'CODE-B-0000000001', TB);
  assert.equal(okB.r.status, 200);
  // the office's connection is untouched by either company
  assert.equal((await h.db.query(`SELECT access_token FROM integrations WHERE source = 'meta'`)).rows[0]?.access_token ?? null, null);
  // the status answer carries no token, and B sees only B
  const st = await call(A.buyer.t, 'GET', '/partner/meta-ads/connection');
  assert.equal(st.status, 200); assert.equal(st.body.connected, true); assert.deepEqual(st.body.missingRequired, []);
  assert.ok(!JSON.stringify(st.body).includes(TA) && !JSON.stringify(st.body).includes('enc:v1'));
  assert.equal(st.body.can['campaign.publish'], false, 'the buyer\'s own abilities');
});

test('discovery: owned / agency / pending assets as Meta reports them; an ad account is ONE company\'s; pages may be shared', async () => {
  const a = await call(A.mgr.t, 'GET', '/partner/meta-ads/assets');
  const acc = (x: string) => a.body.assets.find((y: any) => y.externalId === x);
  assert.equal(acc('3001').access, 'OWNED'); assert.equal(acc('3002').access, 'AGENCY_ACCESS'); assert.equal(acc('3003').access, 'PENDING');
  assert.equal(acc('5001').access, 'AGENCY_ACCESS', 'the client\'s page through partner access');
  assert.equal(acc('6001').kind, 'instagram');
  assert.equal(acc('3003').usable, false);
  const b = await call(B.mgr.t, 'GET', '/partner/meta-ads/assets');
  const bacc = (x: string) => b.body.assets.find((y: any) => y.externalId === x);
  assert.equal(bacc('3001').access, 'UNAVAILABLE', 'A\'s ad account, claimed by A first');
  assert.equal(bacc('3101').access, 'OWNED');
  assert.equal(bacc('5001').access, 'AGENCY_ACCESS', 'the same client page may serve two agencies');
  assert.ok(!b.body.assets.some((x: any) => x.externalId === '3002'), 'never another company\'s asset list');
  assert.ok(!JSON.stringify(a.body).includes('PAGE-5001'), 'page tokens never leave the server');
});

test('project assets: only the company\'s own usable assets; the page is subscribed to leadgen with its page token', async () => {
  const mine = [await assetId(A.id, 'ad_account', '3001'), await assetId(A.id, 'page', '5001'), await assetId(A.id, 'instagram', '6001')];
  assert.equal((await call(A.buyer.t, 'PUT', `/partner/meta-ads/projects/${project}/assets`, { assetIds: mine })).status, 403, 'a buyer does not assign');
  assert.equal((await call(A.mgr.t, 'PUT', `/partner/meta-ads/projects/${project}/assets`, { assetIds: [await assetId(A.id, 'ad_account', '3003')] })).status, 400, 'pending');
  assert.equal((await call(B.mgr.t, 'PUT', `/partner/meta-ads/projects/${project}/assets`, { assetIds: [mine[0]] })).status, 400, 'B cannot use A\'s asset');
  assert.equal((await call(B.mgr.t, 'PUT', `/partner/meta-ads/projects/${project}/assets`, { assetIds: [await assetId(B.id, 'ad_account', '3001')] })).status, 400, 'claimed elsewhere');
  const r = await call(A.mgr.t, 'PUT', `/partner/meta-ads/projects/${project}/assets`, { assetIds: mine });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.subscribed.map((x: any) => x.ok), [true]);
  assert.ok(posts.length === 0, 'subscribing is not an advertising write');
  const p = await call(A.buyer.t, 'GET', '/partner/meta-ads/projects');
  assert.equal(p.body.projects.find((x: any) => x.id === project).assets.length, 3);
  assert.equal((await call(B.mgr.t, 'GET', '/partner/meta-ads/projects')).body.projects.find((x: any) => x.id === project).assets.length, 0, 'B sees none of A\'s links');
});

// ================================================================== import
test('import: existing Meta campaigns come in once with their ad sets and ads; never re-created; another company\'s are skipped', async () => {
  // campaigns made directly in Ads Manager on A's account
  objects.set('41001', { type: 'campaign', id: '41001', account: '3001', name: 'Ads Manager — Nile', objective: 'OUTCOME_LEADS', status: 'ACTIVE', effective_status: 'ACTIVE',
    daily_budget: '50000', updated_time: '2026-12-01T00:00:00+0000', special_ad_categories: ['HOUSING'] });
  objects.set('42001', { type: 'adset', id: '42001', account: '3001', parent: '41001', name: 'Cairo 25+', status: 'ACTIVE', effective_status: 'ACTIVE', optimization_goal: 'LEAD_GENERATION', targeting: '{"geo_locations":{"countries":["EG"]}}' });
  objects.set('43001', { type: 'ad', id: '43001', account: '3001', parent: '42001', name: 'Ad 1', status: 'ACTIVE', effective_status: 'ACTIVE' });
  const acct = await assetId(A.id, 'ad_account', '3001');
  const remote = await call(A.buyer.t, 'GET', `/partner/meta-ads/accounts/${acct}/remote-campaigns`);
  assert.equal(remote.status, 200, JSON.stringify(remote.body));
  assert.equal(remote.body.campaigns.find((x: any) => x.metaCampaignId === '41001').state, 'new');
  assert.equal((await call(B.mgr.t, 'GET', `/partner/meta-ads/accounts/${acct}/remote-campaigns`)).status, 400, 'B cannot list through A\'s account');
  const lc = await call(A.mgr.t, 'POST', '/partner/campaigns', { name: 'حملة النيل (CRM)', projectId: project });
  assert.equal(lc.status, 201, JSON.stringify(lc.body));
  A.leadCampaign = lc.body.campaign.id;
  const before = posts.length;
  const r = await call(A.buyer.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, projectId: project, leadCampaignId: A.leadCampaign });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.imported, 1); assert.equal(r.body.adSets, 1); assert.equal(r.body.ads, 1);
  assert.equal(posts.length, before, 'importing writes nothing to Meta');
  const again = await call(A.buyer.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct });
  assert.deepEqual([again.body.imported, again.body.unchanged], [0, 1], 'incremental: unchanged on Meta → not re-read');
  const row = (await h.db.query(`SELECT * FROM meta_ad_campaigns WHERE meta_campaign_id = '41001'`)).rows[0];
  assert.equal(row.origin, 'imported'); assert.equal(row.lifecycle, 'ACTIVE'); assert.equal(row.company_id, A.id);
  assert.deepEqual((await h.db.query(`SELECT meta_campaign_ids FROM lead_campaigns WHERE id = $1`, [A.leadCampaign])).rows[0].meta_campaign_ids, ['41001'], 'its leads go to the CRM campaign');
  A.imported = row.id;
  // the same Meta campaign seen by another company's identity (B is granted 3001 by Meta) is not B's to import
  const bAcct = await assetId(B.id, 'ad_account', '3001');
  assert.equal((await call(B.mgr.t, 'POST', '/partner/meta-ads/import', { adAccountId: bAcct })).status, 400, 'the account is unavailable to B');
  await h.db.query(`UPDATE meta_assets SET access = 'AGENCY_ACCESS' WHERE id = $1`, [bAcct]).catch(() => undefined);   // the claim index refuses even a direct write
  assert.equal((await h.db.query(`SELECT access FROM meta_assets WHERE id = $1`, [bAcct])).rows[0].access, 'UNAVAILABLE');
  // the publish route never re-creates an imported campaign
  assert.equal((await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.imported}/publish`, {})).status, 409);
});

// ================================================================== build → approve → publish
const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(300, 7)]);
async function draft(t: string, extra: Record<string, unknown> = {}) {
  return call(t, 'POST', '/partner/meta-ads/campaigns', {
    adAccountId: await assetId(A.id, 'ad_account', '3001'), pageId: await assetId(A.id, 'page', '5001'), instagramId: await assetId(A.id, 'instagram', '6001'),
    projectId: project, leadCampaignId: A.leadCampaign,
    campaign: { name: 'Nile Winter Leads', objective: 'LEAD_GENERATION', specialAdCategories: ['HOUSING'], startAfterPublish: true },
    adSets: [{ name: 'Greater Cairo', dailyBudget: 30000, targeting: { geo_locations: { countries: ['EG'] } }, ads: [
      { name: 'Ad Winter 1', creative: { name: 'Creative Winter 1', message: 'شقق على النيل', headline: 'احجز الآن', callToAction: 'SIGN_UP', leadFormId: '88001' } }] }],
    ...extra,
  });
}

test('builder: a DRAFT validated against the objective and the company\'s own assets; nothing on Meta yet', async () => {
  const before = posts.length;
  const bad = await draft(A.buyer.t, { campaign: { name: 'x', objective: 'OUTCOME_LEADS', specialAdCategories: ['HOUSING'] },
    adSets: [{ name: 's', dailyBudget: 30000, targeting: { geo_locations: { countries: ['EG'] }, genders: [2] }, ads: [{ name: 'a', creative: { name: 'c', message: 'm', leadFormId: '1234' } }] }] });
  assert.equal(bad.status, 400); assert.match(String(bad.body.error.details.field), /genders/, JSON.stringify(bad.body));
  assert.equal((await draft(A.buyer.t, { projectId: project2 })).status, 400, 'assets not assigned to that project');
  assert.equal((await draft(B.mgr.t)).status, 400, 'B cannot build on A\'s assets');
  const d = await draft(A.buyer.t);
  assert.equal(d.status, 201, JSON.stringify(d.body));
  assert.equal(d.body.campaign.lifecycle, 'DRAFT'); assert.equal(d.body.campaign.objective, 'OUTCOME_LEADS');
  assert.equal(posts.length, before, 'nothing is sent to Meta for a draft');
  A.draft = d.body.campaign.id;
  const detail = await call(A.buyer.t, 'GET', `/partner/meta-ads/campaigns/${A.draft}`);
  A.creative = detail.body.adSets[0].ads[0].creative.id;
  assert.equal((await call(B.mgr.t, 'GET', `/partner/meta-ads/campaigns/${A.draft}`)).status, 404, 'another company\'s campaign is «not found»');
});

test('creative image: kept in R2 (metadata only in PostgreSQL); another company cannot touch it', async () => {
  assert.equal((await call(B.mgr.t, 'PUT', `/partner/meta-ads/creatives/${A.creative}/image`, { name: 'x.png', mime: 'image/png', data: png.toString('base64') })).status, 404);
  assert.equal((await call(A.buyer.t, 'PUT', `/partner/meta-ads/creatives/${A.creative}/image`, { name: 'x.png', mime: 'image/png', data: Buffer.from('not a png at all, just text padding padding padding padding padding padding padding padding padding padding').toString('base64') })).status, 400);
  const r = await call(A.buyer.t, 'PUT', `/partner/meta-ads/creatives/${A.creative}/image`, { name: 'winter.png', mime: 'image/png', data: png.toString('base64') });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const cr = (await h.db.query(`SELECT * FROM meta_ad_creatives WHERE id = $1`, [A.creative])).rows[0];
  assert.equal(cr.image_size_bytes, png.length); assert.match(cr.image_sha256, /^[0-9a-f]{64}$/); assert.ok(cr.image_file_id);
  assert.equal(r2.size, 1, 'the bytes are in R2');
  const binary = (await h.db.query(`SELECT count(*)::int n FROM information_schema.columns WHERE table_name LIKE 'meta\\_%' AND data_type = 'bytea'`)).rows[0].n;
  assert.equal(binary, 0, 'no meta_* table can hold file contents');
});

test('approval: the buyer submits, a different person approves; the buyer cannot publish; nothing published before approval', async () => {
  assert.equal((await call(A.buyer.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/publish`, {})).status, 403);
  assert.equal((await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/publish`, {})).status, 409, 'a draft is not publishable');
  const s = await call(A.buyer.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/submit`, {});
  assert.equal(s.status, 200, JSON.stringify(s.body)); assert.equal(s.body.lifecycle, 'PENDING_APPROVAL');
  assert.equal((await call(A.buyer.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/approve`, {})).status, 403);
  assert.equal((await call(B.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/approve`, {})).status, 404);
  assert.equal((await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/reject`, {})).status, 400, 'a rejection needs its reason');
  const ap = await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/approve`, { note: 'تمام' });
  assert.equal(ap.status, 200); assert.equal(ap.body.lifecycle, 'APPROVED');
});

test('publishing: a lost answer is retried without duplicates; ACTIVE only after Meta confirmed everything', async () => {
  // Meta creates the ad set but the answer is lost: ERROR, with the diagnostic; the campaign id is kept
  loseAnswerOnce = /^act_3001\/adsets$/;
  const p1 = await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/publish`, {});
  assert.equal(p1.status, 502, JSON.stringify(p1.body));
  assert.equal(p1.body.campaign.lifecycle, 'ERROR'); assert.ok(p1.body.campaign.metaCampaignId, 'the campaign Meta confirmed is kept');
  assert.ok(p1.body.campaign.lastError?.message);
  const count = (type: string) => [...objects.values()].filter((o) => o.type === type && o.name && /Winter|Greater Cairo|Nile Winter/.test(o.name)).length;
  assert.deepEqual([count('campaign'), count('adset')], [1, 1]);
  // the retry finds the ad set Meta already made (by its exact name) and continues
  const p2 = await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/publish`, {});
  assert.equal(p2.status, 200, JSON.stringify(p2.body));
  assert.equal(p2.body.lifecycle, 'ACTIVE');
  assert.deepEqual([count('campaign'), count('adset'), count('creative'), count('ad')], [1, 1, 1, 1], 'nothing twice');
  const camp = posts.find((x) => x.path === 'act_3001/campaigns')!;
  assert.equal(camp.params.status, 'PAUSED', 'created paused'); assert.equal(camp.params.objective, 'OUTCOME_LEADS');
  assert.equal(camp.params.special_ad_categories, '["HOUSING"]'); assert.equal(camp.token, TA, 'A\'s own token — never the office\'s');
  const cr = posts.find((x) => x.path === 'act_3001/adcreatives')!;
  const spec = JSON.parse(cr.params.object_story_spec);
  assert.deepEqual([spec.page_id, spec.instagram_user_id, spec.link_data.image_hash, spec.link_data.call_to_action.value.lead_gen_form_id], ['5001', '6001', 'abc123def4567890', '88001']);
  assert.ok(posts.some((x) => x.path === 'act_3001/adimages'), 'the image went from R2 to Meta');
  const set = posts.filter((x) => x.path === 'act_3001/adsets').at(-1)!;
  assert.deepEqual(JSON.parse(set.params.promoted_object), { page_id: '5001' });
  // a second publish does nothing
  assert.equal((await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/publish`, {})).status, 409);
  const row = (await h.db.query(`SELECT * FROM meta_ad_campaigns WHERE id = $1`, [A.draft])).rows[0];
  A.metaCampaign = row.meta_campaign_id;
  assert.ok((await h.db.query(`SELECT meta_campaign_ids FROM lead_campaigns WHERE id = $1`, [A.leadCampaign])).rows[0].meta_campaign_ids.includes(A.metaCampaign));
  const audits = (await h.db.query(`SELECT action, after FROM audit_log WHERE action LIKE 'meta_agency.%'`)).rows;
  assert.ok(['meta_agency.connected', 'meta_agency.project_assets', 'meta_agency.campaign_approved', 'meta_agency.published', 'meta_agency.publish_failed']
    .every((a) => audits.some((x) => x.action === a)), 'sensitive actions are audited');
  assert.ok(!JSON.stringify(audits).includes('TOKEN_'), 'never a token in the audit log');
});

test('a publishing failure Meta reports is kept with Meta\'s explanation, and the campaign is never shown as published', async () => {
  const d = await draft(A.mgr.t, { campaign: { name: 'Budget Test', objective: 'OUTCOME_LEADS', specialAdCategories: ['HOUSING'] },
    adSets: [{ name: 'Low budget set', dailyBudget: 100, targeting: { geo_locations: { countries: ['EG'] } }, ads: [{ name: 'Low ad', creative: { name: 'Low creative', message: 'x', leadFormId: '88001' } }] }] });
  assert.equal(d.status, 201, JSON.stringify(d.body));
  await h.db.query(`UPDATE meta_ad_creatives SET image_hash = 'abc123def4567890' WHERE company_id = $1 AND name = 'Low creative'`, [A.id]);
  const s = await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${d.body.campaign.id}/submit`, {});
  assert.equal(s.body.lifecycle, 'APPROVED', 'a manager\'s own submission is approved under the policy');
  failOnce = { re: /^POST act_3001\/adsets$/, code: 100, message: 'Invalid parameter: daily budget too low' };
  const p = await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${d.body.campaign.id}/publish`, {});
  assert.equal(p.status, 502);
  assert.equal(p.body.campaign.lifecycle, 'ERROR'); assert.equal(p.body.campaign.lastError.code, 100);
  assert.match(p.body.campaign.lastError.message, /budget too low/);
  assert.equal(p.body.campaign.publishedAt, null);
});

test('live changes: pause (buyer), resume and budgets (manager) go to Meta first and are audited; another company cannot', async () => {
  const setId = (await h.db.query(`SELECT id FROM meta_ad_sets WHERE campaign_id = $1`, [A.draft])).rows[0].id;
  assert.equal((await call(B.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/status`, { status: 'PAUSED' })).status, 404);
  const pz = await call(A.buyer.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/status`, { status: 'PAUSED' });
  assert.equal(pz.status, 200, JSON.stringify(pz.body));
  assert.equal(objects.get(A.metaCampaign).status, 'PAUSED');
  assert.equal((await call(A.buyer.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/status`, { status: 'ACTIVE' })).status, 403, 'resuming spend is a manager\'s');
  assert.equal((await call(A.mgr.t, 'POST', `/partner/meta-ads/campaigns/${A.draft}/status`, { status: 'ACTIVE' })).status, 200);
  assert.equal((await call(A.buyer.t, 'PATCH', `/partner/meta-ads/adsets/${setId}/live`, { dailyBudget: 45000 })).status, 403);
  assert.equal((await call(B.mgr.t, 'PATCH', `/partner/meta-ads/adsets/${setId}/live`, { dailyBudget: 45000 })).status, 404);
  const b = await call(A.mgr.t, 'PATCH', `/partner/meta-ads/adsets/${setId}/live`, { dailyBudget: 45000 });
  assert.equal(b.status, 200, JSON.stringify(b.body));
  assert.equal(objects.get((await h.db.query(`SELECT meta_adset_id FROM meta_ad_sets WHERE id = $1`, [setId])).rows[0].meta_adset_id).daily_budget, '45000');
  const au = (await h.db.query(`SELECT before, after FROM audit_log WHERE action = 'meta_agency.budget_changed'`)).rows[0];
  assert.deepEqual([au.before.daily_budget, au.after.daily_budget], [30000, 45000]);
  // the «direct» policy lets the buyer change live budgets; only the company's own sign-in sets it
  assert.equal((await call(A.mgr.t, 'PATCH', '/partner/meta-ads/policy', { policy: 'direct' })).status, 403);
  assert.equal((await call(A.t, 'PATCH', '/partner/meta-ads/policy', { policy: 'direct' })).status, 200);
  assert.equal((await call(A.buyer.t, 'PATCH', `/partner/meta-ads/adsets/${setId}/live`, { dailyBudget: 46000 })).status, 200);
  assert.equal((await call(A.t, 'PATCH', '/partner/meta-ads/policy', { policy: 'approval_required' })).status, 200);
});

// ================================================================== leads, sync, insights
test('leads: a lead on the shared client page is attributed to the company whose campaign it is — once', async () => {
  const ad = (await h.db.query(`SELECT a.meta_ad_id, s.meta_adset_id FROM meta_ads a JOIN meta_ad_sets s ON s.id = a.ad_set_id WHERE s.campaign_id = $1`, [A.draft])).rows[0];
  leads.set('77001', { id: '77001', page: '5001', campaign_id: A.metaCampaign, adset_id: ad.meta_adset_id, ad_id: ad.meta_ad_id, form_id: '88001', created_time: '2026-12-12T09:30:00+0000',
    field_data: [{ name: 'full_name', values: ['عميل النيل'] }, { name: 'phone_number', values: ['01012345601'] }] });
  const hook = { object: 'page', entry: [{ id: '5001', changes: [{ field: 'leadgen', value: { leadgen_id: '77001', page_id: '5001' } }] }] };
  const w = await h.call(null, 'POST', '/public/hooks/meta', hook);
  assert.equal(w.status, 200, JSON.stringify(w.body)); assert.equal(w.body.added, 1);
  assert.equal((await h.call(null, 'POST', '/public/hooks/meta', hook)).body.added, 0, 'a duplicate delivery adds nothing');
  const l = (await h.db.query(`SELECT * FROM leads WHERE meta_lead_id = '77001'`)).rows[0];
  assert.deepEqual([l.attributed_company_id, l.campaign_id, l.meta_page_id, l.meta_campaign_id, l.meta_ad_id, l.meta_form_id, l.attribution_source],
    [A.id, A.leadCampaign, '5001', A.metaCampaign, ad.meta_ad_id, '88001', 'meta_webhook']);
  const projectOfLead = (await h.db.query(`SELECT project_id FROM leads WHERE id = $1`, [l.id])).rows[0].project_id;
  assert.equal(projectOfLead, project, 'the project of the CRM campaign');
  // A sees it on its own pages; B never does
  assert.ok((await call(A.buyer.t, 'GET', '/partner/leads')).body.leads.some((x: any) => x.id === l.id));
  assert.ok(!JSON.stringify((await call(B.mgr.t, 'GET', '/partner/leads')).body).includes(l.id));
  // the scheduled pull reads the same lead through A's ads with A's token: still once
  const run = await call(c.t.acc, 'POST', '/integrations/meta/agency-sync/run', {});
  assert.equal(run.status, 200, JSON.stringify(run.body));
  assert.equal(run.body.ran, true); assert.ok(Array.isArray(run.body.errors), 'the scheduler reads one list of errors');
  assert.ok(!JSON.stringify(run.body).includes('TOKEN_'), 'no token in the answer');
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM leads WHERE meta_lead_id = '77001'`)).rows[0].n, 1);
  assert.equal((await call(A.t, 'POST', '/integrations/meta/agency-sync/run', {})).status, 403, 'a company does not run everyone\'s sync');
});

test('insights: Meta-reported, CRM and calculated figures kept apart; unreported metrics stay null, never zero', async () => {
  const cid = A.metaCampaign;
  insights.set(`${cid}:campaign`, [
    { campaign_id: cid, date_start: '2026-12-10', date_stop: '2026-12-10', impressions: '1000', clicks: '50', spend: '200.00', reach: '800', account_currency: 'EGP' },
    { campaign_id: cid, date_start: '2026-12-11', date_stop: '2026-12-11', impressions: '3000', clicks: '150', spend: '400.00', reach: '2000', account_currency: 'EGP',
      actions: [{ action_type: 'lead', value: '6' }] },
  ]);
  await h.db.query(`UPDATE meta_connections SET sync_claimed_at = NULL`);
  const s = await call(A.mgr.t, 'POST', '/partner/meta-ads/sync', {});
  assert.equal(s.status, 200, JSON.stringify(s.body)); assert.ok(s.body.insightsStored >= 2, JSON.stringify(s.body));
  const r = await call(A.buyer.t, 'GET', `/partner/meta-ads/reports?from=2026-12-01&to=2026-12-12&campaignId=${A.draft}`);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const row = r.body.rows.find((x: any) => x.metaObjectId === cid);
  assert.deepEqual([row.meta.spend, row.meta.impressions, row.meta.clicks, row.meta.leads, row.meta.reach], [600, 4000, 200, 6, null], 'reach is not summed over days');
  assert.equal(row.crm.leads, 1);
  assert.deepEqual([row.calculated.ctr, row.calculated.cpc, row.calculated.costPerMetaLead, row.calculated.costPerCrmLead], [5, 3, 100, 600]);
  const imported = (await call(A.buyer.t, 'GET', `/partner/meta-ads/reports?campaignId=${A.imported}`)).body.rows.find((x: any) => x.metaObjectId === '41001');
  assert.deepEqual([imported.meta.spend, imported.meta.leads, imported.calculated.cpc], [null, null, null], 'no data is not zero');
  const b = await call(B.mgr.t, 'GET', `/partner/meta-ads/reports?campaignId=${A.draft}`);
  assert.deepEqual(b.body.rows, [], 'B gets nothing of A\'s campaign');
});

test('isolation: company B cannot read or change any of company A\'s connections, assets, campaigns, jobs or leads', async () => {
  const set = (await h.db.query(`SELECT id FROM meta_ad_sets WHERE campaign_id = $1`, [A.draft])).rows[0].id;
  for (const [m, p, body] of [
    ['GET', `/partner/meta-ads/campaigns/${A.draft}`], ['PUT', `/partner/meta-ads/campaigns/${A.draft}`, {}], ['POST', `/partner/meta-ads/campaigns/${A.draft}/submit`, {}],
    ['POST', `/partner/meta-ads/campaigns/${A.draft}/reject`, { note: 'no no no' }], ['POST', `/partner/meta-ads/campaigns/${A.imported}/status`, { status: 'PAUSED' }],
    ['PATCH', `/partner/meta-ads/campaigns/${A.draft}/live`, { name: 'stolen' }], ['PATCH', `/partner/meta-ads/campaigns/${A.draft}/link`, { projectId: project }],
    ['POST', `/partner/meta-ads/ads/${(await h.db.query(`SELECT id FROM meta_ads WHERE ad_set_id = $1`, [set])).rows[0].id}/status`, { status: 'PAUSED' }],
  ] as [string, string, unknown][]) {
    const r = await call(B.mgr.t, m, p, body);
    assert.ok([400, 404].includes(r.status), `${m} ${p} → ${r.status}`);
  }
  const list = await call(B.mgr.t, 'GET', '/partner/meta-ads/campaigns');
  assert.ok(list.body.campaigns.every((x: any) => x.id !== A.draft && x.id !== A.imported));
  const jobs = await call(B.mgr.t, 'GET', '/partner/meta-ads/jobs');
  const aJobs = (await h.db.query(`SELECT id FROM meta_sync_jobs WHERE company_id = $1`, [A.id])).rows.map((x) => x.id);
  assert.ok(aJobs.length && jobs.body.jobs.every((j: any) => !aJobs.includes(j.id)));
  const cb = await call(B.mgr.t, 'GET', '/partner/meta-ads/connection');
  assert.ok(!JSON.stringify(cb.body).includes(A.id));
  // a company id in the body is never honoured: the session decides
  const d = await call(B.mgr.t, 'POST', '/partner/meta-ads/campaigns', { companyId: A.id, adAccountId: await assetId(A.id, 'ad_account', '3001') });
  assert.equal(d.status, 400);
  // employees and anonymous callers are not companies
  assert.equal((await call(c.t.e1, 'GET', '/partner/meta-ads/campaigns')).status, 401);
  assert.equal((await h.call(null, 'GET', '/partner/meta-ads/campaigns')).status, 401);
});

test('sync: a campaign removed from the company\'s reach is marked «lost», never deleted; history stays', async () => {
  ids[TA].client = [];   // the client took 3002 back
  const d = await call(A.mgr.t, 'POST', '/partner/meta-ads/discover', {});
  assert.equal(d.status, 200, JSON.stringify(d.body)); assert.equal(d.body.revoked, 1);
  assert.equal((await h.db.query(`SELECT access FROM meta_assets WHERE company_id = $1 AND external_id = '3002'`, [A.id])).rows[0].access, 'REVOKED');
  // the Ads Manager campaign is deleted on Meta → access lost on the next sync
  objects.delete('41001');
  await h.db.query(`UPDATE meta_connections SET sync_claimed_at = NULL`);
  const s = await call(A.mgr.t, 'POST', '/partner/meta-ads/sync', {});
  assert.equal(s.status, 200);
  const row = (await h.db.query(`SELECT external_access, lifecycle FROM meta_ad_campaigns WHERE id = $1`, [A.imported])).rows[0];
  assert.equal(row.external_access, 'lost');
  // a rate-limited discovery changes nothing and says so
  failOnce = { re: /^GET me\/businesses$/, code: 17, message: 'User request limit reached' };
  assert.equal((await call(A.mgr.t, 'POST', '/partner/meta-ads/discover', {})).status, 429);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_assets WHERE company_id = $1 AND access = 'REVOKED'`, [A.id])).rows[0].n, 1);
});

test('token lifecycle: an expired token stops use; a revoked one is cleared; reconnecting restores the same connection', async () => {
  await h.db.query(`UPDATE meta_connections SET token_expires_at = '2026-12-01T00:00:00Z' WHERE company_id = $1`, [B.id]);
  assert.equal((await call(B.mgr.t, 'POST', '/partner/meta-ads/sync', {})).status, 409);
  assert.equal((await conn(B.id)).status, 'expired');
  const re = await connect(B.mgr.t, 'CODE-B-RECONNECT-1', TB);
  assert.equal(re.r.status, 200);
  const cb = await conn(B.id);
  assert.equal(cb.status, 'active');
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_connections WHERE company_id = $1`, [B.id])).rows[0].n, 1, 'one connection per company');
  ids[TB].valid = false;   // the person removed the app's access on Facebook
  const ck = await call(B.mgr.t, 'POST', '/partner/meta-ads/connection/check', {});
  assert.equal(ck.status, 200); assert.equal(ck.body.status, 'revoked');
  assert.equal((await conn(B.id)).access_token, null);
  ids[TB].valid = true;
});

test('deauthorization and data deletion: only the connections of that Meta person stop; the other company is untouched', async () => {
  const signed = (userId: string) => {
    const payload = Buffer.from(JSON.stringify({ algorithm: 'HMAC-SHA256', user_id: userId, issued_at: 1_765_000_000 })).toString('base64url');
    return `${createHmac('sha256', SECRET).update(payload).digest('base64url')}.${payload}`;
  };
  await connect(B.mgr.t, 'CODE-B-RECONNECT-2', TB);
  assert.equal((await conn(B.id)).status, 'active');
  const r = await h.call(null, 'POST', '/public/meta/deauthorize', { signed_request: signed('82002') });
  assert.equal(r.status, 200, JSON.stringify(r.body)); assert.equal(r.body.matched, true);
  assert.equal((await conn(B.id)).status, 'revoked'); assert.equal((await conn(B.id)).access_token, null);
  assert.equal((await conn(A.id)).status, 'active', 'A keeps working');
  const pageTokensB = (await h.db.query(`SELECT count(*)::int n FROM meta_assets WHERE company_id = $1 AND page_token IS NOT NULL`, [B.id])).rows[0].n;
  assert.equal(pageTokensB, 0);
  const del = await h.call(null, 'POST', '/public/meta/data-deletion', { signed_request: signed('81001') });
  assert.equal(del.status, 200);
  assert.equal((await conn(A.id)).status, 'revoked', 'A\'s person asked for deletion');
  // the leads and campaigns stay (they are the company's business records); only the tokens are gone
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM leads WHERE attributed_company_id = $1`, [A.id])).rows[0].n, 1);
  assert.ok((await h.db.query(`SELECT count(*)::int n FROM meta_ad_campaigns WHERE company_id = $1`, [A.id])).rows[0].n >= 2);
});

test('office: a read-only view per company (no token) and the reconciliation report flags what needs review', async () => {
  const v = await call(c.t.acc, 'GET', `/marketing-companies/${A.id}/meta`);
  assert.equal(v.status, 200, JSON.stringify(v.body));
  assert.equal(v.body.connection.status, 'revoked'); assert.ok(!JSON.stringify(v.body).includes('enc:v1'));
  assert.equal((await call(c.t.e1, 'GET', `/marketing-companies/${A.id}/meta`)).status, 403);
  // a legacy office campaign whose Meta campaign is now managed by company A: flagged, not reassigned
  const ch = (await h.call(c.t.acc, 'GET', '/leads/meta')).body.channels[0].id;
  const office = await h.call(c.t.acc, 'POST', '/leads/campaigns', { name: 'حملة المكتب القديمة', channelId: ch, projectId: project });
  assert.equal(office.status, 201, JSON.stringify(office.body));
  await h.db.query(`UPDATE lead_campaigns SET meta_campaign_ids = '{55555}' WHERE id = $1`, [office.body.campaign.id]);
  const before = (await h.db.query(`SELECT marketing_company_id FROM lead_campaigns WHERE id = $1`, [office.body.campaign.id])).rows[0];
  const rec = await call(c.t.acc, 'GET', '/integrations/meta/reconciliation');
  assert.equal(rec.status, 200, JSON.stringify(rec.body));
  const legacy = rec.body.campaigns.find((x: any) => x.metaCampaignId === '55555');
  assert.deepEqual([legacy.state, legacy.oldOwner, legacy.newOwner, legacy.needsReview], ['office_legacy', 'office', null, false]);
  const mineA = rec.body.campaigns.find((x: any) => x.metaCampaignId === A.metaCampaign);
  assert.equal(mineA.state, 'consistent');
  assert.equal((await h.db.query(`SELECT marketing_company_id FROM lead_campaigns WHERE id = $1`, [office.body.campaign.id])).rows[0].marketing_company_id, before.marketing_company_id, 'read-only');
  assert.equal((await call(A.t, 'GET', '/integrations/meta/reconciliation')).status, 403);
});
