import { one, type Q } from '../db.ts';
import { defineCommand } from '../split/commands.ts';

/**
 * «مطلوب» → Value Aqar's public «المطلوب» page (145). It is told what is wanted — never who wants it: not his name, his
 * phone or the notes about him. What it was told last is kept on the request (sent), so asking again tells only what changed.
 */
const requestChanged = defineCommand<{ ref: string; data: Record<string, unknown> }>('valueaqar.request_changed', 'realestate', async (q, { ref, data }) => {
  await q.query(`INSERT INTO partner_changes (ref, kind, data) VALUES ($1, 'request', $2)`, [ref, JSON.stringify(data)]);
});

const PURPOSE: Record<string, string> = { buy: 'sale', rent: 'rent', summer: 'summer' };
const num = (v: unknown) => (v == null ? null : Number(v));
const refOf = (r: any) => r.external_ref ?? `valunivo:${r.public_id}`;

/** [only]: these leads (null: every request — the sweep). [quiet]: it came from there; only remember it */
export async function pushWanted(q: Q, only: string[] | null, quiet = false) {
  // while the link is off nothing is marked as told, so all of it goes once it is on
  if (!await one(q, `SELECT 1 FROM integrations WHERE source = 'valueaqar' AND active AND key_hash IS NOT NULL`)) return;
  const rows = await q.query(`
    SELECT r.*, l.ref_no, p.name AS project_name, st.kind AS stage_kind
      FROM lead_requests r JOIN leads l ON l.id = r.lead_id LEFT JOIN lead_stages st ON st.key = l.stage
      LEFT JOIN commission_projects p ON p.id = r.project_id
     WHERE $1::uuid[] IS NULL OR r.lead_id = ANY($1)`, [only]);
  for (const r of rows.rows) {
    const open = !r.closed_at && !['lost', 'won', 'reserve'].includes(r.stage_kind);
    const data = { no: Number(r.ref_no), purpose: PURPOSE[r.purpose], property_type: r.unit_type || null, area: r.place || r.project_name || null,
      budget: num(r.max_price), size_m2: num(r.min_area), open };
    const sent = JSON.stringify(data);
    if (sent === r.sent || (!r.sent && !open && !quiet)) continue;
    await q.query(`UPDATE lead_requests SET sent = $2 WHERE lead_id = $1`, [r.lead_id, sent]);
    if (!quiet) await requestChanged(q, { ref: refOf(r), data });
  }
}

/** the request is about to be deleted with its lead: closed there first */
export async function dropWanted(q: Q, leadId: string) {
  const r = await one(q, `SELECT external_ref, public_id, sent FROM lead_requests WHERE lead_id = $1`, [leadId]);
  const last = r?.sent ? JSON.parse(r.sent) : null;
  if (last?.open) await requestChanged(q, { ref: refOf(r), data: { ...last, open: false } });
}
