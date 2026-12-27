-- 144 — «مطلوب» (owner, 2026-12-27): the client's request (056, one per lead) is also a card of the projects page.
--   What he wants it for (buy / rent / summer), where, whether it is still wanted, and where it came from: the lead's page,
--   the «مطلوب» tab, or Value Aqar (external_ref: its request there).
-- Four databases: additive (defaults only), no data written by hand. Safe to re-run.
-- Rollback: DROP INDEX IF EXISTS lead_requests_external; ALTER TABLE lead_requests DROP COLUMN IF EXISTS purpose, DROP COLUMN IF EXISTS place,
--   DROP COLUMN IF EXISTS closed_at, DROP COLUMN IF EXISTS source, DROP COLUMN IF EXISTS external_ref, DROP COLUMN IF EXISTS created_at;
ALTER TABLE lead_requests
  ADD COLUMN IF NOT EXISTS purpose      text NOT NULL DEFAULT 'buy' CHECK (purpose IN ('buy', 'rent', 'summer')),
  ADD COLUMN IF NOT EXISTS place        text NOT NULL DEFAULT '' CHECK (length(place) <= 120),
  ADD COLUMN IF NOT EXISTS closed_at    timestamptz,
  ADD COLUMN IF NOT EXISTS source       text NOT NULL DEFAULT 'lead' CHECK (source IN ('lead', 'tab', 'valueaqar')),
  ADD COLUMN IF NOT EXISTS external_ref text,
  ADD COLUMN IF NOT EXISTS created_at   timestamptz NOT NULL DEFAULT now();
CREATE UNIQUE INDEX IF NOT EXISTS lead_requests_external ON lead_requests (external_ref) WHERE external_ref IS NOT NULL;
