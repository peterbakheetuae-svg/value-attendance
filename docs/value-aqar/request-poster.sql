-- Value Aqar's side of «the poster's own» (owner, 2026-12-28). Run on VALUE AQAR's database, not VALUNIVO's.
-- What it sends VALUNIVO about a new lead gains two ids, nothing else changes: the account that wrote a request, and the
-- request an offer was made on. Safe to re-run. Stops with an error, changing nothing, if the function is not the known one.
do $do$
declare d text := pg_get_functiondef('public.valunivo_lead_payload(public.leads)'::regprocedure);
  a text := '''size_m2'', case when l.kind = ''request'' then l.size_m2 end)));';
begin
  if d like '%wanted_request%' then return; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'valunivo_lead_payload is not the known one'; end if;
  execute replace(d, a, '''size_m2'', case when l.kind = ''request'' then l.size_m2 end,' || chr(10)
    || '    ''broker_id'', case when l.kind = ''request'' and l.created_by is not null then (select b.id from public.brokers b where b.user_id = l.created_by and b.deleted_at is null limit 1) end,' || chr(10)
    || '    ''wanted_request'', l.wanted_lead_id)));');
end $do$;
