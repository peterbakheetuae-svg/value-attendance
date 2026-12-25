/** «اجتماعات» of the monthly targets (owner 2026-12-25): the clients whose attendance he recorded («تسجيل الحضور») — each
 *  client once. SQL shared by the sales dashboard (leads2.ts progress) and the target KPI (marketing.ts targetPct). */
export const metBy = (who: string, when: string) => `(SELECT count(DISTINCT c.lead_id) FROM lead_checkins c WHERE c.employee_id ${who} AND ${when})`;

/** «استمارات تعارف» of the monthly targets: the clients (leads) whose introduction form he is the sales person on — each
 *  client once, however many papers. `who` compares the sales person's id as text. */
export const introsBy = (who: string, when: string) => `(SELECT count(DISTINCT g.lead_id) FROM lead_logs g WHERE g.kind = 'intro' AND g.data->>'salesId' ${who} AND ${when})`;
