-- Value Aqar's side of «محادثة فاليو عقار» inside VALUNIVO (owner, 2027-01-02). Run on VALUE AQAR's database, after
-- company-links.sql. The conversation of a request stays here, in lead_messages; nothing of it is copied:
--   * valunivo_chat       — a VALUNIVO reads it when its salesman opens it (then only what is newer than what he has);
--   * valunivo_chat_send  — his answer: the same message the company would write here, with the same rules (numbers hidden
--                           until the reservation, a closed conversation stays closed, 20 a minute), so the customer is told as usual;
--   * a customer's message tells that VALUNIVO once (no polling): its salesman gets a notification.
-- Each only for the leads of its own company (valunivo_lead_conn), and never one another company is handling. What the customer
-- and Value Aqar's management write «بينكم بس» (private) is not shown, not marked read and not told.
-- Adds four functions and a trigger; changes nothing that is
-- there. Safe to re-run. Rollback: drop trigger lead_messages_to_valunivo on public.lead_messages; then the four functions.
begin;

-- the salesman's own login in the company's team here, else the company's
create or replace function public.valunivo_chat_writer(_company uuid, _phone text) returns uuid
language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select public.member_user_id(m.id) from public.company_members m
      where m.company_id = _company and m.is_active and public.normalize_phone(m.phone) = public.normalize_phone(_phone) limit 1),
    (select b.user_id from public.brokers b where b.id = _company))
$f$;

-- _phone: the salesman who reads it, so the customer sees «اتقرت»; null (someone who only looks): nothing is marked
create or replace function public.valunivo_chat(_key text, _leads uuid[], _after timestamptz default null, _phone text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key); ids uuid[]; who uuid; l public.leads;
begin
  select array_agg(x.id order by x.created_at) into ids from public.leads x
    where x.id = any(_leads[1:20]) and public.valunivo_lead_conn(x) = c.id and coalesce(x.assigned_broker_id, c.company_id) = c.company_id and public.lead_chat_enabled(x);
  if ids is null then return jsonb_build_object('available', false, 'messages', '[]'::jsonb); end if;
  -- written only when there is something of the customer's that was not read
  if _phone is not null then who := public.valunivo_chat_writer(c.company_id, _phone); end if;
  if who is not null then
    insert into public.lead_message_reads (lead_id, user_id, side, last_read_at)
    select i, who, 'company', now() from unnest(ids) i
      where exists (select 1 from public.lead_messages m where m.lead_id = i and m.sender_side = 'customer' and not m.private
        and m.created_at > coalesce((select r.last_read_at from public.lead_message_reads r where r.lead_id = i and r.user_id = who), '-infinity'))
    on conflict (lead_id, user_id) do update set last_read_at = excluded.last_read_at, side = excluded.side;
  end if;
  select * into l from public.leads where id = ids[array_length(ids, 1)];
  return jsonb_build_object('available', true, 'lead', l.id, 'closed', l.chat_closed_at is not null,
    'masking', l.stage::text not in ('reserved', 'contracted', 'sold'),
    'messages', coalesce((select jsonb_agg(to_jsonb(y) order by y.at) from (
      select m.id, m.sender_side as side, m.sender_label as label, m.body, m.masked, m.attachment_type as file, m.attachment_name as file_name, m.created_at as at
        from public.lead_messages m where m.lead_id = any(ids) and not m.private and (_after is null or m.created_at > _after)
        order by m.created_at desc limit 200) y), '[]'::jsonb));
end $f$;

create or replace function public.valunivo_chat_send(_key text, _lead uuid, _id uuid, _body text, _phone text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key); l public.leads; me uuid; b text := nullif(btrim(coalesce(_body, '')), ''); mk boolean := false;
begin
  select * into l from public.leads where id = _lead;
  if l.id is null or public.valunivo_lead_conn(l) <> c.id or coalesce(l.assigned_broker_id, c.company_id) is distinct from c.company_id
    or not public.lead_chat_enabled(l) then raise exception 'المحادثة دي مش متاحة' using errcode = 'P0001'; end if;
  if l.chat_closed_at is not null then raise exception 'المحادثة دي اتقفلت من فاليو عقار' using errcode = 'P0001'; end if;
  if b is null then raise exception 'الرسالة فاضية' using errcode = 'P0001'; end if;
  if char_length(b) > 2000 then raise exception 'الرسالة طويلة — أقصى 2000 حرف' using errcode = 'P0001'; end if;
  if exists (select 1 from public.lead_messages where id = _id) then return jsonb_build_object('ok', true); end if;   -- the same press again
  me := public.valunivo_chat_writer(c.company_id, _phone);
  if me is null then raise exception 'حساب الشركة ملوش دخول على فاليو عقار' using errcode = 'P0001'; end if;
  if (select count(*) from public.lead_messages where sender_id = me and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'رسايل كتير ورا بعض، استنى دقيقة' using errcode = 'P0001';
  end if;
  if l.stage::text not in ('reserved', 'contracted', 'sold') then select m.body, m.masked into b, mk from public.mask_contacts(b) m; end if;
  insert into public.lead_messages (id, lead_id, sender_id, sender_side, sender_label, body, masked, private)
  values (_id, l.id, me, 'company', left(coalesce((select name from public.brokers where id = c.company_id), 'الشركة'), 120), b, mk, false);
  return jsonb_build_object('ok', true, 'masked', mk);
end $f$;

create or replace function public.lead_messages_to_valunivo() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare l public.leads;
begin
  select * into l from public.leads where id = new.lead_id;
  if coalesce(l.assigned_broker_id, '00000000-0000-0000-0000-000000000000') not in (select '00000000-0000-0000-0000-000000000000'::uuid
      union all select company_id from public.valunivo_config where id = public.valunivo_lead_conn(l) and company_id is not null) then return null; end if;
  perform public.valunivo_post('wa', new.id, l.name, jsonb_build_object('type', 'INSERT', 'table', 'valunivo_chat', 'schema', 'public', 'record',
    jsonb_build_object('id', new.id, 'lead_id', new.lead_id, 'text', coalesce(left(new.body, 120), case new.attachment_type when 'image' then 'صورة' else 'ملف PDF' end))),
    null, public.valunivo_lead_conn(l));
  return null;
exception when others then
  perform public.log_app_error('server', left('lead_messages_to_valunivo: ' || sqlerrm, 500), '', 'valunivo', '');
  return null;
end $f$;
drop trigger if exists lead_messages_to_valunivo on public.lead_messages;
create trigger lead_messages_to_valunivo after insert on public.lead_messages for each row when (new.sender_side = 'customer' and not new.private) execute function public.lead_messages_to_valunivo();

revoke all on function public.lead_messages_to_valunivo() from public, anon, authenticated;
revoke all on function public.valunivo_chat_writer(uuid, text) from public, anon, authenticated;
revoke all on function public.valunivo_chat(text, uuid[], timestamptz, text) from public, authenticated;
revoke all on function public.valunivo_chat_send(text, uuid, uuid, text, text) from public, authenticated;
grant execute on function public.valunivo_chat(text, uuid[], timestamptz, text) to anon;
grant execute on function public.valunivo_chat_send(text, uuid, uuid, text, text) to anon;

commit;
