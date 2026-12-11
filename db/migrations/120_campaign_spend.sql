-- 120 — owner request 2026-12-11: a campaign's money, seen from every side.
--   • the campaign: what was spent on it (real cashbox expenses, not a typed «cost»), against its planned budget;
--   • the project: what each project spent on its campaigns (a campaign may be split between projects, mostly it is one);
--   • the marketing company: the ad budget handed to it is money it holds until it reports what it spent on the ads.
-- Its fee stays as it is (a monthly fee or a commission on the units, 041 / 084): ad budget is never counted as fee paid.
--
-- Additive only: two nullable columns on cash_expenses (no existing row changes: every old expense has no campaign),
-- one column on lead_campaigns (empty for every campaign), one new table. The cash_doc_guard trigger (029) still keeps the money of an expense immutable.
-- PostgreSQL 16 and 18. Safe to re-run.
-- Rollback (only while nothing uses them):
--   DROP TABLE IF EXISTS campaign_spend_reports;
--   ALTER TABLE lead_campaigns DROP CONSTRAINT IF EXISTS lead_campaigns_project_shares, DROP COLUMN IF EXISTS project_shares;
--   ALTER TABLE cash_expenses DROP CONSTRAINT IF EXISTS cash_expenses_campaign_item,
--     DROP COLUMN IF EXISTS campaign_item, DROP COLUMN IF EXISTS campaign_id;

-- 1) an expense of a campaign, and what it paid for:
--    ad_budget = ميزانية إعلانات handed to the campaign's marketing company (it spends it on the ads)
--    content   = تصوير ومحتوى · print = مطبوعات ودعاية · other = أخرى
ALTER TABLE cash_expenses ADD COLUMN IF NOT EXISTS campaign_id uuid REFERENCES lead_campaigns(id) ON UPDATE CASCADE;
ALTER TABLE cash_expenses ADD COLUMN IF NOT EXISTS campaign_item text;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'cash_expenses_campaign_item') THEN
    ALTER TABLE cash_expenses ADD CONSTRAINT cash_expenses_campaign_item CHECK (
      (campaign_id IS NULL AND campaign_item IS NULL)
      OR (campaign_id IS NOT NULL AND campaign_item IN ('ad_budget', 'content', 'print', 'other')));
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS cash_expenses_campaign ON cash_expenses (campaign_id) WHERE campaign_id IS NOT NULL;

-- 2) a campaign shared by several projects: each project's share of its cost, [{"projectId": uuid, "sharePct": n}] adding
--    up to 100 (checked by the API). Empty = the whole campaign is its project's (lead_campaigns.project_id), the usual
--    case. A column, not a table: changing the split never deletes rows.
ALTER TABLE lead_campaigns ADD COLUMN IF NOT EXISTS project_shares jsonb NOT NULL DEFAULT '[]'::jsonb;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'lead_campaigns_project_shares') THEN
    ALTER TABLE lead_campaigns ADD CONSTRAINT lead_campaigns_project_shares CHECK (jsonb_typeof(project_shares) = 'array');
  END IF;
END $$;

-- 3) what the marketing company reports it actually spent of the ad budget on a campaign (from its ads manager),
--    recorded by the office. handed (ad_budget expenses) − reported = still with the company (negative = it spent more
--    than it was given: the office owes it). A wrong report is voided, never deleted or edited.
CREATE TABLE IF NOT EXISTS campaign_spend_reports (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id   uuid NOT NULL REFERENCES lead_campaigns(id) ON UPDATE CASCADE,
  company_id    uuid REFERENCES marketing_companies(id) ON DELETE SET NULL ON UPDATE CASCADE,
  amount_egp    numeric(14,2) NOT NULL CHECK (amount_egp > 0),
  period_from   date,
  period_to     date,
  note          text NOT NULL DEFAULT '' CHECK (length(note) <= 1000),
  status        text NOT NULL DEFAULT 'recorded' CHECK (status IN ('recorded', 'void')),
  recorded_by   uuid NOT NULL REFERENCES employees(id),
  created_at    timestamptz NOT NULL DEFAULT now(),
  voided_by     uuid REFERENCES employees(id),
  voided_at     timestamptz,
  void_reason   text,
  CHECK (period_to IS NULL OR period_from IS NULL OR period_to >= period_from),
  CHECK ((status = 'void') = (voided_at IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS campaign_spend_reports_campaign ON campaign_spend_reports (campaign_id);
CREATE INDEX IF NOT EXISTS campaign_spend_reports_company ON campaign_spend_reports (company_id) WHERE company_id IS NOT NULL;
