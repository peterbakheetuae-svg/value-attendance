import { hasColumn, one, type Q } from '../db.ts';
import { defineCommand } from '../split/commands.ts';

/**
 * 150: what is done with a lead of Value Aqar here → the same lead there (its stage, each action and who did it). Value Aqar
 * reads it with the other changes; it tells its administration, never the customer. What it was told last is kept on the lead,
 * so asking again tells only what is new: called where an action is written, and by the sweep for anything else (who has it).
 */
const leadChanged = defineCommand<{ refs: string[]; data: Record<string, unknown>[] }>('valueaqar.lead_changed', 'realestate', async (q, { refs, data }) => {
  for (const d of data) for (const ref of refs) await q.query(`INSERT INTO partner_changes (ref, kind, data) VALUES ($1, 'lead', $2)`, [ref, JSON.stringify(d)]);
});

/** the number a lead has on Value Aqar (the same client asking again adds another) */
export async function linkPartnerLead(q: Q, leadId: string, ext: string) {
  if (!(await hasColumn(q, 'leads', 'partner_refs'))) return;
  await q.query(`UPDATE leads SET partner_refs = array_append(partner_refs, $2), partner_sent = NULL WHERE id = $1 AND NOT ($2 = ANY(partner_refs))`, [leadId, `valueaqar:${ext}`]);
  await pushPartnerLeads(q, [leadId]);
}

/** two leads of one client became one: what is done with it from now on shows on both there */
export async function movePartnerRefs(q: Q, from: string, into: string) {
  if (!(await hasColumn(q, 'leads', 'partner_refs'))) return;
  await q.query(`UPDATE leads t SET partner_sent = NULL, partner_refs = ARRAY(SELECT DISTINCT x FROM unnest(t.partner_refs || f.partner_refs) x)
      FROM leads f WHERE t.id = $2 AND f.id = $1 AND f.partner_refs <> '{}'`, [from, into]);
}

/** [only]: these leads; null: every one touched since it was told (the sweep) */
export async function pushPartnerLeads(q: Q, only: string[] | null) {
  if (!(await hasColumn(q, 'leads', 'partner_refs'))) return;
  const rows = (await q.query(`SELECT l.id, l.partner_refs, l.partner_sent, l.partner_told, l.created_at, l.stage, st.name_ar, st.kind, e.full_name AS sales, r.name AS reason
      FROM leads l LEFT JOIN lead_stages st ON st.key = l.stage LEFT JOIN employees e ON e.id = l.assigned_to LEFT JOIN lead_cancel_reasons r ON r.id = l.cancel_reason_id
     WHERE l.partner_refs <> '{}' AND CASE WHEN $1::uuid[] IS NULL THEN l.partner_told IS NULL OR l.updated_at > l.partner_told ELSE l.id = ANY($1) END
     ORDER BY l.updated_at LIMIT 200`, [only])).rows;
  // while the link is off nothing is marked as told, so it goes once it is on
  if (!rows.length || !await one(q, `SELECT 1 FROM integrations WHERE source = 'valueaqar' AND active AND key_hash IS NOT NULL`)) return;
  for (const l of rows) {
    const sent = JSON.stringify([l.stage, l.sales ?? null]);
    const now = { stage: l.stage, stage_kind: l.kind, stage_name: l.name_ar, sales: l.sales };
    const acts = l.partner_sent == null ? [] : (await q.query(`SELECT x.*, st.name_ar, st.kind, e.full_name AS by_name FROM lead_actions x
        LEFT JOIN lead_stages st ON st.key = x.stage LEFT JOIN employees e ON e.id = x.by_id
       WHERE x.lead_id = $1 AND x.by_id IS NOT NULL AND x.created_at > $2 ORDER BY x.created_at, x.id`, [l.id, l.partner_told])).rows;
    const data: Record<string, unknown>[] = acts.map((x) => ({
      ...now, ...(x.stage ? { stage: x.stage, stage_kind: x.kind, stage_name: x.name_ar } : {}),
      by: x.by_name, comment: x.comment || null, next_at: x.next_at, reason: x.cancel_reason_id ? l.reason : null }));
    // the first time: where it stands now; later: a change that wrote no action (given to another salesman)
    if (l.partner_sent == null) data.push({ ...now, first: true });
    else if (l.partner_sent !== sent && !(acts.length && acts.at(-1)!.stage === l.stage)) data.push(now);
    const told = (await one(q, `SELECT GREATEST($2::timestamptz, l.updated_at, l.created_at, (SELECT max(created_at) FROM lead_actions WHERE lead_id = l.id)) AS t FROM leads l WHERE l.id = $1`, [l.id, l.partner_told]))!.t;
    await q.query(`UPDATE leads SET partner_sent = $2, partner_told = $3 WHERE id = $1`, [l.id, sent, told]);
    if (data.length) await leadChanged(q, { refs: l.partner_refs, data: JSON.parse(JSON.stringify(data)) });
  }
}
