import { defineCommand } from './commands.ts';

/**
 * Commands written by DATABASE TRIGGERS in the 4-database split (db/proposed/split/000_split_layout.sql). The API never
 * calls these itself: a trigger of one database puts the event in its outbox in the same transaction, and the relay
 * applies it here, in the target database, once (inbox_processed), in order (one relay per source, a failed command
 * holds back the later ones).
 *
 *   valueaqar.unit_deal — 116 (Value Aqar both ways): a reservation / contract / cancellation of an exclusive unit
 *     (ex_units, finance) changes the Value Aqar feed (partner_changes) and the inventory row (ex_inventory), both in
 *     realestate. In finance the trigger forwards the unit's row; realestate runs the same logic as 116's
 *     va_deal_changed with it (split_va_deal_apply).
 *   valueaqar.lead_assigned — 151: who has a lead of Value Aqar (leads, crm) is told in its feed (partner_changes, realestate).
 */
export const vaUnitDeal = defineCommand<{ unit: Record<string, unknown>; old: Record<string, unknown> | null }>(
  'valueaqar.unit_deal', 'realestate', async (q, { unit, old }) => {
    await q.query(`SELECT split_va_deal_apply($1::jsonb, $2::jsonb)`, [JSON.stringify(unit), old ? JSON.stringify(old) : null]);
  });

export const vaLeadAssigned = defineCommand<{ lead: Record<string, unknown> }>('valueaqar.lead_assigned', 'realestate', async (q, { lead }) => {
  await q.query(`SELECT va_lead_apply($1::jsonb)`, [JSON.stringify(lead)]);
});
