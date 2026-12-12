import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { harness, cast, regrantAppRole, type Harness } from './helpers.ts';
import { migrate } from '../src/migrate-core.ts';

/**
 * Review findings F-1 and F-2 (docs/MULTI_AGENCY_META_REVIEW.md), migration 123:
 *   F-1 — a company never removes or overwrites a CRM lead mapping of the office or of another company; a refused link is
 *         a reviewable conflict, nothing is changed, historical attribution stays;
 *   F-2 — an ad account is held by ONE company, decided by verified ownership (a Business Portfolio that owns it beats
 *         partner access) and, between equal ranks, by the earlier claim — under database locks, so simultaneous
 *         discoveries are decided, not failed; claims end on withdrawal (disconnect, deauthorization) or when Meta no
 *         longer grants access, never because a token expired or a request failed.
 * Meta is an in-memory FAKE (nothing reaches the network): these tests prove VALUNIVO's rules, not Meta's behaviour.
 */
const realFetch = globalThis.fetch;
const KEYS = ['SECRETS_KEY', 'META_APP_ID', 'META_APP_SECRET', 'META_OAUTH_REDIRECT_URI', 'META_APP_SECRETS'] as const;
const saved: Record<string, string | undefined> = {};
const APP = '1234567890'; const SECRET = 'app-secret-0123456789abcdef';
const ALL = ['pages_show_list', 'pages_read_engagement', 'pages_manage_metadata', 'pages_manage_ads', 'leads_retrieval', 'ads_management', 'business_management', 'ads_read'];

// ------------------------------------------------------------------ the fake Meta
interface Identity { userId: string; valid: boolean; businesses: string[]; owned: string[]; client: string[]; personal: string[]; expiresAt: number }
const ids: Record<string, Identity> = {};
const codes = new Map<string, string>();
const objects = new Map<string, any>();   // Meta campaigns / ad sets / ads: { type, id, account, parent, ...fields }
let failNext: RegExp | null = null;       // the next matching request fails the way a temporary Meta outage does
const can = (tok: string, acct: string) => { const i = ids[tok]; return !!i && i.valid && [...i.owned, ...i.client, ...i.personal].includes(acct); };
const tok = (n: string) => `TOKEN_${n}_long_lived_0123456789`;
const TA = tok('A'); const TB = tok('B'); const TC = tok('C');

before(() => {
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
    const t = u.searchParams.get('access_token') ?? '';
    const method = String(init?.method ?? 'GET');
    if (failNext && failNext.test(`${method} ${path}`)) { failNext = null; return err(2, 'An unexpected error has occurred. Please retry your request later.', 500); }
    if (path === 'oauth/access_token' && u.searchParams.get('code')) {
      const long = codes.get(u.searchParams.get('code')!);
      if (!long) return err(100, 'This authorization code has been used.');
      codes.delete(u.searchParams.get('code')!);
      return j({ access_token: `SHORT-${long}` });
    }
    if (path === 'oauth/access_token') return j({ access_token: String(u.searchParams.get('fb_exchange_token')).replace(/^SHORT-/, ''), expires_in: 5_184_000 });
    if (path === 'debug_token') {
      const i = ids[u.searchParams.get('input_token') ?? ''];
      return j({ data: i ? { is_valid: i.valid, app_id: APP, type: 'USER', user_id: i.userId, expires_at: i.expiresAt, scopes: ALL } : { is_valid: false } });
    }
    const me = ids[t];
    if (path === 'me/permissions' && method === 'DELETE') { if (me) me.valid = false; return j({ success: true }); }
    if (path === 'me/permissions' && me) return j({ data: ALL.map((p) => ({ permission: p, status: 'granted' })) });
    if (me && !me.valid) return err(190, 'Error validating access token');
    const acct = (a: string, owner?: string) => ({ account_id: a, id: `act_${a}`, name: `Ads ${a}`, currency: 'EGP', timezone_name: 'Africa/Cairo', account_status: 1,
      ...(owner ? { business: { id: owner } } : {}) });
    if (path === 'me/businesses' && me) return j({ data: me.businesses.map((b) => ({ id: b, name: `Biz ${b}`, verification_status: 'verified' })) });
    let m = /^(\d+)\/(owned_ad_accounts|client_ad_accounts|pending_client_ad_accounts|owned_pages|client_pages)$/.exec(path);
    if (m && me) {
      const first = me.businesses[0] === m[1];
      if (m[2] === 'owned_ad_accounts') return j({ data: first ? me.owned.map((a) => acct(a, m![1])) : [] });
      if (m[2] === 'client_ad_accounts') return j({ data: first ? me.client.map((a) => acct(a)) : [] });
      return j({ data: [] });
    }
    if (path === 'me/adaccounts' && me) return j({ data: me.personal.map((a) => acct(a)) });
    if (path === 'me/accounts' && me) return j({ data: [] });
    m = /^act_(\d+)\/campaigns$/.exec(path);
    if (m) {
      if (!can(t, m[1])) return err(10, 'Application does not have permission for this action');
      return j({ data: [...objects.values()].filter((o) => o.type === 'campaign' && o.account === m![1]) });
    }
    m = /^(\d+)\/(adsets|ads)$/.exec(path);
    if (m) {
      const o = objects.get(m[1]);
      if (!o || !can(t, o.account)) return err(100, 'Unsupported get request');
      return j({ data: [...objects.values()].filter((x) => (m![2] === 'adsets' ? x.type === 'adset' && x.parent === m![1]
        : x.type === 'ad' && objects.get(x.parent)?.parent === m![1])).map((x) => ({ ...x, adset_id: x.type === 'ad' ? x.parent : undefined })) });
    }
    m = /^(\d+)$/.exec(path);
    if (m) {
      const o = objects.get(m[1]);
      if (!o || !can(t, o.account)) return err(100, 'Unsupported get request');
      if (method === 'POST') { Object.assign(o, Object.fromEntries(new URLSearchParams(String(init.body)))); return j({ success: true }); }
      return j({ ...o, account_id: o.account });
    }
    return err(100, `unexpected ${method} ${path}`);
  }) as typeof fetch;
});

// ------------------------------------------------------------------ the companies (three agencies) and the office
let h: Harness; let c: Awaited<ReturnType<typeof cast>>;
const PASS = 'Start#2026x';
const A: any = {}; const B: any = {}; const C: any = {};
let project = ''; let channel = '';
async function company(name: string, phone: string) {
  const id = (await h.call(c.t.owner, 'POST', '/marketing-companies', { name, kind: 'commission', defaultPct: 1 })).body.company.id;
  assert.equal((await h.call(c.t.owner, 'PATCH', `/leads/partners/${id}/login`, { phone, password: PASS })).status, 200);
  await h.db.query(`UPDATE marketing_companies SET must_change_password = false, device_lock = false WHERE id = $1`, [id]);
  const lg = await h.call(null, 'POST', '/auth/login', { identifier: phone, password: PASS, deviceId: `agency-${phone}-0000` });
  assert.equal(lg.status, 200, JSON.stringify(lg.body));
  return { id, t: lg.body.token as string };
}
let codeSeq = 0;
async function connect(co: any, token: string) {
  const s = await h.call(co.t, 'POST', '/partner/meta-ads/connection/start', {});
  assert.equal(s.status, 200, JSON.stringify(s.body));
  const state = new URL(s.body.url).searchParams.get('state')!;
  const code = `CODE-OWN-${String(++codeSeq).padStart(8, '0')}`;
  codes.set(code, token);
  const r = await h.call(null, 'GET', `/public/meta/oauth/callback?code=${code}&state=${encodeURIComponent(state)}`);
  assert.equal(r.status, 200, r.raw?.toString());
}
const discover = async (co: any) => h.call(co.t, 'POST', '/partner/meta-ads/discover', {});
const asset = async (co: any, ext: string) => (await h.db.query(`SELECT * FROM meta_assets WHERE company_id = $1 AND kind = 'ad_account' AND external_id = $2`, [co.id, ext])).rows[0];
const holderOf = async (ext: string) => (await h.db.query(`SELECT company_id FROM meta_assets WHERE kind = 'ad_account' AND external_id = $1
    AND access IN ('OWNED', 'AGENCY_ACCESS')`, [ext])).rows.map((r) => r.company_id);
const conflicts = async (kind: string, ext: string) => (await h.db.query(`SELECT * FROM meta_ownership_conflicts WHERE kind = $1 AND external_id = $2 ORDER BY first_seen_at`, [kind, ext])).rows;
const mapping = async (lc: string) => (await h.db.query(`SELECT meta_campaign_ids FROM lead_campaigns WHERE id = $1`, [lc])).rows[0].meta_campaign_ids;
const lcFor = async (co: any, name: string) => {
  const r = await h.call(co.t, 'POST', '/partner/campaigns', { name, projectId: project });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.campaign.id as string;
};
const officeLc = async (name: string, metaIds: string[]) => {
  const r = await h.call(c.t.acc, 'POST', '/leads/campaigns', { name, channelId: channel, projectId: project });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  await h.db.query(`UPDATE lead_campaigns SET meta_campaign_ids = $2 WHERE id = $1`, [r.body.campaign.id, metaIds]);
  return r.body.campaign.id as string;
};
const metaCampaign = (id: string, account: string) => {
  objects.set(id, { type: 'campaign', id, account, name: `Campaign ${id}`, objective: 'OUTCOME_LEADS', status: 'ACTIVE', effective_status: 'ACTIVE',
    updated_time: '2026-12-01T00:00:00+0000' });
  objects.set(`${id}1`, { type: 'adset', id: `${id}1`, account, parent: id, name: `Set ${id}`, status: 'ACTIVE', effective_status: 'ACTIVE' });
  objects.set(`${id}2`, { type: 'ad', id: `${id}2`, account, parent: `${id}1`, name: `Ad ${id}`, status: 'ACTIVE', effective_status: 'ACTIVE' });
};
const signed = (userId: string) => {
  const payload = Buffer.from(JSON.stringify({ algorithm: 'HMAC-SHA256', user_id: userId, issued_at: 1_765_000_000 })).toString('base64url');
  return `${createHmac('sha256', SECRET).update(payload).digest('base64url')}.${payload}`;
};

before(async () => {
  h = await harness('2026-12-12T10:00:00Z'); c = await cast(h);
  await migrate(h.db); await regrantAppRole(h);
  Object.assign(A, await company('وكالة أ', '01200000501'));
  Object.assign(B, await company('وكالة ب', '01200000602'));
  Object.assign(C, await company('وكالة ج', '01200000703'));
  project = (await h.call(c.t.owner, 'POST', '/exclusive/projects', { name: 'مشروع الملكية', ownerName: 'أ. سامي', ownerPhone: '0100' })).body.project.id;
  await h.db.query(`UPDATE employees SET position_key = 'admin_officer' WHERE id = $1`, [c.ids.acc]);
  channel = (await h.db.query(`SELECT id FROM lead_channels WHERE active ORDER BY sort, name LIMIT 1`)).rows[0].id;
  // 3500: owned by B's portfolio 7502; A reaches it only through partner access.  3600: a client's account both A and C
  // reach through partner access.  3700: another client account both B and C reach.  3001: A's own.  3101: B's own.
  ids[TA] = { userId: '91001', valid: true, businesses: ['7501'], owned: ['3001'], client: ['3500', '3600'], personal: [], expiresAt: 1_900_000_000 };
  ids[TB] = { userId: '92002', valid: true, businesses: ['7502'], owned: ['3101', '3500'], client: ['3700'], personal: [], expiresAt: 1_900_000_000 };
  ids[TC] = { userId: '93003', valid: true, businesses: ['7503'], owned: [], client: ['3600', '3700'], personal: [], expiresAt: 1_900_000_000 };
});
after(async () => {
  globalThis.fetch = realFetch;
  for (const k of KEYS) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; }
  await h.close();
});

// ================================================================== F-2 — ad account ownership and claims
test('F-2 ownership is recorded apart from partner access; equal ranks: the earlier claim stays, the newcomer is a conflict', async () => {
  await connect(A, TA);
  const own = await asset(A, '3001'); const del = await asset(A, '3500');
  assert.deepEqual([own.access, own.ownership, own.owner_business_id], ['OWNED', 'business', '7501'], 'owned by A\'s own portfolio');
  assert.deepEqual([del.access, del.ownership], ['AGENCY_ACCESS', 'delegated'], 'partner access is never recorded as ownership');
  const shown = (await h.call(A.t, 'GET', '/partner/meta-ads/assets')).body.assets.find((x: any) => x.externalId === '3500');
  assert.deepEqual([shown.ownership, shown.releaseReason], ['delegated', null], 'the company sees how it holds each account');
  await connect(C, TC);
  assert.equal((await asset(C, '3600')).access, 'UNAVAILABLE', 'A and C both have partner access to 3600: A claimed first');
  assert.deepEqual(await holderOf('3600'), [A.id]);
  const x = await conflicts('ad_account_claim', '3600');
  assert.equal(x.length, 1); assert.deepEqual([x[0].claimant_company_id, x[0].holder_company_id, x[0].status], [C.id, A.id, 'open']);
  await discover(C);
  assert.equal((await conflicts('ad_account_claim', '3600')).length, 1, 'seen again: refreshed, not duplicated');
});

test('F-2 the verified owner displaces a delegated claim whatever the order; the displaced company keeps its history', async () => {
  // A (partner access, connected first) imported a campaign of 3500 and routes its leads to its CRM campaign
  metaCampaign('45001', '3500');
  A.lc3500 = await lcFor(A, 'حملة أ على 3500');
  const imp = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: (await asset(A, '3500')).id, leadCampaignId: A.lc3500 });
  assert.equal(imp.status, 200, JSON.stringify(imp.body)); assert.equal(imp.body.imported, 1);
  await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, campaign_id, meta_campaign_id, attributed_company_id, attribution_source, created_at)
      VALUES ('عميل قديم', '01011112222', '01011112222', $1, '45001', $2, 'meta_sync', now())`, [A.lc3500, A.id]);
  const leadsBefore = (await h.db.query(`SELECT id, attributed_company_id FROM leads WHERE meta_campaign_id = '45001'`)).rows;
  // B — whose portfolio OWNS 3500 — connects later
  await connect(B, TB);
  assert.deepEqual([(await asset(B, '3500')).access, (await asset(B, '3500')).ownership], ['OWNED', 'business']);
  const a = await asset(A, '3500');
  assert.deepEqual([a.access, a.release_reason], ['UNAVAILABLE', 'displaced_by_owner']); assert.ok(a.released_at);
  assert.deepEqual(await holderOf('3500'), [B.id]);
  const d = await conflicts('ad_account_displaced', '3500');
  assert.deepEqual([d.length, d[0].claimant_company_id, d[0].holder_company_id], [1, A.id, B.id]);
  // A's records, its lead mapping and the historical attribution are untouched; it simply cannot act on the account
  const rowA = (await h.db.query(`SELECT * FROM meta_ad_campaigns WHERE company_id = $1 AND meta_campaign_id = '45001'`, [A.id])).rows[0];
  assert.equal(rowA.external_access, 'lost'); assert.equal(rowA.superseded_at, null);
  assert.deepEqual(await mapping(A.lc3500), ['45001']);
  assert.deepEqual((await h.db.query(`SELECT id, attributed_company_id FROM leads WHERE meta_campaign_id = '45001'`)).rows, leadsBefore);
  const st = await h.call(A.t, 'POST', `/partner/meta-ads/campaigns/${rowA.id}/status`, { status: 'PAUSED' });
  assert.equal(st.status, 409); assert.equal(st.body.error?.details?.reason ?? st.body.details?.reason, 'account_not_held');
  assert.equal((await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: a.id })).status, 400, 'not A\'s to import any more');
  // A's rediscovery does not win it back (partner access < verified owner)
  await discover(A);
  assert.equal((await asset(A, '3500')).access, 'UNAVAILABLE');
  assert.deepEqual(await holderOf('3500'), [B.id]);
  // the claim index still refuses a second holder written directly
  await assert.rejects(h.db.query(`UPDATE meta_assets SET access = 'AGENCY_ACCESS' WHERE id = $1`, [a.id]));
});

test('F-2 imported campaigns follow the account\'s holder: the owner takes it over, the former record stays as history, leads are not moved', async () => {
  const bAcct = (await asset(B, '3500')).id;
  const r = await h.call(B.t, 'POST', '/partner/meta-ads/import', { adAccountId: bAcct });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual([r.body.imported, r.body.tookOver, r.body.adSets, r.body.ads], [1, 1, 1, 1]);
  const rows = (await h.db.query(`SELECT company_id, superseded_at, superseded_by, id FROM meta_ad_campaigns WHERE meta_campaign_id = '45001' ORDER BY created_at`)).rows;
  assert.equal(rows.length, 2, 'nothing deleted');
  assert.equal(rows[0].company_id, A.id); assert.ok(rows[0].superseded_at); assert.equal(rows[0].superseded_by, rows[1].id);
  assert.equal(rows[1].company_id, B.id); assert.equal(rows[1].superseded_at, null);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_ad_sets WHERE company_id = $1 AND meta_adset_id = '450011'`, [A.id])).rows[0].n, 1, 'A\'s ad sets kept');
  assert.deepEqual(await mapping(A.lc3500), ['45001'], 'routing is not moved by an import (F-1)');
  // B asks to route the leads to its own CRM campaign: refused (A's mapping stands) — a conflict for the office
  B.lc = await lcFor(B, 'حملة ب');
  const link = await h.call(B.t, 'PATCH', `/partner/meta-ads/campaigns/${rows[1].id}/link`, { leadCampaignId: B.lc });
  assert.equal(link.status, 409, JSON.stringify(link.body));
  assert.ok(!JSON.stringify(link.body).includes(A.id), 'the other company is never named to B');
  assert.deepEqual(await mapping(A.lc3500), ['45001']); assert.deepEqual(await mapping(B.lc), []);
  const x = await conflicts('lead_mapping', '45001');
  assert.deepEqual([x.length, x[0].claimant_company_id, x[0].holder_company_id, x[0].holder_lead_campaign_id], [1, B.id, A.id, A.lc3500]);
  B.mappingConflict = x[0].id;
  // A's superseded record cannot be re-linked either
  assert.equal((await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${rows[0].id}/link`, { leadCampaignId: A.lc3500 })).status, 409);
});

test('F-2 simultaneous discoveries are decided by the database, not failed: one holder, one conflict', async () => {
  // B and C both reach 3700 through partner access. Release B's claim so both compete for it at once.
  await h.db.query(`UPDATE meta_assets SET access = 'REVOKED' WHERE kind = 'ad_account' AND external_id = '3700'`);
  await h.db.query(`DELETE FROM meta_ownership_conflicts WHERE external_id = '3700'`);
  const [rb, rc] = await Promise.all([discover(B), discover(C)]);
  assert.equal(rb.status, 200, JSON.stringify(rb.body)); assert.equal(rc.status, 200, JSON.stringify(rc.body));
  const holders = await holderOf('3700');
  assert.equal(holders.length, 1, 'exactly one company holds it');
  const loser = holders[0] === B.id ? C : B;
  assert.equal((await asset(loser, '3700')).access, 'UNAVAILABLE');
  const x = await conflicts('ad_account_claim', '3700');
  assert.deepEqual([x.length, x[0].claimant_company_id, x[0].holder_company_id], [1, loser.id, holders[0]]);
  assert.ok(!rb.body.errors?.length && !rc.body.errors?.length);
});

test('F-2 a claim being written by another transaction is waited for (per-account lock), never a unique-index failure', async () => {
  // C is part-way through claiming 3700 (uncommitted, holding the account's lock) while B's discovery runs: B waits,
  // then sees C's claim and records a conflict — without the lock B would fail on meta_assets_ad_account_claim
  await h.db.query(`UPDATE meta_assets SET access = 'REVOKED' WHERE kind = 'ad_account' AND external_id = '3700'`);
  await h.db.query(`DELETE FROM meta_ownership_conflicts WHERE external_id = '3700'`);
  let pending: Promise<any> | null = null;
  await h.db.tx(async (q) => {
    await q.query(`SELECT pg_advisory_xact_lock(hashtextextended('meta_ad_account:' || '3700', 0))`);
    await q.query(`UPDATE meta_assets SET access = 'AGENCY_ACCESS', released_at = NULL, release_reason = NULL WHERE company_id = $1 AND kind = 'ad_account' AND external_id = '3700'`, [C.id]);
    pending = discover(B);
    await new Promise((r) => setTimeout(r, 400));
  });
  const rb = await pending!;
  assert.equal(rb.status, 200, JSON.stringify(rb.body));
  assert.deepEqual(await holderOf('3700'), [C.id]);
  assert.equal((await asset(B, '3700')).access, 'UNAVAILABLE');
  assert.equal((await conflicts('ad_account_claim', '3700'))[0].claimant_company_id, B.id);
});

test('F-2 a token expiry or a failing Meta request never releases a claim', async () => {
  // A holds 3600 (C waits behind it). A's token expires: A cannot act, but its claim stands.
  await h.db.query(`UPDATE meta_connections SET token_expires_at = '2026-12-01T00:00:00Z' WHERE company_id = $1`, [A.id]);
  assert.equal((await h.call(A.t, 'POST', '/partner/meta-ads/sync', {})).status, 409);
  assert.equal((await h.db.query(`SELECT status FROM meta_connections WHERE company_id = $1`, [A.id])).rows[0].status, 'expired');
  await discover(C);
  assert.deepEqual(await holderOf('3600'), [A.id], 'expired is not disproven');
  assert.equal((await asset(C, '3600')).access, 'UNAVAILABLE');
  // A reconnects; a discovery that fails half-way (Meta outage on the client accounts) revokes nothing
  await connect(A, TA);
  failNext = /client_ad_accounts$/;
  const d = await discover(A);
  assert.equal(d.status, 200); assert.equal(d.body.complete, false);
  assert.equal((await asset(A, '3600')).access, 'AGENCY_ACCESS');
  assert.equal((await asset(A, '3600')).released_at, null);
});

test('F-2 Meta no longer granting access (a complete pass) releases the claim; another agency may then claim it', async () => {
  ids[TA].client = ['3500'];   // the client removed A's partner access to 3600
  const d = await discover(A);
  assert.equal(d.body.complete, true);
  const a = await asset(A, '3600');
  assert.deepEqual([a.access, a.release_reason], ['REVOKED', 'access_removed']);
  await discover(C);
  assert.deepEqual(await holderOf('3600'), [C.id]);
  // the access comes back: A sees it again, but C holds it now (equal rank, earlier claim)
  ids[TA].client = ['3500', '3600'];
  await discover(A);
  assert.equal((await asset(A, '3600')).access, 'UNAVAILABLE');
  assert.deepEqual(await holderOf('3600'), [C.id]);
});

test('F-2 disconnect and deauthorization release the company\'s claims; records, leads and audit stay; rediscovery claims again', async () => {
  const campaignsBefore = (await h.db.query(`SELECT count(*)::int n FROM meta_ad_campaigns WHERE company_id = $1`, [C.id])).rows[0].n;
  const dc = await h.call(C.t, 'POST', '/partner/meta-ads/connection/disconnect', {});
  assert.equal(dc.status, 200, JSON.stringify(dc.body));
  const c36 = await asset(C, '3600');
  assert.deepEqual([c36.access, c36.release_reason], ['REVOKED', 'disconnected']);
  assert.deepEqual(await holderOf('3600'), [], 'released');
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_ad_campaigns WHERE company_id = $1`, [C.id])).rows[0].n, campaignsBefore);
  assert.ok((await h.db.query(`SELECT 1 FROM audit_log WHERE action = 'meta_agency.disconnected' AND after->>'company' = $1`, [C.id])).rows.length);
  await discover(A);
  assert.deepEqual(await holderOf('3600'), [A.id], 'free again: A claims it');
  // deauthorization (the person removed the app on Facebook) releases B's claims, including the account it owns
  const r = await h.call(null, 'POST', '/public/meta/deauthorize', { signed_request: signed('92002') });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const b35 = await asset(B, '3500');
  assert.deepEqual([b35.access, b35.release_reason], ['REVOKED', 'deauthorized']);
  assert.deepEqual(await holderOf('3500'), []);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_ad_campaigns WHERE company_id = $1 AND meta_campaign_id = '45001'`, [B.id])).rows[0].n, 1, 'kept');
  // B reconnects: as the verified owner it holds 3500 again (A, delegated, had re-claimed it meanwhile)
  await discover(A);
  assert.deepEqual(await holderOf('3500'), [A.id], 'A (partner access) may hold it while the owner is away');
  ids[TB].valid = true;
  await connect(B, TB);
  assert.deepEqual(await holderOf('3500'), [B.id], 'the owner is back: owner wins again');
  assert.equal((await asset(A, '3500')).release_reason, 'displaced_by_owner');
});

// ================================================================== F-1 — lead campaign ownership
test('F-1 an office-owned mapping is never removed by a company: the import is refused, recorded, nothing changes', async () => {
  metaCampaign('46001', '3001'); metaCampaign('46002', '3001');
  const office = await officeLc('حملة المكتب', ['46001']);
  const leadOffice = await h.db.query(`INSERT INTO leads (full_name, phone, phone_norm, campaign_id, meta_campaign_id, created_at)
      VALUES ('عميل المكتب', '01033334444', '01033334444', $1, '46001', now()) RETURNING id, attributed_company_id`, [office]);
  A.lc = await lcFor(A, 'حملة أ');
  const acct = (await asset(A, '3001')).id;
  // the chosen campaign is the office's: the whole request is refused before anything is read or written
  const r = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, leadCampaignId: A.lc, metaCampaignIds: ['46001'] });
  assert.equal(r.status, 409, JSON.stringify(r.body));
  assert.equal(JSON.stringify(r.body).includes('lead_mapping_conflict'), true);
  assert.deepEqual(await mapping(office), ['46001']); assert.deepEqual(await mapping(A.lc), []);
  assert.equal((await h.db.query(`SELECT count(*)::int n FROM meta_ad_campaigns WHERE meta_campaign_id = '46001'`)).rows[0].n, 0, 'nothing imported');
  const x = await conflicts('lead_mapping', '46001');
  assert.deepEqual([x.length, x[0].claimant_company_id, x[0].holder_company_id, x[0].holder_lead_campaign_id], [1, A.id, null, office]);
  // the whole account with a lead campaign: the office's campaign is skipped (recorded), the other one comes in
  const all = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, leadCampaignId: A.lc });
  assert.equal(all.status, 200, JSON.stringify(all.body));
  assert.equal(all.body.leadMappingConflicts, 1); assert.equal(all.body.imported, 1);
  assert.deepEqual(await mapping(office), ['46001']); assert.deepEqual(await mapping(A.lc), ['46002']);
  assert.equal((await conflicts('lead_mapping', '46001')).length, 1, 'refreshed, not duplicated');
  // imported without a link, then a link asked for: refused, nothing changes
  const plain = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, metaCampaignIds: ['46001'] });
  assert.equal(plain.body.imported, 1);
  const row = (await h.db.query(`SELECT id FROM meta_ad_campaigns WHERE company_id = $1 AND meta_campaign_id = '46001'`, [A.id])).rows[0];
  const link = await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${row.id}/link`, { leadCampaignId: A.lc });
  assert.equal(link.status, 409);
  assert.equal(link.body.error?.details?.holder ?? link.body.details?.holder, 'office');
  assert.deepEqual(await mapping(office), ['46001']); assert.deepEqual(await mapping(A.lc), ['46002']);
  assert.equal((await h.db.query(`SELECT lead_campaign_id FROM meta_ad_campaigns WHERE id = $1`, [row.id])).rows[0].lead_campaign_id, null, 'rolled back');
  const l = (await h.db.query(`SELECT campaign_id, attributed_company_id FROM leads WHERE id = $1`, [leadOffice.rows[0].id])).rows[0];
  assert.deepEqual([l.campaign_id, l.attributed_company_id], [office, null], 'the office\'s historical lead is untouched');
  // an inactive office campaign still owns its mapping
  await h.db.query(`UPDATE lead_campaigns SET active = false WHERE id = $1`, [office]);
  assert.equal((await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${row.id}/link`, { leadCampaignId: A.lc })).status, 409);
  await h.db.query(`UPDATE lead_campaigns SET active = true WHERE id = $1`, [office]);
});

test('F-1 another agency\'s mapping is never removed; a company moves only its own mappings; duplicate imports link once', async () => {
  metaCampaign('47001', '3001');
  // C's (legacy) CRM campaign maps 47001
  const cLc = await lcFor(C, 'حملة ج القديمة');
  await h.db.query(`UPDATE lead_campaigns SET meta_campaign_ids = '{47001}' WHERE id = $1`, [cLc]);
  const acct = (await asset(A, '3001')).id;
  const r = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, leadCampaignId: A.lc, metaCampaignIds: ['47001'] });
  assert.equal(r.status, 409);
  assert.ok(!JSON.stringify(r.body).includes(C.id), 'the other company is never named');
  assert.deepEqual(await mapping(cLc), ['47001']);
  const x = await conflicts('lead_mapping', '47001');
  assert.deepEqual([x[0].claimant_company_id, x[0].holder_company_id], [A.id, C.id]);
  // imported without a link, then linked through the link route: refused the same way, C's mapping untouched
  assert.equal((await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, metaCampaignIds: ['47001'] })).body.imported, 1);
  const r47 = (await h.db.query(`SELECT id FROM meta_ad_campaigns WHERE company_id = $1 AND meta_campaign_id = '47001'`, [A.id])).rows[0];
  const l47 = await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${r47.id}/link`, { leadCampaignId: A.lc });
  assert.equal(l47.status, 409);
  assert.equal(l47.body.error?.details?.holder ?? l47.body.details?.holder, 'another_company');
  assert.deepEqual(await mapping(cLc), ['47001']); assert.ok(!(await mapping(A.lc)).includes('47001'));
  // the company's own mappings: import twice with the same CRM campaign → linked once; then moved between its own campaigns
  metaCampaign('48001', '3001');
  for (let i = 0; i < 2; i++) {
    const ok = await h.call(A.t, 'POST', '/partner/meta-ads/import', { adAccountId: acct, leadCampaignId: A.lc, metaCampaignIds: ['48001'] });
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
  }
  assert.deepEqual((await mapping(A.lc)).filter((m: string) => m === '48001'), ['48001'], 'once');
  const lc2 = await lcFor(A, 'حملة أ الثانية');
  const row = (await h.db.query(`SELECT id FROM meta_ad_campaigns WHERE company_id = $1 AND meta_campaign_id = '48001'`, [A.id])).rows[0];
  const mv = await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${row.id}/link`, { leadCampaignId: lc2 });
  assert.equal(mv.status, 200, JSON.stringify(mv.body));
  assert.ok(!(await mapping(A.lc)).includes('48001')); assert.deepEqual(await mapping(lc2), ['48001']);
  // a company cannot pass another company's CRM campaign as its own
  assert.equal((await h.call(A.t, 'PATCH', `/partner/meta-ads/campaigns/${row.id}/link`, { leadCampaignId: cLc })).status, 400);
  assert.deepEqual(await mapping(cLc), ['47001']);
});

test('F-1 office review: conflicts are listed for the office only; acknowledge changes nothing; a transfer moves only future routing', async () => {
  assert.equal((await h.call(A.t, 'GET', '/integrations/meta/ownership-conflicts')).status, 403, 'not for a company');
  assert.equal((await h.call(c.t.e1, 'GET', '/integrations/meta/ownership-conflicts')).status, 403);
  const list = await h.call(c.t.acc, 'GET', '/integrations/meta/ownership-conflicts');
  assert.equal(list.status, 200, JSON.stringify(list.body));
  const kinds = new Set(list.body.conflicts.map((x: any) => x.kind));
  for (const k of ['ad_account_claim', 'ad_account_displaced', 'lead_mapping']) assert.ok(kinds.has(k), k);
  assert.ok(!JSON.stringify(list.body).includes('enc:v1'));
  const rec = await h.call(c.t.acc, 'GET', '/integrations/meta/reconciliation');
  assert.ok(rec.body.openConflicts >= 3);
  // acknowledge a lead-mapping conflict of the office's: closed, the office's mapping unchanged
  const office = list.body.conflicts.find((x: any) => x.kind === 'lead_mapping' && x.externalId === '46001');
  assert.equal(office.holder, 'office');
  const ack = await h.call(c.t.acc, 'POST', `/integrations/meta/ownership-conflicts/${office.id}/resolve`, { decision: 'acknowledged', note: 'المكتب محتفظ بيها' });
  assert.equal(ack.status, 200, JSON.stringify(ack.body));
  assert.equal((await h.db.query(`SELECT status, resolution FROM meta_ownership_conflicts WHERE id = $1`, [office.id])).rows[0].resolution, 'acknowledged');
  assert.equal((await h.call(c.t.acc, 'POST', `/integrations/meta/ownership-conflicts/${office.id}/resolve`, { decision: 'acknowledged' })).status, 409, 'once');
  // a transfer needs the claimant to hold the Meta campaign: B lost 3500 then got it back as owner and holds 45001
  const leadsBefore = (await h.db.query(`SELECT id, campaign_id, attributed_company_id FROM leads WHERE meta_campaign_id = '45001' ORDER BY id`)).rows;
  assert.equal((await h.call(c.t.acc, 'POST', `/integrations/meta/ownership-conflicts/${B.mappingConflict}/resolve`, { decision: 'lead_mapping_transferred' })).status, 400, 'a reason');
  const tr = await h.call(c.t.acc, 'POST', `/integrations/meta/ownership-conflicts/${B.mappingConflict}/resolve`, { decision: 'lead_mapping_transferred', note: 'المالك الفعلي للحساب' });
  assert.equal(tr.status, 200, JSON.stringify(tr.body));
  assert.deepEqual(await mapping(A.lc3500), []); assert.deepEqual(await mapping(B.lc), ['45001']);
  assert.deepEqual((await h.db.query(`SELECT id, campaign_id, attributed_company_id FROM leads WHERE meta_campaign_id = '45001' ORDER BY id`)).rows, leadsBefore,
    'historical leads keep their campaign and attribution');
  assert.ok((await h.db.query(`SELECT 1 FROM audit_log WHERE action = 'meta_agency.conflict_resolved' AND entity_id = $1`, [B.mappingConflict])).rows.length);
  // a transfer is only for lead mappings
  const claim = list.body.conflicts.find((x: any) => x.kind === 'ad_account_claim');
  assert.equal((await h.call(c.t.acc, 'POST', `/integrations/meta/ownership-conflicts/${claim.id}/resolve`, { decision: 'lead_mapping_transferred', note: 'xxx' })).status, 400);
});
