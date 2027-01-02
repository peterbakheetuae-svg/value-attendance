-- Value Aqar's side of «each company links its own account» (owner, 2027-01-02). Run on VALUE AQAR's database, not VALUNIVO's.
-- Until now one key sent everything to one VALUNIVO. From now on:
--   * valunivo_config holds one row per company (its VALUNIVO's address and key); row 1 stays the main one: Value Square,
--     which also gets the developers' projects and whatever belongs to no linked company (the owner's choice);
--   * every project, unit and property shown here goes to every company's VALUNIVO (companies sell for each other); the
--     owner's name and phone only to the main one;
--   * a lead goes to ONE company: the ad's, or the one a salesman with an account of his own agreed to work with
--     (valunivo_people), else the main one. What its salesman does with it there shows on it here; the administration is
--     told of a new stage, the customer is not;
--   * whatever a VALUNIVO changes in a project, unit or property waits in valunivo_pending for this site's administration
--     (decided from the main VALUNIVO); refused, nothing changes here;
--   * a company proves the account is its own by a code sent to that account's notifications, and so does a salesman with an
--     account of his own; a member of the company's team here needs none;
--   * a property and a request now say which member of the team they belong to (member_id, member_name);
--   * every account is sent from now on (valunivo_sync on for all, and for a new one); the administration can still stop one.
-- Nothing is deleted. Safe to re-run. Stops with an error, changing nothing, if a function is not the known one.
begin;
lock table public.valunivo_config in share row exclusive mode;

-- ---------------------------------------------------------------- tables
do $do$
declare x record;
begin
  for x in select conname from pg_constraint where conrelid = 'public.valunivo_config'::regclass and contype = 'c' and pg_get_constraintdef(oid) = 'CHECK ((id = 1))' loop
    execute format('alter table public.valunivo_config drop constraint %I', x.conname);
  end loop;
  if (select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.valunivo_inbound'::regclass and contype = 'p') = 'PRIMARY KEY (id)' then
    alter table public.valunivo_inbound add column if not exists conn integer not null default 1;
    execute (select format('alter table public.valunivo_inbound drop constraint %I', conname) from pg_constraint where conrelid = 'public.valunivo_inbound'::regclass and contype = 'p');
    alter table public.valunivo_inbound add primary key (conn, id);
  end if;
  if (select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.valunivo_catalog'::regclass and contype = 'p') = 'PRIMARY KEY (kind, ref_id)' then
    alter table public.valunivo_catalog add column if not exists conn integer not null default 1;
    execute (select format('alter table public.valunivo_catalog drop constraint %I', conname) from pg_constraint where conrelid = 'public.valunivo_catalog'::regclass and contype = 'p');
    alter table public.valunivo_catalog add primary key (conn, kind, ref_id);
  end if;
end $do$;
alter table public.valunivo_config add column if not exists company_id uuid references public.brokers(id) on delete set null;
create unique index if not exists valunivo_config_company on public.valunivo_config (company_id) where company_id is not null;
alter table public.valunivo_sends add column if not exists conn integer not null default 1;
alter table public.valunivo_pulls add column if not exists conn integer not null default 1;
alter table public.valunivo_wanted add column if not exists conn integer not null default 1;

-- a salesman with an account of his own ↔ the company he agreed to work with
create table if not exists public.valunivo_people (
  account_id uuid primary key references public.brokers(id) on delete cascade,
  conn integer not null references public.valunivo_config(id) on delete cascade,
  linked_at timestamptz not null default now()
);
-- a code waiting to be typed in VALUNIVO (kept as its hash; 10 minutes, 5 tries)
create table if not exists public.valunivo_codes (
  id bigint generated always as identity primary key,
  account_id uuid not null references public.brokers(id) on delete cascade,
  conn integer, url text, code_hash text not null, tries integer not null default 0,
  created_at timestamptz not null default now(), used_at timestamptz
);
create index if not exists valunivo_codes_account on public.valunivo_codes (account_id, created_at desc);
-- what a VALUNIVO changed in a project, unit or property, waiting for this site's administration
create table if not exists public.valunivo_pending (
  id bigint generated always as identity primary key,
  conn integer not null, ref text not null, change jsonb not null, label text not null default '', before jsonb not null default '{}'::jsonb,
  status text not null default 'waiting' check (status in ('waiting', 'approved', 'rejected', 'dropped')),
  result text, created_at timestamptz not null default now(), decided_at timestamptz, decided_by text
);
create index if not exists valunivo_pending_waiting on public.valunivo_pending (ref, conn) where status = 'waiting';
alter table public.valunivo_pending enable row level security;
alter table public.valunivo_people enable row level security;
alter table public.valunivo_codes enable row level security;
revoke all on public.valunivo_people, public.valunivo_codes, public.valunivo_pending from public, anon, authenticated;

-- the main connection is Value Square's
do $do$
declare n int; cid uuid;
begin
  if exists (select 1 from public.valunivo_config where id = 1 and company_id is null) then
    select count(*) into n from public.brokers where account_type = 'office' and deleted_at is null and name ilike '%value square%';
    if n <> 1 then raise exception 'Value Square''s account was not found (% found)', n; end if;
    select id into cid from public.brokers where account_type = 'office' and deleted_at is null and name ilike '%value square%';
    update public.valunivo_config set company_id = cid where id = 1;
  end if;
end $do$;

-- ---------------------------------------------------------------- whose is it
create or replace function public.valunivo_conn_of(_account uuid) returns integer
language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select conn from public.valunivo_people where account_id = _account),
                  (select id from public.valunivo_config where company_id = _account), 1)
$f$;

-- every account is sent unless the administration stops it
create or replace function public.brokers_valunivo_guard() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare boss boolean := public.has_role(auth.uid(), 'admin') or coalesce(auth.role(), '') = 'service_role';
begin
  if tg_op = 'INSERT' then
    if new.valunivo_sync is null or not boss then new.valunivo_sync := true; end if;
  elsif new.valunivo_sync is distinct from old.valunivo_sync and not boss and coalesce(current_setting('valunivo.all', true), '') <> '1' then
    new.valunivo_sync := old.valunivo_sync;
  end if;
  return new;
end $f$;

-- who wrote a request here: an account of his own, or a member of a company's team
create or replace function public.valunivo_writer(_user uuid, out account uuid, out member uuid)
language plpgsql stable security definer set search_path to 'public' as $f$
begin
  if _user is null then return; end if;
  select b.id into account from public.brokers b where b.user_id = _user and b.deleted_at is null limit 1;
  if account is null then
    select m.company_id, m.id into account, member from public.company_members m
     where m.is_active and public.member_user_id(m.id) = _user limit 1;
  end if;
end $f$;

-- the connection of a lead: of what it asks about; an offer follows the request it is made on; a request follows who wrote it
create or replace function public.valunivo_lead_conn(l public.leads) returns integer
language plpgsql stable security definer set search_path to 'public' as $f$
declare acc uuid; r public.leads; c text := current_setting('va.wanted_conn', true);
begin
  if coalesce(c, '') <> '' then return c::integer; end if;
  if l.wanted_lead_id is not null then
    select * into r from public.leads where id = l.wanted_lead_id;
    if r.id is not null and r.wanted_lead_id is null then return public.valunivo_lead_conn(r); end if;
  end if;
  acc := public.valunivo_lead_account(l);
  if acc is null and l.kind = 'request' then acc := (public.valunivo_writer(l.created_by)).account; end if;
  return public.valunivo_conn_of(acc);
end $f$;

-- ---------------------------------------------------------------- sending
drop function if exists public.valunivo_post(text, uuid, text, jsonb, bigint);
create or replace function public.valunivo_post(_kind text, _ref uuid, _label text, _payload jsonb, _again bigint default null, _conn integer default 1) returns bigint
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config; rid bigint; sid bigint;
begin
  if _again is not null then select conn into _conn from public.valunivo_sends where id = _again; end if;
  select * into c from public.valunivo_config where id = _conn;
  if c.id is null or not c.active or c.key is null then return null; end if;
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then return null; end if;
  execute 'select net.http_post(url := $1, body := $2, params := ''{}''::jsonb, headers := $3, timeout_milliseconds := 15000)'
    into rid using c.url, _payload, jsonb_build_object('Content-Type', 'application/json', 'x-value-key', c.key);
  if _again is null then
    insert into public.valunivo_sends (kind, ref_id, label, payload, request_id, conn) values (_kind, _ref, left(_label, 120), _payload, rid, c.id) returning id into sid;
  else
    update public.valunivo_sends set request_id = rid, attempts = attempts + 1, status = 'sent', sent_at = now(), checked_at = null where id = _again returning id into sid;
  end if;
  return sid;
exception when others then
  perform public.log_app_error('server', left('valunivo_post: ' || sqlerrm, 500), '', 'valunivo', '');
  return null;
end $f$;

create or replace function public.valunivo_catalog_run(_limit integer default 150) returns integer
language plpgsql security definer set search_path to 'public' as $f$
declare q record; cf record; rec jsonb; x jsonb; c public.valunivo_catalog; h text; sid bigint; n int := 0; tbl text;
begin
  if not exists (select 1 from public.valunivo_config where active and key is not null) then return 0; end if;
  for q in select * from public.valunivo_queue order by (kind in ('project', 'compound', 'mall')) desc, queued_at limit _limit for update skip locked loop
    tbl := case q.kind when 'project' then 'projects' when 'compound' then 'compounds' when 'mall' then 'mall_projects'
      when 'project_unit' then 'project_units' when 'compound_unit' then 'compound_units' else 'properties' end;
    rec := public.valunivo_item(q.kind, q.ref_id);
    -- to each company's VALUNIVO; one that is stopped gets what it missed when it starts again (everything is queued then)
    for cf in select id from public.valunivo_config where active and key is not null order by id loop
      c := null; sid := null;
      select * into c from public.valunivo_catalog where conn = cf.id and kind = q.kind and ref_id = q.ref_id;
      if rec is null then
        if c.ref_id is null then continue; end if;
        sid := public.valunivo_post('catalog', q.ref_id, tbl, jsonb_build_object('type', 'DELETE', 'table', tbl, 'schema', 'public', 'record',
          jsonb_strip_nulls(jsonb_build_object('id', q.ref_id, case when q.kind = 'compound_unit' then 'compound_id' else 'project_id' end, c.parent_id))), null, cf.id);
        if sid is null then return n; end if;
        delete from public.valunivo_catalog where conn = cf.id and kind = q.kind and ref_id = q.ref_id;
      else
        -- the owner of a property is known to the main company only
        x := case when cf.id = 1 then rec else rec - 'owner_name' - 'owner_phone' end;
        h := md5(x::text);
        if c.hash is not distinct from h then continue; end if;
        sid := public.valunivo_post('catalog', q.ref_id, left(coalesce(x ->> 'name', x ->> 'title', x ->> 'unit_no', tbl), 120),
          jsonb_build_object('type', case when c.ref_id is null then 'INSERT' else 'UPDATE' end, 'table', tbl, 'schema', 'public', 'record', x), null, cf.id);
        if sid is null then return n; end if;
        insert into public.valunivo_catalog (conn, kind, ref_id, parent_id, hash, sent_at)
          values (cf.id, q.kind, q.ref_id, coalesce(x ->> 'project_id', x ->> 'compound_id')::uuid, h, now())
          on conflict (conn, kind, ref_id) do update set parent_id = excluded.parent_id, hash = excluded.hash, sent_at = excluded.sent_at;
      end if;
      update public.valunivo_sends set alerted = true where id = sid;
      n := n + 1;
    end loop;
    delete from public.valunivo_queue where kind = q.kind and ref_id = q.ref_id;
  end loop;
  return n;
end $f$;

-- starting the main connection again sends what it missed
create or replace function public.valunivo_save(_active boolean, _url text, _key text default null) returns void
language plpgsql security definer set search_path to 'public' as $f$
declare was boolean;
begin
  if not public.has_role(auth.uid(), 'admin') then raise exception 'not allowed' using errcode = '42501'; end if;
  if _active and _key is null and not exists (select 1 from public.valunivo_config where id = 1 and key is not null) then raise exception 'الصق مفتاح VALUNIVO الأول' using errcode = '22023'; end if;
  select active into was from public.valunivo_config where id = 1;
  update public.valunivo_config set active = _active, url = coalesce(nullif(trim(_url), ''), url), key = coalesce(nullif(trim(_key), ''), key), updated_at = now(), updated_by = auth.uid() where id = 1;
  if _active and not was then perform public.valunivo_catalog_fill(null); end if;
end $f$;

create or replace function public.leads_to_valunivo() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare acc uuid; cn integer;
begin
  if not new.valunivo_sync then return null; end if;
  if (to_jsonb(new) ->> 'via_broker_id') is not null then return null; end if;
  cn := public.valunivo_lead_conn(new);
  acc := public.valunivo_lead_account(new);
  if cn = 1 and acc is not null and not coalesce((select b.valunivo_sync from public.brokers b where b.id = acc), true)
    and not exists (select 1 from public.valunivo_people p where p.account_id = acc) then return null; end if;
  perform public.valunivo_post('lead', new.id, new.name, public.valunivo_lead_payload(new), null, cn);
  return null;
exception when others then
  perform public.log_app_error('server', left('leads_to_valunivo: ' || sqlerrm, 500), '', 'valunivo', '');
  return null;
end $f$;

create or replace function public.wa_to_valunivo() returns trigger
language plpgsql security definer set search_path to 'public' as $f$
declare conv public.wa_conversations; acc uuid;
begin
  if new.sender = 'owner' or coalesce(trim(new.body), '') = '' then return null; end if;
  select * into conv from public.wa_conversations where phone = new.phone;
  acc := (to_jsonb(conv) ->> 'owner_broker_id')::uuid;
  if acc is not null and public.valunivo_conn_of(acc) = 1 and not coalesce((select b.valunivo_sync from public.brokers b where b.id = acc), false)
    and not exists (select 1 from public.valunivo_people p where p.account_id = acc) then return null; end if;
  perform public.valunivo_post('wa', new.id, coalesce(conv.name, '+' || new.phone), jsonb_build_object('type', 'INSERT', 'table', 'wa_messages', 'schema', 'public', 'record',
    jsonb_strip_nulls(jsonb_build_object('id', new.id, 'phone', new.phone, 'name', conv.name, 'direction', new.direction, 'sender', new.sender, 'body', new.body,
      'wa_message_id', new.wa_message_id, 'created_at', new.created_at))), null, public.valunivo_conn_of(acc));
  return null;
exception when others then
  perform public.log_app_error('server', left('wa_to_valunivo: ' || sqlerrm, 500), '', 'valunivo', '');
  return null;
end $f$;

-- ---------------------------------------------------------------- what a VALUNIVO changed → here, each from its own address
create or replace function public.valunivo_pull_run() returns integer
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config; p record; code int; body text; emsg text; tout boolean; got int; ch jsonb; js jsonb;
  n int := 0; res text; last bigint; rid bigint; waiting boolean;
begin
  if to_regprocedure('net.http_get(text,jsonb,jsonb,integer)') is null then return 0; end if;
  for c in select * from public.valunivo_config where active and key is not null order by id loop
    begin
      last := c.pull_after; waiting := false;
      for p in select * from public.valunivo_pulls where conn = c.id order by request_id loop
        execute 'select status_code, content, error_msg, timed_out from net._http_response where id = $1' into code, body, emsg, tout using p.request_id;
        get diagnostics got = row_count;
        if got = 0 and p.created_at > now() - interval '3 minutes' then waiting := true; exit; end if;
        delete from public.valunivo_pulls where request_id = p.request_id;
        if got = 1 and code = 200 then
          begin js := body::jsonb; exception when others then js := null; end;
          if js is null or jsonb_typeof(js -> 'changes') is distinct from 'array' then
            update public.valunivo_config set pull_error = 'answer not understood: ' || left(coalesce(body, ''), 200) where id = c.id;
            continue;
          end if;
          for ch in select x from jsonb_array_elements(js -> 'changes') x order by (x ->> 'id')::bigint loop
            if (ch ->> 'id')::bigint <= last then continue; end if;
            begin
              res := case ch ->> 'kind' when 'request' then public.valunivo_apply_request(ch, c.id) when 'lead' then public.valunivo_apply_lead(ch, c.id)
                else public.valunivo_hold(ch, c.id) end;
            exception when others then res := 'error: ' || left(sqlerrm, 250); end;
            insert into public.valunivo_inbound (conn, id, ref, kind, state, data, at, result)
            values (c.id, (ch ->> 'id')::bigint, coalesce(ch ->> 'ref', ''), coalesce(ch ->> 'kind', ''), ch ->> 'state', coalesce(ch -> 'data', '{}'::jsonb), nullif(ch ->> 'at', '')::timestamptz, res)
            on conflict (conn, id) do nothing;
            last := (ch ->> 'id')::bigint; n := n + 1;
          end loop;
          update public.valunivo_config set pull_after = greatest(pull_after, last), pull_error = null, pulled_at = now() where id = c.id;
        else
          update public.valunivo_config set pull_error = coalesce(code::text, 'no answer') || ' ' || left(coalesce(nullif(emsg, ''), case when tout then 'timeout' end, body, ''), 200) where id = c.id;
        end if;
      end loop;
      if waiting then continue; end if;
      execute 'select net.http_get(url := $1, params := ''{}''::jsonb, headers := $2, timeout_milliseconds := 15000)'
        into rid using regexp_replace(c.url, '/+$', '') || '/changes?after=' || last || '&limit=200', jsonb_build_object('x-value-key', c.key);
      insert into public.valunivo_pulls (request_id, after, conn) values (rid, last, c.id) on conflict do nothing;
    exception when others then   -- one company's trouble is not the others'
      perform public.log_app_error('server', left('valunivo_pull_run ' || c.id || ': ' || sqlerrm, 500), '', 'valunivo', '');
    end;
  end loop;
  return n;
end $f$;

drop function if exists public.valunivo_apply_request(jsonb);
create or replace function public.valunivo_apply_request(_c jsonb, _conn integer default 1) returns text
language plpgsql security definer set search_path to 'public' as $f$
declare
  ref text := coalesce(_c ->> 'ref', ''); d jsonb := coalesce(_c -> 'data', '{}'::jsonb); rid uuid; l public.leads;
  op boolean := coalesce((d ->> 'open')::boolean, true); pu text := d ->> 'purpose'; claims text := current_setting('request.jwt.claims', true);
begin
  if ref !~* '^(valunivo|valueaqar):[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return 'skip: not a request'; end if;
  if pu is null or pu not in ('sale', 'rent', 'summer') then pu := 'sale'; end if;
  rid := split_part(ref, ':', 2)::uuid;
  if ref ilike 'valunivo:%' then
    insert into public.valunivo_wanted (id, ref_no, purpose, property_type, area, budget, is_open, conn)
    values (rid, coalesce((d ->> 'no')::bigint, 0), pu, d ->> 'property_type', d ->> 'area', (d ->> 'budget')::numeric, op, _conn)
    on conflict (id) do update set ref_no = excluded.ref_no, purpose = excluded.purpose, property_type = excluded.property_type, area = excluded.area,
      budget = excluded.budget, is_open = excluded.is_open, updated_at = now() where valunivo_wanted.conn = _conn;
    if not found then return 'skip: another company''s'; end if;
    return 'ok: request' || case when op then '' else ' closed' end;
  end if;
  select * into l from public.leads where id = rid and kind = 'request';
  if l.id is null then return 'skip: request not found'; end if;
  if public.valunivo_lead_conn(l) <> _conn then return 'skip: another company''s'; end if;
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

-- what the salesman did with a lead of ours in his VALUNIVO: its stage here, and a line in its history. The customer hears
-- nothing; the administration hears of a new stage. A client's request is not closed by a cancelled lead (as before).
create or replace function public.valunivo_apply_lead(_c jsonb, _conn integer) returns text
language plpgsql security definer set search_path to 'public' as $f$
declare
  ref text := coalesce(_c ->> 'ref', ''); d jsonb := coalesce(_c -> 'data', '{}'::jsonb); l public.leads; st text; line text;
  nx timestamptz := nullif(d ->> 'next_at', '')::timestamptz; claims text := current_setting('request.jwt.claims', true); moved boolean;
begin
  if ref !~* '^valueaqar:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return 'skip: not a lead'; end if;
  select * into l from public.leads where id = substring(ref from 11)::uuid for update;
  if l.id is null then return 'skip: lead not found'; end if;
  if public.valunivo_lead_conn(l) <> _conn then return 'skip: another company''s'; end if;
  st := case d ->> 'stage' when 'new' then 'new' when 'interested' then 'qualified' when 'meeting' then 'visit_scheduled' when 'reschedule' then 'visit_scheduled'
      when 'met' then 'visited' when 'after_meeting' then 'visited'
      else case d ->> 'stage_kind' when 'lost' then 'lost' when 'reserve' then 'reserved' when 'won' then 'sold' when 'new' then 'new' else 'contacted' end end;
  if st = 'lost' and l.kind = 'request' then st := l.stage::text; end if;
  moved := st <> l.stage::text;
  perform set_config('valunivo.remote', '1', true);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  if moved then
    update public.leads set stage = st::public.lead_stage,
      lost_reason = case when st = 'lost' then left(coalesce(nullif(d ->> 'reason', ''), nullif(d ->> 'comment', ''), 'اتلغى في فاليو نيفو'), 300) else lost_reason end,
      visit_at = case when st = 'visit_scheduled' then coalesce(nx, visit_at) else visit_at end
    where id = l.id;
  end if;
  line := concat_ws(' — ', 'فاليو نيفو' || coalesce(' · ' || nullif(d ->> 'by', ''), ''), nullif(d ->> 'stage_name', ''), nullif(d ->> 'reason', ''), nullif(d ->> 'comment', ''),
    'الميعاد ' || to_char(nx at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'مع ' || nullif(d ->> 'sales', ''));
  insert into public.lead_activities (lead_id, actor_id, kind, summary, created_at) values (l.id, null, 'note', left(line, 1000), coalesce(nullif(_c ->> 'at', '')::timestamptz, now()));
  perform set_config('request.jwt.claims', coalesce(claims, ''), true);
  if moved and not coalesce((d ->> 'first')::boolean, false) then
    insert into public.notifications (user_id, type, title, message, related_id, related_url)
    select distinct ur.user_id, 'admin', 'تحديث على ليد: ' || l.name, left(line, 300), l.id, '/leads/' || l.id from public.user_roles ur where ur.role::text = 'admin';
  end if;
  return 'ok: lead ' || st;
end $f$;

-- what an item is here now, in the words of a change
create or replace function public.valunivo_describe(_id uuid, out label text, out before jsonb)
language plpgsql stable security definer set search_path to 'public' as $f$
begin
  select p.name || ' — وحدة ' || coalesce(nullif(u.code, ''), u.unit_no::text), jsonb_build_object('state', u.status, 'price', u.price, 'area_m2', u.size, 'floor', u.floor, 'unit_type', u.unit_type, 'unit_no', u.code)
    into label, before from public.project_units u join public.projects p on p.id = u.project_id where u.id = _id;
  if found then return; end if;
  select c.name || ' — وحدة ' || coalesce(nullif(u.code, ''), u.unit_no::text), jsonb_build_object('state', u.status, 'price', u.price, 'area_m2', u.size, 'floor', u.floor, 'unit_type', u.unit_type, 'unit_no', u.code)
    into label, before from public.compound_units u join public.compounds c on c.id = u.compound_id where u.id = _id;
  if found then return; end if;
  select 'VA-' || p.listing_no || ' ' || p.title, jsonb_build_object('state', p.availability, 'price', p.price, 'area_m2', p.size, 'floor', p.floor, 'unit_type', p.type, 'unit_no', p.unit_no, 'title', p.title, 'description', p.description)
    into label, before from public.properties p where p.id = _id;
  if found then return; end if;
  select x.name, jsonb_build_object('name', x.name, 'description', x.description) into label, before from
    (select id, name, description from public.projects union all select id, name, description from public.compounds union all select id, name, description from public.malls) x where x.id = _id;
end $f$;

-- a change waits for the administration; another one of the same item by the same company joins it
create or replace function public.valunivo_hold(_c jsonb, _conn integer) returns text
language plpgsql security definer set search_path to 'public' as $f$
declare _ref text := coalesce(_c ->> 'ref', ''); w public.valunivo_pending; d record; ch jsonb := _c - 'at' - 'id'; is_new boolean := _c ->> 'kind' = 'new_unit'; who text; sid bigint;
begin
  if _ref !~* '^valueaqar:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return 'skip: not a Value Aqar item'; end if;
  select * into d from public.valunivo_describe(substring(_ref from 11)::uuid);
  if d.label is null then return 'skip: not found'; end if;
  if not is_new then select * into w from public.valunivo_pending p where p.ref = _ref and p.conn = _conn and p.status = 'waiting' and p.change ->> 'kind' <> 'new_unit' for update; end if;
  if w.id is not null then
    ch := w.change || jsonb_strip_nulls(ch) || jsonb_build_object('data', coalesce(w.change -> 'data', '{}'::jsonb) || coalesce(ch -> 'data', '{}'::jsonb));
  end if;
  -- back to what it is here: nothing to decide
  if not is_new and coalesce(ch ->> 'state', d.before ->> 'state', '') = coalesce(d.before ->> 'state', '')
    and not exists (select 1 from jsonb_each_text(coalesce(ch -> 'data', '{}'::jsonb)) x
      where case when x.key in ('price', 'area_m2') and x.value ~ '^[0-9.]+$' then x.value::numeric is distinct from (d.before ->> x.key)::numeric else x.value is distinct from d.before ->> x.key end) then
    if w.id is not null then update public.valunivo_pending set status = 'dropped', change = ch, decided_at = now() where id = w.id; end if;
    return 'ok: nothing to decide';
  end if;
  if w.id is not null then update public.valunivo_pending set change = ch, before = d.before where id = w.id; return 'ok: joined the waiting one'; end if;
  insert into public.valunivo_pending (conn, ref, change, label, before) values (_conn, _ref, ch, left(d.label, 200), case when is_new then '{}'::jsonb else d.before end);
  select b.name into who from public.valunivo_config c join public.brokers b on b.id = c.company_id where c.id = _conn;
  insert into public.notifications (user_id, type, title, message, related_url)
  select distinct ur.user_id, 'admin', 'تعديل مستني موافقتك: ' || left(d.label, 120), 'من ' || coalesce(who, 'فاليو نيفو') || ' — وافق أو ارفض من فاليو نيفو ← الربط ← فاليو عقار', '/admin?tab=valunivo'
    from public.user_roles ur where ur.role::text = 'admin';
  sid := public.valunivo_post('catalog', null, 'موافقة', jsonb_build_object('type', 'INSERT', 'table', 'valunivo_approval', 'record', jsonb_build_object('event', 'waiting', 'label', d.label, 'company', who)), null, 1);
  update public.valunivo_sends set alerted = true where id = sid;
  return 'ok: waiting for approval';
end $f$;

-- known functions that get a few words each, wherever the rest of them stands today
create or replace function pg_temp.swap(_d text, _from text, _to text, _fn text) returns text language plpgsql as $f$
begin
  if (length(_d) - length(replace(_d, _from, ''))) / length(_from) <> 1 then raise exception '% is not the known one', _fn; end if;
  return replace(_d, _from, _to);
end $f$;
do $do$
declare d text;
begin
  -- a property says which member posted it
  d := pg_get_functiondef('public.valunivo_item(text,uuid)'::regprocedure);
  if d not like '%member_id%' then
    d := pg_temp.swap(d, '''broker_id'', p.broker_id,', '''broker_id'', p.broker_id, ''member_id'', cm.id, ''member_name'', cm.name,', 'valunivo_item');
    d := pg_temp.swap(d, 'left join public.leads ol on ol.id = p.owner_lead_id', 'left join public.leads ol on ol.id = p.owner_lead_id left join public.company_members cm on cm.id = p.member_id and cm.is_active', 'valunivo_item');
    execute d;
  end if;

  -- a request says which member wrote it
  d := pg_get_functiondef('public.valunivo_lead_payload(public.leads)'::regprocedure);
  if d not like '%valunivo_writer%' then
    execute pg_temp.swap(d, '''wanted_request'', l.wanted_lead_id', '''member_id'', case when l.kind = ''request'' then (public.valunivo_writer(l.created_by)).member end, ''wanted_request'', l.wanted_lead_id', 'valunivo_lead_payload');
  end if;

  d := pg_get_functiondef('public.leads_request_to_valunivo()'::regprocedure);
  if d not like '%valunivo_lead_conn%' then
    execute pg_temp.swap(d, '''contracted'', ''sold'', ''lost''))));', '''contracted'', ''sold'', ''lost''))), null, public.valunivo_lead_conn(r));', 'leads_request_to_valunivo');
  end if;

  -- the customer hears nothing of a stage that came from a VALUNIVO
  d := pg_get_functiondef('public.notify_customer_stage()'::regprocedure);
  if d not like '%valunivo.remote%' then
    execute pg_temp.swap(d, 'if new.customer_id is null or', 'if coalesce(current_setting(''valunivo.remote'', true), '''') = ''1'' or new.customer_id is null or', 'notify_customer_stage');
  end if;

  -- the administration's page counts what the main one has, as before
  d := pg_get_functiondef('public.valunivo_status()'::regprocedure);
  if d not like '%valunivo_catalog where conn = 1%' then execute replace(d, 'public.valunivo_catalog where', 'public.valunivo_catalog where conn = 1 and'); end if;

  -- an offer on a request made in a VALUNIVO goes to that one
  d := pg_get_functiondef('public.submit_wanted_offer(uuid,text,text,text)'::regprocedure);
  if d not like '%va.wanted_conn%' then
    d := pg_temp.swap(d, 'select ''VA-'' || (900000 + w.ref_no) into code from public.valunivo_wanted w where w.id = _request;',
      'select ''VA-'' || (900000 + w.ref_no), set_config(''va.wanted_conn'', w.conn::text, true) into code from public.valunivo_wanted w where w.id = _request;', 'submit_wanted_offer');
    d := regexp_replace(d, 'from public\.valunivo_wanted w where w\.id = _request;(\s+)perform set_config\(''va\.wanted'', '''', true\);',
      'from public.valunivo_wanted w where w.id = _request;\1perform set_config(''va.wanted'', '''', true); perform set_config(''va.wanted_conn'', '''', true);');
    if d not like '%set_config(''va.wanted_conn'', '''', true)%' then raise exception 'submit_wanted_offer is not the known one'; end if;
    execute d;
  end if;
end $do$;

-- ---------------------------------------------------------------- linking, asked by a VALUNIVO's server
-- a code to the account's own notifications. At most 3 in 15 minutes for one account.
create or replace function public.valunivo_send_code(_account uuid, _conn integer, _url text, _title text, _message text) returns void
language plpgsql security definer set search_path to 'public' as $f$
declare b public.brokers; code text := lpad((('x' || substr(md5(gen_random_uuid()::text || gen_random_uuid()::text), 1, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
begin
  select * into b from public.brokers where id = _account for update;
  if b.user_id is null then raise exception 'الحساب ده ملوش دخول على فاليو عقار، كلّم إدارة فاليو عقار' using errcode = 'P0001'; end if;
  if (select count(*) from public.valunivo_codes where account_id = _account and created_at > now() - interval '15 minutes') >= 3 then
    raise exception 'اتبعت أكتر من كود — جرّب بعد ربع ساعة' using errcode = 'P0001';
  end if;
  insert into public.valunivo_codes (account_id, conn, url, code_hash) values (_account, _conn, _url, encode(sha256(convert_to(_account || ':' || code, 'UTF8')), 'hex'));
  insert into public.notifications (user_id, type, title, message, related_url) values (b.user_id, 'verification', _title, replace(_message, '{code}', code), '/dashboard');
  delete from public.valunivo_codes where created_at < now() - interval '30 days';
end $f$;

-- true when it is the code last sent for this (it is used up); a wrong one is counted, which is why it answers and does not raise
create or replace function public.valunivo_take_code(_account uuid, _conn integer, _url text, _code text) returns boolean
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_codes;
begin
  select * into c from public.valunivo_codes where account_id = _account and conn is not distinct from _conn and url is not distinct from _url order by id desc limit 1 for update;
  if c.id is null or c.used_at is not null or c.tries >= 5 or c.created_at < now() - interval '10 minutes' then return false; end if;
  if c.code_hash <> encode(sha256(convert_to(_account || ':' || regexp_replace(coalesce(_code, ''), '\D', '', 'g'), 'UTF8')), 'hex') then
    update public.valunivo_codes set tries = tries + 1 where id = c.id;
    return false;
  end if;
  update public.valunivo_codes set used_at = now() where id = c.id;
  return true;
end $f$;

create or replace function public.valunivo_company(_phone text) returns public.brokers
language plpgsql stable security definer set search_path to 'public' as $f$
declare b public.brokers;
begin
  select * into b from public.brokers where public.normalize_phone(phone) = public.normalize_phone(_phone) and deleted_at is null and is_active
    order by (account_type in ('office', 'developer')) desc limit 1;
  if b.id is null then raise exception 'مفيش حساب شغال بالرقم ده على فاليو عقار' using errcode = 'P0001'; end if;
  if b.account_type not in ('office', 'developer') then raise exception 'الرقم ده مش حساب شركة على فاليو عقار' using errcode = 'P0001'; end if;
  return b;
end $f$;

create or replace function public.valunivo_connect_start(_phone text, _url text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare b public.brokers := public.valunivo_company(_phone);
begin
  if _url !~ '^https://[a-z0-9.-]+\.[a-z]{2,}/[^[:space:]]+$' or length(_url) > 300 then raise exception 'العنوان مش مظبوط' using errcode = 'P0001'; end if;
  perform public.valunivo_send_code(b.id, null, _url, 'كود ربط فاليو نيفو',
    'كود ربط حسابك بفاليو نيفو (' || split_part(_url, '/', 3) || ') هو {code} — شغال 10 دقايق. لو مش انت اللي طالبه متدّيهوش لحد.');
  return jsonb_build_object('company', b.name);
end $f$;

create or replace function public.valunivo_connect_finish(_phone text, _code text, _url text, _key text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare b public.brokers := public.valunivo_company(_phone); cn integer;
begin
  if length(coalesce(_key, '')) not between 32 and 200 then raise exception 'المفتاح مش مظبوط' using errcode = 'P0001'; end if;
  if not public.valunivo_take_code(b.id, null, _url, _code) then return jsonb_build_object('ok', false); end if;
  lock table public.valunivo_config in share row exclusive mode;
  if exists (select 1 from public.valunivo_config c where c.url = _url and c.company_id is distinct from b.id) then
    raise exception 'فاليو نيفو ده مربوط بحساب شركة تانية' using errcode = 'P0001';
  end if;
  update public.valunivo_config set active = true, key = _key, pull_after = case when url = _url then pull_after else 0 end, url = _url, pull_error = null, updated_at = now()
    where company_id = b.id returning id into cn;
  if cn is null then
    insert into public.valunivo_config (id, active, url, key, company_id) values ((select max(id) + 1 from public.valunivo_config), true, _url, _key, b.id) returning id into cn;
  end if;
  delete from public.valunivo_people where account_id = b.id;
  perform public.valunivo_catalog_fill(null);
  return jsonb_build_object('ok', true, 'company', b.name, 'id', b.id);
end $f$;

-- the connection a key opens (the key itself is the VALUNIVO's proof)
create or replace function public.valunivo_by_key(_key text) returns public.valunivo_config
language plpgsql stable security definer set search_path to 'public' as $f$
declare c public.valunivo_config;
begin
  select * into c from public.valunivo_config where key = _key and active and length(_key) >= 32;
  if c.id is null then raise exception 'الربط مش شغال — اربط حساب الشركة تاني' using errcode = 'P0001'; end if;
  return c;
end $f$;

-- the company's team here: its members, and the salesmen with accounts of their own who agreed
create or replace function public.valunivo_team(_key text) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key);
begin
  return jsonb_build_object('company', (select jsonb_build_object('id', b.id, 'name', b.name) from public.brokers b where b.id = c.company_id),
    'people', coalesce((select jsonb_agg(x order by x.kind desc, x.name) from (
      select m.id, m.name, public.normalize_phone(m.phone) as phone, 'member' as kind, m.role,
        (select count(*) from public.properties p where p.member_id = m.id) as properties
      from public.company_members m where m.company_id = c.company_id and m.is_active
      union all
      select b.id, b.name, public.normalize_phone(b.phone), 'account', 'sales', (select count(*) from public.properties p where p.broker_id = b.id)
      from public.valunivo_people v join public.brokers b on b.id = v.account_id where v.conn = c.id and b.deleted_at is null) x), '[]'::jsonb));
end $f$;

create or replace function public.valunivo_person(_phone text) returns public.brokers
language plpgsql stable security definer set search_path to 'public' as $f$
declare b public.brokers;
begin
  select * into b from public.brokers where public.normalize_phone(phone) = public.normalize_phone(_phone) and deleted_at is null and is_active limit 1;
  if b.id is null then raise exception 'مفيش حساب سيلز بالرقم ده على فاليو عقار — ضيفه في فريق الشركة هناك الأول' using errcode = 'P0001'; end if;
  if b.account_type <> 'individual' then raise exception 'الرقم ده مش حساب سيلز على فاليو عقار' using errcode = 'P0001'; end if;
  return b;
end $f$;

create or replace function public.valunivo_person_start(_key text, _phone text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key); b public.brokers := public.valunivo_person(_phone);
begin
  perform public.valunivo_send_code(b.id, c.id, null, 'كود ربطك بشركة على فاليو نيفو',
    'شركة «' || coalesce((select name from public.brokers where id = c.company_id), '') || '» عايزة تربط حسابك بفريقها على فاليو نيفو: إعلاناتك وليدزها هتوصل للشركة. لو موافق ادّيهم الكود {code} — شغال 10 دقايق.');
  return jsonb_build_object('name', b.name);
end $f$;

create or replace function public.valunivo_person_finish(_key text, _phone text, _code text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key); b public.brokers := public.valunivo_person(_phone);
begin
  if not public.valunivo_take_code(b.id, c.id, null, _code) then return jsonb_build_object('ok', false); end if;
  insert into public.valunivo_people (account_id, conn) values (b.id, c.id) on conflict (account_id) do update set conn = excluded.conn, linked_at = now();
  return jsonb_build_object('ok', true, 'id', b.id, 'name', b.name);
end $f$;

create or replace function public.valunivo_person_unlink(_key text, _account uuid) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key);
begin
  delete from public.valunivo_people where account_id = _account and conn = c.id;
  return jsonb_build_object('ok', true);
end $f$;

-- what waits, and the last ones decided: for the main company's VALUNIVO only
create or replace function public.valunivo_approvals(_key text) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key);
begin
  if c.id <> 1 then return jsonb_build_object('admin', false, 'items', '[]'::jsonb); end if;
  return jsonb_build_object('admin', true, 'items', coalesce((select jsonb_agg(x order by (x.status = 'waiting') desc, x.id desc) from (
    (select p.id, p.ref, p.label, p.change ->> 'kind' as kind, p.change ->> 'state' as state, coalesce(p.change -> 'data', '{}'::jsonb) - 'valunivo_id' as data, p.before, p.status, p.created_at, p.decided_at, p.decided_by,
      (select b.name from public.valunivo_config f join public.brokers b on b.id = f.company_id where f.id = p.conn) as company
     from public.valunivo_pending p where p.status = 'waiting' order by p.id desc limit 200)
    union all
    (select p.id, p.ref, p.label, p.change ->> 'kind', p.change ->> 'state', coalesce(p.change -> 'data', '{}'::jsonb) - 'valunivo_id', p.before, p.status, p.created_at, p.decided_at, p.decided_by,
      (select b.name from public.valunivo_config f join public.brokers b on b.id = f.company_id where f.id = p.conn)
     from public.valunivo_pending p where p.status in ('approved', 'rejected') order by p.decided_at desc limit 30)) x), '[]'::jsonb));
end $f$;

create or replace function public.valunivo_decide(_key text, _id bigint, _ok boolean, _by text) returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare c public.valunivo_config := public.valunivo_by_key(_key); p public.valunivo_pending; res text; sid bigint;
begin
  if c.id <> 1 then raise exception 'الموافقة لإدارة فاليو عقار بس' using errcode = 'P0001'; end if;
  select * into p from public.valunivo_pending where id = _id for update;
  if p.id is null or p.status <> 'waiting' then raise exception 'التعديل ده اتقرر فيه قبل كده' using errcode = 'P0001'; end if;
  if _ok then
    begin res := public.valunivo_apply(p.change); exception when others then
      perform public.log_app_error('server', left('valunivo_decide: ' || sqlerrm, 500), '', 'valunivo', '');
      raise exception 'التعديل ماتنفذش: %', left(sqlerrm, 150) using errcode = 'P0001';
    end;
    if res not like 'ok%' then raise exception 'العقار ده مابقاش موجود على فاليو عقار' using errcode = 'P0001'; end if;
  end if;
  update public.valunivo_pending set status = case when _ok then 'approved' else 'rejected' end, result = res, decided_at = now(), decided_by = left(_by, 120) where id = _id;
  sid := public.valunivo_post('catalog', null, 'قرار', jsonb_build_object('type', 'INSERT', 'table', 'valunivo_approval', 'record',
    jsonb_build_object('event', case when _ok then 'approved' else 'rejected' end, 'label', p.label)), null, p.conn);
  update public.valunivo_sends set alerted = true where id = sid;
  return jsonb_build_object('ok', true);
end $f$;

-- only the eight a VALUNIVO's server calls are open; each asks for a code or a key
do $do$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('valunivo_conn_of',
      'valunivo_writer', 'valunivo_lead_conn', 'valunivo_post', 'valunivo_catalog_run', 'valunivo_pull_run', 'valunivo_apply_lead', 'valunivo_apply_request', 'valunivo_hold', 'valunivo_describe', 'valunivo_send_code',
      'valunivo_take_code', 'valunivo_company', 'valunivo_by_key', 'valunivo_person') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('valunivo_connect_start', 'valunivo_connect_finish',
      'valunivo_team', 'valunivo_person_start', 'valunivo_person_finish', 'valunivo_person_unlink', 'valunivo_approvals', 'valunivo_decide') loop
    execute format('revoke all on function %s from public, authenticated', f);
    execute format('grant execute on function %s to anon', f);
  end loop;
end $do$;

-- every account from now on: all is looked at again, and only what is new or changed is sent; and the leads already sent: their VALUNIVO learns their number
-- here, so what is done with them from now on shows on them
select set_config('valunivo.all', '1', true);
update public.brokers set valunivo_sync = true where deleted_at is null and not valunivo_sync;
select public.valunivo_catalog_fill(null);
select public.valunivo_post('lead', l.id, l.name, jsonb_build_object('type', 'UPDATE', 'table', 'leads', 'schema', 'public', 'record',
    jsonb_build_object('id', l.id, 'phone', l.phone, 'kind', 'known')), null, public.valunivo_lead_conn(l))
  from public.leads l where l.valunivo_sync and l.via_broker_id is null;

commit;
