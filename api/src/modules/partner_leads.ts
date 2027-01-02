import { hasColumn, one, type Db, type Q } from '../db.ts';
import { defineCommand } from '../split/commands.ts';
import { vaLeadAssigned } from '../split/db-commands.ts';
import { pinTo } from '../split/outbox.ts';

/**
 * 150: what is done with a lead of Value Aqar here → the same lead there (its stage, each action and who did it). Value Aqar
 * reads it with the other changes; it tells its administration, never the customer. What it was told last is kept on the lead,
 * so asking again tells only what is new: called where an action is written, and by the sweep for anything else.
 * 151: who has the lead is told apart, by the trigger on leads (va_lead_assigned).
 */
const leadChanged = defineCommand<{ refs: string[]; data: Record<string, unknown>[] }>('valueaqar.lead_changed', 'realestate', async (q, { refs, data }) => {
  for (const d of data) for (const ref of refs) await q.query(`INSERT INTO partner_changes (ref, kind, data) VALUES ($1, 'lead', $2)`, [ref, JSON.stringify(d)]);
});

/** before a salesman is given a lead by the system itself, in the same transaction: nobody's name goes with it (151) */
export const autoAssign = (q: Q) => q.query(`SELECT set_config('leads.auto_assign', '1', true)`);

const PHONE_REF = 'valueaqar:phone:';
/** the number a lead has on Value Aqar (the same client asking again adds another); it takes the place of his phone */
export async function linkPartnerLead(q: Q, leadId: string, ext: string) {
  if (!(await hasColumn(q, 'leads', 'partner_refs'))) return;
  await autoAssign(q);
  await q.query(`UPDATE leads SET partner_refs = ARRAY(SELECT x FROM unnest(partner_refs) x WHERE NOT starts_with(x, $3)) || $2::text, partner_sent = NULL
      WHERE id = $1 AND NOT ($2 = ANY(partner_refs))`, [leadId, `valueaqar:${ext}`, PHONE_REF]);
  await pushPartnerLeads(q, [leadId]);
}

/** a client of Value Aqar's WhatsApp whose number there we were not told: known to it by his phone */
export async function linkPartnerPhone(q: Q, leadId: string) {
  if (!(await hasColumn(q, 'leads', 'partner_refs'))) return;
  await autoAssign(q);
  await q.query(`UPDATE leads SET partner_refs = ARRAY[$2 || va_phone(phone)] WHERE id = $1 AND partner_refs = '{}' AND va_phone(phone) IS NOT NULL`, [leadId, PHONE_REF]);
}

/**
 * Once, by hand (scripts/va-assignments.ts): who has each open lead of Value Aqar of the last 90 days, so both sides start
 * the same. One already told is not told again. `send` false: only counts.
 */
export async function tellCurrentAssignments(db: Db, now: Date, send: boolean) {
  const rows = (await db.query(`SELECT l.id, l.partner_refs, l.assigned_to, l.phone FROM leads l JOIN lead_channels ch ON ch.id = l.channel_id JOIN lead_stages st ON st.key = l.stage
      WHERE l.assigned_to IS NOT NULL AND st.kind NOT IN ('won', 'lost') AND l.created_at >= $1::timestamptz - interval '90 days' AND l.duplicate_of IS NULL
        AND (l.partner_refs <> '{}' OR (ch.name = 'فاليو عقار' AND l.created_by IS NULL)) ORDER BY l.created_at`, [now])).rows;
  const byPhone = rows.filter((l) => !l.partner_refs.length);
  if (send) {
    for (const l of rows) {
      await db.tx(async (q) => {
        await pinTo(q, 'crm');
        if (!l.partner_refs.length) return linkPartnerPhone(q, l.id);   // the trigger tells it
        await vaLeadAssigned(q, { lead: { refs: l.partner_refs, to: l.assigned_to, phone: l.phone, by: null } });
      });
    }
  }
  return { leads: rows.length, byId: rows.length - byPhone.length, byPhone: byPhone.length, sent: send };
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
    // the first time: where it stands now; later: a stage that changed without an action
    if (l.partner_sent == null) data.push({ ...now, first: true });
    else if (JSON.parse(l.partner_sent)[0] !== l.stage && !(acts.length && acts.at(-1)!.stage === l.stage)) data.push(now);
    const told = (await one(q, `SELECT GREATEST($2::timestamptz, l.updated_at, l.created_at, (SELECT max(created_at) FROM lead_actions WHERE lead_id = l.id)) AS t FROM leads l WHERE l.id = $1`, [l.id, l.partner_told]))!.t;
    await q.query(`UPDATE leads SET partner_sent = $2, partner_told = $3 WHERE id = $1`, [l.id, sent, told]);
    const refs = (l.partner_refs as string[]).filter((x) => !x.startsWith(PHONE_REF));   // by phone: only who has it
    if (data.length && refs.length) await leadChanged(q, { refs, data: JSON.parse(JSON.stringify(data)) });
  }
}
