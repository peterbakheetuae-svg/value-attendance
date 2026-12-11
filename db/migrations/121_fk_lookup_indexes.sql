-- 121 — engineering remediation 2026-12-11: indexes for the foreign keys the API actually looks up by.
--
-- Chosen from the queries in api/src (not from the list of every unindexed foreign key — most of those are
-- «*_by» audit columns nobody searches by). Measured on a copy of the schema with 200k leads, 30k tasks,
-- 60k requests and 150k request actions (docs/audit/DATABASE-CHANGES.md):
--   request_actions(request_id)  the requests list's «approved by» subquery runs once per row of the page, and
--                                loadActions() reads one request's history          409 ms → 10.5 ms (50-row page)
--   tasks(lead_id)               merging a repeated lead (leads.ts: UPDATE tasks … WHERE lead_id) and the FK check
--                                when a lead is deleted (duplicate resolve)                       2.9 ms → 0.26 ms
--   leads(duplicate_of)          the self-referencing FK check on every lead delete (was a scan of all leads)
--                                                                         delete of one lead   41.7 ms → 2.7 ms
--   leads(campaign_id)           a campaign's / marketing company's leads, the Meta sync duplicate check
--                                                                                                 19.6 ms → 0.03 ms
-- Partial indexes where the column is mostly NULL (only rows that can match are indexed: smaller, cheaper writes).
--
-- Additive only: no table, column, row or constraint changes. The runner applies each migration in a transaction,
-- so CREATE INDEX (not CONCURRENTLY) briefly blocks writes to the table while it builds — under a second at the
-- sizes above. PostgreSQL 16 and 18. Safe to re-run.
-- Rollback (any time; nothing depends on them):
--   DROP INDEX IF EXISTS request_actions_request, tasks_lead, leads_duplicate_of, leads_campaign;

CREATE INDEX IF NOT EXISTS request_actions_request ON request_actions (request_id);
CREATE INDEX IF NOT EXISTS tasks_lead ON tasks (lead_id) WHERE lead_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS leads_duplicate_of ON leads (duplicate_of) WHERE duplicate_of IS NOT NULL;
CREATE INDEX IF NOT EXISTS leads_campaign ON leads (campaign_id) WHERE campaign_id IS NOT NULL;
