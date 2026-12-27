-- 146 — a client (or a salesman writing on Value Aqar with his own number) may have several requests (owner, 2026-12-27):
--   each one is its own row, wherever it was written.
-- Four databases: the primary key moves from the lead to the request itself; no data changes. Safe to re-run. Applied AFTER the code
--   that knows it (the old code needs the old key; until this runs a second request of one client is refused).
-- Rollback (only while no lead has two): DROP INDEX lead_requests_lead; ALTER TABLE lead_requests DROP CONSTRAINT lead_requests_pkey, ADD PRIMARY KEY (lead_id);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
              WHERE c.conrelid = 'public.lead_requests'::regclass AND c.contype = 'p' AND a.attname = 'lead_id') THEN
    ALTER TABLE lead_requests DROP CONSTRAINT lead_requests_pkey;
    ALTER TABLE lead_requests ALTER COLUMN lead_id SET NOT NULL;
    ALTER TABLE lead_requests ADD PRIMARY KEY (public_id);
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS lead_requests_lead ON lead_requests (lead_id);
