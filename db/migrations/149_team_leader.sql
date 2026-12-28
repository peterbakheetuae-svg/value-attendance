-- 149 — «تيم ليدر» (owner, 2026-12-28): a salesperson who also SEES the leads of his team (never moves or edits them).
--   • position team_leader (follows «سيلز»: all of a salesperson's permissions) + the permission leads.team_view
--   • employees.team_leader_id: the team leader a salesperson belongs to
--   • employees.extra_general_managers: the general managers after the first one (general_manager_id)
--   • his commission: a % of the salesperson's, written on each channel and project (empty / 0 until someone writes it).
--     It comes off the office's share; frozen on the unit when it is reserved, as the other shares.
-- Four databases: the columns are additive. roles / permissions / role_permissions belong to core; in the other three they
-- are read-only copies (split_replica_guard), so that part does nothing there and core's capture sends them the rows.
-- An existing reservation, request or commission keeps every number (leader 0). Safe to re-run.
-- Rollback (once nobody is in the position): UPDATE roles SET active = false WHERE key = 'team_leader'; the columns may stay.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.roles'::regclass AND tgname = 'split_replica_guard') THEN RETURN; END IF;
  UPDATE roles SET name_ar = 'تيم ليدر (قديم)' WHERE name_ar = 'تيم ليدر' AND NOT builtin AND key <> 'team_leader';
  INSERT INTO permissions (key, description) VALUES ('leads.team_view', 'See the leads of his team (view only)') ON CONFLICT (key) DO NOTHING;
  IF NOT EXISTS (SELECT 1 FROM roles WHERE key = 'team_leader') THEN
    INSERT INTO roles (key, name_ar, name_en, rank, base_key, builtin, description)
    VALUES ('team_leader', 'تيم ليدر', 'Team leader', 11, 'sales_employee', false, 'سيلز بيشوف ليدز فريقه في لوحة السيلز');
    INSERT INTO role_permissions (role_key, perm_key)
      SELECT 'team_leader', perm_key FROM role_permissions WHERE role_key = 'sales_employee' ON CONFLICT DO NOTHING;
    INSERT INTO role_permissions (role_key, perm_key) VALUES ('team_leader', 'leads.team_view') ON CONFLICT DO NOTHING;
  END IF;
  INSERT INTO role_permissions (role_key, perm_key) VALUES ('owner', 'leads.team_view') ON CONFLICT DO NOTHING;
END $$;

ALTER TABLE employees
  ADD COLUMN IF NOT EXISTS team_leader_id         uuid,
  ADD COLUMN IF NOT EXISTS extra_general_managers uuid[] NOT NULL DEFAULT '{}';

ALTER TABLE lead_channels       ADD COLUMN IF NOT EXISTS leader_of_sales numeric(7,4) CHECK (leader_of_sales BETWEEN 0 AND 100);
ALTER TABLE commission_projects ADD COLUMN IF NOT EXISTS leader_of_sales numeric(7,4) NOT NULL DEFAULT 0 CHECK (leader_of_sales BETWEEN 0 AND 100);
ALTER TABLE ex_units
  ADD COLUMN IF NOT EXISTS leader_pct       numeric(7,4) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS leader_pct_first numeric(7,4),
  ADD COLUMN IF NOT EXISTS leader_pct_next  numeric(7,4);
ALTER TABLE commission_requests
  ADD COLUMN IF NOT EXISTS team_leader_id uuid,
  ADD COLUMN IF NOT EXISTS leader_pct     numeric(7,4)  NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS leader_amount  numeric(14,2) NOT NULL DEFAULT 0;

-- the split still adds up to the total, now with the team leader's part; and he may hold a payroll commission
DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT conrelid::regclass AS t, conname FROM pg_constraint
            WHERE contype = 'c' AND conname NOT IN ('commission_requests_split', 'commission_entitlements_role')
              AND ((conrelid = 'public.commission_requests'::regclass AND pg_get_constraintdef(oid) ~ 'sales_pct.*manager_pct.*company_pct.*total_pct')
                OR (conrelid = 'public.commission_entitlements'::regclass AND pg_get_constraintdef(oid) ~ 'role'))
  LOOP EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', c.t, c.conname); END LOOP;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commission_requests_split') THEN
    ALTER TABLE commission_requests ADD CONSTRAINT commission_requests_split CHECK (sales_pct + manager_pct + leader_pct + company_pct = total_pct);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commission_entitlements_role') THEN
    ALTER TABLE commission_entitlements ADD CONSTRAINT commission_entitlements_role CHECK (role IN ('sales', 'manager', 'leader'));
  END IF;
END $$;

-- 026's guard, with the team leader's fields frozen too
CREATE OR REPLACE FUNCTION commission_requests_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'commission requests are never deleted'; END IF;
  IF OLD.status IN ('approved','rejected','voided') THEN
    IF NOT (OLD.status = 'approved' AND NEW.status = 'voided') THEN
      RAISE EXCEPTION 'a decided commission request cannot be changed';
    END IF;
    IF (NEW.project_id, NEW.employee_id, NEW.sales_manager_id, NEW.unit_no, NEW.price_per_m2, NEW.area_m2, NEW.unit_value,
        NEW.total_pct, NEW.sales_pct, NEW.manager_pct, NEW.company_pct, NEW.sales_amount, NEW.manager_amount,
        NEW.company_amount, NEW.period, NEW.decided_by, NEW.decided_at, NEW.created_at, NEW.team_leader_id, NEW.leader_pct, NEW.leader_amount)
       IS DISTINCT FROM
       (OLD.project_id, OLD.employee_id, OLD.sales_manager_id, OLD.unit_no, OLD.price_per_m2, OLD.area_m2, OLD.unit_value,
        OLD.total_pct, OLD.sales_pct, OLD.manager_pct, OLD.company_pct, OLD.sales_amount, OLD.manager_amount,
        OLD.company_amount, OLD.period, OLD.decided_by, OLD.decided_at, OLD.created_at, OLD.team_leader_id, OLD.leader_pct, OLD.leader_amount) THEN
      RAISE EXCEPTION 'approved commission values are immutable';
    END IF;
  END IF;
  RETURN NEW;
END $$;
