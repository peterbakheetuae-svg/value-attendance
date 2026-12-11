/** How long a payment confirmation code lives, in minutes: PAYOUT_OTP_TTL_MIN (default 10, 2–30). Shared by payouts.ts
 * and company-payouts.ts; in a file of its own so company-payouts.ts need not import payouts.ts (which imports it). */
export const PAYOUT_OTP_TTL_MIN = Math.min(30, Math.max(2, Number(process.env.PAYOUT_OTP_TTL_MIN ?? 10) || 10));
