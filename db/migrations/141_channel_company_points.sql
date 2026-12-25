-- 141 — a lead channel's points reach everyone the sale pays (owner, 2026-12-25)
--   115 gave a channel points on the salesperson's and the sales manager's share of the commission; the two marketing
--   companies of a sale get the same: the company whose campaign brought the lead (mk_campaign_share) and the project's
--   commission partner (mk_partner_share). Default 0: no channel, project or reserved unit changes by itself.
-- Four databases: additive, no data written, safe to re-run.
-- Rollback: ALTER TABLE lead_channels DROP COLUMN IF EXISTS campaign_adj, DROP COLUMN IF EXISTS partner_adj;
ALTER TABLE lead_channels
  ADD COLUMN IF NOT EXISTS campaign_adj numeric(7,4) NOT NULL DEFAULT 0 CHECK (campaign_adj BETWEEN -100 AND 100),
  ADD COLUMN IF NOT EXISTS partner_adj  numeric(7,4) NOT NULL DEFAULT 0 CHECK (partner_adj BETWEEN -100 AND 100);
