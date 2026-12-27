-- Value Aqar's side of «المطلوب» both ways with VALUNIVO (owner, 2026-12-27). Run on VALUE AQAR's database, not VALUNIVO's.
-- Adds: a table for the requests made in VALUNIVO (what is wanted only — no name, phone or notes ever arrives), their place on
-- the public board and in «عندي العقار ده», and telling VALUNIVO when a request here changes, closes or is deleted.
-- Nothing existing is deleted or changed. Safe to re-run. Stops with an error, changing nothing, if a function is not the known one.
begin;

create table if not exists public.valunivo_wanted (
  id uuid primary key,
  ref_no bigint not null,
  purpose text not null default 'sale' check (purpose in ('sale', 'rent', 'summer')),
  property_type text, area text, budget numeric, is_open boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
alter table public.valunivo_wanted enable row level security;
revoke all on public.valunivo_wanted from public, anon, authenticated;

-- one request told by VALUNIVO: made there (valunivo:<id>) or one of ours changed there (valueaqar:<lead id>)
create or replace function public.valunivo_apply_request(_c jsonb) returns text
language plpgsql security definer set search_path to 'public' as $f$
declare
  ref text := coalesce(_c ->> 'ref', ''); d jsonb := coalesce(_c -> 'data', '{}'::jsonb); rid uuid;
  op boolean := coalesce((d ->> 'open')::boolean, true); pu text := d ->> 'purpose'; claims text := current_setting('request.jwt.claims', true);
begin
  if ref !~* '^(valunivo|valueaqar):[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return 'skip: not a request'; end if;
  if pu is null or pu not in ('sale', 'rent', 'summer') then pu := 'sale'; end if;
  rid := split_part(ref, ':', 2)::uuid;
  if ref ilike 'valunivo:%' then
    insert into public.valunivo_wanted (id, ref_no, purpose, property_type, area, budget, is_open)
    values (rid, coalesce((d ->> 'no')::bigint, 0), pu, d ->> 'property_type', d ->> 'area', (d ->> 'budget')::numeric, op)
    on conflict (id) do update set ref_no = excluded.ref_no, purpose = excluded.purpose, property_type = excluded.property_type, area = excluded.area,
      budget = excluded.budget, is_open = excluded.is_open, updated_at = now();
    return 'ok: request' || case when op then '' else ' closed' end;
  end if;
  if not exists (select 1 from public.leads where id = rid and kind = 'request') then return 'skip: request not found'; end if;
  -- the row's guards keep a customer's request as it was written unless the server itself changes it; its stage is never
  -- touched, so the customer gets no message
  perform set_config('valunivo.remote', '1', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  update public.leads set purpose = pu, property_type = left(d ->> 'property_type', 60), area = left(d ->> 'area', 120), budget = (d ->> 'budget')::numeric,
    size_m2 = nullif((d ->> 'size_m2')::numeric, 0), wanted_public = op,
    wanted_until = case when op then greatest(coalesce(wanted_until, now()), now() + interval '60 days') end
  where id = rid;
  perform set_config('request.jwt.claims', coalesce(claims, ''), true);
  return 'ok: request' || case when op then '' else ' closed' end;
end $f$;
revoke all on function public.valunivo_apply_request(jsonb) from public, anon, authenticated;

-- a request here that changed / was deleted → VALUNIVO (a new one is already sent by leads_to_valunivo)
create or replace function public.leads_request_to_valunivo() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare r public.leads := case when tg_op = 'DELETE' then old else new end;
begin
  if r.kind <> 'request' or not r.valunivo_sync or coalesce(current_setting('valunivo.remote', true), '') = '1' then return null; end if;
  if tg_op = 'UPDATE' and (new.purpose, new.property_type, new.area, new.budget, new.size_m2, new.stage)
      is not distinct from (old.purpose, old.property_type, old.area, old.budget, old.size_m2, old.stage) then return null; end if;
  perform public.valunivo_post('lead', r.id, r.name, jsonb_build_object('type', tg_op, 'table', 'leads', 'schema', 'public', 'record', jsonb_build_object(
    'id', r.id, 'kind', 'request', 'purpose', r.purpose, 'property_type', r.property_type, 'area', r.area, 'budget', r.budget, 'size_m2', r.size_m2,
    'open', tg_op <> 'DELETE' and r.stage::text not in ('reserved', 'contracted', 'sold', 'lost'))));
  return null;
exception when others then
  perform public.log_app_error('server', left('leads_request_to_valunivo: ' || sqlerrm, 500), '', 'valunivo', '');
  return null;
end $f$;
revoke all on function public.leads_request_to_valunivo() from public, anon, authenticated;
drop trigger if exists leads_request_to_valunivo on public.leads;
create trigger leads_request_to_valunivo after update or delete on public.leads for each row execute function public.leads_request_to_valunivo();

-- the board: the customers' requests here + the ones made in VALUNIVO (numbered from 900000)
create or replace function public.wanted_board()
returns table(id uuid, lead_no bigint, purpose text, property_type text, area text, budget numeric, note text, created_at timestamp with time zone)
language sql stable security definer set search_path to 'public' as $f$
  select * from (
    select l.id, l.lead_no::bigint, l.purpose, public.wanted_safe_text(l.property_type, 40) as property_type, public.wanted_safe_text(l.area, 60) as area,
      case when l.budget > 0 and l.budget <= 500000000 then l.budget end as budget, l.wanted_note as note, l.created_at
    from public.leads l where public.wanted_is_open(l)
    union all
    select w.id, 900000 + w.ref_no, w.purpose, public.wanted_safe_text(w.property_type, 40), public.wanted_safe_text(w.area, 60),
      case when w.budget > 0 and w.budget <= 500000000 then w.budget end, null, w.created_at
    from public.valunivo_wanted w where w.is_open
  ) x
  where x.property_type is not null or x.area is not null or x.note is not null
  order by x.created_at desc limit 300
$f$;

-- three known functions get one line each, wherever the rest of them stands today
do $do$
declare d text;
begin
  d := pg_get_functiondef('public.valunivo_apply(jsonb)'::regprocedure);
  if d not like '%valunivo_apply_request%' then
    if (length(d) - length(replace(d, '  if ref is null or ref !~*', ''))) / length('  if ref is null or ref !~*') <> 1 then raise exception 'valunivo_apply is not the known one'; end if;
    execute replace(d, '  if ref is null or ref !~*', '  if k = ''request'' then return public.valunivo_apply_request(_c); end if;' || chr(10) || '  if ref is null or ref !~*');
  end if;

  d := pg_get_functiondef('public.valunivo_lead_payload(public.leads)'::regprocedure);
  if d not like '%''property_type'', case%' then
    if (length(d) - length(replace(d, '''intent_score'', l.intent_score)));', ''))) / length('''intent_score'', l.intent_score)));') <> 1 then raise exception 'valunivo_lead_payload is not the known one'; end if;
    execute replace(d, '''intent_score'', l.intent_score)));', '''intent_score'', l.intent_score,' || chr(10)
      || '    ''purpose'', case when l.kind = ''request'' then l.purpose end, ''property_type'', case when l.kind = ''request'' then l.property_type end,' || chr(10)
      || '    ''area'', case when l.kind = ''request'' then l.area end, ''budget'', case when l.kind = ''request'' then l.budget end,' || chr(10)
      || '    ''size_m2'', case when l.kind = ''request'' then l.size_m2 end)));');
  end if;

  d := pg_get_functiondef('public.submit_wanted_offer(uuid,text,text,text)'::regprocedure);
  if d not like '%valunivo_wanted%' then
    if (length(d) - length(replace(d, '  if req.id is null or not public.wanted_is_open(req)', ''))) / length('  if req.id is null or not public.wanted_is_open(req)') <> 1 then raise exception 'submit_wanted_offer is not the known one'; end if;
    execute replace(d, '  if req.id is null or not public.wanted_is_open(req)',
      '  -- a request made in VALUNIVO: the offer goes there as a lead, with the request''s number' || chr(10)
      || '  if req.id is null and exists (select 1 from public.valunivo_wanted w where w.id = _request and w.is_open) then' || chr(10)
      || '    select ''VA-'' || (900000 + w.ref_no) into code from public.valunivo_wanted w where w.id = _request;' || chr(10)
      || '    if exists (select 1 from public.leads l where l.phone_norm = ph and l.source_note = ''صفحة المطلوب'' and l.details like ''%على طلب '' || code || ''%'') then return ''dup''; end if;' || chr(10)
      || '    if (select count(*) from public.leads l where l.source_note = ''صفحة المطلوب'' and l.phone_norm = ph and l.created_at > now() - interval ''1 day'') >= 10 then' || chr(10)
      || '      raise exception ''جرّب تاني بكرة'' using errcode = ''P0001'';' || chr(10)
      || '    end if;' || chr(10)
      || '    perform set_config(''va.wanted'', ''offer'', true);' || chr(10)
      || '    insert into public.leads (name, phone, kind, purpose, property_type, area, details, original_source)' || chr(10)
      || '    select left(nm, 100), ph, ''inquiry'', w.purpose, w.property_type, w.area,' || chr(10)
      || '      left(''صفحة المطلوب — عرض على طلب '' || code || coalesce('': '' || nullif(btrim(_details), ''''), ''''), 1000), ''website'' from public.valunivo_wanted w where w.id = _request;' || chr(10)
      || '    perform set_config(''va.wanted'', '''', true);' || chr(10)
      || '    return ''ok'';' || chr(10)
      || '  end if;' || chr(10)
      || '  if req.id is null or not public.wanted_is_open(req)');
  end if;
end $do$;

commit;
