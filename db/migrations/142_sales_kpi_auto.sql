-- 142 — the sales KPIs worked out by themselves (owner, in chat, 2026-12-25: «اربطها»)
--   closed deals, qualified leads, meetings, calls, follow-ups, attendance and punctuality get their calculators
--   (marketing.ts KPI_CALCULATORS), approved by the owner. A KPI already mapped by somebody is left as it is; a value a
--   person entered is never overwritten; weights, targets and past months do not change.
--   Offers, follow-up quality and the manager's rating stay entered by hand.
-- Four databases: the KPIs belong to core and are written only there. A no-op without the sales sets (tests, a fresh
-- install). Safe to re-run.
-- Rollback: UPDATE kpi_definitions SET calc_source = NULL, calc_approved_at = NULL, calc_approved_by = NULL
--   WHERE key IN ('closed_deals','qualified_leads','meetings','calls','follow_ups','attendance_commit','punctuality');
DO $$
DECLARE dom text; n int;
BEGIN
  IF to_regclass('public.split_identity') IS NOT NULL THEN EXECUTE 'SELECT domain FROM split_identity LIMIT 1' INTO dom; END IF;
  IF dom IS NOT NULL AND dom <> 'core' THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM kpi_sets WHERE active AND scope_type = 'position' AND position_key IN ('sales_manager', 'sales_employee')) THEN
    RETURN;
  END IF;

  UPDATE kpi_definitions d SET calc_source = c.src, calc_approved_at = now(),
         calc_approved_by = (SELECT id FROM employees WHERE role_key = 'owner' AND status = 'active' ORDER BY created_at LIMIT 1)
    FROM (VALUES ('closed_deals', 'valid_closed_deals'), ('qualified_leads', 'qualified_leads'), ('meetings', 'meetings_attended'),
                 ('calls', 'lead_actions'), ('follow_ups', 'follow_up_actions'), ('attendance_commit', 'attendance_rate'),
                 ('punctuality', 'punctuality_rate')) AS c(key, src)
   WHERE d.key = c.key AND d.calc_source IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN; END IF;

  INSERT INTO audit_log (actor_id, action, entity, entity_id, before, after)
  VALUES (NULL, 'kpi.calc_approve', 'kpi_definition', NULL, NULL,
          jsonb_build_object('migration', '142_sales_kpi_auto', 'definitions', n, 'approved', 'owner in chat 2026-12-25'));
  -- worked out at the next beat (or when the KPI page is opened), not an hour later
  IF to_regclass('public.job_runs') IS NOT NULL THEN EXECUTE $q$UPDATE job_runs SET due_at = '-infinity' WHERE name = 'kpi'$q$; END IF;
END $$;
