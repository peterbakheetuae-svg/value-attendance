-- 118 — owner 2026-12-11: a project merged into another one is not «مؤرشف»: it is gone from every list, «المؤرشفة»
-- included (that list holds only the projects the owner archived, «حذف»), and it is never restored nor merged again
-- (it had been: a merged project brought back from «المؤرشفة» and merged a second time got «(اتدمج في …)» twice).
-- Widens the status check of 117 with 'merged'; the projects already merged (an 'exclusive.project.merge' in the audit
-- log, still 'archived') become 'merged', their name keeping one «(اتدمج في …)». Safe to re-run. PostgreSQL 16 and 18.
-- Rollback: UPDATE commission_projects SET status = 'archived' WHERE status = 'merged';
--   then the check of 117 (status IN ('active','paused','closed','archived')).

DO $$
DECLARE c text;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'commission_projects'::regclass AND contype = 'c'
             AND pg_get_constraintdef(oid) LIKE '%status%' AND pg_get_constraintdef(oid) LIKE '%paused%'
  LOOP
    EXECUTE format('ALTER TABLE commission_projects DROP CONSTRAINT %I', c);
  END LOOP;
  ALTER TABLE commission_projects ADD CONSTRAINT commission_projects_status_check
    CHECK (status IN ('active', 'paused', 'closed', 'archived', 'merged'));
END $$;

UPDATE commission_projects p
   SET status = 'merged',
       name = left(regexp_replace(p.name, '( \(اتدمج في [^()]*\))( \(اتدمج في [^()]*\))+$', '\1'), 120)
 WHERE p.status = 'archived'
   AND EXISTS (SELECT 1 FROM audit_log a WHERE a.action = 'exclusive.project.merge' AND a.entity_id = p.id::text);
