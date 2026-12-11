-- 117 — owner request 2026-12-11: a project can be archived («أرشفة» — the owner's choice for «حذف»): it leaves every list
-- and picker and stays in the records (its history, its reports), and can be restored. A project merged into another one
-- (e.g. a Value Aqar project into the same project typed by hand) is archived the same way. A project with reservations
-- or money on it is never archived (checked by the API).
-- Only widens the status check of 026 ('active','paused','closed') with 'archived'; no row is changed. Safe to re-run.
-- PostgreSQL 16 and 18.
-- Rollback (only while no project is archived):
--   ALTER TABLE commission_projects DROP CONSTRAINT commission_projects_status_check,
--     ADD CONSTRAINT commission_projects_status_check CHECK (status IN ('active','paused','closed'));

DO $$
DECLARE c text;
BEGIN
  -- 026's unnamed check on status (whatever name PostgreSQL gave it)
  FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'commission_projects'::regclass AND contype = 'c'
             AND pg_get_constraintdef(oid) LIKE '%status%' AND pg_get_constraintdef(oid) LIKE '%paused%'
  LOOP
    EXECUTE format('ALTER TABLE commission_projects DROP CONSTRAINT %I', c);
  END LOOP;
  ALTER TABLE commission_projects ADD CONSTRAINT commission_projects_status_check
    CHECK (status IN ('active', 'paused', 'closed', 'archived'));
END $$;
