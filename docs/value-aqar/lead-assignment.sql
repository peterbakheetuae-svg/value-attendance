-- Value Aqar's side of «who has each lead» (owner, 2027-01-02). Run on VALUE AQAR's database, BEFORE VALUNIVO's migration 151.
-- VALUNIVO now sends { event: 'assigned' | 'unassigned', sales, sales_phone, sales_ref, phone, by } with no stage. The live
-- valunivo_apply_lead (company-links.sql) reads a change without a stage as «contacted» and would move the lead. With this the
-- stage stays, and who has the lead is written in its history. Giving it to the salesman's account here is not done by this file.
-- Safe to re-run. Stops with an error, changing nothing, if the function is not the known one.
do $do$
declare d text := pg_get_functiondef('public.valunivo_apply_lead(jsonb,integer)'::regprocedure); a text := 'moved := st <> l.stage::text;';
begin
  if d like '%''event''%' then return; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'valunivo_apply_lead is not the known one'; end if;
  execute replace(d, a, 'if d ? ''event'' and d ->> ''stage'' is null then' || chr(10)
    || '    st := l.stage::text;' || chr(10)
    || '    if d ->> ''event'' = ''unassigned'' then d := d || jsonb_build_object(''comment'', ''بقى من غير سيلز''); end if;' || chr(10)
    || '  end if;' || chr(10) || '  ' || a);
end $do$;
