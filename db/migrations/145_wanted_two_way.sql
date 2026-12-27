-- 145 — «مطلوب» both ways with Value Aqar (owner, 2026-12-27): a request written, changed or closed here shows on its
--   «المطلوب» page — the property only, never the client's name, phone or notes.
--   * lead_requests.public_id: what Value Aqar calls a request made here; sent: what it was last told (a sweep tells the rest).
--   * partner_changes: a new kind, «request».
-- Four databases: additive (partner_changes' check only widens). Safe to re-run.
-- Rollback: ALTER TABLE lead_requests DROP COLUMN IF EXISTS public_id, DROP COLUMN IF EXISTS sent; (delete the kind = 'request' rows first)
--   ALTER TABLE partner_changes DROP CONSTRAINT partner_changes_kind_check, ADD CONSTRAINT partner_changes_kind_check CHECK (kind IN ('unit', 'listing', 'project', 'new_unit'));
ALTER TABLE lead_requests
  ADD COLUMN IF NOT EXISTS public_id uuid NOT NULL DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS sent      text;
DO $$ BEGIN
  IF to_regclass('public.partner_changes') IS NOT NULL THEN
    ALTER TABLE partner_changes DROP CONSTRAINT IF EXISTS partner_changes_kind_check;
    ALTER TABLE partner_changes ADD CONSTRAINT partner_changes_kind_check CHECK (kind IN ('unit', 'listing', 'project', 'new_unit', 'request'));
  END IF;
END $$;
