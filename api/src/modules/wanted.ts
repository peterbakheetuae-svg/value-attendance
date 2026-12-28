import { one, type Q } from '../db.ts';
import { defineCommand } from '../split/commands.ts';
import { holdersOf, notify } from './notify.ts';

/**
 * «مطلوب» → Value Aqar's public «المطلوب» page (145). It is told what is wanted — never who wants it: not his name, his
 * phone or the notes about him. What it was told last is kept on the request (sent), so asking again tells only what changed.
 */
const requestChanged = defineCommand<{ ref: string; data: Record<string, unknown> }>('valueaqar.request_changed', 'realestate', async (q, { ref, data }) => {
  await q.query(`INSERT INTO partner_changes (ref, kind, data) VALUES ($1, 'request', $2)`, [ref, JSON.stringify(data)]);
});

/**
 * A request ends with its lead (cancelled, reserved, sold) when that happened after it was written: whoever comes back is
 * looking again. One of Value Aqar is not closed by a cancelled lead — the salesmen write their clients' requests there with
 * their own numbers, and those leads are cancelled as «ده رقمي». (r: lead_requests, l: leads, st: its stage)
 */
export const ENDED_SQL = `(l.stage_changed_at >= r.created_at AND (st.kind IN ('won', 'reserve') OR (st.kind = 'lost' AND r.external_ref IS NULL)))`;

const PURPOSE_AR: Record<string, string> = { buy: 'شراء', rent: 'إيجار', summer: 'مصيف' };
/** «مطلوب جديد»: every salesman is told what is wanted and with whom it is — never the client */
export async function announceWanted(q: Q, publicId: string, by: string | null) {
  const r = await one(q, `SELECT r.*, s.full_name AS sales_name, p.name AS project_name FROM lead_requests r JOIN leads l ON l.id = r.lead_id
      LEFT JOIN employees s ON s.id = COALESCE(r.posted_by, l.assigned_to) LEFT JOIN commission_projects p ON p.id = r.project_id WHERE r.public_id = $1`, [publicId]);
  if (!r) return;
  const title = `مطلوب جديد: ${[r.unit_type || 'عقار', r.place || r.project_name].filter(Boolean).join(' — ')}`;
  const body = [PURPOSE_AR[r.purpose], r.max_price == null ? null : `لحد ${Number(r.max_price).toLocaleString('en-US')} جنيه`, r.sales_name ? `مع ${r.sales_name}` : null].filter(Boolean).join(' · ');
  for (const to of await holdersOf(q, 'leads.own', [by, r.posted_by].filter(Boolean))) {
    await notify(q, { to, type: 'wanted_new', title, body, entity: 'wanted', entityId: publicId, dedupeKey: `wanted:${publicId}` });
  }
}

const PURPOSE: Record<string, string> = { buy: 'sale', rent: 'rent', summer: 'summer' };
const num = (v: unknown) => (v == null ? null : Number(v));
const refOf = (r: any) => r.external_ref ?? `valunivo:${r.public_id}`;

/** [only]: these leads (null: every request — the sweep). [quiet]: it came from there; only remember it */
export async function pushWanted(q: Q, only: string[] | null, quiet = false) {
  // while the link is off nothing is marked as told, so all of it goes once it is on
  if (!await one(q, `SELECT 1 FROM integrations WHERE source = 'valueaqar' AND active AND key_hash IS NOT NULL`)) return;
  const rows = await q.query(`
    SELECT r.*, l.ref_no, p.name AS project_name, ${ENDED_SQL} AS ended
      FROM lead_requests r JOIN leads l ON l.id = r.lead_id LEFT JOIN lead_stages st ON st.key = l.stage
      LEFT JOIN commission_projects p ON p.id = r.project_id
     WHERE $1::uuid[] IS NULL OR r.lead_id = ANY($1)`, [only]);
  for (const r of rows.rows) {
    const open = !r.closed_at && !r.ended;
    const data = { no: Number(r.ref_no), purpose: PURPOSE[r.purpose], property_type: r.unit_type || null, area: r.place || r.project_name || null,
      budget: num(r.max_price), size_m2: num(r.min_area), open };
    const sent = JSON.stringify(data);
    if (sent === r.sent || (!r.sent && !open && !quiet)) continue;
    await q.query(`UPDATE lead_requests SET sent = $2 WHERE public_id = $1`, [r.public_id, sent]);
    if (!quiet) await requestChanged(q, { ref: refOf(r), data });
  }
}

/** a lead's requests go with it: deleted, and closed there */
export async function dropWanted(q: Q, leadId: string) {
  const rows = await q.query(`DELETE FROM lead_requests WHERE lead_id = $1 RETURNING external_ref, public_id, sent`, [leadId]);
  for (const r of rows.rows) {
    const last = r.sent ? JSON.parse(r.sent) : null;
    if (last?.open) await requestChanged(q, { ref: refOf(r), data: { ...last, open: false } });
  }
}
