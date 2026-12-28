import { one, type Q } from '../db.ts';
import { invalid } from '../http/errors.ts';
import { isUuid } from '../http/validate.ts';
import { sideRead } from '../split/outbox.ts';

/**
 * عمولات المشاريع (115, owner decision 2026-12-10): the staff and marketing commissions are a SHARE OF THE COMMISSION —
 *  حصري: of the commission at the contract (contract_pct, 3%); the installments' commission is all the office's.
 *  تسويق: of the whole commission (total_pct, 3%).
 *  السيلز 20% · مدير المبيعات 5% · شركة التسويق: 5% when the lead came from its campaign, and 1% of every sale of the
 *  project it is the commission partner of. Only a marketing company working by commission is paid; a salaried one is not.
 *  A lead channel adds / takes points from each of these shares (141: the marketing companies' too); the difference is the office's.
 *
 * Every screen, report and payroll keeps reading the price-% columns (sales_pct …): they are worked out here,
 * base × share ÷ 100, on the project (its current split) and frozen on the unit when it is reserved.
 */
export interface Shares { sales: number; manager: number; mkCampaign: number; mkPartner: number }
export const DEFAULT_SHARES: Shares = { sales: 20, manager: 5, mkCampaign: 5, mkPartner: 1 };

const r4 = (v: number) => Math.round(v * 10_000) / 10_000;
const n = (v: unknown) => (v == null || v === '' ? 0 : Number(v));

/** the commission the split is taken from: the contract's of a حصري project, the whole of a تسويق one */
export const projectBase = (p: { kind: string; contract_pct: unknown; total_pct: unknown }) =>
  p.kind === 'exclusive' && p.contract_pct != null ? n(p.contract_pct) : n(p.total_pct);

export const sharesOf = (p: any): Shares => ({
  sales: p.sales_share != null ? n(p.sales_share) : DEFAULT_SHARES.sales,
  manager: p.manager_share != null ? n(p.manager_share) : DEFAULT_SHARES.manager,
  mkCampaign: p.mk_campaign_share != null ? n(p.mk_campaign_share) : DEFAULT_SHARES.mkCampaign,
  mkPartner: p.mk_partner_share != null ? n(p.mk_partner_share) : DEFAULT_SHARES.mkPartner,
});

/**
 * An older app sends the split as % of the price (salesPct / managerPct / marketingPct): read as the same share of the
 * commission (÷ base × 100), so whichever screen edits a project its shares and its % never disagree.
 */
export function legacyShares(b: Record<string, unknown>, base: number) {
  if (!(base > 0)) return b;
  const conv = (from: string, to: string) => {
    if (b[to] === undefined && b[from] !== undefined && b[from] !== null && b[from] !== '' && Number.isFinite(Number(b[from]))) {
      b[to] = r4(Number(b[from]) * 100 / base);
    }
  };
  const was = b.salesShare === undefined && b.managerShare === undefined;
  conv('salesPct', 'salesShare'); conv('managerPct', 'managerShare'); conv('marketingPct', 'mkCampaignShare');
  // the old screens checked only sales + manager (+ company) against the total: the marketing shares are not theirs to fit
  if (was && (b.salesShare !== undefined || b.managerShare !== undefined)) Object.defineProperty(b, '__legacy', { value: true });
  return b;
}

/** the shares a request sets (each 0–100 %, together within the commission), the rest as they were */
export function readShares(b: Record<string, unknown>, old: Shares = DEFAULT_SHARES): Shares {
  const one = (key: string, was: number) => {
    if (b[key] === undefined || b[key] === null || b[key] === '') return was;
    const v = Number(b[key]);
    if (!Number.isFinite(v) || v < 0 || v > 100) throw invalid('النسبة لازم تكون من 0 لـ 100٪ من العمولة', { field: key });
    return r4(v);
  };
  const s = { sales: one('salesShare', old.sales), manager: one('managerShare', old.manager), mkCampaign: one('mkCampaignShare', old.mkCampaign),
    mkPartner: one('mkPartnerShare', old.mkPartner) };
  if (s.sales + s.manager > 100 + 1e-9 || (!(b as any).__legacy && s.sales + s.manager + s.mkCampaign + s.mkPartner > 100 + 1e-9)) {
    throw invalid('مجموع نسب السيلز والمدير وشركات التسويق أكبر من العمولة', { field: 'salesShare' });
  }
  return s;
}

/** 149: the project's «تيم ليدر» — a % of the salesperson's commission; not sent (an older app) → as it was */
export async function saveLeaderShare(q: Q, b: Record<string, unknown>, projectId: string) {
  if (b.leaderOfSales === undefined) return null;
  const v = b.leaderOfSales === null || b.leaderOfSales === '' ? 0 : Number(b.leaderOfSales);
  if (!Number.isFinite(v) || v < 0 || v > 100) throw invalid('نسبة التيم ليدر لازم تكون من 0 لـ 100٪ من عمولة السيلز', { field: 'leaderOfSales' });
  const p = await one(q, `SELECT * FROM commission_projects WHERE id = $1`, [projectId]), sh = sharesOf(p);
  if (v !== n(p.leader_of_sales) && sh.sales * (1 + v / 100) + sh.manager + sh.mkCampaign + sh.mkPartner > 100 + 1e-9) {
    throw invalid('نصيب التيم ليدر مع باقي النسب أكبر من العمولة', { field: 'leaderOfSales' });
  }
  return one(q, `UPDATE commission_projects SET leader_of_sales = $2 WHERE id = $1 RETURNING *`, [projectId, v]);
}

/** 149: the salesperson's active team leader, or null (a team leader selling himself has none) */
export async function teamLeaderOf(q: Q, salesId: string): Promise<string | null> {
  return (await one(q, `SELECT l.id FROM employees e JOIN employees l ON l.id = e.team_leader_id
    WHERE e.id = $1 AND l.id <> e.id AND l.status = 'active' AND l.position_key = 'team_leader' AND e.position_key IS DISTINCT FROM 'team_leader'`, [salesId]))?.id ?? null;
}

/** the project's marketing partner: a marketing company working by commission (null clears it) */
export async function readPartner(q: Q, b: Record<string, unknown>, old: string | null): Promise<string | null> {
  if (b.partnerCompanyId === undefined) return old;
  if (b.partnerCompanyId === null || b.partnerCompanyId === '') return null;
  const c = typeof b.partnerCompanyId === 'string' && isUuid(b.partnerCompanyId) ? await one(q, `SELECT id, kind FROM marketing_companies WHERE id = $1`, [b.partnerCompanyId]) : null;
  if (!c) throw invalid('اختار شركة التسويق', { field: 'partnerCompanyId' });
  if (c.kind !== 'commission') throw invalid('شركة التسويق الشريكة لازم تكون شغالة بالعمولة (اللي بمرتب ملهاش عمولة)', { field: 'partnerCompanyId' });
  return c.id;
}

/**
 * The project's shares (when given), its partner, and its price-% worked out from them — after every create / edit / kind
 * change. A new total / contract % goes in the same statement (the split must always add up to the total — 026).
 */
export async function applyProjectShares(q: Q, projectId: string, s?: Shares, partner?: string | null,
    set: { total?: number; contract?: number } = {}) {
  const p = await one(q, `SELECT * FROM commission_projects WHERE id = $1`, [projectId]);
  const total = set.total ?? n(p.total_pct);
  const contract = set.contract !== undefined ? set.contract : p.contract_pct;
  const sh = s ?? sharesOf(p);
  const base = projectBase({ kind: p.kind, contract_pct: contract, total_pct: total });
  const sales = r4(base * sh.sales / 100), manager = r4(base * sh.manager / 100);
  return one(q, `UPDATE commission_projects SET total_pct = $2, contract_pct = $3, sales_share = $4, manager_share = $5, mk_campaign_share = $6,
      mk_partner_share = $7, partner_company_id = $8, sales_pct = $9, manager_pct = $10, marketing_pct = $11, company_pct = $12
    WHERE id = $1 RETURNING *`,
    [projectId, total, contract, sh.sales, sh.manager, sh.mkCampaign, sh.mkPartner, partner !== undefined ? partner : p.partner_company_id,
      sales, manager, Math.min(r4(base * sh.mkCampaign / 100), r4(total - sales - manager)), r4(total - sales - manager)]);
}

/** a lead channel's points on each share of the commission (115: السيلز / المدير; 141: the two marketing companies) */
export async function channelPoints(q: Q, channelId: string | null | undefined): Promise<Shares> {
  // split: the channel (crm) read from the sale's (finance) transaction — a display/split input, never written back
  const ch = channelId ? (await sideRead(q, `SELECT * FROM lead_channels WHERE id = $1`, [channelId])).rows[0] : null;
  return { sales: n(ch?.sales_adj), manager: n(ch?.manager_adj), mkCampaign: n(ch?.campaign_adj), mkPartner: n(ch?.partner_adj) };
}

/** 148: the split a lead's channel writes (its campaign's rule first); null → the project's shares and the channel's points */
export interface ChannelRule { key: string; first: number; next: number; managerOfSales: number | null; leaderOfSales: number | null }
export async function channelRule(q: Q, lead: { channel_id?: string | null; campaign_id?: string | null } | null): Promise<ChannelRule | null> {
  if (!lead) return null;
  const rows = (await sideRead(q, `SELECT * FROM lead_channels WHERE sales_first IS NOT NULL AND ((is_campaign AND $2) OR (NOT is_campaign AND id = $1))
                                    ORDER BY is_campaign DESC LIMIT 1`, [lead.channel_id ?? null, !!lead.campaign_id])).rows;
  const c = rows[0];
  if (!c) return null;
  return { key: c.is_campaign ? 'campaign' : String(c.id), first: n(c.sales_first), next: n(c.sales_next ?? c.sales_first),
    managerOfSales: c.manager_of_sales == null ? null : n(c.manager_of_sales), leaderOfSales: c.leader_of_sales == null ? null : n(c.leader_of_sales) };
}

/**
 * 148: the place of every deal of a salesperson in its month (by reservation, over all projects, the cancelled ones out):
 * the first takes its first percentage, the others their next. After every reservation and every cancelled one. A
 * contracted unit keeps its place in the count but never changes: its commission was already made out.
 */
export async function placeDeals(q: Q, unit: { id: string; sales_id: string; split_key?: string | null }) {
  if (!unit.split_key) return;
  await q.query(`SELECT pg_advisory_xact_lock(hashtext($1))`, [`deal-place:${unit.sales_id}`]);
  await q.query(`
    WITH m AS (SELECT date_trunc('month', created_at AT TIME ZONE 'Africa/Cairo') AS month FROM ex_units WHERE id = $1),
    r AS (SELECT u.id, row_number() OVER (ORDER BY u.created_at, u.ref_no) AS place FROM ex_units u, m
           WHERE u.sales_id = $2 AND u.split_key = $3 AND u.status <> 'cancelled'
             AND date_trunc('month', u.created_at AT TIME ZONE 'Africa/Cairo') = m.month)
    UPDATE ex_units u SET sales_pct = CASE WHEN r.place = 1 THEN u.sales_pct_first ELSE u.sales_pct_next END,
                          manager_pct = CASE WHEN r.place = 1 THEN u.manager_pct_first ELSE u.manager_pct_next END,
                          leader_pct = COALESCE(CASE WHEN r.place = 1 THEN u.leader_pct_first ELSE u.leader_pct_next END, 0)
      FROM r WHERE u.id = r.id AND u.status <> 'contracted'
       AND (u.sales_pct, u.manager_pct, u.leader_pct) IS DISTINCT FROM (CASE WHEN r.place = 1 THEN u.sales_pct_first ELSE u.sales_pct_next END,
                                                          CASE WHEN r.place = 1 THEN u.manager_pct_first ELSE u.manager_pct_next END,
                                                          COALESCE(CASE WHEN r.place = 1 THEN u.leader_pct_first ELSE u.leader_pct_next END, 0))`,
  [unit.id, unit.sales_id, unit.split_key]);
}

const clamp = (v: number) => Math.min(Math.max(v, 0), 100);

/** the campaign company's share with the channel's points; a project with no campaign share keeps the company's own % of the price (as before 115) */
function campaignShare(sh: Shares, adj: number, base: number, mk: { default_pct?: unknown }) {
  const own = sh.mkCampaign > 0 ? sh.mkCampaign : base > 0 ? n(mk.default_pct) * 100 / base : 0;
  return { own, share: clamp(own + adj) };
}

/**
 * A unit's split when it is reserved (price-% of the unit): the project's shares, the lead channel's points on each of
 * them, the campaign's marketing company (by commission) and the project's partner.
 */
export async function unitShares(q: Q, p: any, lead: { channel_id?: string | null; campaign_id?: string | null } | null, mk: { id: string; kind?: string } | null) {
  const base = projectBase(p), sh = sharesOf(p), adj = await channelPoints(q, lead?.channel_id);
  const mkRow = mk ? { ...(await one(q, `SELECT kind, default_pct FROM marketing_companies WHERE id = $1`, [mk.id])), ...mk } as any : null;
  const partner = p.partner_company_id
    ? await one(q, `SELECT id FROM marketing_companies WHERE id = $1 AND kind = 'commission' AND status = 'active'`, [p.partner_company_id]) : null;
  const camp = mkRow?.kind === 'commission' ? campaignShare(sh, adj.mkCampaign, base, mkRow) : { own: 0, share: 0 };
  const comp = { camp: camp.share, partner: partner ? clamp(sh.mkPartner + adj.mkPartner) : 0 };
  const rule = await channelRule(q, lead);
  // 149: the team leader's — of the salesperson's, off the office's share: the channel's number, else the project's
  const leader = (sales: number, taken: number) => Math.min(sales * (rule?.leaderOfSales ?? n(p.leader_of_sales)) / 100, Math.max(100 - taken, 0));
  if (rule) {
    // 148: the channel wrote the staff's shares; what they leave of the commission is the most the companies can take
    const mgr = (sales: number) => Math.min(rule.managerOfSales == null ? sh.manager : sales * rule.managerOfSales / 100, 100 - sales);
    const [m1, m2] = [mgr(rule.first), mgr(rule.next)];
    const [l1, l2] = [leader(rule.first, rule.first + m1), leader(rule.next, rule.next + m2)];
    const left = 100 - Math.max(rule.first + m1 + l1, rule.next + m2 + l2);
    const partnerShare = Math.min(comp.partner, left), campShare = Math.min(comp.camp, left - partnerShare);
    const pct = (v: number) => r4(base * v / 100);
    return {
      salesPct: pct(rule.first), managerPct: pct(m1), leaderPct: pct(l1), mkPct: pct(campShare), partnerCompanyId: partner?.id ?? null, partnerPct: pct(partnerShare),
      shares: { sales: rule.first, manager: m1 },
      place: { key: rule.key, salesFirst: pct(rule.first), salesNext: pct(rule.next), managerFirst: pct(m1), managerNext: pct(m2),
        leaderFirst: pct(l1), leaderNext: pct(l2) },
    };
  }
  const s = { sales: clamp(sh.sales + adj.sales), manager: clamp(sh.manager + adj.manager), ...comp };
  // F-06 (audit 2026-12-11): a channel's points never take the split past the commission — everyone together gets at
  // most 100% of it (the office never goes below zero). What is over comes off the channel's bonuses first (السيلز,
  // المدير, then the companies'), and only then off the salesperson and the manager (never below 0).
  // (a company paid by its own % of the price is not cut for here: the reservation itself refuses a split that does not fit)
  let over = s.sales + s.manager + (sh.mkCampaign > 0 ? s.camp : Math.max(0, s.camp - camp.own)) + s.partner - 100;
  const cut = (k: keyof typeof s, floor: number) => {
    if (over <= 1e-9) return;
    const c = Math.min(over, Math.max(0, s[k] - floor)); s[k] -= c; over -= c;
  };
  cut('sales', sh.sales); cut('manager', sh.manager); cut('camp', camp.own); cut('partner', sh.mkPartner);
  cut('sales', 0); cut('manager', 0);
  return {
    salesPct: r4(base * s.sales / 100), managerPct: r4(base * s.manager / 100),
    leaderPct: r4(base * leader(s.sales, s.sales + s.manager + s.camp + s.partner) / 100), mkPct: r4(base * s.camp / 100),
    partnerCompanyId: partner?.id ?? null, partnerPct: r4(base * s.partner / 100),
    shares: { sales: s.sales, manager: s.manager }, place: null,
  };
}
