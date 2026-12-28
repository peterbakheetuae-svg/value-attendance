-- 148 — العمولات حسب القنوات (owner, 2026-12-28): a lead channel writes the whole staff split of the sale's commission —
--   the salesperson's share for the first deal of the month, another one from the second deal on (when it has one), and the
--   sales manager's as a % of the salesperson's. The leads of a campaign (any channel) have a rule of their own: the
--   is_campaign row, never offered as a channel. An empty rule: the project's shares, as before.
-- The deals of a month are counted by reservation, over all projects; a cancelled one gives its place back. So a unit
-- keeps the group it is counted in and both percentages (% of the price), frozen when it was reserved.
-- The units reserved before this keep split_key NULL: never counted, never changed.
-- Four databases: additive, no data written, safe to re-run.
-- Rollback: ALTER TABLE lead_channels DROP COLUMN is_campaign, sales_first, sales_next, manager_of_sales;
--           ALTER TABLE ex_units DROP COLUMN split_key, sales_pct_first, sales_pct_next, manager_pct_first, manager_pct_next;
ALTER TABLE lead_channels
  ADD COLUMN IF NOT EXISTS is_campaign      boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS sales_first      numeric(7,4) CHECK (sales_first BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS sales_next       numeric(7,4) CHECK (sales_next BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS manager_of_sales numeric(7,4) CHECK (manager_of_sales BETWEEN 0 AND 100);
CREATE UNIQUE INDEX IF NOT EXISTS lead_channels_campaign ON lead_channels (is_campaign) WHERE is_campaign;

ALTER TABLE ex_units
  ADD COLUMN IF NOT EXISTS split_key         text,
  ADD COLUMN IF NOT EXISTS sales_pct_first   numeric(7,4),
  ADD COLUMN IF NOT EXISTS sales_pct_next    numeric(7,4),
  ADD COLUMN IF NOT EXISTS manager_pct_first numeric(7,4),
  ADD COLUMN IF NOT EXISTS manager_pct_next  numeric(7,4);
