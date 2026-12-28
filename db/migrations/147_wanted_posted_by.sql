-- 147 — a request a salesman wrote on Value Aqar is in his own name (owner, 2026-12-28), whoever the lead of the number he
--   wrote it with is assigned to. NULL: a client's request (it shows the lead's salesman, as before).
-- Four databases: additive (lead_requests is crm's; the salesman is not a foreign key, his row is a copy there). Safe to re-run.
-- Rollback: ALTER TABLE lead_requests DROP COLUMN IF EXISTS posted_by;
ALTER TABLE lead_requests ADD COLUMN IF NOT EXISTS posted_by uuid;
