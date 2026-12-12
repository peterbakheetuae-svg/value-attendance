import { ok, type Module } from '../ctx.ts';
import { one, type Db, type Q } from '../db.ts';
import { AppError, conflict, forbidden, invalid, notFound } from '../http/errors.ts';
import { isUuid, obj } from '../http/validate.ts';
import { audit, authenticate, has } from '../auth/context.ts';
import { authenticatePartner, type Partner } from '../auth/partner.ts';
import type { Req } from '../http/router.ts';
import { canOffice } from './cash.ts';
import { graph, takeMetaLead, LEAD_FIELDS, MetaLeadRejected } from './meta_sync.ts';
import { seal, unseal } from '../lib/secretbox.ts';
import { readFileBytes, r2Enabled, storeFile, contentMatches } from '../lib/files.ts';
import { hasBackupToken } from '../lib/backup-token.ts';
import { Budget, SCHEDULED_BUDGET_MS, CLAIM_MINUTES } from '../lib/meta-sync-limits.ts';
import { insightRowProblem, parseInsightRow, dayComplete, INSIGHTS_FIELDS, sumOrNull, costPer } from '../lib/meta-insights.ts';
import {
  META_SCOPES, META_SCOPES_REQUIRED, callbackPage, codeExchangeUrl, dialogUrl, graphBase, grantedScopes, insightsGranted, isPermissionError,
  isRateLimited, longLivedUrl, metaFetch, metaUserHash, missingScopes, newState, oauthConfig, safeMetaError, tokenFrom, tokenIsOurs,
} from '../lib/meta-oauth.ts';
import {
  META_ID, SpecError, accountNumber, agencyCan, canMove, companyActor, companyNonceHash, editable, lifecycleFromMeta, mergeSightings,
  metaErrorInfo, outcomeUnknown, storySpec, usableForAds, validateAdSet, validateCampaign, validateCreative, DESTINATIONS,
  type AgencyAction, type Lifecycle, type PublishPolicy, type Sighting,
} from '../lib/meta-agency.ts';

/**
 * Multi-agency Meta (db/migrations/122_multi_agency_meta.sql, docs/MULTI_AGENCY_META.md).
 *
 *   /partner/meta-ads/…           the marketing company itself (its own sign-in / its team, lib/meta-agency.ts agencyCan):
 *                                 its Meta connection, the assets it reaches, which assets serve which project, its
 *                                 campaigns (imported or built here), approval, publishing, pause / resume, reports.
 *   /marketing-companies/:id/meta the office's read-only view of one company (no token, ever).
 *   /integrations/meta/agency-sync/run  the scheduler (X-Backup-Token): every connected company, one at a time.
 *
 * Isolation: every query carries the signed-in company's id, taken from its session — never from the request. An id of
 * another company's row is answered «not found», exactly like an id that does not exist.
 * Meta: every call is made with THAT company's own token (meta_connections). The office's token (integrations) is never
 * used for a company, and a company's token is never used for the office.
 */

const iso = (d: unknown) => (d ? new Date(d as string).toISOString() : null);
const STATE_TTL_MS = 10 * 60_000;
const REQUIRED_TO_PUBLISH = ['ads_management', 'pages_show_list', 'pages_read_engagement', 'pages_manage_ads'];
const KINDS = ['ad_account', 'page', 'instagram'] as const;
const intOrNull = (v: unknown) => { const n = Number(v); return v != null && v !== '' && Number.isFinite(n) && n > 0 ? Math.round(n) : null; };
const metaTime = (v: unknown) => { const d = v ? new Date(String(v)) : null; return d && !Number.isNaN(d.getTime()) ? d : null; };

// ------------------------------------------------------------------ shared helpers (also used by integrations.ts)
/** the company's usable token, or null (not connected / revoked / expired) */
export async function companyToken(q: Q, companyId: string, now: Date): Promise<string | null> {
  const c = await one(q, `SELECT status, access_token, token_expires_at FROM meta_connections WHERE company_id = $1`, [companyId]);
  if (!c || !['active', 'error'].includes(c.status)) return null;
  if (c.token_expires_at && new Date(c.token_expires_at) <= now) {
    await q.query(`UPDATE meta_connections SET status = 'expired', last_error = 'Meta: the token expired — reconnect', updated_at = $2 WHERE company_id = $1`, [companyId, now]);
    return null;
  }
  return unseal(c.access_token);
}

let installed: boolean | null = null;
/** 122 and 123 installed (123 carries the ownership rules the code relies on: without it the feature stays off) */
export async function agencyInstalled(q: Q): Promise<boolean> {
  if (installed !== true) installed = !!(await one(q, `SELECT to_regclass('public.meta_connections') IS NOT NULL
      AND to_regclass('public.meta_ownership_conflicts') IS NOT NULL AS ok`))?.ok;
  return installed;
}

// ------------------------------------------------------------------ ownership (123)
/**
 * How strongly a company holds an ad account: a verified owner (its Business Portfolio owns it, or it is the connected
 * person's own account) outranks partner (agency) access. Rows from before 123 (no ownership recorded) rank by access.
 */
export const claimRank = (a: { ownership?: string | null; access?: string | null }) =>
  a.ownership === 'business' || a.ownership === 'personal' ? 2 : a.ownership === 'delegated' ? 1 : a.access === 'OWNED' ? 2 : a.access === 'AGENCY_ACCESS' ? 1 : 0;

/**
 * A conflict for an administrator (GET /integrations/meta/ownership-conflicts): recorded, never acted on. One open row per
 * (kind, Meta id, claimant) — seen again it is only refreshed. Runs on its own (outside the refused operation's
 * transaction, which is rolled back) and never fails the caller.
 */
export async function recordConflict(q: Q, c: { kind: 'ad_account_claim' | 'ad_account_displaced' | 'lead_mapping' | 'campaign_held'; externalId: string;
  claimant: string; holder: string | null; claimantLeadCampaign?: string | null; holderLeadCampaign?: string | null; details?: Record<string, unknown> }, now: Date): Promise<string | null> {
  try {
    const r = await one(q, `INSERT INTO meta_ownership_conflicts (kind, external_id, claimant_company_id, holder_company_id, claimant_lead_campaign_id,
          holder_lead_campaign_id, details, first_seen_at, last_seen_at) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$8)
        ON CONFLICT (kind, external_id, claimant_company_id) WHERE status = 'open' DO UPDATE SET holder_company_id = EXCLUDED.holder_company_id,
          claimant_lead_campaign_id = COALESCE(EXCLUDED.claimant_lead_campaign_id, meta_ownership_conflicts.claimant_lead_campaign_id),
          holder_lead_campaign_id = COALESCE(EXCLUDED.holder_lead_campaign_id, meta_ownership_conflicts.holder_lead_campaign_id),
          details = EXCLUDED.details, last_seen_at = EXCLUDED.last_seen_at
        RETURNING id`,
      [c.kind, c.externalId, c.claimant, c.holder, c.claimantLeadCampaign ?? null, c.holderLeadCampaign ?? null, JSON.stringify(c.details ?? {}), now]);
    return r?.id ?? null;
  } catch (e) {
    console.error(`[meta_agency] conflict not recorded: ${String((e as any)?.code ?? 'error')}`);
    return null;
  }
}

/**
 * The company withdrew (disconnect / the person removed the app / a data-deletion request): every asset its connection
 * held is released — the ad-account claim ends, so the account's owner or another agency may claim it — and its
 * campaigns' external access is lost. Campaigns, leads, attribution and audit stay as they are.
 */
export async function releaseConnectionAssets(q: Q, connectionId: string, reason: 'disconnected' | 'deauthorized' | 'data_deletion', now: Date) {
  const rows = (await q.query(`UPDATE meta_assets SET access = 'REVOKED', page_token = NULL, leadgen_subscribed = false, released_at = $3, release_reason = $2
      WHERE connection_id = $1 AND access IN ('OWNED', 'AGENCY_ACCESS', 'PENDING') RETURNING id, company_id`, [connectionId, reason, now])).rows;
  // page tokens of assets already revoked go too (nothing of the withdrawn identity stays usable)
  await q.query(`UPDATE meta_assets SET page_token = NULL, leadgen_subscribed = false WHERE connection_id = $1`, [connectionId]);
  if (rows.length) {
    await q.query(`UPDATE meta_ad_campaigns SET external_access = 'lost', updated_at = $3 WHERE company_id = $1 AND ad_account_id = ANY($2::uuid[])`,
      [rows[0].company_id, rows.map((r) => r.id), now]);
  }
  return rows.length;
}

/** SQL: the campaign's ad account is still held by its company (a current, usable claim) and the record is not superseded */
const HELD = `c.superseded_at IS NULL AND EXISTS (SELECT 1 FROM meta_assets ha WHERE ha.id = c.ad_account_id AND ha.company_id = c.company_id
  AND ha.access IN ('OWNED', 'AGENCY_ACCESS'))`;

/**
 * The tokens of the companies' pages (for the lead webhook of a page the office does not hold): a page several companies
 * reach is read with each in turn until one answers. Only active connections and pages still granted.
 */
export async function companyPageTokens(q: Q, pageId: string): Promise<string[]> {
  if (!(await agencyInstalled(q))) return [];
  return (await q.query(`SELECT a.page_token FROM meta_assets a JOIN meta_connections c ON c.id = a.connection_id
      WHERE a.kind = 'page' AND a.external_id = $1 AND a.page_token IS NOT NULL AND a.access IN ('OWNED', 'AGENCY_ACCESS')
        AND c.status = 'active' ORDER BY a.leadgen_subscribed DESC, a.last_verified_at DESC NULLS LAST`, [pageId])).rows
    .map((r) => unseal(r.page_token)).filter((t): t is string => !!t);
}

/** Meta's Deauthorize / Data Deletion for a person who connected one or more COMPANIES: their tokens stop being used */
export async function forgetCompanyMetaUser(q: Q, userHash: string, why: string, now: Date, reason: 'deauthorized' | 'data_deletion' = 'deauthorized'): Promise<number> {
  if (!(await agencyInstalled(q))) return 0;
  const rows = (await q.query(`UPDATE meta_connections SET status = 'revoked', access_token = NULL, meta_user_hash = NULL, last_error = $2, updated_at = $3
      WHERE meta_user_hash = $1 RETURNING id, company_id`, [userHash, why.slice(0, 300), now])).rows;
  for (const r of rows) {
    // the person withdrew the app's access: the company's claims end (released), its records stay
    const released = await releaseConnectionAssets(q, r.id, reason, now);
    await audit(q, null, 'meta_agency.deauthorized', 'meta_connection', r.id, undefined, { company: r.company_id, reason: why.slice(0, 80), released });
  }
  return rows.length;
}

async function auditCo(q: Q, p: { companyId: string; userId: string | null }, action: string, entity: string, id: string | null, before?: unknown, after?: Record<string, unknown>) {
  await audit(q, null, `meta_agency.${action}`, entity, id, before, { ...(after ?? {}), company: p.companyId, user: p.userId });
}

async function startJob(q: Q, companyId: string, kind: string, userId: string | null, scheduled = false): Promise<string> {
  return (await one(q, `INSERT INTO meta_sync_jobs (company_id, kind, status, requested_by_user, scheduled) VALUES ($1,$2,'running',$3,$4) RETURNING id`,
    [companyId, kind, userId, scheduled]))!.id;
}
async function endJob(q: Q, id: string, status: 'succeeded' | 'partial' | 'failed', stats: Record<string, unknown>, error: string | null, now: Date) {
  await q.query(`UPDATE meta_sync_jobs SET status = $2, stats = $3, error = $4, finished_at = $5 WHERE id = $1`,
    [id, status, JSON.stringify(stats), error ? error.slice(0, 300) : null, now]);
}

/** every page of a Graph edge (cursor paging), at most `max` pages — `complete` is false when pages were left */
async function allOf(path: string, token: string, max = 10): Promise<{ data: any[]; complete: boolean }> {
  const data: any[] = [];
  let next: string | null = path;
  for (let i = 0; next; i++) {
    if (i >= max) return { data, complete: false };
    const r: any = await graph(next, token);
    if (!Array.isArray(r?.data)) throw new Error('Meta answered without a list');
    data.push(...r.data);
    const after = r?.paging?.cursors?.after;
    next = r?.paging?.next && typeof after === 'string' && after ? `${path}${path.includes('?') ? '&' : '?'}after=${encodeURIComponent(after)}` : null;
  }
  return { data, complete: true };
}

/** a POST to the Graph API with form parameters (objects / arrays JSON-encoded, as Meta takes them) */
async function post(path: string, token: string, params: Record<string, unknown>): Promise<any> {
  const body = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined || v === null) continue;
    body.set(k, typeof v === 'object' ? JSON.stringify(v) : String(v));
  }
  return graph(path, token, { method: 'POST', body, headers: { 'content-type': 'application/x-www-form-urlencoded' } });
}

// ------------------------------------------------------------------ discovery
/**
 * What the company's Meta identity reaches, verified with Meta (never what a person typed): its business portfolios, their
 * owned / client / pending ad accounts and pages, the person's own ad accounts and pages (with page tokens and tasks) and
 * the Instagram accounts linked to the pages. A complete pass marks what is no longer reached as REVOKED; an incomplete one
 * (an edge refused, a page cap) revokes nothing.
 */
export async function discoverAssets(db: Db, companyId: string, token: string, now: Date) {
  const conn = await one(db, `SELECT id FROM meta_connections WHERE company_id = $1`, [companyId]);
  if (!conn) throw conflict('اربط حساب Meta الأول');
  let complete = true;
  const errors: string[] = [];
  const seen: Sighting[] = [];
  const businesses: { id: string; name: string; verification: string | null }[] = [];
  const tryEdge = async (path: string, fn: (rows: any[]) => void) => {
    try { const r = await allOf(path, token); if (!r.complete) complete = false; fn(r.data); }
    catch (e) { complete = false; errors.push(safeMetaError(e)); if (isRateLimited(e)) throw e; }
  };
  const acct = (x: any, access: Sighting['access'], businessId: string | null, ownership: Sighting['ownership'], ownerBusinessId?: string | null): Sighting | null => {
    const src = x?.ad_account ?? x;
    const id = accountNumber(src?.account_id ?? src?.id);
    // the owning portfolio Meta reports on the account (when it reports one) — recorded for review, never trusted over the edge
    const reported = META_ID.test(String(src?.business?.id ?? '')) ? String(src.business.id) : null;
    return id ? { kind: 'ad_account', id, name: String(src?.name ?? ''), access, businessId, currency: typeof src?.currency === 'string' ? src.currency : null,
      timezone: typeof src?.timezone_name === 'string' ? src.timezone_name : null, accountStatus: src?.account_status != null ? Number(src.account_status) : null,
      ownership, ownerBusinessId: ownerBusinessId ?? reported } : null;
  };
  const ACCT_FIELDS = 'account_id,name,currency,timezone_name,account_status,business{id}';
  await tryEdge('me/businesses?fields=id,name,verification_status&limit=100', (rows) => {
    for (const b of rows) if (META_ID.test(String(b?.id))) businesses.push({ id: String(b.id), name: String(b.name ?? ''), verification: b.verification_status ? String(b.verification_status) : null });
  });
  for (const b of businesses) {
    // owned_ad_accounts: the portfolio OWNS the account (verified ownership); client_ad_accounts: another business's account
    // the portfolio reaches through partner access (delegated) — the two are never confused
    await tryEdge(`${b.id}/owned_ad_accounts?fields=${ACCT_FIELDS}&limit=100`, (rows) => rows.forEach((x) => { const s = acct(x, 'OWNED', b.id, 'business', b.id); if (s) seen.push(s); }));
    await tryEdge(`${b.id}/client_ad_accounts?fields=${ACCT_FIELDS}&limit=100`, (rows) => rows.forEach((x) => { const s = acct(x, 'AGENCY_ACCESS', b.id, 'delegated'); if (s) seen.push(s); }));
    await tryEdge(`${b.id}/pending_client_ad_accounts?fields=ad_account{${ACCT_FIELDS}}&limit=100`, (rows) => rows.forEach((x) => { const s = acct(x, 'PENDING', b.id, null); if (s) seen.push(s); }));
    await tryEdge(`${b.id}/owned_pages?fields=id,name&limit=100`, (rows) => rows.forEach((x) => META_ID.test(String(x?.id)) && seen.push({ kind: 'page', id: String(x.id), name: String(x.name ?? ''), access: 'OWNED', businessId: b.id })));
    await tryEdge(`${b.id}/client_pages?fields=id,name&limit=100`, (rows) => rows.forEach((x) => META_ID.test(String(x?.id)) && seen.push({ kind: 'page', id: String(x.id), name: String(x.name ?? ''), access: 'AGENCY_ACCESS', businessId: b.id })));
  }
  const bizIds = new Set(businesses.map((b) => b.id));
  await tryEdge(`me/adaccounts?fields=${ACCT_FIELDS}&limit=100`, (rows) => rows.forEach((x) => {
    // the person's own account (no portfolio) is the company's; one owned by a portfolio the identity belongs to is owned;
    // one under a portfolio the identity does not belong to was shared with it (delegated)
    const biz = META_ID.test(String(x?.business?.id ?? '')) ? String(x.business.id) : null;
    const s = !biz ? acct(x, 'OWNED', null, 'personal') : bizIds.has(biz) ? acct(x, 'OWNED', biz, 'business', biz) : acct(x, 'AGENCY_ACCESS', biz, 'delegated', biz);
    if (s) seen.push(s);
  }));
  await tryEdge('me/accounts?fields=id,name,access_token,tasks,instagram_business_account{id,username}&limit=100', (rows) => rows.forEach((x) => {
    if (!META_ID.test(String(x?.id))) return;
    const known = seen.find((s) => s.kind === 'page' && s.id === String(x.id));
    seen.push({ kind: 'page', id: String(x.id), name: String(x.name ?? ''), access: known?.access ?? 'OWNED', tasks: Array.isArray(x.tasks) ? x.tasks.map(String) : [],
      pageToken: typeof x.access_token === 'string' ? x.access_token : null });
    const ig = x.instagram_business_account;
    if (META_ID.test(String(ig?.id ?? ''))) seen.push({ kind: 'instagram', id: String(ig.id), name: String(ig.username ?? ''), access: known?.access ?? 'OWNED', parentId: String(x.id) });
  }));
  const assets = mergeSightings(seen);
  const stats = { businesses: businesses.length, adAccounts: 0, pages: 0, instagram: 0, claimedElsewhere: 0, displaced: 0, revoked: 0 };
  const conflicts: Parameters<typeof recordConflict>[1][] = [];
  await db.tx(async (q) => {
    await q.query(`SELECT pg_advisory_xact_lock(hashtext('meta_agency_discover:' || $1))`, [companyId]);
    // every ad account this pass may claim is locked for the rest of the transaction, in one fixed order (no deadlock
    // between two companies' passes): two companies claiming the same account at once are decided one after the other
    // by the rules below, never by a unique-index failure (meta_assets_ad_account_claim stays as the last guard)
    const claimable = [...new Set(assets.filter((a) => a.kind === 'ad_account' && (a.access === 'OWNED' || a.access === 'AGENCY_ACCESS')).map((a) => a.id))].sort();
    for (const id of claimable) await q.query(`SELECT pg_advisory_xact_lock(hashtextextended('meta_ad_account:' || $1, 0))`, [id]);
    for (const b of businesses) {
      await q.query(`INSERT INTO meta_businesses (company_id, connection_id, business_id, name, verification, access, last_seen_at)
          VALUES ($1,$2,$3,$4,$5,'OWNED',$6) ON CONFLICT (company_id, business_id) DO UPDATE SET name = EXCLUDED.name,
          verification = EXCLUDED.verification, access = 'OWNED', last_seen_at = EXCLUDED.last_seen_at, connection_id = EXCLUDED.connection_id`,
        [companyId, conn.id, b.id, b.name.slice(0, 300), b.verification, now]);
    }
    for (const a of assets) {
      stats[a.kind === 'ad_account' ? 'adAccounts' : a.kind === 'page' ? 'pages' : 'instagram']++;
      let access = a.access;
      let note: string | null = null;
      if (a.kind === 'ad_account' && (access === 'OWNED' || access === 'AGENCY_ACCESS')) {
        // an ad account is held by ONE company. The current holder keeps it unless this company is its verified owner and
        // the holder only has partner access; between equal ranks the earlier claim stays (deterministic) and this
        // attempt is a conflict for review. Nothing of the holder's — campaigns, leads, attribution — is reassigned.
        const holder = await one(q, `SELECT id, company_id, ownership, access FROM meta_assets WHERE kind = 'ad_account' AND external_id = $1 AND company_id <> $2
            AND access IN ('OWNED', 'AGENCY_ACCESS') FOR UPDATE`, [a.id, companyId]);
        if (holder) {
          const mine = claimRank({ ownership: a.ownership, access });
          if (mine > claimRank(holder)) {
            await q.query(`UPDATE meta_assets SET access = 'UNAVAILABLE', released_at = $2, release_reason = 'displaced_by_owner',
                last_error = 'owned by another VALUNIVO company (its verified owner)' WHERE id = $1`, [holder.id, now]);
            await q.query(`UPDATE meta_ad_campaigns SET external_access = 'lost', updated_at = $3 WHERE company_id = $1 AND ad_account_id = $2`, [holder.company_id, holder.id, now]);
            await audit(q, null, 'meta_agency.claim_displaced', 'meta_asset', holder.id, { company: holder.company_id, access: holder.access },
              { company: holder.company_id, displacedBy: companyId, account: a.id });
            conflicts.push({ kind: 'ad_account_displaced', externalId: a.id, claimant: holder.company_id, holder: companyId,
              details: { holderOwnership: a.ownership ?? null, displacedOwnership: holder.ownership ?? null } });
            stats.displaced++;
          } else {
            access = 'UNAVAILABLE'; note = 'used by another VALUNIVO company'; stats.claimedElsewhere++;
            conflicts.push({ kind: 'ad_account_claim', externalId: a.id, claimant: companyId, holder: holder.company_id,
              details: { claimantOwnership: a.ownership ?? null, holderOwnership: holder.ownership ?? null } });
          }
        }
      }
      const claims = access === 'OWNED' || access === 'AGENCY_ACCESS';
      await q.query(`INSERT INTO meta_assets (company_id, connection_id, kind, external_id, name, business_id, parent_external_id, access, tasks,
            currency, timezone_name, account_status, page_token, last_verified_at, last_error, ownership, owner_business_id)
          VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17)
          ON CONFLICT (company_id, kind, external_id) DO UPDATE SET connection_id = EXCLUDED.connection_id, name = EXCLUDED.name,
            business_id = COALESCE(EXCLUDED.business_id, meta_assets.business_id), parent_external_id = COALESCE(EXCLUDED.parent_external_id, meta_assets.parent_external_id),
            access = EXCLUDED.access, tasks = EXCLUDED.tasks, currency = COALESCE(EXCLUDED.currency, meta_assets.currency),
            timezone_name = COALESCE(EXCLUDED.timezone_name, meta_assets.timezone_name), account_status = EXCLUDED.account_status,
            page_token = COALESCE(EXCLUDED.page_token, meta_assets.page_token), last_verified_at = EXCLUDED.last_verified_at, last_error = EXCLUDED.last_error,
            ownership = EXCLUDED.ownership, owner_business_id = COALESCE(EXCLUDED.owner_business_id, meta_assets.owner_business_id),
            -- a claim held again starts afresh; one refused keeps the record of why an earlier claim ended
            released_at = CASE WHEN $18::boolean THEN NULL ELSE meta_assets.released_at END,
            release_reason = CASE WHEN $18::boolean THEN NULL ELSE meta_assets.release_reason END`,
        [companyId, conn.id, a.kind, a.id, a.name.slice(0, 300), a.businessId ?? null, a.parentId ?? null, access, a.tasks ?? [], a.currency ?? null,
          a.timezone ?? null, a.accountStatus ?? null, a.kind === 'page' && a.pageToken ? seal(a.pageToken) : null, now,
          note, a.kind === 'ad_account' ? a.ownership ?? null : null, a.kind === 'ad_account' ? a.ownerBusinessId ?? null : null, claims]);
    }
    if (complete) {
      // only a complete pass may conclude that access was taken away
      const keys = assets.map((a) => `${a.kind}:${a.id}`);
      // Meta no longer grants it (a COMPLETE pass did not see it): the claim ends — released, its history kept
      const gone = (await q.query(`UPDATE meta_assets SET access = 'REVOKED', page_token = NULL, leadgen_subscribed = false, last_verified_at = $3,
            released_at = CASE WHEN access IN ('OWNED', 'AGENCY_ACCESS', 'PENDING') THEN $3 ELSE released_at END,
            release_reason = CASE WHEN access IN ('OWNED', 'AGENCY_ACCESS', 'PENDING') THEN 'access_removed' ELSE release_reason END
          WHERE company_id = $1 AND access <> 'REVOKED' AND NOT ((kind || ':' || external_id) = ANY($2::text[])) RETURNING id, kind, external_id`, [companyId, keys, now])).rows;
      stats.revoked = gone.length;
      // a campaign of a revoked ad account: its external access is lost (history kept)
      await q.query(`UPDATE meta_ad_campaigns SET external_access = 'lost', updated_at = $2 WHERE company_id = $1
          AND ad_account_id IN (SELECT id FROM meta_assets WHERE company_id = $1 AND kind = 'ad_account' AND access IN ('REVOKED', 'UNAVAILABLE'))`, [companyId, now]);
    }
    await q.query(`UPDATE meta_connections SET last_discovery_at = $2, last_error = $3, updated_at = $2 WHERE company_id = $1`,
      [companyId, now, errors.length ? errors.at(-1)!.slice(0, 300) : null]);
  });
  // recorded once the pass is committed (a conflict never rolls a discovery back)
  for (const c of conflicts) await recordConflict(db, c, now);
  return { complete, errors: [...new Set(errors)].slice(0, 5), ...stats };
}

// ------------------------------------------------------------------ OAuth callback for a company (called by integrations.ts)
/**
 * The second half of a company's «Connect Meta»: the state was signed for THIS company and person and its nonce is consumed
 * here once (atomic UPDATE). The token must be a valid user token of our app with the required permissions; only then is
 * it kept, sealed, on the company's own connection — never on the office's, never on another company's.
 */
export async function companyOAuthCallback(db: Db, now: Date, actor: { companyId: string; userId: string | null }, actorKey: string, nonce: string,
  query: URLSearchParams, page: (status: number, good: boolean, title: string, detail: string) => any) {
  const c = oauthConfig();
  if (!c.ok) return page(404, false, 'ربط Meta مش متجهز', 'الإعدادات على السيرفر ناقصة — كلم المسؤول.');
  if (!(await agencyInstalled(db))) return page(404, false, 'ربط Meta مش متجهز', 'قاعدة البيانات محتاجة تحديث (122).');
  const invalidLink = () => page(400, false, 'الرابط ده مش صالح', 'ابدأ الربط تاني من التطبيق (الرابط بيتستخدم مرة واحدة وبينتهي بعد 10 دقايق).');
  const used = await one(db, `UPDATE meta_oauth_states SET used_at = $4 WHERE nonce_hash = $1 AND company_id = $2 AND user_id IS NOT DISTINCT FROM $3
      AND used_at IS NULL AND expires_at > $4 RETURNING nonce_hash`, [companyNonceHash(actorKey, nonce), actor.companyId, actor.userId, now]);
  if (!used) return invalidLink();
  // the person must still be allowed now (company active, member active, role may manage the connection)
  const co = await one(db, `SELECT c.id, c.status = 'active' AND c.login_active AS active, u.active AS user_active, u.role
      FROM marketing_companies c LEFT JOIN marketing_company_users u ON u.id = $2 AND u.company_id = c.id WHERE c.id = $1`, [actor.companyId, actor.userId]);
  const role = actor.userId ? co?.role : 'owner';
  if (!co?.active || (actor.userId && co.user_active !== true) || !role || !agencyCan(role, 'connection.manage')) {
    return page(403, false, 'مش مسموح', 'الحساب اللي بدأ الربط مبقاش عنده صلاحية ربط Meta للشركة.');
  }
  const who = { companyId: actor.companyId, userId: actor.userId };
  if (query.get('error')) {
    await auditCo(db, who, 'oauth_declined', 'meta_connection', null, undefined, { reason: String(query.get('error_reason') ?? '').replace(/[^a-z_]/gi, '').slice(0, 60) });
    return page(400, false, 'الربط اتلغى', 'ما تمش إعطاء الصلاحيات على فيسبوك. تقدر تبدأ تاني من التطبيق.');
  }
  const code = String(query.get('code') ?? '');
  if (!/^[A-Za-z0-9_\-#.]{10,2000}$/.test(code)) return invalidLink();
  let token: string; let expiresAt: Date | null = null; let missing: string[]; let granted: string[]; let userHash: string | null = null;
  try {
    const short = tokenFrom(await metaFetch(codeExchangeUrl(c.cfg, code)));
    const long = tokenFrom(await metaFetch(longLivedUrl(c.cfg, short.token)));
    token = long.token;
    const debug = await metaFetch(`${graphBase()}/debug_token?input_token=${encodeURIComponent(token)}&access_token=${encodeURIComponent(`${c.cfg.appId}|${c.cfg.appSecret}`)}`);
    if (!tokenIsOurs(debug, c.cfg.appId)) throw new Error('the token is not a valid user token of this app');
    if (/^[0-9]{3,30}$/.test(String(debug?.data?.user_id ?? ''))) userHash = metaUserHash(String(debug.data.user_id));
    const exp = Number(debug?.data?.expires_at ?? 0);
    expiresAt = exp > 0 ? new Date(exp * 1000) : (long.expiresIn ? new Date(now.getTime() + long.expiresIn * 1000) : null);
    const perms = await metaFetch(`${graphBase()}/me/permissions?access_token=${encodeURIComponent(token)}`);
    missing = missingScopes(perms); granted = grantedScopes(perms);
  } catch (e) {
    await db.query(`UPDATE meta_connections SET last_error = $2, updated_at = $3 WHERE company_id = $1`, [actor.companyId, `OAuth: ${safeMetaError(e)}`, now]);
    await auditCo(db, who, 'oauth_failed', 'meta_connection', null, undefined, { stage: 'exchange' });
    return page(502, false, 'فيسبوك رفض الربط', 'جرب تاني بعد شوية.');
  }
  const missingRequired = missing.filter((s) => (META_SCOPES_REQUIRED as readonly string[]).includes(s));
  if (missingRequired.length) {
    await auditCo(db, who, 'oauth_incomplete', 'meta_connection', null, undefined, { missingScopes: missingRequired });
    return page(400, false, 'الصلاحيات ناقصة — الربط ما اتحفظش', `اسمح بالصلاحيات دي وابدأ الربط تاني: ${missingRequired.join('، ')}. الربط القديم (لو موجود) فضل زي ما هو.`);
  }
  const conn = await db.tx(async (q) => {
    const old = await one(q, `SELECT id, meta_user_hash FROM meta_connections WHERE company_id = $1 FOR UPDATE`, [actor.companyId]);
    const row = await one(q, `INSERT INTO meta_connections (company_id, status, access_token, token_expires_at, meta_user_hash, scopes, missing_scopes,
          connected_by_user, connected_at, last_checked_at, last_error, disconnected_at, updated_at)
        VALUES ($1,'active',$2,$3,$4,$5,$6,$7,$8,$8,NULL,NULL,$8)
        ON CONFLICT (company_id) DO UPDATE SET status = 'active', access_token = EXCLUDED.access_token, token_expires_at = EXCLUDED.token_expires_at,
          meta_user_hash = EXCLUDED.meta_user_hash, scopes = EXCLUDED.scopes, missing_scopes = EXCLUDED.missing_scopes,
          connected_by_user = EXCLUDED.connected_by_user, connected_at = EXCLUDED.connected_at, last_checked_at = EXCLUDED.last_checked_at,
          last_error = NULL, disconnected_at = NULL, updated_at = EXCLUDED.updated_at RETURNING id`,
      [actor.companyId, seal(token), expiresAt, userHash, granted, missing, actor.userId, now]);
    // another Meta person connected the company: what the previous identity reached is verified again by discovery
    if (old && old.meta_user_hash && old.meta_user_hash !== userHash) {
      await q.query(`UPDATE meta_assets SET page_token = NULL WHERE company_id = $1`, [actor.companyId]);
    }
    await auditCo(q, who, old ? 'reconnected' : 'connected', 'meta_connection', row.id, undefined, { missingOptional: missing, insights: insightsGranted(granted) });
    return row;
  });
  let found = '';
  try {
    const d = await discoverAssets(db, actor.companyId, token, now);
    found = ` اتلقى ${d.adAccounts} حساب إعلانات و${d.pages} صفحة.`;
  } catch (e) { await db.query(`UPDATE meta_connections SET last_error = $2 WHERE id = $1`, [conn.id, `Discovery: ${safeMetaError(e)}`]); }
  return page(200, true, 'تم ربط Meta لشركتك', `الربط اتحفظ.${found}` + (insightsGranted(granted) ? '' : ' (صلاحية ads_read ما اتسمحتش — أرقام الصرف مش متاحة.)'));
}

// ------------------------------------------------------------------ publishing (also run by tests directly)
interface PubCtx { db: Db; now: () => Date }

/** what must hold before anything is sent to Meta; each problem is a field + a sentence */
export async function preflight(q: Q, companyId: string, campaignId: string, now: Date): Promise<{ field: string; message: string }[]> {
  const out: { field: string; message: string }[] = [];
  const c = await one(q, `SELECT * FROM meta_ad_campaigns WHERE id = $1 AND company_id = $2`, [campaignId, companyId]);
  if (!c) return [{ field: 'campaign', message: 'not found' }];
  if (c.origin !== 'valunivo') out.push({ field: 'campaign', message: 'an imported campaign is never re-created on Meta' });
  const conn = await one(q, `SELECT status, scopes, token_expires_at FROM meta_connections WHERE company_id = $1`, [companyId]);
  if (!conn || conn.status !== 'active') out.push({ field: 'connection', message: 'Meta is not connected (connect / reconnect first)' });
  else {
    if (conn.token_expires_at && new Date(conn.token_expires_at) <= now) out.push({ field: 'connection', message: 'the Meta token expired — reconnect' });
    const miss = REQUIRED_TO_PUBLISH.filter((s) => !(conn.scopes ?? []).includes(s));
    if (miss.length) out.push({ field: 'connection', message: `missing Meta permissions: ${miss.join(', ')}` });
  }
  const acct = await one(q, `SELECT * FROM meta_assets WHERE id = $1 AND company_id = $2 AND kind = 'ad_account'`, [c.ad_account_id, companyId]);
  if (!acct || !usableForAds(acct)) out.push({ field: 'adAccountId', message: 'the ad account is not (or no longer) available to the company' });
  const sets = (await q.query(`SELECT * FROM meta_ad_sets WHERE campaign_id = $1 AND company_id = $2 ORDER BY created_at`, [c.id, companyId])).rows;
  if (!sets.length) out.push({ field: 'adSets', message: 'the campaign has no ad set' });
  for (const s of sets) {
    if (s.end_time && new Date(s.end_time) <= now) out.push({ field: `adSets.${s.name}`, message: 'the end time has passed' });
    if (!c.daily_budget && !c.lifetime_budget && !s.daily_budget && !s.lifetime_budget) out.push({ field: `adSets.${s.name}`, message: 'no budget' });
    const ads = (await q.query(`SELECT a.*, cr.page_id, cr.image_hash, cr.image_file_id, cr.ad_account_id AS cr_account FROM meta_ads a
        LEFT JOIN meta_ad_creatives cr ON cr.id = a.creative_id AND cr.company_id = a.company_id WHERE a.ad_set_id = $1 AND a.company_id = $2`, [s.id, companyId])).rows;
    if (!ads.length) out.push({ field: `adSets.${s.name}`, message: 'the ad set has no ad' });
    for (const a of ads) {
      if (!a.creative_id) { out.push({ field: `ads.${a.name}`, message: 'the ad has no creative' }); continue; }
      if (a.cr_account !== c.ad_account_id) out.push({ field: `ads.${a.name}`, message: 'the creative belongs to another ad account' });
      if (!a.image_hash && !a.image_file_id) out.push({ field: `ads.${a.name}`, message: 'the creative has no image' });
      const pg = a.page_id ? await one(q, `SELECT * FROM meta_assets WHERE id = $1 AND company_id = $2 AND kind = 'page'`, [a.page_id, companyId]) : null;
      if (!pg || !usableForAds(pg)) out.push({ field: `ads.${a.name}`, message: 'the Facebook page is not (or no longer) authorized for the company' });
      if (c.project_id && pg && !(await one(q, `SELECT 1 FROM meta_project_assets WHERE project_id = $1 AND asset_id = $2 AND company_id = $3`, [c.project_id, pg.id, companyId]))) {
        out.push({ field: `ads.${a.name}`, message: 'the page is not assigned to the campaign\'s project' });
      }
    }
  }
  if (c.project_id && acct && !(await one(q, `SELECT 1 FROM meta_project_assets WHERE project_id = $1 AND asset_id = $2 AND company_id = $3`, [c.project_id, acct.id, companyId]))) {
    out.push({ field: 'adAccountId', message: 'the ad account is not assigned to the campaign\'s project' });
  }
  if (c.lead_campaign_id && !(await one(q, `SELECT 1 FROM lead_campaigns WHERE id = $1 AND marketing_company_id = $2`, [c.lead_campaign_id, companyId]))) {
    out.push({ field: 'leadCampaignId', message: 'the CRM campaign is not the company\'s' });
  }
  return out;
}

/** an object Meta may already have created on an attempt whose answer was lost: found by its exact name, created after `since` */
async function existing(edge: string, name: string, since: Date | null, token: string): Promise<string | null> {
  const f = encodeURIComponent(JSON.stringify([{ field: 'name', operator: 'EQUAL', value: name }]));
  const r = await graph(`${edge}?fields=id,name,created_time&filtering=${f}&limit=10`, token);
  const hits = (Array.isArray(r?.data) ? r.data : []).filter((x: any) => x?.name === name && META_ID.test(String(x?.id))
    && (!since || !x.created_time || new Date(x.created_time).getTime() >= since.getTime() - 60_000));
  if (hits.length > 1) throw Object.assign(new Error(`Meta has ${hits.length} objects named «${name}» — resolve on Meta, then retry`), { ambiguous: true });
  return hits.length ? String(hits[0].id) : null;
}

/**
 * Publishes one APPROVED campaign: Campaign → Ad Sets → (image, Creative) → Ads, each created PAUSED and its Meta id stored
 * the moment Meta confirms it, so a retry continues where it stopped and never creates twice (an attempt whose answer was
 * lost is looked up by name first). The campaign is ACTIVE / PAUSED only once Meta has confirmed every object; any failure
 * leaves ERROR with Meta's diagnostic. Only one publisher at a time (the APPROVED → PUBLISHING claim).
 */
export async function publishCampaign(x: PubCtx, p: { companyId: string; userId: string | null }, id: string) {
  const { db } = x;
  const now = x.now();
  const c = await one(db, `UPDATE meta_ad_campaigns SET lifecycle = 'PUBLISHING', publishing_since = $3, publish_attempts = publish_attempts + 1, updated_at = $3
      WHERE id = $1 AND company_id = $2 AND origin = 'valunivo'
        AND (lifecycle IN ('APPROVED', 'ERROR') OR (lifecycle = 'PUBLISHING' AND publishing_since < $3::timestamptz - interval '5 minutes'))
        AND (lifecycle <> 'ERROR' OR decided_at IS NOT NULL)
      RETURNING *`, [id, p.companyId, now]);
  if (!c) throw conflict('الحملة مش جاهزة للنشر (لازم تكون «معتمدة»، أو فيه نشر شغال دلوقتي)');
  const fail = async (e: unknown, problems?: unknown) => {
    const info = problems ? { message: 'preflight', problems, at: x.now().toISOString() } : metaErrorInfo(e, safeMetaError, x.now());
    await db.query(`UPDATE meta_ad_campaigns SET lifecycle = 'ERROR', last_error = $3, publishing_since = NULL, updated_at = $4 WHERE id = $1 AND company_id = $2`,
      [id, p.companyId, JSON.stringify(info), x.now()]);
    await auditCo(db, p, 'publish_failed', 'meta_ad_campaign', id, undefined, { error: problems ? 'preflight' : (info as any).message });
    return { ok: false as const, lifecycle: 'ERROR' as Lifecycle, error: info };
  };
  const problems = await preflight(db, p.companyId, id, now);
  if (problems.length) return fail(null, problems);
  const token = await companyToken(db, p.companyId, now);
  if (!token) return fail(new Error('Meta is not connected'));
  const acct = await one(db, `SELECT * FROM meta_assets WHERE id = $1 AND company_id = $2`, [c.ad_account_id, p.companyId]);
  const act = `act_${acct.external_id}`;
  const retry = c.publish_attempts > 1;
  const since = c.decided_at ? new Date(c.decided_at) : new Date(c.created_at);
  const job = await startJob(db, p.companyId, 'publish', p.userId);
  const created: string[] = [];
  try {
    // live capability check: the account still exists for this identity and can run ads
    const live = await graph(`${act}?fields=account_status,currency`, token);
    if (live?.account_status != null && ![1, 3, 7, 8, 9].includes(Number(live.account_status))) throw new Error(`the ad account cannot run ads (status ${live.account_status})`);
    let metaCampaign: string | null = c.meta_campaign_id;
    if (!metaCampaign) {
      metaCampaign = retry ? await existing(`${act}/campaigns`, c.name, since, token) : null;
      if (!metaCampaign) {
        const r = await post(`${act}/campaigns`, token, {
          name: c.name, objective: c.objective, status: 'PAUSED', special_ad_categories: c.special_ad_categories ?? [], buying_type: 'AUCTION',
          daily_budget: c.daily_budget ?? undefined, lifetime_budget: c.lifetime_budget ?? undefined, bid_strategy: c.bid_strategy ?? undefined,
          // ad-set budgets (no campaign budget): Meta asks whether ad sets may share budget — they do not
          ...(c.daily_budget || c.lifetime_budget ? {} : { is_adset_budget_sharing_enabled: false }),
        });
        if (!META_ID.test(String(r?.id))) throw new Error('Meta did not return the campaign id');
        metaCampaign = String(r.id); created.push('campaign');
      }
      await db.query(`UPDATE meta_ad_campaigns SET meta_campaign_id = $3, meta_status = 'PAUSED', updated_at = $4 WHERE id = $1 AND company_id = $2`, [id, p.companyId, metaCampaign, x.now()]);
    }
    const sets = (await db.query(`SELECT * FROM meta_ad_sets WHERE campaign_id = $1 AND company_id = $2 ORDER BY created_at`, [id, p.companyId])).rows;
    for (const s of sets) {
      let metaSet: string | null = s.meta_adset_id;
      if (!metaSet) {
        metaSet = retry ? await existing(`${metaCampaign}/adsets`, s.name, since, token) : null;
        if (!metaSet) {
          const r = await post(`${act}/adsets`, token, {
            name: s.name, campaign_id: metaCampaign, status: 'PAUSED', optimization_goal: s.optimization_goal, billing_event: s.billing_event,
            bid_strategy: s.bid_strategy ?? undefined, bid_amount: s.bid_amount ?? undefined, daily_budget: s.daily_budget ?? undefined,
            lifetime_budget: s.lifetime_budget ?? undefined, start_time: s.start_time ? new Date(s.start_time).toISOString() : undefined,
            end_time: s.end_time ? new Date(s.end_time).toISOString() : undefined, targeting: s.targeting,
            promoted_object: s.promoted_object ?? undefined, destination_type: s.destination_type && s.destination_type !== 'NONE' ? s.destination_type : undefined,
          });
          if (!META_ID.test(String(r?.id))) throw new Error('Meta did not return the ad set id');
          metaSet = String(r.id); created.push(`adset ${s.name}`);
        }
        await db.query(`UPDATE meta_ad_sets SET meta_adset_id = $3, meta_status = 'PAUSED', updated_at = $4 WHERE id = $1 AND company_id = $2`, [s.id, p.companyId, metaSet, x.now()]);
      }
      const ads = (await db.query(`SELECT * FROM meta_ads WHERE ad_set_id = $1 AND company_id = $2 ORDER BY created_at`, [s.id, p.companyId])).rows;
      for (const a of ads) {
        if (a.meta_ad_id) continue;
        const cr = await one(db, `SELECT * FROM meta_ad_creatives WHERE id = $1 AND company_id = $2`, [a.creative_id, p.companyId]);
        let metaCreative: string | null = cr.meta_creative_id;
        if (!metaCreative) {
          let hash: string | null = cr.image_hash;
          if (!hash && cr.image_file_id) {
            // the image comes from R2 (never from the database) and is uploaded to the ad account's image library
            const bytes = await readFileBytes(db, null, cr.image_file_id);
            const r = await post(`${act}/adimages`, token, { bytes: bytes.toString('base64') });
            const img: any = Object.values(r?.images ?? {})[0];
            hash = typeof img?.hash === 'string' && /^[0-9a-f]{16,64}$/.test(img.hash) ? img.hash : null;
            if (!hash) throw new Error('Meta did not return the image hash');
            await db.query(`UPDATE meta_ad_creatives SET image_hash = $3, updated_at = $4 WHERE id = $1 AND company_id = $2`, [cr.id, p.companyId, hash, x.now()]);
          }
          const page = await one(db, `SELECT external_id FROM meta_assets WHERE id = $1 AND company_id = $2`, [cr.page_id, p.companyId]);
          const ig = cr.instagram_id ? await one(db, `SELECT external_id FROM meta_assets WHERE id = $1 AND company_id = $2 AND access IN ('OWNED','AGENCY_ACCESS')`, [cr.instagram_id, p.companyId]) : null;
          metaCreative = retry ? await existing(`${act}/adcreatives`, cr.name, since, token) : null;
          if (!metaCreative) {
            const spec = storySpec({ name: cr.name, message: cr.message, headline: cr.headline, description: cr.description, linkUrl: cr.link_url,
              callToAction: cr.call_to_action, leadFormId: cr.lead_form_id, whatsapp: cr.whatsapp, imageHash: hash }, page.external_id, ig?.external_id ?? null);
            const r = await post(`${act}/adcreatives`, token, { name: cr.name, object_story_spec: spec });
            if (!META_ID.test(String(r?.id))) throw new Error('Meta did not return the creative id');
            metaCreative = String(r.id); created.push(`creative ${cr.name}`);
          }
          await db.query(`UPDATE meta_ad_creatives SET meta_creative_id = $3, updated_at = $4 WHERE id = $1 AND company_id = $2`, [cr.id, p.companyId, metaCreative, x.now()]);
        }
        let metaAd = retry ? await existing(`${metaSet}/ads`, a.name, since, token) : null;
        if (!metaAd) {
          const r = await post(`${act}/ads`, token, { name: a.name, adset_id: metaSet, creative: { creative_id: metaCreative }, status: 'PAUSED' });
          if (!META_ID.test(String(r?.id))) throw new Error('Meta did not return the ad id');
          metaAd = String(r.id); created.push(`ad ${a.name}`);
        }
        await db.query(`UPDATE meta_ads SET meta_ad_id = $3, meta_creative_id = $4, meta_status = 'PAUSED', updated_at = $5 WHERE id = $1 AND company_id = $2`,
          [a.id, p.companyId, metaAd, metaCreative, x.now()]);
      }
    }
    // everything exists on Meta (paused). Started only when the campaign says so, top-down after the children.
    let lifecycle: Lifecycle = 'PAUSED';
    if (c.start_after_publish) {
      const ads = (await db.query(`SELECT a.meta_ad_id FROM meta_ads a JOIN meta_ad_sets s ON s.id = a.ad_set_id WHERE s.campaign_id = $1 AND a.company_id = $2`, [id, p.companyId])).rows;
      for (const a of ads) await post(a.meta_ad_id, token, { status: 'ACTIVE' });
      for (const s of (await db.query(`SELECT meta_adset_id FROM meta_ad_sets WHERE campaign_id = $1 AND company_id = $2`, [id, p.companyId])).rows) await post(s.meta_adset_id, token, { status: 'ACTIVE' });
      await post(metaCampaign!, token, { status: 'ACTIVE' });
      await db.query(`UPDATE meta_ads SET meta_status = 'ACTIVE' WHERE company_id = $1 AND ad_set_id IN (SELECT id FROM meta_ad_sets WHERE campaign_id = $2)`, [p.companyId, id]);
      await db.query(`UPDATE meta_ad_sets SET meta_status = 'ACTIVE' WHERE company_id = $1 AND campaign_id = $2`, [p.companyId, id]);
      lifecycle = 'ACTIVE';
    }
    // the campaign exists on Meta now whatever happens to the lead link: a link the office / another company's mapping
    // stands in the way of is left out (savepoint) and becomes a conflict for review — the publish itself stands
    let refused: MappingConflict | null = null;
    await db.tx(async (q) => {
      await q.query(`UPDATE meta_ad_campaigns SET lifecycle = $3, meta_status = $4, published_at = $5, publishing_since = NULL, last_error = NULL, updated_at = $5
          WHERE id = $1 AND company_id = $2`, [id, p.companyId, lifecycle, lifecycle === 'ACTIVE' ? 'ACTIVE' : 'PAUSED', x.now()]);
      if (c.lead_campaign_id) {
        await q.query('SAVEPOINT lead_link');
        try { await linkLeadCampaign(q, p.companyId, c.lead_campaign_id, metaCampaign!); await q.query('RELEASE SAVEPOINT lead_link'); }
        catch (e) { if (!(e instanceof MappingConflict)) throw e; await q.query('ROLLBACK TO SAVEPOINT lead_link'); refused = e; }
      }
      await auditCo(q, p, 'published', 'meta_ad_campaign', id, undefined, { metaCampaignId: metaCampaign, created, lifecycle, leadLink: refused ? 'conflict' : c.lead_campaign_id ? 'linked' : null });
    });
    const leadLink = refused ? { linked: false, conflictId: await recordConflict(db, { kind: 'lead_mapping', externalId: metaCampaign!, claimant: p.companyId,
      holder: (refused as MappingConflict).holderCompany, claimantLeadCampaign: c.lead_campaign_id, holderLeadCampaign: (refused as MappingConflict).holderLeadCampaign,
      details: { via: 'publish' } }, x.now()) } : null;
    await endJob(db, job, 'succeeded', { created, leadLinkConflict: !!refused }, null, x.now());
    return { ok: true as const, lifecycle, metaCampaignId: metaCampaign, created, ...(leadLink ? { leadLink } : {}) };
  } catch (e: any) {
    await endJob(db, job, 'failed', { created, outcomeUnknown: outcomeUnknown(e) }, safeMetaError(e), x.now());
    return fail(e);
  }
}

/**
 * A Meta campaign's leads are already routed by a CRM campaign that is not this company's (the office's — no marketing
 * company — or another company's). Thrown inside the transaction so the whole operation is rolled back; the caller
 * records the conflict afterwards (recordConflict) and answers 409. Never names the other company to the caller.
 */
export class MappingConflict extends Error {
  constructor(readonly metaCampaignId: string, readonly leadCampaignId: string, readonly holderLeadCampaign: string, readonly holderCompany: string | null) {
    super('lead_mapping_conflict');
  }
}

/**
 * The Meta campaign feeds the company's CRM campaign: its leads land there (meta_sync.ts takeMetaLead). Every CRM campaign
 * that maps it is looked at first (under a per-Meta-campaign lock): one of the company's OWN is freed (a Meta campaign
 * feeds one CRM campaign); one of the office's or another company's — active or not — is never touched: MappingConflict.
 * Historical leads and their attribution are never changed here.
 */
async function linkLeadCampaign(q: Q, companyId: string, leadCampaignId: string, metaCampaignId: string) {
  await q.query(`SELECT pg_advisory_xact_lock(hashtextextended('meta_campaign_link:' || $1, 0))`, [metaCampaignId]);
  const lc = await one(q, `SELECT id FROM lead_campaigns WHERE id = $1 AND marketing_company_id = $2 FOR UPDATE`, [leadCampaignId, companyId]);
  if (!lc) throw forbidden('الحملة دي مش بتاعة الشركة');
  const holders = (await q.query(`SELECT id, marketing_company_id FROM lead_campaigns WHERE $1 = ANY(meta_campaign_ids) AND id <> $2 ORDER BY id FOR UPDATE`,
    [metaCampaignId, leadCampaignId])).rows;
  const foreign = holders.find((h) => h.marketing_company_id !== companyId);
  if (foreign) throw new MappingConflict(metaCampaignId, leadCampaignId, foreign.id, foreign.marketing_company_id ?? null);
  if (holders.length) {
    await q.query(`UPDATE lead_campaigns SET meta_campaign_ids = array_remove(meta_campaign_ids, $2) WHERE id = ANY($1::uuid[]) AND marketing_company_id = $3`,
      [holders.map((h) => h.id), metaCampaignId, companyId]);
  }
  await q.query(`UPDATE lead_campaigns SET meta_campaign_ids = array_append(meta_campaign_ids, $2) WHERE id = $1 AND NOT ($2 = ANY(meta_campaign_ids))`, [leadCampaignId, metaCampaignId]);
}

/** a refused link → its open conflict (recorded after the rollback) and the 409 the company sees */
async function mappingRefused(db: Db, companyId: string, e: MappingConflict, now: Date, via: string): Promise<AppError> {
  const id = await recordConflict(db, { kind: 'lead_mapping', externalId: e.metaCampaignId, claimant: companyId, holder: e.holderCompany,
    claimantLeadCampaign: e.leadCampaignId, holderLeadCampaign: e.holderLeadCampaign, details: { via } }, now);
  return new AppError('conflict', 'حملة Meta دي مربوطة بحملة CRM تانية مش بتاعة الشركة — اتسجّلت للمراجعة عند الإدارة، وما اتغيرش أي حاجة',
    { reason: 'lead_mapping_conflict', conflictId: id, metaCampaignId: e.metaCampaignId, holder: e.holderCompany ? 'another_company' : 'office' });
}

// ------------------------------------------------------------------ import / sync from Meta
const CAMPAIGN_FIELDS = 'id,name,objective,status,effective_status,daily_budget,lifetime_budget,bid_strategy,special_ad_categories,buying_type,created_time,updated_time,account_id';
const ADSET_FIELDS = 'id,name,status,effective_status,optimization_goal,billing_event,bid_strategy,bid_amount,daily_budget,lifetime_budget,start_time,end_time,targeting,promoted_object,destination_type,updated_time';
const AD_FIELDS = 'id,name,status,effective_status,adset_id,creative{id},updated_time';

/**
 * Brings the Meta campaigns of one of the company's ad accounts in (or refreshes them): stored with their Meta ids, never
 * re-created on Meta. A Meta campaign another VALUNIVO company already manages is skipped (counted, not named). Children
 * (ad sets, ads) are re-read only when the campaign changed on Meta since the last sync (incremental).
 */
export async function importAccount(db: Db, companyId: string, assetId: string, token: string, now: Date,
  opts: { only?: string[] | null; projectId?: string | null; leadCampaignId?: string | null; userId?: string | null; budget?: Budget } = {}) {
  const acct = await one(db, `SELECT * FROM meta_assets WHERE id = $1 AND company_id = $2 AND kind = 'ad_account'`, [assetId, companyId]);
  if (!acct) throw notFound('حساب الإعلانات مش موجود');
  if (!usableForAds(acct)) throw conflict('حساب الإعلانات ده مش متاح للشركة دلوقتي');
  const stats = { imported: 0, updated: 0, unchanged: 0, managedElsewhere: 0, tookOver: 0, leadMappingConflicts: 0, adSets: 0, ads: 0 };
  const list = await allOf(`act_${acct.external_id}/campaigns?fields=${CAMPAIGN_FIELDS}&limit=100`, token, 20);
  const only = opts.only ? new Set(opts.only) : null;
  for (const m of list.data) {
    if (opts.budget && !opts.budget.left()) return { ...stats, complete: false };
    const mid = String(m?.id ?? '');
    if (!META_ID.test(mid) || (only && !only.has(mid))) continue;
    const updated = metaTime(m.updated_time);
    const old = await one(db, `SELECT id, meta_updated_time, ad_account_id FROM meta_ad_campaigns WHERE meta_campaign_id = $1 AND company_id = $2`, [mid, companyId]);
    const fresh = !old || !old.meta_updated_time || !updated || updated.getTime() !== new Date(old.meta_updated_time).getTime();
    const lc = lifecycleFromMeta(m.status, m.effective_status);
    let row: any;
    try { row = await db.tx(async (q) => {
      await q.query(`SELECT pg_advisory_xact_lock(hashtext('meta_campaign:' || $1))`, [mid]);
      // Another company's CURRENT record of this Meta campaign. It follows the ad account's claim, not who imported first:
      // while that company still holds the account it keeps the campaign (a conflict for review — this company should not
      // even reach it); once its claim has ended (released / displaced / revoked) its record is kept as history
      // (superseded) and this company — which holds the account now — takes the campaign over. Its leads' routing
      // (lead_campaigns) and attribution are NOT moved (F-1): a link asked for here is refused if they stand in the way.
      const other = await one(q, `SELECT c.id, c.company_id, (${HELD}) AS held FROM meta_ad_campaigns c
          WHERE c.meta_campaign_id = $1 AND c.company_id <> $2 AND c.superseded_at IS NULL FOR UPDATE OF c`, [mid, companyId]);
      if (other?.held) return { held: other.company_id };
      if (other) {
        await q.query(`UPDATE meta_ad_campaigns SET superseded_at = $2, external_access = 'lost', updated_at = $2 WHERE id = $1`, [other.id, now]);
      }
      const r = await one(q, `INSERT INTO meta_ad_campaigns (company_id, ad_account_id, project_id, lead_campaign_id, meta_campaign_id, origin, lifecycle, name, objective,
            special_ad_categories, buying_type, daily_budget, lifetime_budget, bid_strategy, meta_status, effective_status, meta_created_time, meta_updated_time,
            last_synced_at, created_by_user, external_access)
          VALUES ($1,$2,$3,$4,$5,'imported',$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,'ok')
          ON CONFLICT (company_id, meta_campaign_id) WHERE meta_campaign_id IS NOT NULL DO UPDATE SET name = EXCLUDED.name, objective = EXCLUDED.objective,
            superseded_at = NULL, superseded_by = NULL,
            special_ad_categories = EXCLUDED.special_ad_categories, daily_budget = EXCLUDED.daily_budget, lifetime_budget = EXCLUDED.lifetime_budget,
            bid_strategy = EXCLUDED.bid_strategy, meta_status = EXCLUDED.meta_status, effective_status = EXCLUDED.effective_status,
            meta_updated_time = EXCLUDED.meta_updated_time, last_synced_at = EXCLUDED.last_synced_at,
            -- a campaign seen again on another ad account of the company: its access changed
            external_access = CASE WHEN meta_ad_campaigns.ad_account_id <> EXCLUDED.ad_account_id THEN 'changed' ELSE 'ok' END,
            ad_account_id = EXCLUDED.ad_account_id,
            lifecycle = CASE WHEN meta_ad_campaigns.lifecycle IN ('ACTIVE', 'PAUSED', 'ARCHIVED') THEN EXCLUDED.lifecycle ELSE meta_ad_campaigns.lifecycle END,
            project_id = COALESCE(meta_ad_campaigns.project_id, EXCLUDED.project_id), lead_campaign_id = COALESCE(meta_ad_campaigns.lead_campaign_id, EXCLUDED.lead_campaign_id),
            updated_at = EXCLUDED.last_synced_at
          WHERE meta_ad_campaigns.company_id = EXCLUDED.company_id
          RETURNING id, (xmax = 0) AS inserted, lead_campaign_id`,
        [companyId, acct.id, opts.projectId ?? null, opts.leadCampaignId ?? null, mid, lc, String(m.name ?? mid).slice(0, 400) || mid,
          m.objective ? String(m.objective) : null, Array.isArray(m.special_ad_categories) ? m.special_ad_categories.map(String) : [],
          m.buying_type ? String(m.buying_type) : null, intOrNull(m.daily_budget), intOrNull(m.lifetime_budget), m.bid_strategy ? String(m.bid_strategy) : null,
          m.status ? String(m.status) : null, m.effective_status ? String(m.effective_status) : null, metaTime(m.created_time), updated, now, opts.userId ?? null]);
      if (r?.inserted) await auditCo(q, { companyId, userId: opts.userId ?? null }, 'campaign_imported', 'meta_ad_campaign', r.id, undefined, { metaCampaignId: mid });
      if (other && r) {
        await q.query(`UPDATE meta_ad_campaigns SET superseded_by = $2 WHERE id = $1`, [other.id, r.id]);
        await audit(q, null, 'meta_agency.campaign_superseded', 'meta_ad_campaign', other.id, { company: other.company_id },
          { company: other.company_id, metaCampaignId: mid, nowHeldBy: companyId, record: r.id });
        stats.tookOver++;
      }
      // linked when this import asks for it, or the first time the campaign comes in with one; a refresh never re-links
      if (r?.lead_campaign_id && (r.inserted || opts.leadCampaignId)) await linkLeadCampaign(q, companyId, r.lead_campaign_id, mid);
      return r;
    }); } catch (e) {
      if (!(e instanceof MappingConflict)) throw e;
      // the whole campaign is left as it was (nothing imported, nothing superseded) — a conflict for review
      await mappingRefused(db, companyId, e, now, 'import');
      stats.leadMappingConflicts++;
      continue;
    }
    if (row?.held) {
      stats.managedElsewhere++;
      await recordConflict(db, { kind: 'campaign_held', externalId: mid, claimant: companyId, holder: row.held, details: { account: acct.external_id } }, now);
      continue;
    }
    if (!row) { stats.managedElsewhere++; continue; }
    if (row.inserted) stats.imported++; else if (fresh) stats.updated++; else stats.unchanged++;
    if (fresh) {
      const s = await importChildren(db, companyId, row.id, mid, token, now);
      stats.adSets += s.adSets; stats.ads += s.ads;
    }
  }
  return { ...stats, complete: list.complete };
}

async function importChildren(db: Db, companyId: string, campaignRow: string, metaCampaign: string, token: string, now: Date) {
  const sets = await allOf(`${metaCampaign}/adsets?fields=${ADSET_FIELDS}&limit=100`, token, 10);
  const map = new Map<string, string>();
  for (const s of sets.data) {
    if (!META_ID.test(String(s?.id))) continue;
    const r = await one(db, `INSERT INTO meta_ad_sets (company_id, campaign_id, meta_adset_id, name, optimization_goal, billing_event, bid_strategy, bid_amount,
          destination_type, daily_budget, lifetime_budget, start_time, end_time, targeting, promoted_object, meta_status, effective_status, last_synced_at)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)
        ON CONFLICT (company_id, meta_adset_id) WHERE meta_adset_id IS NOT NULL DO UPDATE SET name = EXCLUDED.name, optimization_goal = EXCLUDED.optimization_goal,
          billing_event = EXCLUDED.billing_event, bid_strategy = EXCLUDED.bid_strategy, bid_amount = EXCLUDED.bid_amount, destination_type = EXCLUDED.destination_type,
          daily_budget = EXCLUDED.daily_budget, lifetime_budget = EXCLUDED.lifetime_budget, start_time = EXCLUDED.start_time, end_time = EXCLUDED.end_time,
          targeting = EXCLUDED.targeting, promoted_object = EXCLUDED.promoted_object, meta_status = EXCLUDED.meta_status, effective_status = EXCLUDED.effective_status,
          last_synced_at = EXCLUDED.last_synced_at, updated_at = EXCLUDED.last_synced_at
        WHERE meta_ad_sets.company_id = EXCLUDED.company_id RETURNING id`,
      [companyId, campaignRow, String(s.id), String(s.name ?? s.id).slice(0, 400) || String(s.id), s.optimization_goal ?? null, s.billing_event ?? null,
        s.bid_strategy ?? null, intOrNull(s.bid_amount), s.destination_type ?? null, intOrNull(s.daily_budget), intOrNull(s.lifetime_budget),
        metaTime(s.start_time), metaTime(s.end_time), JSON.stringify(s.targeting ?? {}), s.promoted_object ? JSON.stringify(s.promoted_object) : null,
        s.status ?? null, s.effective_status ?? null, now]);
    if (r) map.set(String(s.id), r.id);
  }
  const ads = await allOf(`${metaCampaign}/ads?fields=${AD_FIELDS}&limit=200`, token, 10);
  let n = 0;
  for (const a of ads.data) {
    const set = map.get(String(a?.adset_id ?? ''));
    if (!META_ID.test(String(a?.id)) || !set) continue;
    await db.query(`INSERT INTO meta_ads (company_id, ad_set_id, meta_ad_id, meta_creative_id, name, meta_status, effective_status, last_synced_at)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
        ON CONFLICT (company_id, meta_ad_id) WHERE meta_ad_id IS NOT NULL DO UPDATE SET ad_set_id = EXCLUDED.ad_set_id, meta_creative_id = EXCLUDED.meta_creative_id,
          name = EXCLUDED.name, meta_status = EXCLUDED.meta_status, effective_status = EXCLUDED.effective_status, last_synced_at = EXCLUDED.last_synced_at,
          updated_at = EXCLUDED.last_synced_at
        WHERE meta_ads.company_id = EXCLUDED.company_id`,
      [companyId, set, String(a.id), META_ID.test(String(a?.creative?.id ?? '')) ? String(a.creative.id) : null, String(a.name ?? a.id).slice(0, 400) || String(a.id),
        a.status ?? null, a.effective_status ?? null, now]);
    n++;
  }
  return { adSets: map.size, ads: n };
}

/** every campaign of the company that exists on Meta: its state from Meta; access lost when Meta refuses it */
export async function syncCompanyCampaigns(db: Db, companyId: string, token: string, now: Date, budget: Budget) {
  // only what the company still holds (123): a campaign on an ad account whose claim ended, or a record superseded by
  // the company that holds the account now, is history — never read or refreshed with this company's token
  await db.query(`UPDATE meta_ad_campaigns c SET external_access = 'lost', updated_at = $2 WHERE c.company_id = $1 AND c.meta_campaign_id IS NOT NULL
      AND c.external_access <> 'lost' AND NOT (${HELD})`, [companyId, now]);
  const rows = (await db.query(`SELECT c.id, c.meta_campaign_id, c.meta_updated_time, c.lifecycle, a.external_id AS account FROM meta_ad_campaigns c
      JOIN meta_assets a ON a.id = c.ad_account_id WHERE c.company_id = $1 AND c.meta_campaign_id IS NOT NULL AND c.lifecycle <> 'PUBLISHING' AND ${HELD}
      ORDER BY c.last_synced_at NULLS FIRST LIMIT 100`, [companyId])).rows;
  let complete = true; let changed = 0; let lost = 0; const errors: string[] = [];
  for (const c of rows) {
    if (!budget.left()) { complete = false; break; }
    try {
      const m = await graph(`${c.meta_campaign_id}?fields=${CAMPAIGN_FIELDS}`, token);
      const moved = accountNumber(m?.account_id) && accountNumber(m?.account_id) !== c.account;
      const updated = metaTime(m.updated_time);
      const fresh = !c.meta_updated_time || !updated || updated.getTime() !== new Date(c.meta_updated_time).getTime();
      await db.query(`UPDATE meta_ad_campaigns SET name = $3, meta_status = $4, effective_status = $5, daily_budget = $6, lifetime_budget = $7, meta_updated_time = $8,
          last_synced_at = $9, external_access = $10, lifecycle = CASE WHEN (published_at IS NOT NULL OR origin = 'imported') AND lifecycle <> 'PUBLISHING' THEN $11 ELSE lifecycle END, updated_at = $9
          WHERE id = $1 AND company_id = $2`,
        [c.id, companyId, String(m.name ?? '').slice(0, 400) || c.meta_campaign_id, m.status ?? null, m.effective_status ?? null, intOrNull(m.daily_budget),
          intOrNull(m.lifetime_budget), updated, now, moved ? 'changed' : 'ok', lifecycleFromMeta(m.status, m.effective_status)]);
      if (fresh) { changed++; await importChildren(db, companyId, c.id, c.meta_campaign_id, token, now); }
    } catch (e) {
      if (isRateLimited(e)) { complete = false; errors.push(safeMetaError(e)); break; }
      if (isPermissionError(e) || Number((e as any)?.metaCode) === 100) {
        lost++;
        await db.query(`UPDATE meta_ad_campaigns SET external_access = 'lost', last_synced_at = $3, updated_at = $3 WHERE id = $1 AND company_id = $2`, [c.id, companyId, now]);
      } else { complete = false; errors.push(safeMetaError(e)); }
    }
  }
  return { complete, checked: rows.length, changed, lost, errors };
}

/**
 * The company's lead ads: the leads of each of its Meta campaigns linked to a CRM campaign, read with ITS token through the
 * campaign's ads (the same ingestion as the office: takeMetaLead — one lead once, attribution once, the CRM's distribution).
 */
export async function syncCompanyLeads(db: Db, companyId: string, token: string, now: Date, budget: Budget) {
  const rows = (await db.query(`SELECT c.meta_campaign_id, lc.meta_synced_at FROM meta_ad_campaigns c JOIN lead_campaigns lc ON lc.id = c.lead_campaign_id
      WHERE c.company_id = $1 AND lc.marketing_company_id = $1 AND lc.active AND c.meta_campaign_id IS NOT NULL AND c.external_access <> 'lost' AND ${HELD}`, [companyId])).rows;
  let added = 0; let complete = true; const errors: string[] = []; const rejected: string[] = [];
  for (const r of rows) {
    const since = r.meta_synced_at ? new Date(r.meta_synced_at).getTime() - 3_600_000 : now.getTime() - 90 * 86_400_000;
    const filtering = encodeURIComponent(JSON.stringify([{ field: 'time_created', operator: 'GREATER_THAN', value: Math.floor(since / 1000) }]));
    try {
      const ads = (await db.query(`SELECT a.meta_ad_id FROM meta_ads a JOIN meta_ad_sets s ON s.id = a.ad_set_id JOIN meta_ad_campaigns c ON c.id = s.campaign_id
          WHERE c.meta_campaign_id = $1 AND a.company_id = $2 AND a.meta_ad_id IS NOT NULL`, [r.meta_campaign_id, companyId])).rows;
      for (const ad of ads) {
        if (!budget.left()) { complete = false; break; }
        const leads = await allOf(`${ad.meta_ad_id}/leads?fields=${LEAD_FIELDS}&limit=100&filtering=${filtering}`, token, 10);
        if (!leads.complete) complete = false;
        for (const g of leads.data) {
          if (String(g?.campaign_id ?? '') !== r.meta_campaign_id) continue;
          try { if (await takeMetaLead(db, g, now, { source: 'meta_sync', pageId: null }) === 'added') added++; }
          catch (e) { if (e instanceof MetaLeadRejected) rejected.push(e.message); else { complete = false; errors.push(String((e as any)?.message ?? e)); } }
        }
      }
    } catch (e) { complete = false; errors.push(safeMetaError(e)); if (isRateLimited(e)) break; }
  }
  return { added, complete, errors, rejected };
}

/** Meta-reported metrics per day for the company's campaigns, at campaign, ad set and ad level (unavailable stays NULL) */
export async function syncCompanyInsights(db: Db, companyId: string, token: string, now: Date, budget: Budget) {
  const conn = await one(db, `SELECT scopes FROM meta_connections WHERE company_id = $1`, [companyId]);
  if (!insightsGranted(conn?.scopes)) return { ran: false, reason: 'insights_permission_missing', stored: 0, complete: true, errors: [] as string[] };
  const day = (d: Date) => d.toISOString().slice(0, 10);
  const until = day(new Date(now.getTime() - 86_400_000));
  const last = (await one(db, `SELECT max(day) AS d FROM meta_agency_insights_daily WHERE company_id = $1`, [companyId]))?.d;
  const since = last ? day(new Date(Date.parse(`${last}T00:00:00Z`) - 3 * 86_400_000)) : day(new Date(now.getTime() - 28 * 86_400_000));
  const ids = (await db.query(`SELECT c.meta_campaign_id FROM meta_ad_campaigns c WHERE c.company_id = $1 AND c.meta_campaign_id IS NOT NULL AND c.external_access <> 'lost'
      AND ${HELD} AND (c.lifecycle IN ('ACTIVE', 'PAUSED') OR c.updated_at > $2::timestamptz - interval '30 days')`, [companyId, now])).rows.map((r) => String(r.meta_campaign_id));
  let stored = 0; let complete = true; const errors: string[] = [];
  const range = encodeURIComponent(JSON.stringify({ since, until }));
  for (const cid of ids) {
    for (const level of ['campaign', 'adset', 'ad'] as const) {
      if (!budget.left()) return { ran: true, stored, complete: false, errors };
      try {
        const r = await allOf(`${cid}/insights?level=${level}&fields=${[...INSIGHTS_FIELDS, 'adset_id', 'ad_id'].join(',')}&time_increment=1&time_range=${range}&limit=200`, token, 10);
        if (!r.complete) complete = false;
        for (const row of r.data) {
          const problem = insightRowProblem(row, cid);
          const d = problem ? null : parseInsightRow(row);
          const objectId = level === 'campaign' ? cid : String(level === 'adset' ? row?.adset_id ?? '' : row?.ad_id ?? '');
          if (!d || !META_ID.test(objectId)) { complete = false; errors.push(`malformed insights row: ${problem ?? 'unreadable'}`); continue; }
          const w = await db.query(`INSERT INTO meta_agency_insights_daily (company_id, level, meta_object_id, meta_campaign_id, day, currency, impressions, reach, clicks,
                spend, cpm, cpc, ctr, leads, cost_per_lead, fetched_at)
              VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16)
              ON CONFLICT (company_id, level, meta_object_id, day) DO UPDATE SET currency = EXCLUDED.currency, impressions = EXCLUDED.impressions,
                reach = EXCLUDED.reach, clicks = EXCLUDED.clicks, spend = EXCLUDED.spend, cpm = EXCLUDED.cpm, cpc = EXCLUDED.cpc, ctr = EXCLUDED.ctr,
                leads = EXCLUDED.leads, cost_per_lead = EXCLUDED.cost_per_lead, fetched_at = EXCLUDED.fetched_at
              WHERE $17::boolean`,
            [companyId, level, objectId, cid, d.day, d.currency, d.impressions, d.reach, d.clicks, d.spend, d.cpm, d.cpc, d.ctr, d.leads, d.costPerLead, now, dayComplete(d)]);
          stored += w.rowCount ?? 0;
        }
      } catch (e) {
        complete = false; errors.push(safeMetaError(e));
        if (isRateLimited(e)) return { ran: true, stored, complete, errors };
      }
    }
  }
  return { ran: true, stored, complete, errors };
}

/**
 * One scheduled pass for every connected company (the scheduler's knock): each connection is claimed for CLAIM_MINUTES
 * (one run at a time per company, across instances), then campaigns → leads → insights within the shared time budget.
 * A company's failure never stops the next company's pass, and nothing of one company is read with another's token.
 */
export async function runAgencySync(db: Db, now: Date, deadlineMs = SCHEDULED_BUDGET_MS) {
  if (!(await agencyInstalled(db))) return { ran: false, reason: 'not_installed', companies: [] };
  const budget = new Budget(deadlineMs);
  const out: any[] = [];
  const due = (await db.query(`SELECT company_id FROM meta_connections WHERE status = 'active'
      AND (sync_claimed_at IS NULL OR sync_claimed_at < $1::timestamptz - make_interval(mins => $2)) ORDER BY last_sync_at NULLS FIRST LIMIT 20`, [now, CLAIM_MINUTES])).rows;
  for (const d of due) {
    if (!budget.left()) break;
    const claimed = await one(db, `UPDATE meta_connections SET sync_claimed_at = $2 WHERE company_id = $1 AND status = 'active'
        AND (sync_claimed_at IS NULL OR sync_claimed_at < $2::timestamptz - make_interval(mins => $3)) RETURNING id`, [d.company_id, now, CLAIM_MINUTES]);
    if (!claimed) continue;
    const r = await syncCompany(db, d.company_id, now, budget, null, true);
    out.push({ company: d.company_id, ...r });
  }
  // for the scheduler: one list of what went wrong (company id prefix + the redacted Meta message; never a token or name)
  const errors = out.flatMap((r) => (r.errors ?? (r.error ? [r.error] : [])).map((e: string) => `${String(r.company).slice(0, 8)}: ${e}`)).slice(0, 10);
  return { ran: true, complete: out.every((r) => r.complete !== false) && due.length <= out.length, companies: out, errors };
}

export async function syncCompany(db: Db, companyId: string, now: Date, budget: Budget, userId: string | null, scheduled = false) {
  const token = await companyToken(db, companyId, now);
  if (!token) return { ok: false, reason: 'not_connected' };
  const job = await startJob(db, companyId, 'sync', userId, scheduled);
  try {
    const camps = await syncCompanyCampaigns(db, companyId, token, now, budget);
    const leads = await syncCompanyLeads(db, companyId, token, now, budget);
    const ins = await syncCompanyInsights(db, companyId, token, now, budget);
    const complete = camps.complete && leads.complete && ins.complete;
    const errors = [...camps.errors, ...leads.errors, ...ins.errors];
    if (complete && !errors.length) {
      await db.query(`UPDATE lead_campaigns SET meta_synced_at = $2 WHERE marketing_company_id = $1 AND id IN (SELECT lead_campaign_id FROM meta_ad_campaigns WHERE company_id = $1)`, [companyId, now]);
    }
    await db.query(`UPDATE meta_connections SET last_sync_ok = $2, last_sync_at = CASE WHEN $2::boolean THEN $3::timestamptz ELSE last_sync_at END, last_error = $4, updated_at = $3 WHERE company_id = $1`,
      [companyId, complete && !errors.length, now, errors.length ? errors.at(-1)!.slice(0, 300) : null]);
    const stats = { campaigns: { checked: camps.checked, changed: camps.changed, lost: camps.lost }, leadsAdded: leads.added, leadsRejected: leads.rejected.length,
      insightsStored: ins.stored, insights: ins.ran ? 'ran' : (ins as any).reason };
    await endJob(db, job, complete && !errors.length ? 'succeeded' : 'partial', stats, errors[0] ?? null, now);
    return { ok: true, complete, ...stats, errors: [...new Set(errors)].slice(0, 5) };
  } catch (e) {
    const m = safeMetaError(e);
    if (isPermissionError(e)) await db.query(`UPDATE meta_connections SET status = 'error', last_error = $2, updated_at = $3 WHERE company_id = $1`, [companyId, m, now]);
    await endJob(db, job, 'failed', {}, m, now);
    return { ok: false, reason: 'failed', error: m };
  }
}

// ------------------------------------------------------------------ the routes
export const metaAgencyModule: Module = (r, { db, clock }) => {
  interface Who extends Partner { policy: PublishPolicy }
  const who = async (req: Req): Promise<Who> => {
    const p = await authenticatePartner(db, req);
    if (!(await agencyInstalled(db))) throw new AppError('conflict', 'ربط Meta للشركات محتاج تحديث قاعدة البيانات (122)', { reason: 'meta_agency_not_installed' });
    const co = await one(db, `SELECT meta_publish_policy FROM marketing_companies WHERE id = $1`, [p.companyId]);
    return { ...p, policy: (co?.meta_publish_policy ?? 'approval_required') as PublishPolicy };
  };
  const need = (p: Who, action: AgencyAction) => {
    if (!agencyCan(p.role, action, p.policy)) throw forbidden('دورك في الشركة مش بيسمح بده');
  };
  const tokenOr409 = async (p: Who) => {
    const t = await companyToken(db, p.companyId, clock());
    if (!t) throw new AppError('conflict', 'اربط (أو أعد ربط) حساب Meta بتاع الشركة الأول', { reason: 'meta_not_connected' });
    return t;
  };
  const metaFail = (e: unknown) => {
    if (e instanceof AppError) return e;
    if (e instanceof SpecError) return invalid(e.message, { field: e.field });
    return new AppError(isRateLimited(e) ? 'rate_limited' : 'conflict', `Meta: ${safeMetaError(e)}`, { reason: 'meta_error', meta: metaErrorInfo(e, safeMetaError, clock()) });
  };
  const asset = async (p: Who, id: unknown, kind: typeof KINDS[number], field: string) => {
    if (typeof id !== 'string' || !isUuid(id)) throw invalid(`اختار ${field}`, { field });
    const a = await one(db, `SELECT * FROM meta_assets WHERE id = $1 AND company_id = $2 AND kind = $3`, [id, p.companyId, kind]);
    if (!a) throw invalid(`${field}: مش من أصول الشركة`, { field });
    if (!usableForAds(a)) throw invalid(`${field}: مش متاح للشركة دلوقتي (${a.access})`, { field });
    return a;
  };
  const project = async (id: unknown) => {
    if (id == null || id === '') return null;
    if (typeof id !== 'string' || !isUuid(id) || !(await one(db, `SELECT 1 FROM commission_projects WHERE id = $1 AND status = 'active'`, [id]))) throw invalid('اختار مشروع من المشاريع', { field: 'projectId' });
    return id;
  };
  const leadCampaign = async (p: Who, id: unknown) => {
    if (id == null || id === '') return null;
    if (typeof id !== 'string' || !isUuid(id) || !(await one(db, `SELECT 1 FROM lead_campaigns WHERE id = $1 AND marketing_company_id = $2`, [id, p.companyId]))) {
      throw invalid('اختار حملة من حملات الشركة', { field: 'leadCampaignId' });
    }
    return id;
  };
  const assetShape = (a: any) => ({ id: a.id, kind: a.kind, externalId: a.external_id, name: a.name, access: a.access, businessId: a.business_id,
    parentId: a.parent_external_id, tasks: a.tasks ?? [], currency: a.currency, timezone: a.timezone_name, accountStatus: a.account_status,
    usable: usableForAds(a), leadgenSubscribed: a.leadgen_subscribed, lastVerifiedAt: iso(a.last_verified_at), lastError: a.last_error,
    // 123: how the company holds it (business / personal owner, or delegated partner access) and why a claim ended
    ownership: a.ownership ?? null, releasedAt: iso(a.released_at), releaseReason: a.release_reason ?? null });

  // ---------------------------------------------------------------- connection
  r.get('/partner/meta-ads/connection', async (req) => {
    const p = await who(req); need(p, 'connection.view');
    const c = await one(db, `SELECT * FROM meta_connections WHERE company_id = $1`, [p.companyId]);
    const now = clock();
    const counts = (await db.query(`SELECT kind, access, count(*)::int AS n FROM meta_assets WHERE company_id = $1 GROUP BY 1, 2`, [p.companyId])).rows;
    const scopes: string[] = c?.scopes ?? [];
    const expiresAt = c?.token_expires_at ? new Date(c.token_expires_at) : null;
    const can = Object.fromEntries((['connection.manage', 'assets.assign', 'campaign.draft', 'campaign.submit', 'campaign.approve', 'campaign.publish', 'campaign.pause',
      'campaign.edit_live', 'campaign.import', 'insights.view', 'policy.manage'] as AgencyAction[]).map((k) => [k, agencyCan(p.role, k, p.policy)]));
    return ok({
      configured: oauthConfig().ok, connected: c?.status === 'active', status: c?.status ?? 'not_connected', connectedAt: iso(c?.connected_at),
      expiresAt: iso(expiresAt), expiringSoon: !!expiresAt && expiresAt.getTime() - now.getTime() < 7 * 86_400_000,
      scopes, missingRequired: c ? META_SCOPES_REQUIRED.filter((s) => !scopes.includes(s)) : [], missingOptional: c ? META_SCOPES.filter((s) => !scopes.includes(s) && !(META_SCOPES_REQUIRED as readonly string[]).includes(s)) : [],
      insights: insightsGranted(scopes), lastDiscoveryAt: iso(c?.last_discovery_at), lastSyncAt: iso(c?.last_sync_at), lastSyncOk: c?.last_sync_ok ?? null,
      lastCheckedAt: iso(c?.last_checked_at), lastError: c?.last_error ? safeMetaError(c.last_error) : null,
      assets: counts.map((x) => ({ kind: x.kind, access: x.access, count: x.n })), policy: p.policy, role: p.role, can,
    });
  });

  r.post('/partner/meta-ads/connection/start', async (req) => {
    const p = await who(req); need(p, 'connection.manage');
    const c = oauthConfig();
    if (!c.ok) return ok({ configured: false, missing: c.missing });
    const now = clock();
    const recent = await one(db, `SELECT count(*)::int n FROM meta_oauth_states WHERE company_id = $1 AND created_at > $2::timestamptz - interval '10 minutes'`, [p.companyId, now]);
    if (recent.n >= 5) throw new AppError('rate_limited', 'استنى شوية وجرب تاني');
    const actor = companyActor(p.companyId, p.userId);
    const st = newState(actor, now);
    await db.query(`INSERT INTO meta_oauth_states (nonce_hash, company_id, user_id, created_at, expires_at) VALUES ($1,$2,$3,$4,$5)`,
      [companyNonceHash(actor, st.nonce), p.companyId, p.userId, now, new Date(now.getTime() + STATE_TTL_MS)]);
    await auditCo(db, p, 'oauth_started', 'meta_connection', null);
    return ok({ configured: true, url: dialogUrl(c.cfg, st.state), scopes: [...META_SCOPES] });
  });

  /** health: debug_token (validity, expiry, permissions) — the connection's state follows what Meta says now */
  r.post('/partner/meta-ads/connection/check', async (req) => {
    const p = await who(req); need(p, 'connection.view');
    const c = oauthConfig();
    const conn = await one(db, `SELECT * FROM meta_connections WHERE company_id = $1`, [p.companyId]);
    const token = conn ? unseal(conn.access_token) : null;
    if (!c.ok || !token) return ok({ checked: false, status: conn?.status ?? 'not_connected' });
    const now = clock();
    try {
      const d = (await graph(`debug_token?input_token=${encodeURIComponent(token)}`, `${c.cfg.appId}|${c.cfg.appSecret}`)).data ?? {};
      const valid = d.is_valid === true && String(d.app_id ?? '') === c.cfg.appId;
      const scopes = Array.isArray(d.scopes) ? [...new Set(d.scopes.map(String).filter((s: string) => /^[a-z_]{2,60}$/.test(s)))].sort() as string[] : conn.scopes;
      const exp = Number(d.expires_at ?? 0);
      const expired = exp > 0 && exp * 1000 <= now.getTime();
      const status = !valid ? (expired ? 'expired' : 'revoked') : 'active';
      await db.query(`UPDATE meta_connections SET status = $2, access_token = CASE WHEN $2 = 'active' THEN access_token ELSE NULL END, scopes = $3,
          missing_scopes = $4, token_expires_at = $5, last_checked_at = $6, last_error = $7, updated_at = $6 WHERE company_id = $1`,
        [p.companyId, status, scopes, META_SCOPES.filter((s) => !scopes.includes(s)), exp > 0 ? new Date(exp * 1000) : null, now,
          valid ? null : 'Meta: the token is no longer valid — reconnect']);
      if (!valid) await auditCo(db, p, 'token_invalid', 'meta_connection', conn.id, undefined, { status });
      return ok({ checked: true, status, scopes, expiresAt: exp > 0 ? new Date(exp * 1000).toISOString() : null });
    } catch (e) { throw metaFail(e); }
  });

  r.post('/partner/meta-ads/connection/disconnect', async (req) => {
    const p = await who(req); need(p, 'connection.manage');
    const conn = await one(db, `SELECT * FROM meta_connections WHERE company_id = $1`, [p.companyId]);
    if (!conn) throw notFound('مفيش ربط');
    const token = unseal(conn.access_token);
    let revokedAtMeta = false;
    // the app's permissions are revoked on Meta too (best effort: the token is forgotten here whatever Meta says)
    if (token) { try { await graph('me/permissions', token, { method: 'DELETE' }); revokedAtMeta = true; } catch { /* already invalid */ } }
    const now = clock();
    await db.tx(async (q) => {
      await q.query(`UPDATE meta_connections SET status = 'disconnected', access_token = NULL, meta_user_hash = NULL, disconnected_at = $2, updated_at = $2 WHERE id = $1`, [conn.id, now]);
      // a deliberate withdrawal: the company's claims end (released) — its campaigns, leads and audit stay
      const released = await releaseConnectionAssets(q, conn.id, 'disconnected', now);
      await auditCo(q, p, 'disconnected', 'meta_connection', conn.id, undefined, { revokedAtMeta, released });
    });
    return ok({ ok: true, revokedAtMeta });
  });

  r.patch('/partner/meta-ads/policy', async (req) => {
    const p = await who(req); need(p, 'policy.manage');
    const policy = String(obj(req.body).policy ?? '');
    if (!['approval_required', 'direct'].includes(policy)) throw invalid('policy: approval_required / direct', { field: 'policy' });
    await db.query(`UPDATE marketing_companies SET meta_publish_policy = $2 WHERE id = $1`, [p.companyId, policy]);
    await auditCo(db, p, 'policy', 'marketing_company', p.companyId, { policy: p.policy }, { policy });
    return ok({ policy });
  });

  // ---------------------------------------------------------------- assets
  r.post('/partner/meta-ads/discover', async (req) => {
    const p = await who(req); need(p, 'connection.manage');
    const token = await tokenOr409(p);
    const job = await startJob(db, p.companyId, 'discover', p.userId);
    try {
      const out = await discoverAssets(db, p.companyId, token, clock());
      await endJob(db, job, out.complete ? 'succeeded' : 'partial', out, out.errors[0] ?? null, clock());
      await auditCo(db, p, 'discovered', 'meta_connection', null, undefined, { adAccounts: out.adAccounts, pages: out.pages, revoked: out.revoked });
      return ok(out);
    } catch (e) { await endJob(db, job, 'failed', {}, safeMetaError(e), clock()); throw metaFail(e); }
  });

  r.get('/partner/meta-ads/assets', async (req) => {
    const p = await who(req); need(p, 'assets.view');
    const assets = (await db.query(`SELECT * FROM meta_assets WHERE company_id = $1 ORDER BY kind, access, name`, [p.companyId])).rows;
    const biz = (await db.query(`SELECT business_id, name, verification, access, last_seen_at FROM meta_businesses WHERE company_id = $1 ORDER BY name`, [p.companyId])).rows;
    const links = (await db.query(`SELECT pa.project_id, pa.asset_id, pr.name AS project_name FROM meta_project_assets pa JOIN commission_projects pr ON pr.id = pa.project_id
        WHERE pa.company_id = $1`, [p.companyId])).rows;
    return ok({
      businesses: biz.map((b) => ({ id: b.business_id, name: b.name, verification: b.verification, access: b.access, lastSeenAt: iso(b.last_seen_at) })),
      assets: assets.map((a) => ({ ...assetShape(a), projects: links.filter((l) => l.asset_id === a.id).map((l) => ({ id: l.project_id, name: l.project_name })) })),
    });
  });

  /** the projects (client workspaces) the company can work on: active projects, with their client (developer) and what is assigned */
  r.get('/partner/meta-ads/projects', async (req) => {
    const p = await who(req); need(p, 'campaign.view');
    const rows = (await db.query(`SELECT pr.id, pr.name, d.name AS developer,
          (SELECT count(*)::int FROM meta_ad_campaigns c WHERE c.project_id = pr.id AND c.company_id = $1) AS campaigns,
          (SELECT count(*)::int FROM leads l JOIN lead_campaigns lc ON lc.id = l.campaign_id WHERE lc.project_id = pr.id AND lc.marketing_company_id = $1) AS leads,
          COALESCE((SELECT json_agg(json_build_object('id', a.id, 'kind', a.kind, 'name', a.name, 'access', a.access)) FROM meta_project_assets pa
            JOIN meta_assets a ON a.id = pa.asset_id WHERE pa.project_id = pr.id AND pa.company_id = $1), '[]') AS assets
        FROM commission_projects pr LEFT JOIN developers d ON d.id = pr.developer_id WHERE pr.status = 'active' ORDER BY pr.name`, [p.companyId])).rows;
    return ok({ projects: rows.map((x) => ({ id: x.id, name: x.name, client: x.developer, campaigns: x.campaigns, leads: x.leads, assets: x.assets })) });
  });

  /**
   * which of the company's assets serve a project: its ad account(s), the client's page(s), Instagram. Only the company's own,
   * currently usable assets; a page newly assigned is subscribed to «leadgen» with its page token so its leads arrive.
   */
  r.put('/partner/meta-ads/projects/:projectId/assets', async (req) => {
    const p = await who(req); need(p, 'assets.assign');
    const projectId = await project(req.params.projectId);
    if (!projectId) throw notFound();
    const raw = obj(req.body).assetIds;
    if (!Array.isArray(raw) || raw.length > 50 || raw.some((x) => typeof x !== 'string' || !isUuid(x))) throw invalid('assetIds', { field: 'assetIds' });
    const ids = [...new Set(raw as string[])];
    const rows = ids.length ? (await db.query(`SELECT * FROM meta_assets WHERE id = ANY($1::uuid[]) AND company_id = $2`, [ids, p.companyId])).rows : [];
    if (rows.length !== ids.length) throw invalid('أصل مش من أصول الشركة', { field: 'assetIds' });
    const bad = rows.filter((a) => !usableForAds(a));
    if (bad.length) throw invalid(`مش متاح دلوقتي: ${bad.map((a) => a.name || a.external_id).join('، ')}`, { field: 'assetIds' });
    const before = (await db.query(`SELECT asset_id FROM meta_project_assets WHERE company_id = $1 AND project_id = $2`, [p.companyId, projectId])).rows.map((x) => x.asset_id);
    await db.tx(async (q) => {
      await q.query(`DELETE FROM meta_project_assets WHERE company_id = $1 AND project_id = $2 AND NOT (asset_id = ANY($3::uuid[]))`, [p.companyId, projectId, ids]);
      for (const id of ids) await q.query(`INSERT INTO meta_project_assets (company_id, project_id, asset_id, created_by_user) VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING`,
        [p.companyId, projectId, id, p.userId]);
      await auditCo(q, p, 'project_assets', 'commission_project', projectId, { assets: before }, { assets: ids });
    });
    const subscribed: { id: string; ok: boolean; error?: string }[] = [];
    for (const a of rows.filter((x) => x.kind === 'page' && !x.leadgen_subscribed)) {
      const t = unseal(a.page_token);
      if (!t) { subscribed.push({ id: a.id, ok: false, error: 'no page token (the page is not managed by the connected person)' }); continue; }
      try {
        await graph(`${a.external_id}/subscribed_apps?subscribed_fields=leadgen`, t, { method: 'POST' });
        await db.query(`UPDATE meta_assets SET leadgen_subscribed = true, last_error = NULL WHERE id = $1 AND company_id = $2`, [a.id, p.companyId]);
        subscribed.push({ id: a.id, ok: true });
      } catch (e) {
        await db.query(`UPDATE meta_assets SET last_error = $3 WHERE id = $1 AND company_id = $2`, [a.id, p.companyId, safeMetaError(e)]);
        subscribed.push({ id: a.id, ok: false, error: safeMetaError(e) });
      }
    }
    return ok({ projectId, assetIds: ids, subscribed });
  });

  // ---------------------------------------------------------------- import / sync
  /** the Meta campaigns of one of the company's ad accounts, to choose what to import (nothing is stored) */
  r.get('/partner/meta-ads/accounts/:id/remote-campaigns', async (req) => {
    const p = await who(req); need(p, 'campaign.import');
    const acct = await asset(p, req.params.id, 'ad_account', 'adAccountId');
    const token = await tokenOr409(p);
    try {
      const list = await allOf(`act_${acct.external_id}/campaigns?fields=id,name,objective,status,effective_status,updated_time&limit=100`, token, 10);
      const ids = list.data.map((m) => String(m?.id ?? '')).filter((x) => META_ID.test(x));
      const known = new Map((await db.query(`SELECT meta_campaign_id, company_id = $2 AS mine, id FROM meta_ad_campaigns WHERE meta_campaign_id = ANY($1::text[]) AND superseded_at IS NULL`, [ids, p.companyId])).rows
        .map((x) => [x.meta_campaign_id, x]));
      return ok({ complete: list.complete, campaigns: list.data.filter((m) => META_ID.test(String(m?.id))).map((m) => {
        const k = known.get(String(m.id));
        return { metaCampaignId: String(m.id), name: String(m.name ?? ''), objective: m.objective ?? null, status: m.status ?? null, effectiveStatus: m.effective_status ?? null,
          state: !k ? 'new' : k.mine ? 'imported' : 'managed_elsewhere', id: k?.mine ? k.id : null };
      }) });
    } catch (e) { throw metaFail(e); }
  });

  r.post('/partner/meta-ads/import', async (req) => {
    const p = await who(req); need(p, 'campaign.import');
    const b = obj(req.body);
    const acct = await asset(p, b.adAccountId, 'ad_account', 'adAccountId');
    const projectId = await project(b.projectId);
    const lc = await leadCampaign(p, b.leadCampaignId);
    let only: string[] | null = null;
    if (b.metaCampaignIds !== undefined) {
      if (!Array.isArray(b.metaCampaignIds) || b.metaCampaignIds.length > 200 || b.metaCampaignIds.some((x) => !META_ID.test(String(x)))) throw invalid('metaCampaignIds', { field: 'metaCampaignIds' });
      only = b.metaCampaignIds.map(String);
    }
    // the chosen Meta campaigns' leads already routed by the office's or another company's CRM campaign: the import is
    // refused before anything is read or written, each one recorded for review (F-1)
    if (lc && only) {
      const hits = (await db.query(`SELECT m, lc.id, lc.marketing_company_id FROM lead_campaigns lc, unnest(lc.meta_campaign_ids) m
          WHERE m = ANY($1::text[]) AND lc.id <> $2 AND lc.marketing_company_id IS DISTINCT FROM $3 ORDER BY m`, [only, lc, p.companyId])).rows;
      if (hits.length) {
        const now = clock();
        const errs = [];
        for (const h of hits) errs.push(await mappingRefused(db, p.companyId, new MappingConflict(h.m, lc, h.id, h.marketing_company_id ?? null), now, 'import'));
        throw new AppError('conflict', errs[0].message, { reason: 'lead_mapping_conflict', conflicts: errs.map((e: any) => e.details) });
      }
    }
    const token = await tokenOr409(p);
    const job = await startJob(db, p.companyId, 'import', p.userId);
    try {
      const out = await importAccount(db, p.companyId, acct.id, token, clock(), { only, projectId, leadCampaignId: lc, userId: p.userId, budget: new Budget(20_000) });
      await endJob(db, job, out.complete ? 'succeeded' : 'partial', out, null, clock());
      return ok(out);
    } catch (e) { await endJob(db, job, 'failed', {}, safeMetaError(e), clock()); throw metaFail(e); }
  });

  r.post('/partner/meta-ads/sync', async (req) => {
    const p = await who(req); need(p, 'campaign.import');
    await tokenOr409(p);
    return ok(await syncCompany(db, p.companyId, clock(), new Budget(20_000), p.userId));
  });

  r.get('/partner/meta-ads/jobs', async (req) => {
    const p = await who(req); need(p, 'jobs.view');
    const rows = (await db.query(`SELECT * FROM meta_sync_jobs WHERE company_id = $1 ORDER BY started_at DESC LIMIT 50`, [p.companyId])).rows;
    return ok({ jobs: rows.map((j) => ({ id: j.id, kind: j.kind, status: j.status, startedAt: iso(j.started_at), finishedAt: iso(j.finished_at), stats: j.stats,
      error: j.error, scheduled: j.scheduled })) });
  });

  // ---------------------------------------------------------------- campaigns
  const campaignShape = (c: any) => ({
    id: c.id, name: c.name, origin: c.origin, lifecycle: c.lifecycle, externalAccess: c.external_access, metaCampaignId: c.meta_campaign_id,
    adAccountId: c.ad_account_id, projectId: c.project_id, leadCampaignId: c.lead_campaign_id, objective: c.objective, specialAdCategories: c.special_ad_categories,
    dailyBudget: c.daily_budget, lifetimeBudget: c.lifetime_budget, bidStrategy: c.bid_strategy, metaStatus: c.meta_status, effectiveStatus: c.effective_status,
    startAfterPublish: c.start_after_publish, lastSyncedAt: iso(c.last_synced_at), publishedAt: iso(c.published_at), submittedAt: iso(c.submitted_at),
    decidedAt: iso(c.decided_at), decisionNote: c.decision_note, lastError: c.last_error ?? null, createdAt: iso(c.created_at), updatedAt: iso(c.updated_at),
  });
  const mine = async (p: Who, id: string, lock = false, q: Q = db) => {
    if (!isUuid(id)) throw notFound();
    const c = await one(q, `SELECT * FROM meta_ad_campaigns WHERE id = $1 AND company_id = $2 ${lock ? 'FOR UPDATE' : ''}`, [id, p.companyId]);
    if (!c) throw notFound();
    return c;
  };

  r.get('/partner/meta-ads/campaigns', async (req) => {
    const p = await who(req); need(p, 'campaign.view');
    const P: unknown[] = [p.companyId]; const w: string[] = ['company_id = $1'];
    const f = (k: string, col: string, ok2: (v: string) => boolean) => { const v = req.query.get(k); if (v && ok2(v)) { P.push(v); w.push(`${col} = $${P.length}`); } };
    f('projectId', 'project_id', isUuid); f('lifecycle', 'lifecycle', (v) => /^[A-Z_]{4,20}$/.test(v)); f('origin', 'origin', (v) => ['valunivo', 'imported'].includes(v));
    f('adAccountId', 'ad_account_id', isUuid);
    const rows = (await db.query(`SELECT * FROM meta_ad_campaigns WHERE ${w.join(' AND ')} ORDER BY updated_at DESC LIMIT 300`, P)).rows;
    return ok({ campaigns: rows.map(campaignShape) });
  });

  r.get('/partner/meta-ads/campaigns/:id', async (req) => {
    const p = await who(req); need(p, 'campaign.view');
    const c = await mine(p, req.params.id);
    const sets = (await db.query(`SELECT * FROM meta_ad_sets WHERE campaign_id = $1 AND company_id = $2 ORDER BY created_at`, [c.id, p.companyId])).rows;
    const ads = (await db.query(`SELECT a.*, cr.name AS creative_name, cr.message, cr.headline, cr.description, cr.link_url, cr.call_to_action, cr.lead_form_id,
        cr.image_hash, cr.image_file_id IS NOT NULL AS has_image, cr.page_id, cr.instagram_id FROM meta_ads a LEFT JOIN meta_ad_creatives cr ON cr.id = a.creative_id AND cr.company_id = a.company_id
        WHERE a.company_id = $1 AND a.ad_set_id = ANY($2::uuid[]) ORDER BY a.created_at`, [p.companyId, sets.map((s) => s.id)])).rows;
    const crm = c.meta_campaign_id ? await one(db, `SELECT count(*)::int AS leads, count(*) FILTER (WHERE quality = 'qualified')::int AS qualified FROM leads
        WHERE meta_campaign_id = $1 AND attributed_company_id = $2`, [c.meta_campaign_id, p.companyId]) : { leads: 0, qualified: 0 };
    return ok({
      campaign: campaignShape(c), crm,
      adSets: sets.map((s) => ({ id: s.id, name: s.name, metaAdsetId: s.meta_adset_id, optimizationGoal: s.optimization_goal, billingEvent: s.billing_event,
        destinationType: s.destination_type, bidStrategy: s.bid_strategy, bidAmount: s.bid_amount, dailyBudget: s.daily_budget, lifetimeBudget: s.lifetime_budget,
        startTime: iso(s.start_time), endTime: iso(s.end_time), targeting: s.targeting, promotedObject: s.promoted_object, metaStatus: s.meta_status, effectiveStatus: s.effective_status,
        ads: ads.filter((a) => a.ad_set_id === s.id).map((a) => ({ id: a.id, name: a.name, metaAdId: a.meta_ad_id, metaStatus: a.meta_status, effectiveStatus: a.effective_status,
          creative: a.creative_id ? { id: a.creative_id, name: a.creative_name, message: a.message, headline: a.headline, description: a.description, linkUrl: a.link_url,
            callToAction: a.call_to_action, leadFormId: a.lead_form_id, hasImage: a.has_image || !!a.image_hash, pageId: a.page_id, instagramId: a.instagram_id } : null })) })),
    });
  });

  /**
   * The campaign builder: the whole hierarchy as a DRAFT — campaign, its ad sets, each ad with its creative — validated
   * against what the objective supports and against the company's own assets. Nothing reaches Meta before publishing.
   */
  const buildDraft = async (p: Who, b: Record<string, unknown>, q: Q, existingId: string | null) => {
    const acct = await asset(p, b.adAccountId, 'ad_account', 'adAccountId');
    const page = await asset(p, b.pageId, 'page', 'pageId');
    const ig = b.instagramId ? await asset(p, b.instagramId, 'instagram', 'instagramId') : null;
    if (ig && ig.parent_external_id && ig.parent_external_id !== page.external_id) throw invalid('حساب إنستجرام ده مش مربوط بالصفحة دي', { field: 'instagramId' });
    const projectId = await project(b.projectId);
    const lc = await leadCampaign(p, b.leadCampaignId);
    if (projectId) {
      for (const a of [acct, page]) {
        if (!(await one(q, `SELECT 1 FROM meta_project_assets WHERE company_id = $1 AND project_id = $2 AND asset_id = $3`, [p.companyId, projectId, a.id]))) {
          throw invalid(`«${a.name || a.external_id}» مش متخصص للمشروع ده (خصصه من «أصول المشروع»)`, { field: a.kind === 'page' ? 'pageId' : 'adAccountId' });
        }
      }
    }
    const camp = validateCampaign(obj(b.campaign));
    const now = clock();
    const rawSets = Array.isArray(b.adSets) ? b.adSets : [];
    if (!rawSets.length || rawSets.length > 10) throw invalid('من 1 لـ 10 مجموعات إعلانية', { field: 'adSets' });
    const names = new Set<string>();
    const uniq = (n: string, f: string) => { if (names.has(n)) throw invalid(`الاسم «${n}» متكرر — كل اسم مرة واحدة`, { field: f }); names.add(n); };
    const sets = rawSets.map((raw: unknown, i: number) => {
      const sb = obj(raw);
      const s = validateAdSet(sb, { objective: camp.objective, specialAdCategories: camp.specialAdCategories, campaignBudget: !!(camp.dailyBudget || camp.lifetimeBudget), now },
        { pageId: page.external_id });
      uniq(s.name, `adSets.${i}.name`);
      const kind = DESTINATIONS[camp.objective][s.destinationType].creative;
      const rawAds = Array.isArray(sb.ads) ? sb.ads : [];
      if (!rawAds.length || rawAds.length > 20) throw invalid('كل مجموعة فيها من 1 لـ 20 إعلان', { field: `adSets.${i}.ads` });
      const ads = rawAds.map((ra: unknown, j: number) => {
        const ab = obj(ra);
        const name = String(ab.name ?? '').trim();
        if (!name || name.length > 400) throw invalid('اسم الإعلان', { field: `adSets.${i}.ads.${j}.name` });
        uniq(name, `adSets.${i}.ads.${j}.name`);
        const cr = validateCreative(obj(ab.creative), kind === 'any' ? null : kind);
        uniq(cr.name, `adSets.${i}.ads.${j}.creative.name`);
        return { name, creative: cr, creativeId: typeof ab.creativeId === 'string' && isUuid(ab.creativeId) ? ab.creativeId : null };
      });
      return { s, ads };
    });
    uniq(camp.name, 'campaign.name');
    let id = existingId;
    if (!id) {
      id = (await one(q, `INSERT INTO meta_ad_campaigns (company_id, ad_account_id, project_id, lead_campaign_id, origin, lifecycle, name, objective, special_ad_categories,
          daily_budget, lifetime_budget, bid_strategy, start_after_publish, created_by_user) VALUES ($1,$2,$3,$4,'valunivo','DRAFT',$5,$6,$7,$8,$9,$10,$11,$12) RETURNING id`,
        [p.companyId, acct.id, projectId, lc, camp.name, camp.objective, camp.specialAdCategories, camp.dailyBudget, camp.lifetimeBudget, camp.bidStrategy, camp.startAfterPublish, p.userId]))!.id;
    } else {
      await q.query(`UPDATE meta_ad_campaigns SET ad_account_id = $3, project_id = $4, lead_campaign_id = $5, name = $6, objective = $7, special_ad_categories = $8,
          daily_budget = $9, lifetime_budget = $10, bid_strategy = $11, start_after_publish = $12, lifecycle = 'DRAFT', updated_at = $13 WHERE id = $1 AND company_id = $2`,
        [id, p.companyId, acct.id, projectId, lc, camp.name, camp.objective, camp.specialAdCategories, camp.dailyBudget, camp.lifetimeBudget, camp.bidStrategy, camp.startAfterPublish, now]);
      // the previous draft's creatives keep their uploaded image when an ad names it again (creativeId)
      await q.query(`DELETE FROM meta_ad_sets WHERE campaign_id = $1 AND company_id = $2`, [id, p.companyId]);
    }
    for (const { s, ads } of sets) {
      const setId = (await one(q, `INSERT INTO meta_ad_sets (company_id, campaign_id, name, optimization_goal, billing_event, bid_strategy, bid_amount, destination_type,
          daily_budget, lifetime_budget, start_time, end_time, targeting, promoted_object) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14) RETURNING id`,
        [p.companyId, id, s.name, s.optimizationGoal, s.billingEvent, s.bidStrategy, s.bidAmount, s.destinationType, s.dailyBudget, s.lifetimeBudget, s.startTime, s.endTime,
          JSON.stringify(s.targeting), s.promotedObject ? JSON.stringify(s.promotedObject) : null]))!.id;
      for (const a of ads) {
        let crId = a.creativeId;
        if (crId) {
          const keep = await one(q, `UPDATE meta_ad_creatives SET ad_account_id = $3, page_id = $4, instagram_id = $5, name = $6, message = $7, headline = $8, description = $9,
              link_url = $10, call_to_action = $11, lead_form_id = $12, whatsapp = $13, updated_at = $14 WHERE id = $1 AND company_id = $2 AND meta_creative_id IS NULL RETURNING id`,
            [crId, p.companyId, acct.id, page.id, ig?.id ?? null, a.creative.name, a.creative.message, a.creative.headline, a.creative.description, a.creative.linkUrl,
              a.creative.callToAction, a.creative.leadFormId, a.creative.whatsapp, now]);
          if (!keep) crId = null;
        }
        if (!crId) {
          crId = (await one(q, `INSERT INTO meta_ad_creatives (company_id, ad_account_id, page_id, instagram_id, name, message, headline, description, link_url, call_to_action,
              lead_form_id, whatsapp, created_by_user) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13) RETURNING id`,
            [p.companyId, acct.id, page.id, ig?.id ?? null, a.creative.name, a.creative.message, a.creative.headline, a.creative.description, a.creative.linkUrl,
              a.creative.callToAction, a.creative.leadFormId, a.creative.whatsapp, p.userId]))!.id;
        }
        await q.query(`INSERT INTO meta_ads (company_id, ad_set_id, creative_id, name) VALUES ($1,$2,$3,$4)`, [p.companyId, setId, crId, a.name]);
      }
    }
    return id!;
  };

  r.post('/partner/meta-ads/campaigns', async (req) => {
    const p = await who(req); need(p, 'campaign.draft');
    try {
      const id = await db.tx(async (q) => {
        const id = await buildDraft(p, obj(req.body), q, null);
        await auditCo(q, p, 'campaign_draft', 'meta_ad_campaign', id, undefined, { action: 'create' });
        return id;
      });
      return ok({ campaign: campaignShape(await mine(p, id)) }, 201);
    } catch (e) { throw metaFail(e); }
  });

  r.put('/partner/meta-ads/campaigns/:id', async (req) => {
    const p = await who(req); need(p, 'campaign.draft');
    try {
      await db.tx(async (q) => {
        const c = await mine(p, req.params.id, true, q);
        if (c.origin !== 'valunivo' || !editable(c.lifecycle) || c.meta_campaign_id) throw conflict('الحملة دي ما تتعدلش كمسودة (اتنشرت أو مستنية موافقة)');
        await buildDraft(p, obj(req.body), q, c.id);
        await auditCo(q, p, 'campaign_draft', 'meta_ad_campaign', c.id, { lifecycle: c.lifecycle }, { action: 'update' });
      });
      return ok({ campaign: campaignShape(await mine(p, req.params.id)) });
    } catch (e) { throw metaFail(e); }
  });

  /** a creative's image: kept in R2 (never in the database), its metadata on the creative; uploaded to Meta at publishing */
  r.put('/partner/meta-ads/creatives/:id/image', async (req) => {
    const p = await who(req); need(p, 'campaign.draft');
    if (!isUuid(req.params.id)) throw notFound();
    const cr = await one(db, `SELECT cr.* FROM meta_ad_creatives cr WHERE cr.id = $1 AND cr.company_id = $2`, [req.params.id, p.companyId]);
    if (!cr) throw notFound();
    if (cr.meta_creative_id) throw conflict('الإعلان اتنشر — الصورة ما تتغيرش');
    if (!(await r2Enabled(db))) throw new AppError('conflict', 'تخزين الملفات (R2) مش متجهز — صور الإعلانات ما بتتحفظش في قاعدة البيانات', { reason: 'storage_not_configured' });
    const b = obj(req.body);
    const mime = String(b.mime ?? '');
    if (!['image/jpeg', 'image/png'].includes(mime)) throw invalid('صورة JPG أو PNG', { field: 'mime' });
    const data = typeof b.data === 'string' ? Buffer.from(b.data, 'base64') : Buffer.alloc(0);
    if (data.length < 100 || data.length > 8 * 1024 * 1024) throw invalid('حجم الصورة لحد 8 ميجا', { field: 'data' });
    if (!contentMatches(data, mime)) throw invalid('محتوى الملف مش مطابق لنوعه', { field: 'data' });
    const fileId = await storeFile(db, { category: 'marketing_company_file', bytes: data, mime, name: String(b.name ?? 'ad-image').slice(0, 200), createdBy: null });
    if (!fileId) throw new AppError('conflict', 'تخزين الملفات (R2) مش متجهز', { reason: 'storage_not_configured' });
    const { createHash } = await import('node:crypto');
    await db.tx(async (q) => {
      await q.query(`UPDATE meta_ad_creatives SET image_file_id = $3, image_hash = NULL, image_mime = $4, image_size_bytes = $5, image_sha256 = $6, updated_at = $7
          WHERE id = $1 AND company_id = $2`, [cr.id, p.companyId, fileId, mime, data.length, createHash('sha256').update(data).digest('hex'), clock()]);
      await auditCo(q, p, 'creative_image', 'meta_ad_creative', cr.id, undefined, { bytes: data.length, mime });
    });
    return ok({ ok: true, fileId });
  });

  /** «اطلب الموافقة»: checked first; a person who may approve (or under «direct») moves it straight to APPROVED */
  r.post('/partner/meta-ads/campaigns/:id/submit', async (req) => {
    const p = await who(req); need(p, 'campaign.submit');
    const now = clock();
    const c = await mine(p, req.params.id);
    if (!canMove(c.lifecycle, 'PENDING_APPROVAL') && !(c.lifecycle === 'ERROR' && !c.meta_campaign_id)) throw conflict('الحملة مش مسودة');
    const problems = (await preflight(db, p.companyId, c.id, now)).filter((x) => x.field !== 'connection');
    if (problems.length) throw invalid('الحملة ناقصة', { problems });
    const self = agencyCan(p.role, 'campaign.approve', p.policy) || p.policy === 'direct';
    const to: Lifecycle = self ? 'APPROVED' : 'PENDING_APPROVAL';
    await db.tx(async (q) => {
      const x = await one(q, `UPDATE meta_ad_campaigns SET lifecycle = $3, submitted_by_user = $4::uuid, submitted_at = $5::timestamptz, decided_by_user = CASE WHEN $6::boolean THEN $4::uuid ELSE NULL END,
          decided_by_owner = $7, decided_at = CASE WHEN $6::boolean THEN $5::timestamptz ELSE NULL END, decision_note = NULL, updated_at = $5
          WHERE id = $1 AND company_id = $2 AND lifecycle = $8 RETURNING id`, [c.id, p.companyId, to, p.userId, now, self, self && p.role === 'owner', c.lifecycle]);
      if (!x) throw conflict('الحملة اتغيرت — حدّث الصفحة');
      await auditCo(q, p, 'campaign_submitted', 'meta_ad_campaign', c.id, { lifecycle: c.lifecycle }, { lifecycle: to });
    });
    return ok({ lifecycle: to });
  });

  const decide = (approve: boolean) => async (req: Req) => {
    const p = await who(req); need(p, 'campaign.approve');
    const now = clock();
    const note = typeof obj(req.body).note === 'string' ? String(obj(req.body).note).trim().slice(0, 500) : null;
    if (!approve && (!note || note.length < 3)) throw invalid('اكتب سبب الرفض', { field: 'note' });
    const out = await db.tx(async (q) => {
      const c = await mine(p, req.params.id, true, q);
      if (c.lifecycle !== 'PENDING_APPROVAL') throw conflict('الحملة مش مستنية موافقة');
      // two people: whoever submitted does not approve their own campaign (the company's own sign-in excepted)
      if (p.userId && c.submitted_by_user === p.userId && p.policy === 'approval_required') throw forbidden('الموافقة من شخص تاني غير اللي جهّز الحملة');
      const to: Lifecycle = approve ? 'APPROVED' : 'REJECTED';
      await q.query(`UPDATE meta_ad_campaigns SET lifecycle = $3, decided_by_user = $4, decided_by_owner = $5, decided_at = $6, decision_note = $7, updated_at = $6
          WHERE id = $1 AND company_id = $2`, [c.id, p.companyId, to, p.userId, p.role === 'owner', now, note]);
      await auditCo(q, p, approve ? 'campaign_approved' : 'campaign_rejected', 'meta_ad_campaign', c.id, { lifecycle: c.lifecycle }, { lifecycle: to, note });
      return to;
    });
    return ok({ lifecycle: out });
  };
  r.post('/partner/meta-ads/campaigns/:id/approve', decide(true));
  r.post('/partner/meta-ads/campaigns/:id/reject', decide(false));

  r.post('/partner/meta-ads/campaigns/:id/publish', async (req) => {
    const p = await who(req); need(p, 'campaign.publish');
    const c = await mine(p, req.params.id);
    if (c.origin !== 'valunivo') throw conflict('الحملة دي مستوردة من Meta — ما بتتنشرش تاني');
    const out = await publishCampaign({ db, now: clock }, p, c.id);
    return ok({ ...out, campaign: campaignShape(await mine(p, c.id)) }, out.ok ? 200 : 502);
  });

  /**
   * A live change on Meta only while the company still holds the campaign's ad account and the record is current (123):
   * once the claim ended or another company took the campaign over, the record is history here.
   */
  const stillHeld = async (p: Who, level: string, row: any) => {
    const campaignId = level === 'campaigns' ? row.id : level === 'adsets' ? row.campaign_id
      : (await one(db, `SELECT campaign_id FROM meta_ad_sets WHERE id = $1 AND company_id = $2`, [row.ad_set_id, p.companyId]))?.campaign_id;
    if (!campaignId || !(await one(db, `SELECT 1 FROM meta_ad_campaigns c WHERE c.id = $1 AND c.company_id = $2 AND ${HELD}`, [campaignId, p.companyId]))) {
      throw new AppError('conflict', 'حساب الإعلانات بتاع الحملة دي مش متاح للشركة دلوقتي (الحملة محفوظة كسجل بس)', { reason: 'account_not_held' });
    }
  };

  /** pause / resume / archive a campaign, ad set or ad that exists on Meta: Meta first, then the record */
  r.post('/partner/meta-ads/:level/:id/status', async (req) => {
    const p = await who(req);   // signed in first: an anonymous caller is told 401 whatever the path
    const level = req.params.level;
    if (!['campaigns', 'adsets', 'ads'].includes(level)) throw notFound();
    const status = String(obj(req.body).status ?? '').toUpperCase();
    if (!['ACTIVE', 'PAUSED', 'ARCHIVED'].includes(status)) throw invalid('status: ACTIVE / PAUSED / ARCHIVED', { field: 'status' });
    need(p, status === 'PAUSED' ? 'campaign.pause' : 'campaign.edit_live');
    if (!isUuid(req.params.id)) throw notFound();
    const table = level === 'campaigns' ? 'meta_ad_campaigns' : level === 'adsets' ? 'meta_ad_sets' : 'meta_ads';
    const col = level === 'campaigns' ? 'meta_campaign_id' : level === 'adsets' ? 'meta_adset_id' : 'meta_ad_id';
    const row = await one(db, `SELECT * FROM ${table} WHERE id = $1 AND company_id = $2`, [req.params.id, p.companyId]);
    if (!row) throw notFound();
    if (level === 'campaigns' && !row[col] && status === 'ARCHIVED') {
      if (!canMove(row.lifecycle, 'ARCHIVED')) throw conflict('ما ينفعش تتأرشف دلوقتي');
      await db.query(`UPDATE meta_ad_campaigns SET lifecycle = 'ARCHIVED', updated_at = $3 WHERE id = $1 AND company_id = $2`, [row.id, p.companyId, clock()]);
      await auditCo(db, p, 'campaign_status', 'meta_ad_campaign', row.id, { lifecycle: row.lifecycle }, { lifecycle: 'ARCHIVED' });
      return ok({ status: 'ARCHIVED' });
    }
    if (!row[col]) throw conflict('لسه ما اتنشرش على Meta');
    if (level === 'campaigns' && row.lifecycle === 'PUBLISHING') throw conflict('النشر شغال');
    await stillHeld(p, level, row);
    const token = await tokenOr409(p);
    try { await post(row[col], token, { status }); } catch (e) { throw metaFail(e); }
    const now = clock();
    await db.tx(async (q) => {
      if (level === 'campaigns') {
        await q.query(`UPDATE meta_ad_campaigns SET meta_status = $3, lifecycle = $4, updated_at = $5 WHERE id = $1 AND company_id = $2`,
          [row.id, p.companyId, status, status === 'ACTIVE' ? 'ACTIVE' : status === 'PAUSED' ? 'PAUSED' : 'ARCHIVED', now]);
      } else await q.query(`UPDATE ${table} SET meta_status = $3, updated_at = $4 WHERE id = $1 AND company_id = $2`, [row.id, p.companyId, status, now]);
      await auditCo(q, p, status === 'PAUSED' ? 'paused' : status === 'ACTIVE' ? 'resumed' : 'archived', table, row.id, { status: row.meta_status }, { status, metaId: row[col] });
    });
    return ok({ status });
  });

  /** a live campaign's / ad set's name or budget, changed on Meta first (audited with before / after) */
  r.patch('/partner/meta-ads/:level/:id/live', async (req) => {
    const p = await who(req);   // signed in first: an anonymous caller is told 401 whatever the path
    const level = req.params.level;
    if (!['campaigns', 'adsets'].includes(level)) throw notFound();
    need(p, 'campaign.edit_live');
    if (!isUuid(req.params.id)) throw notFound();
    const table = level === 'campaigns' ? 'meta_ad_campaigns' : 'meta_ad_sets';
    const col = level === 'campaigns' ? 'meta_campaign_id' : 'meta_adset_id';
    const row = await one(db, `SELECT * FROM ${table} WHERE id = $1 AND company_id = $2`, [req.params.id, p.companyId]);
    if (!row) throw notFound();
    if (!row[col]) throw conflict('لسه ما اتنشرش على Meta — عدّل المسودة');
    await stillHeld(p, level, row);
    const b = obj(req.body);
    const set: Record<string, unknown> = {};
    if (b.name !== undefined) { const n = String(b.name ?? '').trim(); if (!n || n.length > 400) throw invalid('الاسم', { field: 'name' }); set.name = n; }
    for (const [k, c2] of [['dailyBudget', 'daily_budget'], ['lifetimeBudget', 'lifetime_budget']] as const) {
      if (b[k] === undefined) continue;
      if (!Number.isInteger(b[k]) || (b[k] as number) < 100) throw invalid(`${k}: رقم صحيح (بأصغر وحدة للعملة) 100 أو أكتر`, { field: k });
      if (!row[c2]) throw invalid(`${k}: الميزانية دي مش مستخدمة هنا`, { field: k });
      set[c2] = b[k];
    }
    if (!Object.keys(set).length) throw invalid('مفيش تعديل', { field: 'name' });
    const token = await tokenOr409(p);
    try { await post(row[col], token, set); } catch (e) { throw metaFail(e); }
    const keys = Object.keys(set);
    await db.tx(async (q) => {
      await q.query(`UPDATE ${table} SET ${keys.map((k, i) => `${k} = $${i + 3}`).join(', ')}, updated_at = $${keys.length + 3} WHERE id = $1 AND company_id = $2`,
        [row.id, p.companyId, ...keys.map((k) => set[k]), clock()]);
      await auditCo(q, p, keys.some((k) => k.endsWith('budget')) ? 'budget_changed' : 'live_edit', table, row.id,
        Object.fromEntries(keys.map((k) => [k, row[k]])), { ...set, metaId: row[col] });
    });
    return ok({ ok: true, changed: keys });
  });

  /** an imported (or published) campaign → its project and the CRM campaign its leads go to */
  r.patch('/partner/meta-ads/campaigns/:id/link', async (req) => {
    const p = await who(req); need(p, 'assets.assign');
    const b = obj(req.body);
    const projectId = b.projectId === undefined ? undefined : await project(b.projectId);
    const lc = b.leadCampaignId === undefined ? undefined : await leadCampaign(p, b.leadCampaignId);
    try { await db.tx(async (q) => {
      const c = await mine(p, req.params.id, true, q);
      if (c.superseded_at) throw conflict('الحملة دي بقت عند شركة تانية بتمسك حساب الإعلانات — السجل للتاريخ بس');
      if (projectId !== undefined) await q.query(`UPDATE meta_ad_campaigns SET project_id = $3 WHERE id = $1 AND company_id = $2`, [c.id, p.companyId, projectId]);
      if (lc !== undefined) {
        if (c.lead_campaign_id && c.meta_campaign_id && c.lead_campaign_id !== lc) {
          await q.query(`UPDATE lead_campaigns SET meta_campaign_ids = array_remove(meta_campaign_ids, $2) WHERE id = $1 AND marketing_company_id = $3`, [c.lead_campaign_id, c.meta_campaign_id, p.companyId]);
        }
        await q.query(`UPDATE meta_ad_campaigns SET lead_campaign_id = $3 WHERE id = $1 AND company_id = $2`, [c.id, p.companyId, lc]);
        if (lc && c.meta_campaign_id) await linkLeadCampaign(q, p.companyId, lc, c.meta_campaign_id);
      }
      await auditCo(q, p, 'campaign_linked', 'meta_ad_campaign', c.id, { projectId: c.project_id, leadCampaignId: c.lead_campaign_id }, { projectId, leadCampaignId: lc });
    }); } catch (e) {
      // the office's or another company's CRM campaign maps this Meta campaign: nothing changed (rolled back), reviewed by the office
      if (e instanceof MappingConflict) throw await mappingRefused(db, p.companyId, e, clock(), 'link');
      throw e;
    }
    return ok({ campaign: campaignShape(await mine(p, req.params.id)) });
  });

  // ---------------------------------------------------------------- reports
  /**
   * Three kinds of figures, never mixed: what Meta reported (summed over the days Meta reported them — a metric Meta did not
   * report stays null, never 0; reach is not additive over days, so a multi-day total is not given), what the CRM holds
   * (leads attributed to the company's campaigns), and what is calculated from the two (each formula named).
   */
  r.get('/partner/meta-ads/reports', async (req) => {
    const p = await who(req); need(p, 'insights.view');
    const DAY = /^\d{4}-\d{2}-\d{2}$/;
    const now = clock();
    const to = DAY.test(req.query.get('to') ?? '') ? req.query.get('to')! : now.toISOString().slice(0, 10);
    const from = DAY.test(req.query.get('from') ?? '') ? req.query.get('from')! : new Date(Date.parse(`${to}T00:00:00Z`) - 29 * 86_400_000).toISOString().slice(0, 10);
    if (from > to) throw invalid('from بعد to', { field: 'from' });
    const level = (['campaign', 'adset', 'ad'] as const).find((l) => l === req.query.get('level')) ?? 'campaign';
    const P: unknown[] = [p.companyId];
    const w: string[] = ['c.company_id = $1', 'c.meta_campaign_id IS NOT NULL'];
    const pid = req.query.get('projectId'); if (pid && isUuid(pid)) { P.push(pid); w.push(`c.project_id = $${P.length}`); }
    const cid = req.query.get('campaignId'); if (cid && isUuid(cid)) { P.push(cid); w.push(`c.id = $${P.length}`); }
    const camps = (await db.query(`SELECT c.id, c.name, c.meta_campaign_id, c.project_id, c.lifecycle, c.origin FROM meta_ad_campaigns c WHERE ${w.join(' AND ')}`, P)).rows;
    const ids = camps.map((c) => c.meta_campaign_id);
    const rows = ids.length ? (await db.query(`SELECT meta_object_id, meta_campaign_id, day, currency, impressions, reach, clicks, spend, leads
        FROM meta_agency_insights_daily WHERE company_id = $1 AND level = $2 AND meta_campaign_id = ANY($3::text[]) AND day BETWEEN $4 AND $5`, [p.companyId, level, ids, from, to])).rows : [];
    const crm = ids.length ? (await db.query(`SELECT meta_campaign_id, meta_adset_id, meta_ad_id, count(*)::int AS leads,
          count(*) FILTER (WHERE l.quality = 'qualified')::int AS qualified,
          count(*) FILTER (WHERE st.kind IN ('reserve', 'won'))::int AS closed
        FROM leads l LEFT JOIN lead_stages st ON st.key = l.stage
        WHERE l.attributed_company_id = $1 AND l.meta_campaign_id = ANY($2::text[]) AND (l.created_at AT TIME ZONE 'Africa/Cairo')::date BETWEEN $3 AND $4
        GROUP BY 1, 2, 3`, [p.companyId, ids, from, to])).rows : [];
    const objects = new Map<string, any[]>();
    for (const x of rows) { const k = String(x.meta_object_id); objects.set(k, [...(objects.get(k) ?? []), x]); }
    const crmOf = (id: string) => crm.filter((x) => (level === 'campaign' ? x.meta_campaign_id : level === 'adset' ? x.meta_adset_id : x.meta_ad_id) === id);
    const keys = new Set([...objects.keys(), ...crm.map((x) => String(level === 'campaign' ? x.meta_campaign_id : level === 'adset' ? x.meta_adset_id : x.meta_ad_id ?? '')).filter((x) => META_ID.test(x))]);
    if (level === 'campaign') ids.forEach((x) => keys.add(x));
    const out = [...keys].map((id) => {
      const d = objects.get(id) ?? [];
      const spend = sumOrNull(d.map((x) => x.spend)); const impressions = sumOrNull(d.map((x) => x.impressions)); const clicks = sumOrNull(d.map((x) => x.clicks));
      const metaLeads = sumOrNull(d.map((x) => x.leads));
      const c = crmOf(id); const crmLeads = c.reduce((s, x) => s + x.leads, 0);
      const days = new Set(d.map((x) => x.day)).size;
      const camp = camps.find((x) => x.meta_campaign_id === (level === 'campaign' ? id : d[0]?.meta_campaign_id ?? c[0]?.meta_campaign_id));
      return {
        metaObjectId: id, campaign: camp ? { id: camp.id, name: camp.name, projectId: camp.project_id, lifecycle: camp.lifecycle, origin: camp.origin } : null,
        meta: { currency: d.find((x) => x.currency)?.currency ?? null, daysReported: days, spend, impressions, clicks, leads: metaLeads,
          reach: days === 1 ? d[0].reach : null, reachNote: days > 1 ? 'reach is not additive across days — see the daily figures' : null },
        crm: { leads: crmLeads, qualified: c.reduce((s, x) => s + x.qualified, 0), closed: c.reduce((s, x) => s + x.closed, 0) },
        calculated: {
          ctr: impressions && clicks !== null ? Math.round((clicks / impressions) * 1_000_000) / 10_000 : null,   // clicks / impressions × 100
          cpc: costPer(spend, clicks), cpm: impressions && spend !== null ? Math.round((spend / impressions) * 1000 * 100) / 100 : null,
          costPerMetaLead: costPer(spend, metaLeads), costPerCrmLead: costPer(spend, crmLeads || null),
          crmQualifiedRate: crmLeads ? Math.round((c.reduce((s, x) => s + x.qualified, 0) / crmLeads) * 10_000) / 100 : null,
        },
      };
    });
    return ok({ from, to, level, rows: out, definitions: {
      meta: 'as reported by Meta Insights (attribution per the ad account\'s settings); null = not reported', crm: 'VALUNIVO leads attributed to the campaign (created in the range, Cairo time)',
      calculated: 'ctr = clicks ÷ impressions × 100; cpc = spend ÷ clicks; cpm = spend ÷ impressions × 1000; cost per lead = spend ÷ leads',
    } });
  });

  // ---------------------------------------------------------------- the office's view and the scheduler
  r.get('/marketing-companies/:id/meta', async (req) => {
    const a = await authenticate(db, req);
    if (!has(a, 'leads.config') && !canOffice(a)) throw forbidden();
    if (!isUuid(req.params.id) || !(await one(db, `SELECT 1 FROM marketing_companies WHERE id = $1`, [req.params.id]))) throw notFound();
    if (!(await agencyInstalled(db))) return ok({ installed: false });
    const c = await one(db, `SELECT status, scopes, token_expires_at, connected_at, last_discovery_at, last_sync_at, last_sync_ok, last_error FROM meta_connections WHERE company_id = $1`, [req.params.id]);
    const assets = (await db.query(`SELECT kind, access, count(*)::int AS n FROM meta_assets WHERE company_id = $1 GROUP BY 1, 2`, [req.params.id])).rows;
    const camps = (await db.query(`SELECT origin, lifecycle, count(*)::int AS n FROM meta_ad_campaigns WHERE company_id = $1 GROUP BY 1, 2`, [req.params.id])).rows;
    return ok({ installed: true, connection: c ? { status: c.status, scopes: c.scopes, expiresAt: iso(c.token_expires_at), connectedAt: iso(c.connected_at),
      lastDiscoveryAt: iso(c.last_discovery_at), lastSyncAt: iso(c.last_sync_at), lastSyncOk: c.last_sync_ok, lastError: c.last_error ? safeMetaError(c.last_error) : null } : null,
      assets, campaigns: camps });
  });

  /**
   * The migration's reconciliation report (read-only — it never assigns anything): every Meta campaign the CRM knows, with
   * its OLD owner (lead_campaigns.marketing_company_id, the office when NULL) and its NEW owner (the company whose own
   * connection manages it, meta_ad_campaigns). Where they disagree, or history cannot be placed, the row is flagged for an
   * administrator; historical leads are never re-attributed (092: attribution is set once).
   */
  r.get('/integrations/meta/reconciliation', async (req) => {
    const a = await authenticate(db, req);
    if (a.partner || !has(a, 'leads.config')) throw forbidden();
    const installedNow = await agencyInstalled(db);
    const rows = (await db.query(`
      WITH crm AS (
        SELECT unnest(lc.meta_campaign_ids) AS meta_campaign_id, lc.id AS lead_campaign_id, lc.name AS lead_campaign_name, lc.active,
               lc.marketing_company_id AS old_company FROM lead_campaigns lc WHERE cardinality(lc.meta_campaign_ids) > 0)
      SELECT crm.*, co.name AS old_company_name, ${installedNow ? `mc.company_id AS new_company, nc.name AS new_company_name, mc.origin, mc.lifecycle, mc.external_access` : `NULL::uuid AS new_company, NULL AS new_company_name, NULL AS origin, NULL AS lifecycle, NULL AS external_access`},
             (SELECT count(*)::int FROM leads l WHERE l.meta_campaign_id = crm.meta_campaign_id) AS leads,
             (SELECT count(*)::int FROM leads l WHERE l.meta_campaign_id = crm.meta_campaign_id AND l.attributed_company_id IS NULL) AS leads_unattributed,
             (SELECT count(DISTINCT l.attributed_company_id)::int FROM leads l WHERE l.meta_campaign_id = crm.meta_campaign_id AND l.attributed_company_id IS NOT NULL) AS lead_owners
        FROM crm LEFT JOIN marketing_companies co ON co.id = crm.old_company
        ${installedNow ? `LEFT JOIN meta_ad_campaigns mc ON mc.meta_campaign_id = crm.meta_campaign_id AND mc.superseded_at IS NULL LEFT JOIN marketing_companies nc ON nc.id = mc.company_id` : ''}
       ORDER BY crm.active DESC, crm.lead_campaign_name`)).rows;
    const out = rows.map((x) => {
      let state: string; let review = false;
      if (!x.new_company) state = x.old_company ? 'company_not_connected_yet' : 'office_legacy';
      else if (x.old_company === x.new_company) state = 'consistent';
      else { state = x.old_company ? 'owner_mismatch' : 'office_campaign_managed_by_company'; review = true; }
      if (x.lead_owners > 1 || (x.new_company && x.leads_unattributed > 0)) review = true;
      return { metaCampaignId: x.meta_campaign_id, crmCampaign: { id: x.lead_campaign_id, name: x.lead_campaign_name, active: x.active },
        oldOwner: x.old_company ? { id: x.old_company, name: x.old_company_name } : 'office', newOwner: x.new_company ? { id: x.new_company, name: x.new_company_name } : null,
        origin: x.origin, lifecycle: x.lifecycle, externalAccess: x.external_access, leads: x.leads, leadsUnattributed: x.leads_unattributed,
        leadOwners: x.lead_owners, state, needsReview: review };
    });
    const office = await one(db, `SELECT (access_token IS NOT NULL) AS connected, active FROM integrations WHERE source = 'meta'`);
    const officePages = (await db.query(`SELECT page_id, name FROM meta_pages ORDER BY added_at`)).rows;
    const sharedPages = installedNow && officePages.length ? (await db.query(`SELECT a.external_id, count(DISTINCT a.company_id)::int AS companies FROM meta_assets a
        WHERE a.kind = 'page' AND a.external_id = ANY($1::text[]) AND a.access IN ('OWNED', 'AGENCY_ACCESS') GROUP BY 1`, [officePages.map((p) => p.page_id)])).rows : [];
    return ok({
      installed: installedNow,
      office: { connection: office ? { connected: !!office.connected, active: !!office.active } : null,
        pages: officePages.map((p) => ({ id: p.page_id, name: p.name, alsoHeldByCompanies: sharedPages.find((s) => s.external_id === p.page_id)?.companies ?? 0 })) },
      openConflicts: installedNow ? Number((await one(db, `SELECT count(*)::int AS n FROM meta_ownership_conflicts WHERE status = 'open'`))!.n) : 0,
      campaigns: out, summary: { total: out.length, needsReview: out.filter((x) => x.needsReview).length,
        byState: out.reduce((m: Record<string, number>, x) => ({ ...m, [x.state]: (m[x.state] ?? 0) + 1 }), {}) },
    });
  });

  /**
   * Ownership conflicts (123) for the office to review: who asked (claimant), who holds it (holder — the office when null),
   * what. Nothing was changed when they were recorded.
   */
  r.get('/integrations/meta/ownership-conflicts', async (req) => {
    const a = await authenticate(db, req);
    if (a.partner || !has(a, 'leads.config')) throw forbidden();
    if (!(await agencyInstalled(db))) return ok({ installed: false, conflicts: [] });
    const status = req.query.get('status') === 'resolved' ? 'resolved' : 'open';
    const rows = (await db.query(`SELECT x.*, cc.name AS claimant_name, hc.name AS holder_name, cl.name AS claimant_lc_name, hl.name AS holder_lc_name
        FROM meta_ownership_conflicts x JOIN marketing_companies cc ON cc.id = x.claimant_company_id LEFT JOIN marketing_companies hc ON hc.id = x.holder_company_id
        LEFT JOIN lead_campaigns cl ON cl.id = x.claimant_lead_campaign_id LEFT JOIN lead_campaigns hl ON hl.id = x.holder_lead_campaign_id
        WHERE x.status = $1 ORDER BY x.last_seen_at DESC LIMIT 300`, [status])).rows;
    return ok({ installed: true, conflicts: rows.map((x) => ({ id: x.id, kind: x.kind, externalId: x.external_id, status: x.status,
      claimant: { id: x.claimant_company_id, name: x.claimant_name }, holder: x.holder_company_id ? { id: x.holder_company_id, name: x.holder_name } : 'office',
      claimantLeadCampaign: x.claimant_lead_campaign_id ? { id: x.claimant_lead_campaign_id, name: x.claimant_lc_name } : null,
      holderLeadCampaign: x.holder_lead_campaign_id ? { id: x.holder_lead_campaign_id, name: x.holder_lc_name } : null,
      details: x.details, firstSeenAt: iso(x.first_seen_at), lastSeenAt: iso(x.last_seen_at), resolution: x.resolution, resolutionNote: x.resolution_note,
      resolvedAt: iso(x.resolved_at) })) });
  });

  /**
   * An administrator's decision on a conflict. «acknowledged»: closed, nothing changes. «lead_mapping_transferred» (lead
   * mappings only): the Meta campaign's FUTURE leads go to the claimant's CRM campaign — the id leaves the holder's CRM
   * campaign and joins the claimant's, in one transaction, audited with before / after. Historical leads keep their
   * campaign and attribution (set once, 092). Only when the claimant still holds the Meta campaign (a current record).
   */
  r.post('/integrations/meta/ownership-conflicts/:id/resolve', async (req) => {
    const a = await authenticate(db, req);
    if (a.partner || !has(a, 'leads.config')) throw forbidden();
    if (!isUuid(req.params.id) || !(await agencyInstalled(db))) throw notFound();
    const b = obj(req.body);
    const decision = String(b.decision ?? '');
    if (!['acknowledged', 'lead_mapping_transferred'].includes(decision)) throw invalid('decision: acknowledged / lead_mapping_transferred', { field: 'decision' });
    const note = typeof b.note === 'string' ? b.note.trim().slice(0, 500) : null;
    const now = clock();
    await db.tx(async (q) => {
      const x = await one(q, `SELECT * FROM meta_ownership_conflicts WHERE id = $1 FOR UPDATE`, [req.params.id]);
      if (!x) throw notFound();
      if (x.status !== 'open') throw conflict('اتقفل قبل كده');
      let moved: Record<string, unknown> | undefined;
      if (decision === 'lead_mapping_transferred') {
        if (x.kind !== 'lead_mapping' || !x.claimant_lead_campaign_id) throw invalid('النقل لربط حملات CRM بس', { field: 'decision' });
        if (!note || note.length < 3) throw invalid('اكتب سبب النقل', { field: 'note' });
        await q.query(`SELECT pg_advisory_xact_lock(hashtextextended('meta_campaign_link:' || $1, 0))`, [x.external_id]);
        const held = await one(q, `SELECT 1 FROM meta_ad_campaigns c WHERE c.meta_campaign_id = $1 AND c.company_id = $2 AND ${HELD}`, [x.external_id, x.claimant_company_id]);
        if (!held) throw conflict('الشركة اللي طالبة الربط مش ماسكة حملة Meta دي دلوقتي');
        const target = await one(q, `SELECT id FROM lead_campaigns WHERE id = $1 AND marketing_company_id = $2 FOR UPDATE`, [x.claimant_lead_campaign_id, x.claimant_company_id]);
        if (!target) throw conflict('حملة CRM بتاعة الشركة مش موجودة');
        const from = (await q.query(`UPDATE lead_campaigns SET meta_campaign_ids = array_remove(meta_campaign_ids, $1) WHERE $1 = ANY(meta_campaign_ids) AND id <> $2
            RETURNING id, marketing_company_id`, [x.external_id, target.id])).rows;
        await q.query(`UPDATE lead_campaigns SET meta_campaign_ids = array_append(meta_campaign_ids, $2) WHERE id = $1 AND NOT ($2 = ANY(meta_campaign_ids))`, [target.id, x.external_id]);
        await q.query(`UPDATE meta_ad_campaigns SET lead_campaign_id = $3 WHERE meta_campaign_id = $1 AND company_id = $2 AND superseded_at IS NULL`, [x.external_id, x.claimant_company_id, target.id]);
        moved = { metaCampaignId: x.external_id, from: from.map((f) => ({ leadCampaign: f.id, company: f.marketing_company_id ?? 'office' })), to: target.id };
      }
      await q.query(`UPDATE meta_ownership_conflicts SET status = 'resolved', resolution = $2, resolution_note = $3, resolved_at = $4, resolved_by = $5 WHERE id = $1`,
        [x.id, decision, note, now, a.id]);
      await audit(q, a.id, 'meta_agency.conflict_resolved', 'meta_ownership_conflict', x.id, { status: 'open', kind: x.kind }, { decision, note, ...(moved ? { moved } : {}) });
    });
    return ok({ ok: true, decision });
  });

  r.post('/integrations/meta/agency-sync/run', async (req) => {
    if (!hasBackupToken(req.headers)) {
      const a = await authenticate(db, req);
      if (a.partner || !has(a, 'leads.config')) throw forbidden();
    }
    return ok(await runAgencySync(db, clock()));
  });
};
