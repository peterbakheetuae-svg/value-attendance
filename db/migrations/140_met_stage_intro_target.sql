-- 140 — «تم الاجتماع» (owner, 2026-12-25)
--  * a new built-in stage between «اجتماع» and «متابعة بعد الاجتماع»: a lead gets there only by «تسجيل الحضور»
--    (lead_checkins), and leaves it for «متابعة بعد الاجتماع» when its «استمارة تعارف» is saved (lead_logs kind 'intro')
--  * the monthly targets get «استمارات تعارف»: the clients who had an introduction form in the month (lead_logs 'intro')
-- Four databases: the stage belongs to crm and is written only there. Additive, safe to re-run.
-- Rollback: UPDATE leads SET stage = 'after_meeting' WHERE stage = 'met'; UPDATE lead_actions SET stage = 'after_meeting'
--   WHERE stage = 'met'; DELETE FROM lead_stages WHERE key = 'met'; ALTER TABLE lead_targets DROP COLUMN IF EXISTS intros;
ALTER TABLE lead_logs DROP CONSTRAINT IF EXISTS lead_logs_kind_check;
ALTER TABLE lead_logs ADD CONSTRAINT lead_logs_kind_check
  CHECK (kind IN ('create','assign','edit','view','duplicate','referral','import','form','attachment','checkin','request','rating','bulk',
                  'call','whatsapp','stars','deal','intro'));

ALTER TABLE lead_targets ADD COLUMN IF NOT EXISTS intros int NOT NULL DEFAULT 0 CHECK (intros >= 0);

DO $$
DECLARE dom text;
BEGIN
  IF to_regclass('public.split_identity') IS NOT NULL THEN EXECUTE 'SELECT domain FROM split_identity LIMIT 1' INTO dom; END IF;

  IF dom IS NULL OR dom = 'crm' THEN
    INSERT INTO lead_stages (key, name_ar, kind, needs_date, color, sort, builtin)
    SELECT 'met', 'تم الاجتماع', 'action', false, '#2FB5A0',
           CASE WHEN a.sort > m.sort THEN (m.sort + a.sort) / 2 ELSE m.sort END, true
      FROM lead_stages m JOIN lead_stages a ON a.key = 'after_meeting' WHERE m.key = 'meeting'
    ON CONFLICT (key) DO NOTHING;
  END IF;
END $$;
