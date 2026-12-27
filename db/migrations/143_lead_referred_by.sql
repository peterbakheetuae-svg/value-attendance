-- 143 — a lead that came by «ترشيح من عميل»: the client who recommended it (owner, 2026-12-27).
--   Asked for in the lead's form once that channel is chosen, and printed beside the channel on the introduction form.
-- Four databases: additive (one nullable column, no index), no data written, no existing row changes. Safe to re-run.
-- Rollback: ALTER TABLE leads DROP COLUMN IF EXISTS referred_by;
ALTER TABLE leads ADD COLUMN IF NOT EXISTS referred_by text;
