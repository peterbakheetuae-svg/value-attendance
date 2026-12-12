import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agencyCan, canMove, companyActor, companyNonceHash, editable, lifecycleFromMeta, mergeSightings, metaErrorInfo, normalizeObjective,
  outcomeUnknown, parseCompanyActor, storySpec, usableForAds, validateAdSet, validateCampaign, validateCreative, validateTargeting, SpecError,
} from '../src/lib/meta-agency.ts';

/** lib/meta-agency.ts: the pure rules of the multi-agency Meta integration (no network, no database) */
const NOW = new Date('2026-12-12T10:00:00Z');
const throwsField = (fn: () => unknown, field: RegExp) => assert.throws(fn, (e: any) => e instanceof SpecError && field.test(e.field), String(field));

test('roles: existing company roles map to agency actions; media buyers need the «direct» policy to publish', () => {
  assert.equal(agencyCan('owner', 'policy.manage'), true);
  assert.equal(agencyCan('manager', 'policy.manage'), false);
  assert.equal(agencyCan('manager', 'campaign.publish'), true);
  assert.equal(agencyCan('manager', 'connection.manage'), true);
  for (const a of ['campaign.draft', 'campaign.submit', 'campaign.pause', 'campaign.import', 'insights.view'] as const) assert.equal(agencyCan('media_buyer', a), true, a);
  for (const a of ['campaign.publish', 'campaign.approve', 'campaign.edit_live', 'connection.manage', 'assets.assign'] as const) assert.equal(agencyCan('media_buyer', a), false, a);
  assert.equal(agencyCan('media_buyer', 'campaign.publish', 'direct'), true);
  assert.equal(agencyCan('media_buyer', 'campaign.edit_live', 'direct'), true);
  assert.equal(agencyCan('media_buyer', 'campaign.approve', 'direct'), false, 'approval stays with managers');
  assert.equal(agencyCan('hacker' as any, 'campaign.view'), false);
});

test('OAuth actor: a company state names the company and the person; anything else is refused', () => {
  const co = '11111111-1111-4111-8111-111111111111'; const u = '22222222-2222-4222-8222-222222222222';
  assert.deepEqual(parseCompanyActor(companyActor(co, null)), { companyId: co, userId: null });
  assert.deepEqual(parseCompanyActor(companyActor(co, u)), { companyId: co, userId: u });
  for (const bad of [co, `co:${co}`, `co:${co}:x`, `co:not-a-uuid-at-all-0000000000000000:owner`, `co:${co}:owner:extra`]) assert.equal(parseCompanyActor(bad), null, bad);
  assert.notEqual(companyNonceHash(companyActor(co, null), 'n'), companyNonceHash(companyActor(co, u), 'n'), 'the nonce is bound to the person');
});

test('asset discovery: strongest access wins, disabled ad accounts are unavailable, page tasks decide advertising', () => {
  const m = mergeSightings([
    { kind: 'ad_account', id: '100', name: 'A', access: 'AGENCY_ACCESS', accountStatus: 1 },
    { kind: 'ad_account', id: '100', name: '', access: 'OWNED', currency: 'EGP' },
    { kind: 'ad_account', id: '200', name: 'Closed', access: 'OWNED', accountStatus: 101 },
    { kind: 'ad_account', id: '300', name: 'Pending', access: 'PENDING' },
    { kind: 'page', id: '400', name: 'P', access: 'AGENCY_ACCESS', tasks: ['ANALYZE'] },
    { kind: 'page', id: 'bad', name: 'x', access: 'OWNED' },
  ]);
  const by = Object.fromEntries(m.map((s) => [s.id, s]));
  assert.equal(by['100'].access, 'OWNED'); assert.equal(by['100'].name, 'A'); assert.equal(by['100'].currency, 'EGP');
  assert.equal(by['200'].access, 'UNAVAILABLE');
  assert.equal(by['300'].access, 'PENDING');
  assert.equal(by.bad, undefined, 'a non-numeric id is never kept');
  assert.equal(usableForAds(by['400']), false, 'a page whose tasks do not include ADVERTISE');
  assert.equal(usableForAds({ kind: 'page', access: 'AGENCY_ACCESS', tasks: ['ADVERTISE'] }), true);
  for (const a of ['PENDING', 'REVOKED', 'UNAVAILABLE'] as const) assert.equal(usableForAds({ kind: 'ad_account', access: a }), false, a);
});

test('campaign: outcome objectives only (LEAD_GENERATION → OUTCOME_LEADS), declared special ad categories, one budget', () => {
  assert.equal(normalizeObjective('lead_generation'), 'OUTCOME_LEADS');
  throwsField(() => normalizeObjective('CONVERSIONS'), /objective/);
  throwsField(() => validateCampaign({ name: 'x', objective: 'OUTCOME_LEADS' }), /specialAdCategories/);
  throwsField(() => validateCampaign({ name: 'x', objective: 'OUTCOME_LEADS', specialAdCategories: ['REAL_ESTATE'] }), /specialAdCategories/);
  throwsField(() => validateCampaign({ name: 'x', objective: 'OUTCOME_LEADS', specialAdCategories: [], dailyBudget: 1000, lifetimeBudget: 5000 }), /dailyBudget/);
  throwsField(() => validateCampaign({ name: 'x', objective: 'OUTCOME_LEADS', specialAdCategories: [], dailyBudget: 10.5 }), /dailyBudget/);
  throwsField(() => validateCampaign({ name: 'x', objective: 'OUTCOME_LEADS', specialAdCategories: [], bidStrategy: 'COST_CAP' }), /bidStrategy/);
  const c = validateCampaign({ name: ' حملة ', objective: 'LEAD_GENERATION', specialAdCategories: ['housing'], dailyBudget: 50000 });
  assert.deepEqual(c, { name: 'حملة', objective: 'OUTCOME_LEADS', specialAdCategories: ['HOUSING'], dailyBudget: 50000, lifetimeBudget: null, bidStrategy: null, startAfterPublish: false });
});

const geo = { geo_locations: { countries: ['EG'] } };
test('ad set: destination / optimization per objective, budget placement, schedule, pixel and page requirements', () => {
  const base = { objective: 'OUTCOME_LEADS' as const, specialAdCategories: [], campaignBudget: false, now: NOW };
  const s = validateAdSet({ name: 'A', dailyBudget: 20000, targeting: geo }, base, { pageId: '555' });
  assert.equal(s.destinationType, 'ON_AD'); assert.equal(s.optimizationGoal, 'LEAD_GENERATION'); assert.deepEqual(s.promotedObject, { page_id: '555' });
  throwsField(() => validateAdSet({ name: 'A', dailyBudget: 20000, targeting: geo }, base), /pageId/);
  throwsField(() => validateAdSet({ name: 'A', dailyBudget: 20000, targeting: geo, optimizationGoal: 'LINK_CLICKS' }, base, { pageId: '1' }), /optimizationGoal/);
  throwsField(() => validateAdSet({ name: 'A', targeting: geo }, base, { pageId: '1' }), /dailyBudget/);
  throwsField(() => validateAdSet({ name: 'A', dailyBudget: 100, targeting: geo }, { ...base, campaignBudget: true }, { pageId: '1' }), /dailyBudget/);
  throwsField(() => validateAdSet({ name: 'A', lifetimeBudget: 900000, targeting: geo }, base, { pageId: '1' }), /endTime/);
  throwsField(() => validateAdSet({ name: 'A', dailyBudget: 900, targeting: geo, endTime: '2026-12-01T00:00:00Z' }, base, { pageId: '1' }), /endTime/);
  throwsField(() => validateAdSet({ name: 'A', dailyBudget: 900, targeting: geo, bidStrategy: 'COST_CAP' }, base, { pageId: '1' }), /bidAmount/);
  throwsField(() => validateAdSet({ name: 'W', dailyBudget: 900, targeting: geo, destinationType: 'WEBSITE' }, base), /pixelId/);
  const w = validateAdSet({ name: 'W', dailyBudget: 900, targeting: geo, destinationType: 'WEBSITE', pixelId: '987654', customEventType: 'lead' }, base);
  assert.deepEqual(w.promotedObject, { pixel_id: '987654', custom_event_type: 'LEAD' });
  const t = validateAdSet({ name: 'T', dailyBudget: 900, targeting: geo, billingEvent: 'LINK_CLICKS', optimizationGoal: 'LINK_CLICKS' },
    { ...base, objective: 'OUTCOME_TRAFFIC' });
  assert.equal(t.destinationType, 'WEBSITE'); assert.equal(t.promotedObject, null);
  throwsField(() => validateAdSet({ name: 'T', dailyBudget: 900, targeting: geo, billingEvent: 'LINK_CLICKS', optimizationGoal: 'REACH' }, { ...base, objective: 'OUTCOME_TRAFFIC' }), /billingEvent/);
  const wa = validateAdSet({ name: 'WA', dailyBudget: 900, targeting: geo, destinationType: 'WHATSAPP' }, { ...base, objective: 'OUTCOME_ENGAGEMENT' }, { pageId: '9' });
  assert.equal(wa.optimizationGoal, 'CONVERSATIONS');
  const p = validateAdSet({ name: 'P', dailyBudget: 900, targeting: geo, placements: { publisherPlatforms: ['facebook', 'instagram'], instagramPositions: ['reels'] } }, base, { pageId: '1' });
  assert.deepEqual(p.targeting.publisher_platforms, ['facebook', 'instagram']);
  throwsField(() => validateAdSet({ name: 'P', dailyBudget: 900, targeting: geo, placements: { publisherPlatforms: ['facebook'], instagramPositions: ['reels'] } }, base, { pageId: '1' }), /instagramPositions/);
});

test('targeting: known keys only; special ad categories follow Meta\'s housing rules', () => {
  throwsField(() => validateTargeting({}, false), /geo_locations/);
  throwsField(() => validateTargeting({ geo_locations: { countries: ['EGY'] } }, false), /countries/);
  throwsField(() => validateTargeting({ ...geo, zips: ['11511'] }, false), /zips/);
  const ok = validateTargeting({ geo_locations: { cities: [{ key: '1522290', radius: 20, distance_unit: 'mile' }] }, age_min: 25, genders: [2],
    flexible_spec: [{ interests: [{ id: '6003107902433', name: 'Real estate' }] }], advantage_audience: 1 }, false);
  assert.deepEqual(ok.targeting_automation, { advantage_audience: 1 });
  throwsField(() => validateTargeting({ ...geo, genders: [1] }, true), /genders/);
  throwsField(() => validateTargeting({ ...geo, age_min: 25 }, true), /age_min/);
  throwsField(() => validateTargeting({ ...geo, exclusions: { interests: [{ id: '123' }] } }, true), /exclusions/);
  throwsField(() => validateTargeting({ geo_locations: { cities: [{ key: '1', radius: 10, distance_unit: 'kilometer' }] } }, true), /cities/);
  throwsField(() => validateTargeting({ geo_locations: { custom_locations: [{ latitude: 30, longitude: 31 }] } }, true), /custom_locations/);
  assert.ok(validateTargeting({ geo_locations: { custom_locations: [{ latitude: 30, longitude: 31, radius: 25, distance_unit: 'kilometer' }] }, age_min: 18, age_max: 65 }, true));
});

test('creative: what the destination needs (lead form / link / WhatsApp); https links only', () => {
  throwsField(() => validateCreative({ name: 'c', message: 'hi' }, 'lead_form'), /leadFormId/);
  throwsField(() => validateCreative({ name: 'c', message: 'hi' }, 'link'), /linkUrl/);
  throwsField(() => validateCreative({ name: 'c', message: 'hi', linkUrl: 'http://x.test' }, 'link'), /linkUrl/);
  throwsField(() => validateCreative({ name: 'c' }, null), /message/);
  throwsField(() => validateCreative({ name: 'c', message: 'm', callToAction: 'BUY_NOW_PLEASE' }, null), /callToAction/);
  const lf = validateCreative({ name: 'c', message: 'm', leadFormId: '777', callToAction: 'SIGN_UP' }, 'lead_form');
  const spec = storySpec({ ...lf, imageHash: 'abcdef0123456789' }, '555', '666');
  assert.deepEqual(spec, { page_id: '555', instagram_user_id: '666', link_data: { link: 'https://www.facebook.com/555', message: 'm', image_hash: 'abcdef0123456789',
    call_to_action: { type: 'SIGN_UP', value: { lead_gen_form_id: '777' } } } });
  const wa = validateCreative({ name: 'w', message: 'm' }, 'whatsapp');
  assert.equal(wa.callToAction, 'WHATSAPP_MESSAGE');
  assert.deepEqual((storySpec({ ...wa, imageHash: null }, '1', null).link_data as any).call_to_action, { type: 'WHATSAPP_MESSAGE', value: { app_destination: 'WHATSAPP' } });
});

test('lifecycle: allowed moves only; editable before Meta; Meta status mapping', () => {
  assert.equal(canMove('DRAFT', 'PENDING_APPROVAL'), true);
  assert.equal(canMove('DRAFT', 'ACTIVE'), false, 'never live without publishing');
  assert.equal(canMove('PENDING_APPROVAL', 'PUBLISHING'), false, 'never published without approval');
  assert.equal(canMove('APPROVED', 'PUBLISHING'), true);
  assert.equal(canMove('ARCHIVED', 'ACTIVE'), false);
  assert.deepEqual(['DRAFT', 'REJECTED', 'ERROR', 'APPROVED', 'ACTIVE'].map((x) => editable(x as any)), [true, true, true, false, false]);
  assert.equal(lifecycleFromMeta('ACTIVE', 'ACTIVE'), 'ACTIVE');
  assert.equal(lifecycleFromMeta('PAUSED', 'CAMPAIGN_PAUSED'), 'PAUSED');
  assert.equal(lifecycleFromMeta('ACTIVE', 'DELETED'), 'ARCHIVED');
});

test('Meta errors: diagnostics without tokens; unknown outcomes are retried by lookup', () => {
  const e: any = Object.assign(new Error('Invalid parameter access_token=EAAsecretsecretsecret'), { metaCode: 100, metaSubcode: 1885183, metaUserTitle: 'Budget too low',
    metaUserMessage: 'Raise it', httpStatus: 400 });
  const info = metaErrorInfo(e, (x: any) => String(x?.message ?? x).replace(/access_token=[^&\s]+/g, 'access_token=[redacted]'), NOW);
  assert.equal(info.code, 100); assert.equal(info.subcode, 1885183); assert.equal(info.userTitle, 'Budget too low');
  assert.ok(!JSON.stringify(info).includes('EAAsecret'));
  assert.equal(outcomeUnknown(e), false);
  assert.equal(outcomeUnknown(new Error('Meta did not answer in time')), true);
  assert.equal(outcomeUnknown(Object.assign(new Error('x'), { httpStatus: 503 })), true);
});
