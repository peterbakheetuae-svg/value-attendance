import type { Q } from '../db.ts';
import { has, notSettled, type Actor } from '../auth/context.ts';

/**
 * Who may touch which cashbox. Kept apart from cash.ts (which re-exports all of it) so that the modules cash.ts itself
 * builds on (brokerage, company payouts, exclusive projects, project forms, expense classes, partners) can check these
 * permissions without importing cash.ts back: that two-way import was the core of the API's module cycle.
 */
export const canOffice = (a: Actor) => has(a, 'cash.office');
export const canHrView = (a: Actor) => has(a, 'cash.hr_view') || has(a, 'cash.office');
export const canHrOperate = (a: Actor) => has(a, 'cash.hr_operate');
/** Recording money in / out of the HR cashbox (collections, expenses) is HR's desk only — never المدير / المالك. */
export const hrDesk = (a: Actor) => canHrOperate(a) && !canOffice(a);

export async function hrOperators(q: Q, exceptId?: string) {
  const r = await q.query(`
    SELECT DISTINCT e.id FROM employees e JOIN role_permissions rp ON rp.role_key = COALESCE(e.position_key, e.role_key)
     WHERE rp.perm_key = 'cash.hr_operate' AND e.status = 'active' AND ${notSettled('e')} AND e.role_key <> 'owner'
       AND e.id <> COALESCE($1::uuid, '00000000-0000-0000-0000-000000000000')`, [exceptId ?? null]);
  return r.rows.map((x) => x.id as string);
}
