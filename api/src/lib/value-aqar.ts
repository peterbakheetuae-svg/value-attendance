import { AppError, invalid } from '../http/errors.ts';

/**
 * Value Aqar's linking functions (docs/value-aqar/company-links.sql): a company links its own account there, and its
 * salesmen theirs. The address and this key are the public ones of its website (every visitor's browser has them); what
 * proves who is asking is the code sent to the account, then the company's own key.
 */
const site = () => process.env.VALUEAQAR_API_URL || 'https://mnqwkrwfocrpbhchpiku.supabase.co';
const PUBLIC_KEY = () => process.env.VALUEAQAR_PUBLIC_KEY || 'sb_publishable_PIlE4ui6uq3cOc9loQdOHQ_UL-W0Vq5';

/** where Value Aqar sends to this VALUNIVO (each company's copy sets its own PUBLIC_API_URL) */
export const valueAqarHook = () => `${(process.env.PUBLIC_API_URL || 'https://valunivo.vercel.app').replace(/\/+$/, '')}/public/hooks/valueaqar`;

export async function valueAqarCall(fn: string, args: Record<string, unknown>): Promise<Record<string, any>> {
  let res: Response; let out: any;
  try {
    res = await fetch(`${site()}/rest/v1/rpc/${fn}`, { method: 'POST', headers: { 'content-type': 'application/json', apikey: PUBLIC_KEY() },
      body: JSON.stringify(args), signal: AbortSignal.timeout(12_000) });
    out = await res.json();
  } catch { throw new AppError('service_unavailable', 'فاليو عقار مش بيرد دلوقتي — جرّب تاني'); }
  if (res.ok) return out ?? {};
  // P0001: a message it wrote for the person; anything else is not shown
  if (out?.code === 'P0001' && out.message) throw invalid(String(out.message).slice(0, 200), { field: 'phone' });
  console.error(`[valueaqar] ${fn}: ${res.status} ${String(out?.code ?? '')}`);
  throw new AppError('service_unavailable', res.status === 404 ? 'الربط ده لسه مش متفعل على فاليو عقار' : 'فاليو عقار مش بيرد دلوقتي — جرّب تاني');
}
