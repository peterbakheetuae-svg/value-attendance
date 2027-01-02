import { randomUUID } from 'node:crypto';
import { ok, type Module } from '../ctx.ts';
import { one } from '../db.ts';
import { AppError, conflict, forbidden, notFound } from '../http/errors.ts';
import { isUuid, obj, str } from '../http/validate.ts';
import { authenticate } from '../auth/context.ts';
import type { Req } from '../http/router.ts';
import { unseal } from '../lib/secretbox.ts';
import { valueAqarCall } from '../lib/value-aqar.ts';
import { anyLeads, canSee, canWork } from './leads.ts';

/**
 * «فاليو عقار» beside «واتساب» on a lead that came from there (owner 2027-01-02): the conversation the customer has with the
 * company on the site. It stays on Value Aqar (docs/value-aqar/lead-chat.sql): read from there when the tab is opened, then only
 * what is newer; answered there. Nothing of it is stored here — no table, no job, no polling of the server's own. A customer's
 * new message rings the salesman through the webhook (integrations.ts, «valunivo_chat»).
 */
export const aqarRefs = (refs: unknown): string[] => (Array.isArray(refs) ? refs : []).map((x) => String(x).slice('valueaqar:'.length)).filter(isUuid);

export const aqarChatModule: Module = (r, { db }) => {
  const open = async (req: Req) => {
    const a = await authenticate(db, req);
    if (!anyLeads(a) || a.partner) throw forbidden();
    if (!isUuid(req.params.id) || !await canSee(db, a, req.params.id)) throw notFound();
    const l = await one(db, `SELECT * FROM leads WHERE id = $1`, [req.params.id]);
    const refs = aqarRefs(l?.partner_refs);
    if (!refs.length) throw notFound('العميل ده مش من فاليو عقار');
    const key = unseal((await one(db, `SELECT access_token FROM integrations WHERE source = 'valueaqar' AND active`))?.access_token);
    if (!key) throw conflict('اربط حساب الشركة على فاليو عقار الأول');
    const work = await canWork(db, a, l);
    return { refs, key, work, phone: work ? (await one(db, `SELECT phone FROM employees WHERE id = $1`, [a.id]))?.phone ?? null : null };
  };

  r.get('/leads/:id/aqar-chat', async (req) => {
    const x = await open(req);
    const after = req.query.get('after');
    if (after && Number.isNaN(Date.parse(after))) throw new AppError('bad_request', 'after');
    const out = await valueAqarCall('valunivo_chat', { _key: x.key, _leads: x.refs, _after: after || null, _phone: x.phone });
    return ok({ lead: out.lead ?? null, available: out.available === true, closed: out.closed === true, masking: out.masking === true, canWrite: x.work && out.available === true && out.closed !== true,
      messages: ((out.messages ?? []) as any[]).map((m) => ({ id: m.id, side: m.side, by: m.label, body: m.body ?? '', masked: m.masked === true, file: m.file ?? null, fileName: m.file_name ?? null, at: m.at })) });
  });

  r.post('/leads/:id/aqar-chat', async (req) => {
    const x = await open(req);
    if (!x.work) throw forbidden('الرد لسيلز العميل أو مديره');
    const b = obj(req.body);
    const body = str(b, 'body', { min: 1, max: 2000 })!.trim();
    // answered in the request the conversation said is his latest (always one of this lead's own); the id makes the same press one message
    const lead = x.refs.find((v) => v === b.lead) ?? x.refs.at(-1);
    const out = await valueAqarCall('valunivo_chat_send', { _key: x.key, _lead: lead, _id: typeof b.id === 'string' && isUuid(b.id) ? b.id : randomUUID(), _body: body, _phone: x.phone });
    return ok({ ok: true, masked: out.masked === true }, 201);
  });
};
