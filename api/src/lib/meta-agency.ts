import { createHash } from 'node:crypto';
import type { PartnerRole } from '../auth/partner.ts';

/**
 * Multi-agency Meta (db/migrations/122_multi_agency_meta.sql, docs/MULTI_AGENCY_META.md) — the pure part: who may do what,
 * how a discovered asset is classified, what a campaign / ad set / creative may contain, and which lifecycle moves are
 * allowed. No network, no database: test/meta-agency-unit.test.ts covers every rule here.
 */

// ------------------------------------------------------------------ roles → actions
/**
 * The company's existing roles (105) are reused, not a second role system:
 *   AGENCY_OWNER       → owner (the company's own sign-in)
 *   MARKETING_MANAGER  → manager («مدير عام»)
 *   ADS_SPECIALIST     → media_buyer («ميديا باير»)
 * CONTENT_CREATOR, ANALYST and LEAD_MANAGER are not introduced: adding a role to marketing_company_users would also give it
 * the money pages (canFinance is «not a media buyer»), so that is an owner decision (docs/MULTI_AGENCY_META.md).
 */
export type AgencyAction =
  | 'connection.view' | 'connection.manage' | 'assets.view' | 'assets.assign'
  | 'campaign.view' | 'campaign.draft' | 'campaign.submit' | 'campaign.approve' | 'campaign.publish'
  | 'campaign.pause' | 'campaign.edit_live' | 'campaign.import' | 'insights.view' | 'policy.manage' | 'jobs.view';
export type PublishPolicy = 'approval_required' | 'direct';

const BUYER: AgencyAction[] = ['connection.view', 'assets.view', 'campaign.view', 'campaign.draft', 'campaign.submit', 'campaign.pause',
  'campaign.import', 'insights.view', 'jobs.view'];
const MANAGER: AgencyAction[] = [...BUYER, 'connection.manage', 'assets.assign', 'campaign.approve', 'campaign.publish', 'campaign.edit_live'];

export function agencyCan(role: PartnerRole, action: AgencyAction, policy: PublishPolicy = 'approval_required'): boolean {
  if (role === 'owner') return true;
  if (role === 'manager') return MANAGER.includes(action);
  if (role === 'media_buyer') {
    // «direct»: the company lets its media buyers publish and change live budgets themselves
    if (policy === 'direct' && (action === 'campaign.publish' || action === 'campaign.edit_live')) return true;
    return BUYER.includes(action);
  }
  return false;
}

// ------------------------------------------------------------------ the company's OAuth state
/** the signed state's actor for a company connection (the office's actor is an employee uuid) */
export const companyActor = (companyId: string, userId: string | null) => `co:${companyId}:${userId ?? 'owner'}`;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function parseCompanyActor(actor: string): { companyId: string; userId: string | null } | null {
  const m = /^co:([0-9a-f-]{36}):([0-9a-f-]{36}|owner)$/.exec(actor);
  if (!m || !UUID.test(m[1]) || (m[2] !== 'owner' && !UUID.test(m[2]))) return null;
  return { companyId: m[1], userId: m[2] === 'owner' ? null : m[2] };
}
export const companyNonceHash = (actor: string, nonce: string) => createHash('sha256').update(`meta_company_oauth:${actor}:${nonce}`).digest('hex');

// ------------------------------------------------------------------ asset access
export const ACCESS = ['OWNED', 'AGENCY_ACCESS', 'PENDING', 'REVOKED', 'UNAVAILABLE'] as const;
export type Access = typeof ACCESS[number];
export type AssetKind = 'ad_account' | 'page' | 'instagram';
export interface Sighting {
  kind: AssetKind; id: string; name: string; access: Access; businessId?: string | null; parentId?: string | null;
  tasks?: string[]; currency?: string | null; timezone?: string | null; accountStatus?: number | null; pageToken?: string | null;
  /** ad accounts (123): owned by a portfolio the identity belongs to, the person's own, or reached through partner access */
  ownership?: Ownership | null; ownerBusinessId?: string | null;
}
export type Ownership = 'business' | 'personal' | 'delegated';
const OWN_RANK: Record<Ownership, number> = { business: 2, personal: 2, delegated: 1 };
/** the stronger of two ways of holding the same ad account (a verified owner beats partner access) */
const strongerOwnership = (a?: Ownership | null, b?: Ownership | null) => (!a ? b ?? null : !b ? a : OWN_RANK[b] > OWN_RANK[a] ? b : a);
const RANK: Record<Access, number> = { OWNED: 4, AGENCY_ACCESS: 3, PENDING: 2, UNAVAILABLE: 1, REVOKED: 0 };
export const META_ID = /^[0-9]{3,30}$/;
/** an ad account id without «act_» (Meta returns both forms) */
export const accountNumber = (v: unknown) => { const s = String(v ?? '').replace(/^act_/, ''); return META_ID.test(s) ? s : null; };

/**
 * Meta's ad account status: 1 ACTIVE, 2 DISABLED, 3 UNSETTLED, 7 PENDING_RISK_REVIEW, 8 PENDING_SETTLEMENT, 9 IN_GRACE_PERIOD,
 * 100 PENDING_CLOSURE, 101 CLOSED, 201 ANY_ACTIVE, 202 ANY_CLOSED. An account Meta reports as disabled or closed is reachable
 * but cannot run ads: UNAVAILABLE.
 */
export const accountUsable = (status: number | null | undefined) => status == null || [1, 3, 7, 8, 9, 201].includes(Number(status));

/**
 * Every sighting of the same asset, merged: the strongest access wins (owned > agency access > pending > unavailable), the
 * known facts are kept, and an ad account Meta reports as disabled / closed is UNAVAILABLE whatever the edge said.
 */
export function mergeSightings(list: readonly Sighting[]): Sighting[] {
  const out = new Map<string, Sighting>();
  for (const s of list) {
    if (!META_ID.test(s.id)) continue;
    const k = `${s.kind}:${s.id}`;
    const old = out.get(k);
    if (!old) { out.set(k, { ...s, tasks: [...new Set(s.tasks ?? [])] }); continue; }
    const best = RANK[s.access] > RANK[old.access] ? s.access : old.access;
    out.set(k, {
      ...old, access: best, name: old.name || s.name, businessId: old.businessId ?? s.businessId ?? null,
      parentId: old.parentId ?? s.parentId ?? null, tasks: [...new Set([...(old.tasks ?? []), ...(s.tasks ?? [])])],
      currency: old.currency ?? s.currency ?? null, timezone: old.timezone ?? s.timezone ?? null,
      accountStatus: old.accountStatus ?? s.accountStatus ?? null, pageToken: old.pageToken ?? s.pageToken ?? null,
      ownership: strongerOwnership(old.ownership, s.ownership), ownerBusinessId: old.ownerBusinessId ?? s.ownerBusinessId ?? null,
    });
  }
  for (const s of out.values()) if (s.kind === 'ad_account' && !accountUsable(s.accountStatus) && s.access !== 'PENDING') s.access = 'UNAVAILABLE';
  return [...out.values()];
}

/** can this asset be used for a new campaign right now (owned or granted, and for pages: Meta allows advertising on it) */
export function usableForAds(a: { kind: AssetKind; access: Access; tasks?: readonly string[] | null }): boolean {
  if (a.access !== 'OWNED' && a.access !== 'AGENCY_ACCESS') return false;
  if (a.kind === 'page') {
    const t = a.tasks ?? [];
    // a page's tasks (me/accounts / client_pages): ADVERTISE is what lets an identity run ads as that page; when Meta
    // gave no task list (an older answer) the access itself stands
    return !t.length || t.includes('ADVERTISE') || t.includes('MANAGE');
  }
  return true;
}

// ------------------------------------------------------------------ the campaign specification
/**
 * Outcome-based objectives (ODAX) — the only objectives Meta accepts for NEW campaigns. «LEAD_GENERATION» (the legacy name)
 * is accepted from clients as an alias of OUTCOME_LEADS and stored as OUTCOME_LEADS. OUTCOME_APP_PROMOTION is not offered
 * (no app to promote). What each objective supports here — destination, optimization goal, what the creative must carry —
 * is the table below; anything else is refused before Meta is called (Meta still has the last word, its errors are kept).
 */
export const OBJECTIVES = ['OUTCOME_LEADS', 'OUTCOME_TRAFFIC', 'OUTCOME_ENGAGEMENT', 'OUTCOME_SALES', 'OUTCOME_AWARENESS'] as const;
export type Objective = typeof OBJECTIVES[number];
type CreativeKind = 'lead_form' | 'link' | 'whatsapp' | 'any';
interface Destination { optimization: readonly string[]; creative: CreativeKind; needsPage: boolean; needsPixel?: boolean }
export const DESTINATIONS: Record<Objective, Record<string, Destination>> = {
  OUTCOME_LEADS: {
    ON_AD: { optimization: ['LEAD_GENERATION', 'QUALITY_LEAD'], creative: 'lead_form', needsPage: true },
    WEBSITE: { optimization: ['OFFSITE_CONVERSIONS'], creative: 'link', needsPage: false, needsPixel: true },
  },
  OUTCOME_TRAFFIC: {
    WEBSITE: { optimization: ['LINK_CLICKS', 'LANDING_PAGE_VIEWS', 'REACH', 'IMPRESSIONS'], creative: 'link', needsPage: false },
  },
  OUTCOME_ENGAGEMENT: {
    ON_POST: { optimization: ['POST_ENGAGEMENT'], creative: 'any', needsPage: false },
    WHATSAPP: { optimization: ['CONVERSATIONS'], creative: 'whatsapp', needsPage: true },
  },
  OUTCOME_SALES: {
    WEBSITE: { optimization: ['OFFSITE_CONVERSIONS'], creative: 'link', needsPage: false, needsPixel: true },
    WHATSAPP: { optimization: ['CONVERSATIONS'], creative: 'whatsapp', needsPage: true },
  },
  OUTCOME_AWARENESS: {
    NONE: { optimization: ['REACH', 'IMPRESSIONS', 'AD_RECALL_LIFT'], creative: 'any', needsPage: false },
  },
};
export const SPECIAL_AD_CATEGORIES = ['HOUSING', 'EMPLOYMENT', 'FINANCIAL_PRODUCTS_SERVICES', 'ISSUES_ELECTIONS_POLITICS'] as const;
export const BID_STRATEGIES = ['LOWEST_COST_WITHOUT_CAP', 'LOWEST_COST_WITH_BID_CAP', 'COST_CAP'] as const;
export const CTA_TYPES = ['LEARN_MORE', 'SIGN_UP', 'CONTACT_US', 'APPLY_NOW', 'GET_QUOTE', 'SUBSCRIBE', 'GET_OFFER', 'DOWNLOAD', 'WHATSAPP_MESSAGE'] as const;
export const PIXEL_EVENTS = ['LEAD', 'COMPLETE_REGISTRATION', 'CONTACT', 'SUBMIT_APPLICATION', 'SCHEDULE', 'PURCHASE'] as const;
export const PLATFORMS = ['facebook', 'instagram', 'messenger', 'audience_network'] as const;
export const FACEBOOK_POSITIONS = ['feed', 'marketplace', 'video_feeds', 'story', 'search', 'instream_video', 'facebook_reels', 'right_hand_column'] as const;
export const INSTAGRAM_POSITIONS = ['stream', 'story', 'explore', 'explore_home', 'reels', 'profile_feed', 'ig_search'] as const;
/** Meta's minimum radius for a special ad category (15 miles ≈ 24.14 km) */
const SPECIAL_MIN_RADIUS_KM = 24.14;

export class SpecError extends Error {
  constructor(public field: string, message: string) { super(message); this.name = 'SpecError'; }
}
const fail = (field: string, msg: string): never => { throw new SpecError(field, msg); };
const isObj = (v: unknown): v is Record<string, any> => !!v && typeof v === 'object' && !Array.isArray(v);
const intIn = (v: unknown, lo: number, hi: number) => typeof v === 'number' && Number.isInteger(v) && v >= lo && v <= hi;
const text = (b: Record<string, unknown>, k: string, max: number, required = false): string | null => {
  const v = b[k];
  if (v === undefined || v === null || v === '') { if (required) fail(k, `${k} is required`); return null; }
  if (typeof v !== 'string') return fail(k, `${k} must be text`);
  const t = v.trim();
  if (required && !t) fail(k, `${k} is required`);
  if (t.length > max) fail(k, `${k} is longer than ${max}`);
  return t || null;
};
/** a budget in the ad account currency's minor units (what Meta takes): a whole number, at least 100 */
const budget = (v: unknown, field: string): number | null => {
  if (v === undefined || v === null || v === '') return null;
  if (!intIn(v, 100, 1_000_000_000_000)) fail(field, `${field} must be a whole number of minor units (at least 100)`);
  return v as number;
};
const isoTime = (v: unknown, field: string): string | null => {
  if (v === undefined || v === null || v === '') return null;
  const d = typeof v === 'string' ? new Date(v) : null;
  if (!d || Number.isNaN(d.getTime())) return fail(field, `${field} must be a date-time`);
  return d.toISOString();
};

export function normalizeObjective(v: unknown): Objective {
  const s = String(v ?? '').trim().toUpperCase();
  const o = s === 'LEAD_GENERATION' ? 'OUTCOME_LEADS' : s;
  if (!(OBJECTIVES as readonly string[]).includes(o)) fail('objective', `objective must be one of ${OBJECTIVES.join(', ')}`);
  return o as Objective;
}

export interface CampaignSpec {
  name: string; objective: Objective; specialAdCategories: string[]; dailyBudget: number | null; lifetimeBudget: number | null;
  bidStrategy: string | null; startAfterPublish: boolean;
}
export function validateCampaign(b: Record<string, unknown>): CampaignSpec {
  const name = text(b, 'name', 400, true)!;
  const objective = normalizeObjective(b.objective);
  // a special ad category must be declared by the advertiser (real-estate ads are HOUSING under Meta's policy): it is
  // required as an explicit list, never assumed — an empty list is a statement that none applies
  if (!Array.isArray(b.specialAdCategories)) fail('specialAdCategories', 'specialAdCategories must be declared (an empty list when none applies)');
  const cats = [...new Set((b.specialAdCategories as unknown[]).map((x) => String(x).toUpperCase()))];
  if (cats.some((c) => !(SPECIAL_AD_CATEGORIES as readonly string[]).includes(c))) fail('specialAdCategories', 'unknown special ad category');
  const dailyBudget = budget(b.dailyBudget, 'dailyBudget');
  const lifetimeBudget = budget(b.lifetimeBudget, 'lifetimeBudget');
  if (dailyBudget && lifetimeBudget) fail('dailyBudget', 'a daily or a lifetime budget, not both');
  let bidStrategy: string | null = null;
  if (b.bidStrategy != null && b.bidStrategy !== '') {
    bidStrategy = String(b.bidStrategy).toUpperCase();
    if (!(BID_STRATEGIES as readonly string[]).includes(bidStrategy)) fail('bidStrategy', 'unknown bid strategy');
    if (!dailyBudget && !lifetimeBudget) fail('bidStrategy', 'a campaign bid strategy needs a campaign budget');
  }
  if (b.startAfterPublish !== undefined && typeof b.startAfterPublish !== 'boolean') fail('startAfterPublish', 'startAfterPublish must be true or false');
  return { name, objective, specialAdCategories: cats, dailyBudget, lifetimeBudget, bidStrategy, startAfterPublish: b.startAfterPublish === true };
}

export interface AdSetSpec {
  name: string; destinationType: string; optimizationGoal: string; billingEvent: string; bidStrategy: string | null; bidAmount: number | null;
  dailyBudget: number | null; lifetimeBudget: number | null; startTime: string | null; endTime: string | null;
  targeting: Record<string, unknown>; promotedObject: Record<string, unknown> | null;
}
/**
 * An ad set for a campaign: its destination and optimization must be one this objective supports, its budget exists exactly
 * when the campaign has none (ad-set budgets) — and the targeting is rebuilt from known keys only (unknown keys refused).
 * A special ad category (HOUSING …) narrows the targeting the way Meta's policy does: no gender, the full 18–65 age range,
 * no exclusions, a radius of at least 15 miles.
 */
export function validateAdSet(b: Record<string, unknown>, c: { objective: Objective; specialAdCategories: readonly string[]; campaignBudget: boolean; now: Date },
  ids: { pageId: string | null; pixelId?: string | null } = { pageId: null }): AdSetSpec {
  const name = text(b, 'name', 400, true)!;
  const dests = DESTINATIONS[c.objective];
  const destinationType = String(b.destinationType ?? Object.keys(dests)[0]).toUpperCase();
  const d = dests[destinationType];
  if (!d) return fail('destinationType', `${c.objective} supports ${Object.keys(dests).join(', ')}`);
  const optimizationGoal = String(b.optimizationGoal ?? d.optimization[0]).toUpperCase();
  if (!d.optimization.includes(optimizationGoal)) fail('optimizationGoal', `${destinationType} supports ${d.optimization.join(', ')}`);
  const billingEvent = String(b.billingEvent ?? 'IMPRESSIONS').toUpperCase();
  if (!(billingEvent === 'IMPRESSIONS' || (billingEvent === 'LINK_CLICKS' && optimizationGoal === 'LINK_CLICKS'))) fail('billingEvent', 'billingEvent must be IMPRESSIONS (or LINK_CLICKS when optimizing for link clicks)');
  const dailyBudget = budget(b.dailyBudget, 'dailyBudget');
  const lifetimeBudget = budget(b.lifetimeBudget, 'lifetimeBudget');
  if (dailyBudget && lifetimeBudget) fail('dailyBudget', 'a daily or a lifetime budget, not both');
  if (c.campaignBudget && (dailyBudget || lifetimeBudget)) fail('dailyBudget', 'the campaign has the budget (campaign budget): the ad set has none');
  if (!c.campaignBudget && !dailyBudget && !lifetimeBudget) fail('dailyBudget', 'the ad set needs a daily or a lifetime budget');
  let bidStrategy: string | null = null; let bidAmount: number | null = null;
  if (b.bidStrategy != null && b.bidStrategy !== '') {
    if (c.campaignBudget) fail('bidStrategy', 'with a campaign budget the bid strategy is set on the campaign');
    bidStrategy = String(b.bidStrategy).toUpperCase();
    if (!(BID_STRATEGIES as readonly string[]).includes(bidStrategy)) fail('bidStrategy', 'unknown bid strategy');
  }
  if (bidStrategy === 'LOWEST_COST_WITH_BID_CAP' || bidStrategy === 'COST_CAP') {
    bidAmount = budget(b.bidAmount, 'bidAmount');
    if (!bidAmount) fail('bidAmount', `${bidStrategy} needs a bid amount`);
  }
  const startTime = isoTime(b.startTime, 'startTime');
  const endTime = isoTime(b.endTime, 'endTime');
  if (endTime && Date.parse(endTime) <= Date.parse(startTime ?? c.now.toISOString())) fail('endTime', 'the end is before the start');
  if (lifetimeBudget && !endTime) fail('endTime', 'a lifetime budget needs an end time');
  if (endTime && Date.parse(endTime) <= c.now.getTime()) fail('endTime', 'the end time has passed');
  const targeting = validateTargeting(b.targeting, c.specialAdCategories.length > 0);
  if (isObj(b.placements)) Object.assign(targeting, validatePlacements(b.placements));
  let promotedObject: Record<string, unknown> | null = null;
  if (d.needsPage) {
    if (!ids.pageId) fail('pageId', 'this destination needs the Facebook page');
    promotedObject = { page_id: ids.pageId };
  }
  if (d.needsPixel) {
    const pixel = String(b.pixelId ?? ids.pixelId ?? '');
    if (!META_ID.test(pixel)) fail('pixelId', 'this destination needs the Meta pixel id');
    const ev = String(b.customEventType ?? '').toUpperCase();
    if (!(PIXEL_EVENTS as readonly string[]).includes(ev)) fail('customEventType', `customEventType must be one of ${PIXEL_EVENTS.join(', ')}`);
    promotedObject = { pixel_id: pixel, custom_event_type: ev };
  }
  return { name, destinationType, optimizationGoal, billingEvent, bidStrategy, bidAmount, dailyBudget, lifetimeBudget, startTime, endTime, targeting, promotedObject };
}

const COUNTRY = /^[A-Z]{2}$/;
const KEY = /^[A-Za-z0-9:_-]{1,40}$/;
function radiusKm(r: Record<string, unknown>): number | null {
  if (r.radius == null) return null;
  const n = Number(r.radius);
  return r.distance_unit === 'mile' ? n * 1.609344 : n;
}
export function validateTargeting(t: unknown, special: boolean): Record<string, unknown> {
  if (!isObj(t)) return fail('targeting', 'targeting is required (at least the countries or cities)');
  const allowed = new Set(['geo_locations', 'age_min', 'age_max', 'genders', 'locales', 'flexible_spec', 'exclusions', 'custom_audiences',
    'excluded_custom_audiences', 'advantage_audience']);
  for (const k of Object.keys(t)) if (!allowed.has(k)) fail(`targeting.${k}`, `targeting.${k} is not supported`);
  const out: Record<string, unknown> = {};
  const g = t.geo_locations;
  if (!isObj(g)) fail('targeting.geo_locations', 'targeting.geo_locations is required');
  const geo: Record<string, unknown> = {};
  for (const k of Object.keys(g as object)) if (!['countries', 'cities', 'regions', 'custom_locations', 'location_types'].includes(k)) fail(`targeting.geo_locations.${k}`, 'not supported');
  const gl = g as Record<string, any>;
  if (gl.countries !== undefined) {
    if (!Array.isArray(gl.countries) || gl.countries.some((x: unknown) => typeof x !== 'string' || !COUNTRY.test(x))) fail('targeting.geo_locations.countries', 'two-letter country codes');
    geo.countries = [...new Set(gl.countries)];
  }
  const places = (k: 'cities' | 'regions' | 'custom_locations') => {
    if (gl[k] === undefined) return;
    if (!Array.isArray(gl[k]) || gl[k].length > 200) fail(`targeting.geo_locations.${k}`, 'a list');
    geo[k] = gl[k].map((x: any) => {
      if (!isObj(x)) return fail(`targeting.geo_locations.${k}`, 'a list of places');
      const o: Record<string, unknown> = {};
      if (k === 'custom_locations') {
        if (typeof x.latitude !== 'number' || Math.abs(x.latitude) > 90 || typeof x.longitude !== 'number' || Math.abs(x.longitude) > 180) fail(`targeting.geo_locations.${k}`, 'latitude / longitude');
        o.latitude = x.latitude; o.longitude = x.longitude;
      } else {
        if (!KEY.test(String(x.key ?? ''))) fail(`targeting.geo_locations.${k}`, 'each place needs its Meta key');
        o.key = String(x.key);
      }
      if (k !== 'regions' && x.radius != null) {
        if (typeof x.radius !== 'number' || x.radius <= 0 || x.radius > 80) fail(`targeting.geo_locations.${k}`, 'radius 1–80');
        if (!['kilometer', 'mile'].includes(x.distance_unit)) fail(`targeting.geo_locations.${k}`, 'distance_unit kilometer / mile');
        o.radius = x.radius; o.distance_unit = x.distance_unit;
      }
      if (special && k !== 'regions') {
        const km = radiusKm(o);
        if (k === 'custom_locations' && (km === null || km < SPECIAL_MIN_RADIUS_KM)) fail(`targeting.geo_locations.${k}`, 'a special ad category needs a radius of at least 15 miles (24.14 km)');
        if (k === 'cities' && km !== null && km < SPECIAL_MIN_RADIUS_KM) fail(`targeting.geo_locations.${k}`, 'a special ad category needs a radius of at least 15 miles (24.14 km)');
      }
      return o;
    });
  };
  places('cities'); places('regions'); places('custom_locations');
  if (gl.location_types !== undefined) {
    if (!Array.isArray(gl.location_types) || gl.location_types.some((x: unknown) => !['home', 'recent'].includes(String(x)))) fail('targeting.geo_locations.location_types', 'home / recent');
    geo.location_types = gl.location_types;
  }
  if (!geo.countries && !geo.cities && !geo.regions && !geo.custom_locations) fail('targeting.geo_locations', 'at least one country, region, city or location');
  out.geo_locations = geo;
  if (t.age_min !== undefined) { if (!intIn(t.age_min, 18, 65)) fail('targeting.age_min', '18–65'); out.age_min = t.age_min; }
  if (t.age_max !== undefined) { if (!intIn(t.age_max, 18, 65)) fail('targeting.age_max', '18–65'); out.age_max = t.age_max; }
  if (typeof out.age_min === 'number' && typeof out.age_max === 'number' && out.age_max < out.age_min) fail('targeting.age_max', 'age_max below age_min');
  if (t.genders !== undefined) {
    if (!Array.isArray(t.genders) || t.genders.some((x: unknown) => x !== 1 && x !== 2)) fail('targeting.genders', '1 (men) / 2 (women)');
    out.genders = t.genders;
  }
  if (t.locales !== undefined) {
    if (!Array.isArray(t.locales) || t.locales.some((x: unknown) => !intIn(x, 1, 100000))) fail('targeting.locales', 'Meta locale ids');
    out.locales = t.locales;
  }
  const idList = (v: unknown, f: string) => {
    if (!Array.isArray(v) || v.length > 100 || v.some((x: any) => !isObj(x) || !META_ID.test(String(x.id ?? '')))) fail(f, 'a list of {id}');
    return (v as any[]).map((x) => ({ id: String(x.id), ...(typeof x.name === 'string' ? { name: x.name.slice(0, 200) } : {}) }));
  };
  if (t.flexible_spec !== undefined) {
    if (!Array.isArray(t.flexible_spec) || t.flexible_spec.length > 10) fail('targeting.flexible_spec', 'a list');
    out.flexible_spec = (t.flexible_spec as any[]).map((spec) => {
      if (!isObj(spec)) return fail('targeting.flexible_spec', 'a list of groups');
      const o: Record<string, unknown> = {};
      for (const [k, v] of Object.entries(spec)) {
        if (!['interests', 'behaviors', 'life_events', 'work_positions', 'education_statuses'].includes(k)) fail(`targeting.flexible_spec.${k}`, 'not supported');
        o[k] = k === 'education_statuses' ? v : idList(v, `targeting.flexible_spec.${k}`);
      }
      return o;
    });
  }
  if (t.exclusions !== undefined) {
    if (!isObj(t.exclusions)) fail('targeting.exclusions', 'an object');
    out.exclusions = Object.fromEntries(Object.entries(t.exclusions as object).map(([k, v]) => {
      if (!['interests', 'behaviors'].includes(k)) fail(`targeting.exclusions.${k}`, 'not supported');
      return [k, idList(v, `targeting.exclusions.${k}`)];
    }));
  }
  if (t.custom_audiences !== undefined) out.custom_audiences = idList(t.custom_audiences, 'targeting.custom_audiences');
  if (t.excluded_custom_audiences !== undefined) out.excluded_custom_audiences = idList(t.excluded_custom_audiences, 'targeting.excluded_custom_audiences');
  if (t.advantage_audience !== undefined) {
    if (t.advantage_audience !== 0 && t.advantage_audience !== 1) fail('targeting.advantage_audience', '0 / 1');
    out.targeting_automation = { advantage_audience: t.advantage_audience };
  }
  if (special) {
    // Meta's special ad category rules (housing, employment, credit, …): no gender, the full age range, no exclusions
    if (out.genders) fail('targeting.genders', 'a special ad category cannot target by gender');
    if ((out.age_min !== undefined && out.age_min !== 18) || (out.age_max !== undefined && out.age_max !== 65)) fail('targeting.age_min', 'a special ad category uses the full 18–65 age range');
    if (out.exclusions || out.excluded_custom_audiences) fail('targeting.exclusions', 'a special ad category cannot exclude audiences');
  }
  return out;
}

export function validatePlacements(p: Record<string, unknown>): Record<string, unknown> {
  if (p.automatic === true) return {};   // Advantage+ placements: Meta chooses (nothing sent)
  const pick = (k: string, list: readonly string[]) => {
    const v = p[k];
    if (v === undefined) return undefined;
    if (!Array.isArray(v) || !v.length || v.some((x) => !list.includes(String(x)))) fail(`placements.${k}`, `one or more of ${list.join(', ')}`);
    return [...new Set((v as unknown[]).map(String))];
  };
  const platforms = pick('publisherPlatforms', PLATFORMS);
  if (!platforms) return fail('placements.publisherPlatforms', 'choose the platforms or automatic placements');
  const out: Record<string, unknown> = { publisher_platforms: platforms };
  const fb = pick('facebookPositions', FACEBOOK_POSITIONS); if (fb) { if (!platforms.includes('facebook')) fail('placements.facebookPositions', 'facebook is not chosen'); out.facebook_positions = fb; }
  const ig = pick('instagramPositions', INSTAGRAM_POSITIONS); if (ig) { if (!platforms.includes('instagram')) fail('placements.instagramPositions', 'instagram is not chosen'); out.instagram_positions = ig; }
  return out;
}

export interface CreativeSpec {
  name: string; message: string | null; headline: string | null; description: string | null; linkUrl: string | null;
  callToAction: string | null; leadFormId: string | null; whatsapp: boolean;
}
/** what a creative carries, checked against what its destination needs (lead form / link / WhatsApp) */
export function validateCreative(b: Record<string, unknown>, kind: CreativeKind | null = null): CreativeSpec {
  const name = text(b, 'name', 400, true)!;
  const message = text(b, 'message', 5000);
  const headline = text(b, 'headline', 255);
  const description = text(b, 'description', 255);
  let linkUrl = text(b, 'linkUrl', 2000);
  if (linkUrl) {
    let u: URL | null = null;
    try { u = new URL(linkUrl); } catch { /* checked below */ }
    if (!u || u.protocol !== 'https:' || u.username || u.password) fail('linkUrl', 'linkUrl must be an https address');
    linkUrl = u!.toString();
  }
  const cta = b.callToAction == null || b.callToAction === '' ? null : String(b.callToAction).toUpperCase();
  if (cta && !(CTA_TYPES as readonly string[]).includes(cta)) fail('callToAction', `callToAction must be one of ${CTA_TYPES.join(', ')}`);
  const leadFormId = b.leadFormId == null || b.leadFormId === '' ? null : String(b.leadFormId);
  if (leadFormId && !META_ID.test(leadFormId)) fail('leadFormId', 'leadFormId is a Meta id');
  const whatsapp = b.whatsapp === true || kind === 'whatsapp';
  if (!message) fail('message', 'the ad text is required');
  if (kind === 'lead_form' && !leadFormId) fail('leadFormId', 'a lead ad needs the page\'s lead form');
  if (kind === 'link' && !linkUrl) fail('linkUrl', 'this destination needs the website address');
  if (kind === 'whatsapp' && cta && cta !== 'WHATSAPP_MESSAGE') fail('callToAction', 'a WhatsApp ad uses WHATSAPP_MESSAGE');
  return { name, message, headline, description, linkUrl, callToAction: kind === 'whatsapp' ? 'WHATSAPP_MESSAGE' : cta, leadFormId, whatsapp };
}

/** the creative's object_story_spec (link_data) as Meta takes it */
export function storySpec(c: CreativeSpec & { imageHash: string | null }, pageId: string, instagramId: string | null) {
  const link = c.linkUrl ?? `https://www.facebook.com/${pageId}`;
  const cta: Record<string, unknown> | undefined = c.callToAction ? { type: c.callToAction, value: {} as Record<string, unknown> } : undefined;
  if (cta && c.leadFormId) (cta.value as any).lead_gen_form_id = c.leadFormId;
  if (cta && c.callToAction === 'WHATSAPP_MESSAGE') (cta.value as any).app_destination = 'WHATSAPP';
  else if (cta && !c.leadFormId) (cta.value as any).link = link;
  const linkData: Record<string, unknown> = { link, message: c.message };
  if (c.headline) linkData.name = c.headline;
  if (c.description) linkData.description = c.description;
  if (c.imageHash) linkData.image_hash = c.imageHash;
  if (cta) linkData.call_to_action = cta;
  return { page_id: pageId, ...(instagramId ? { instagram_user_id: instagramId } : {}), link_data: linkData };
}

// ------------------------------------------------------------------ lifecycle
export const LIFECYCLE = ['DRAFT', 'PENDING_APPROVAL', 'APPROVED', 'PUBLISHING', 'ACTIVE', 'PAUSED', 'REJECTED', 'ARCHIVED', 'ERROR'] as const;
export type Lifecycle = typeof LIFECYCLE[number];
const MOVES: Record<Lifecycle, readonly Lifecycle[]> = {
  DRAFT: ['PENDING_APPROVAL', 'APPROVED', 'ARCHIVED'],
  PENDING_APPROVAL: ['APPROVED', 'REJECTED', 'DRAFT'],
  APPROVED: ['PUBLISHING', 'DRAFT'],
  PUBLISHING: ['ACTIVE', 'PAUSED', 'ERROR'],
  ACTIVE: ['PAUSED', 'ARCHIVED'],
  PAUSED: ['ACTIVE', 'ARCHIVED'],
  REJECTED: ['DRAFT', 'ARCHIVED'],
  ERROR: ['APPROVED', 'PUBLISHING', 'DRAFT', 'ARCHIVED'],
  ARCHIVED: [],
};
export const canMove = (from: Lifecycle, to: Lifecycle) => MOVES[from]?.includes(to) ?? false;
/** what is still editable (the specification): only before anything exists on Meta */
export const editable = (l: Lifecycle) => l === 'DRAFT' || l === 'REJECTED' || l === 'ERROR';
/** Meta's configured / effective status → our lifecycle for a campaign that exists on Meta */
export function lifecycleFromMeta(status: string | null | undefined, effective: string | null | undefined): Lifecycle {
  const s = String(status ?? '').toUpperCase();
  const e = String(effective ?? '').toUpperCase();
  if (s === 'ARCHIVED' || s === 'DELETED' || e === 'ARCHIVED' || e === 'DELETED') return 'ARCHIVED';
  if (s === 'ACTIVE') return 'ACTIVE';
  return 'PAUSED';
}

// ------------------------------------------------------------------ Meta errors kept for the person (never a token)
export function metaErrorInfo(e: unknown, redact: (x: unknown) => string, now: Date) {
  const x = e as any;
  return {
    message: redact(e), code: Number(x?.metaCode) || null, subcode: Number(x?.metaSubcode) || null,
    userTitle: typeof x?.metaUserTitle === 'string' ? redact(x.metaUserTitle).slice(0, 200) : null,
    userMessage: typeof x?.metaUserMessage === 'string' ? redact(x.metaUserMessage).slice(0, 500) : null,
    httpStatus: Number(x?.httpStatus) || null, at: now.toISOString(),
  };
}
/**
 * An error after which Meta may still have created the object (the answer was lost: a timeout, a network failure, a 5xx):
 * the next attempt must look for it before creating again.
 */
export const outcomeUnknown = (e: unknown) => {
  const x = e as any;
  return !x?.metaCode && (!x?.httpStatus || x.httpStatus >= 500);
};
