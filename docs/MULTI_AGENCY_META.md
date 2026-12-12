# Multi-agency Meta marketing (migration 122)

Status: **implemented and tested against a simulated Meta only. Not verified against the real Meta API.**
No authorized Meta test was performed (no app credentials, no test business, and `developers.facebook.com` is not
reachable from the build environment). Everything that says "Meta returns X" below is the request / answer shape the
code is written for, exercised by an in-memory fake in `api/test/meta-agency.test.ts`.

## The model (fixed by the owner — do not contradict)

- Every marketing company has its own VALUNIVO account and connects **its own** Meta Business Portfolio by OAuth.
- The company owns and funds its ad accounts. Customer Facebook Pages / Instagram accounts stay the customer's; the
  customer gives the company Business Partner access.
- The company assigns its ad accounts and the customer pages it may use to client / project workspaces
  (`commission_projects`: the client is the project's developer).
- The company creates new campaigns and manages existing ones in its ad accounts.
- Leads, campaign data, reports and team access are isolated per company. VALUNIVO stays the central platform and CRM.

## Phase 0 — audit of what existed (before 122)

Dependency chain: OAuth → token → assets → pages → ad accounts → campaigns → webhooks → lead sync → CRM.

| Link | Where | State before 122 |
|---|---|---|
| OAuth | `api/src/modules/integrations.ts` (`/integrations/meta/oauth/start`, `/public/meta/oauth/callback`), `api/src/lib/meta-oauth.ts` | Works, **office only**: `metaManager` refuses partners (403); the state's actor must be an employee (`action_otps` FK → employees) |
| Token | `integrations` row `source='meta'` (sealed `access_token`) | **One global office token** |
| Pages | `meta_pages` (office page tokens) | No company column |
| Ad accounts | — | **Missing**: no entity; campaigns were read through the office token |
| Campaigns | `lead_campaigns.meta_campaign_ids`, `marketing_company_id`; `meta_seen_campaigns` | Mapping only; no ad set / ad / creative; no creation on Meta; `meta_seen_campaigns` global |
| Webhook | `GET/POST /public/hooks/meta` | Office pages + office token only |
| Lead sync | `api/src/modules/meta_sync.ts` (`syncMeta`, `runScheduledMetaSync`) | Office token only |
| Insights | `api/src/modules/marketing.ts` → `meta_insights_daily` | Office token; no company column |
| CRM | `leads.meta_lead_id` (unique), attribution columns + `attributed_company_id` (092), `lead_campaign_owners` | Works; attribution is set once (trigger `leads_attribution_once`) |

What partners could do before: `GET /integrations` (read-only view that exposed whether the **office** has a token),
`GET /integrations/meta/campaigns` (campaigns listed **through the office token**, filtered), `PATCH
/leads/campaigns/:id/partner` (link Meta campaign ids to their CRM campaign), `/partner/campaigns` CRUD.

Isolation problems found: a company could link arbitrary Meta campaign ids to its CRM campaign; company campaigns were
read with the office's token (the office token was the de-facto credential for company operations); `meta_pages`,
`meta_seen_campaigns`, `meta_insights_daily` and `integrations` do not identify an owning company.

Kept compatible (unchanged behaviour, still tested): the office connection and its pages, campaign mappings, leads,
the webhook for office pages, scheduled office sync (`/integrations/meta/sync/run`), office insights, data deletion,
deauthorization, the Value Aqar hooks, the data reset, and the least-privilege role.

## Architecture (122)

`db/migrations/122_multi_agency_meta.sql` (additive; nothing existing is altered except one new column):

| Table | Purpose |
|---|---|
| `marketing_companies.meta_publish_policy` | `approval_required` (default) or `direct` |
| `meta_connections` | one per company: status, **sealed** token, expiry, hashed Meta user id, granted / missing scopes, sync claim |
| `meta_oauth_states` | single-use OAuth nonces (hashed), bound to company + user, 10 minutes |
| `meta_businesses` | the company's Meta businesses |
| `meta_assets` | ad accounts / pages / Instagram with Meta's access (`OWNED`, `AGENCY_ACCESS`, `PENDING`, `REVOKED`, `UNAVAILABLE`); page tokens sealed. **An ad account is usable by one company** (partial unique index); a customer page can serve several agencies |
| `meta_project_assets` | which assets serve which project |
| `meta_ad_campaigns`, `meta_ad_sets`, `meta_ad_creatives`, `meta_ads` | the Campaign → Ad set → Creative → Ad hierarchy; lifecycle `DRAFT … ERROR`; a Meta campaign id belongs to one company (global unique) |
| `meta_agency_insights_daily` | per company, level (campaign / ad set / ad), object and day |
| `meta_sync_jobs` | every discovery / import / sync / publish run with its outcome |

No file contents in PostgreSQL: creative images go to **Cloudflare R2** through `api/src/lib/files.ts`; the database keeps
only the file id, MIME type, size and SHA-256. Without R2 configured, image upload answers `409 storage_not_configured`.

Code: `api/src/lib/meta-agency.ts` (pure rules: roles, Meta spec validation, lifecycle, error mapping),
`api/src/modules/meta_agency.ts` (routes, discovery, import, publishing, sync), hooks in `integrations.ts` (OAuth
callback, webhook, deauthorize) and `meta_deletion.ts`. Flutter: `app/lib/jph/pages/partner/meta_ads_page.dart`,
opened from the company's profile page («إعلانات Meta»).

### Roles (`agencyCan`)

| Action | Company sign-in (owner) | Manager | Media buyer |
|---|---|---|---|
| View connection / assets / campaigns / reports / jobs | ✓ | ✓ | ✓ |
| Connect / reconnect / disconnect / discover | ✓ | ✓ | — |
| Assign assets to projects | ✓ | ✓ | — |
| Draft, submit, import, pause | ✓ | ✓ | ✓ |
| Approve / reject, publish, resume, change live budgets | ✓ | ✓ | only under `direct` policy |
| Change the publish policy | ✓ | — | — |

Under `approval_required` the person who submitted a campaign cannot approve it (the company's own sign-in excepted).
The company id always comes from the session; a company id in a request body is ignored.

### API

All `/partner/meta-ads/*` routes require a marketing-company session; another company's record answers 404.

| Route | |
|---|---|
| `GET /partner/meta-ads/connection` | status, scopes, expiry, asset counts, what the caller may do (never a token) |
| `POST …/connection/start` · `/check` · `/disconnect` | OAuth dialog URL (5 per 10 min per company) · `debug_token` check · disconnect (+ best-effort `DELETE /me/permissions`) |
| `PATCH …/policy` | publish policy (company sign-in) |
| `POST …/discover` · `GET …/assets` · `GET …/projects` · `PUT …/projects/:projectId/assets` | discovery; project assignment (subscribes newly assigned pages to `leadgen` with the page token) |
| `GET …/accounts/:id/remote-campaigns` · `POST …/import` · `POST …/sync` · `GET …/jobs` | import existing campaigns (incremental by `updated_time`), sync, run history |
| `GET/POST …/campaigns`, `GET/PUT …/campaigns/:id`, `PUT …/creatives/:id/image` | builder (drafts only) |
| `POST …/campaigns/:id/submit` · `/approve` · `/reject` · `/publish` | approval and publishing |
| `POST …/:level/:id/status` · `PATCH …/:level/:id/live` · `PATCH …/campaigns/:id/link` | pause / resume / archive; live name / budget (Meta first, audited); link project / CRM campaign |
| `GET …/reports` | Meta-reported, CRM and calculated figures side by side |
| `GET /marketing-companies/:id/meta` | office, read-only view of a company's connection (`leads.config` or `cash.office`) |
| `GET /integrations/meta/reconciliation` | office reconciliation report (`leads.config`) |
| `POST /integrations/meta/agency-sync/run` | scheduled pass for every connected company (`BACKUP_TOKEN` or `leads.config`); knocked by `.github/workflows/meta-sync.yml` |

### Publishing (idempotent)

`APPROVED` (or `ERROR`) → claimed as `PUBLISHING` → preflight (connection, scopes, ad account still usable) → campaign
created **PAUSED** → ad sets → image (R2 → `adimages`) → creatives → ads. Each Meta id is stored the moment Meta returns
it. If an answer is lost (timeout / 5xx), the retry first looks the object up by its exact name under its parent and
reuses it, so nothing is created twice. A campaign becomes `ACTIVE` only after Meta confirmed every object (and only if
"start after publish" was chosen); otherwise `PAUSED`. Failures are kept as `ERROR` with Meta's code, subcode, user
title / message and the field. A stale `PUBLISHING` claim can be retried.

### Leads and reports

- Leads arrive by webhook (company pages subscribed with their own page token) and by the scheduled pull through the
  company's ads with the company's token; `leads.meta_lead_id` keeps each lead once. The lead is attributed to the
  company whose Meta campaign it came from (`attributed_company_id`, `attribution_source`), once.
- Reports: `meta` = as Meta reported (null = not reported, never zero; reach is not summed across days), `crm` =
  VALUNIVO leads, `calculated` = derived (CTR, CPC, CPM, cost per Meta lead, cost per CRM lead) — null when an input is
  missing. Only complete days are stored.

## Migration of existing data (staged, nothing reassigned)

1. Deploy the code (works without 122: every agency route answers "needs the database update").
2. Run `db-migrate.yml` (owner approval) → 122 applies; nothing existing changes.
3. **Rerun `db/roles/valunivo_app_least_privilege.sql`** so the runtime role gets `DELETE` on `meta_project_assets` and
   `meta_ad_sets`.
4. Companies connect their own Meta; the office connection keeps working as before.
5. `GET /integrations/meta/reconciliation` lists every Meta campaign id with its old owner (office / company) and new
   owner (the company managing it in 122): `office_legacy`, `company_not_connected_yet`, `consistent`,
   `owner_mismatch`, `office_campaign_managed_by_company`, with `needsReview`. **Nothing is reassigned automatically**;
   historical leads keep their attribution.

Rollback (owner approval only; every company must reconnect afterwards; office data, leads and CRM campaigns untouched):

```sql
BEGIN;
DROP TABLE IF EXISTS meta_sync_jobs, meta_agency_insights_daily, meta_ads, meta_ad_creatives, meta_ad_sets, meta_ad_campaigns,
  meta_project_assets, meta_assets, meta_businesses, meta_oauth_states, meta_connections;
ALTER TABLE marketing_companies DROP CONSTRAINT IF EXISTS marketing_companies_meta_publish_policy;
ALTER TABLE marketing_companies DROP COLUMN IF EXISTS meta_publish_policy;
DELETE FROM schema_migrations WHERE name = '122_multi_agency_meta.sql';
COMMIT;
```

## Security

- Tokens: sealed with AES-256-GCM (`SECRETS_KEY`) at rest; never returned to any client, never logged, never written to
  the audit log; Meta errors pass through `safeMetaError` redaction.
- No global office token is used for company operations: every company call uses that company's own token.
- OAuth state: HMAC-signed, single use, hashed nonce bound to company + user, 10-minute expiry; the user's role and the
  company's status are checked again at the callback; required permissions missing → nothing saved.
- Deauthorization / data deletion clear the tokens of every connection of that Meta person; the company's business
  records (campaigns, leads) stay.
- Every sensitive action is audited as `meta_agency.<action>` with company and user.

## Tests (exact results, 2026-12-12, local PostgreSQL 16)

- `npx tsc --noEmit`: clean. `flutter analyze lib/jph/pages/partner/` (Flutter 3.38.10, as CI): no issues.
- `api/test/meta-agency-unit.test.ts`: 9/9. `api/test/meta-agency.test.ts` (two companies A and B, fake Meta, fake R2): 17/17.
- Full API suite (`npm test`): 1079 tests, 1076 pass, 0 fail, 3 skipped (baseline before this work: 1053 / 1050 / 0 / 3).
- Same suite as the least-privilege role, run exactly as `api-ci.yml` runs it (`TEST_APP_ROLE=1`, skipping the
  TRUNCATE-based reset test by design): 1078 tests, 1076 pass, 0 fail, 2 skipped.
- Existing guard tests updated for 122: data-reset lists, the superseded cleanup script
  (`db/ops/2026-11-18-keep-active-employees.sql`), least-privilege DELETE grants.

Covered: OAuth success / decline / tampered state / replay / missing permissions; discovery (owned, agency, pending,
revoked, claimed by another company); project assets; import (once, incremental, never re-created); drafts, approval,
four-eyes, publish, lost answer + retry without duplicates, Meta error kept; pause / resume / live budget with audit;
webhook lead on a page shared by two agencies attributed once to the right company; duplicate webhook; scheduled pull;
insights null-not-zero; expired / revoked token; Meta rate limit (429, nothing changed); deauthorize and data deletion; office view and
reconciliation; cross-company access on every route (404 / 400); employees and anonymous refused.

## Meta App Review and other external dependencies

- Advanced Access (App Review) for: `ads_management`, `ads_read`, `business_management`, `pages_manage_ads`,
  `pages_manage_metadata`, `pages_read_engagement`, `pages_show_list`, `leads_retrieval`.
- Business Verification of the app's business; the app in Live mode.
- Each company must have Partner access to its customers' pages (and leads access on them) granted in their Business
  Managers.
- **Graph API version not verified**: the default stays `v25.0` (`META_GRAPH_VERSION` overrides it). Check the current
  version in Meta's changelog before go-live.
- Real end-to-end check with a test business before enabling it for companies.

## Known limitations

- Videos are not supported (the R2 file catalogue's MIME check has no video types); images JPEG / PNG ≤ 8 MB only.
- The app's builder makes one ad set with one ad; the API accepts several.
- Lead forms are referenced by id (no form builder); pixels / custom audiences are referenced by id only.
- Further team roles (content creator, analyst, lead manager) were not added: the existing finance rule gives every
  non-media-buyer role finance access, so this needs an owner decision.
- `meta_seen_campaigns`, `meta_pages` and `meta_insights_daily` (office) are left as they are; the office connection is
  "legacy" alongside the companies'.
