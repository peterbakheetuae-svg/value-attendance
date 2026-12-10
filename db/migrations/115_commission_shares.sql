-- 115 — owner decision 2026-12-10: the staff and marketing commissions are a share OF THE COMMISSION, not of the unit's price.
--   حصري:  total 5% · at the contract 3% · with the installments 0.5% (all of it the office's) — the split is of the 3%:
--   تسويق: total 3% — the split is of the whole commission:
--     السيلز 20% · مدير المبيعات 5% · شركة التسويق (ليد من الكامبين بتاعها) 5% · شركة التسويق الشريكة في المشروع 1% (على كل مبيعاته)
--   A marketing company is paid only when it works by commission (kind 'commission'); a salaried one gets nothing.
--   Each lead channel can add / take points from the salesperson's and the sales manager's share (default 0); the
--   difference stays with the office.
-- The price-% columns every screen and report already reads (sales_pct, manager_pct, marketing_pct, company_pct on the
-- project; sales_pct, manager_pct, mk_pct on the unit) stay, now worked out from the shares: base × share ÷ 100 (base =
-- contract_pct of a حصري project, total_pct of a تسويق one). Nothing was contracted yet when this was decided (no
-- commission request, no entitlement): the open reservations (not contracted, not cancelled) take the new split; a
-- contracted / cancelled unit keeps what it had.
-- Rollback: ALTER TABLE ... DROP COLUMN for the columns below (the derived % keep their last values).

ALTER TABLE commission_projects
  ADD COLUMN IF NOT EXISTS sales_share       numeric(7,4) NOT NULL DEFAULT 20 CHECK (sales_share BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS manager_share     numeric(7,4) NOT NULL DEFAULT 5 CHECK (manager_share BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS mk_campaign_share numeric(7,4) NOT NULL DEFAULT 5 CHECK (mk_campaign_share BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS mk_partner_share  numeric(7,4) NOT NULL DEFAULT 1 CHECK (mk_partner_share BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS partner_company_id uuid REFERENCES marketing_companies(id);

ALTER TABLE lead_channels
  ADD COLUMN IF NOT EXISTS sales_adj   numeric(7,4) NOT NULL DEFAULT 0 CHECK (sales_adj BETWEEN -100 AND 100),
  ADD COLUMN IF NOT EXISTS manager_adj numeric(7,4) NOT NULL DEFAULT 0 CHECK (manager_adj BETWEEN -100 AND 100);

-- the project's marketing partner (1% of all its sales), frozen on the unit like the other shares
ALTER TABLE ex_units
  ADD COLUMN IF NOT EXISTS partner_company_id uuid REFERENCES marketing_companies(id),
  ADD COLUMN IF NOT EXISTS partner_pct numeric(7,4) NOT NULL DEFAULT 0 CHECK (partner_pct >= 0);

-- every project: its price-% from the shares (the old 0.2% / 0.1% of the price become 20% / 5% of the commission); the
-- split keeps adding up to the total exactly (026's check): the office's % is what is left after the rounded two
UPDATE commission_projects p SET
    sales_pct     = x.sales,
    manager_pct   = x.manager,
    marketing_pct = LEAST(x.mk, p.total_pct - x.sales - x.manager),
    company_pct   = p.total_pct - x.sales - x.manager
  FROM (SELECT id, round(b * 20 / 100, 4) AS sales, round(b * 5 / 100, 4) AS manager, round(b * 5 / 100, 4) AS mk
          FROM (SELECT id, CASE WHEN kind = 'exclusive' THEN COALESCE(contract_pct, total_pct) ELSE total_pct END AS b FROM commission_projects) y) x
 WHERE x.id = p.id;

-- the open reservations follow (their base is the contract_pct frozen on the unit — 3% / the marketing total); a unit
-- waiting for its cancellation decision too, if it was never contracted (it may go back to «محجوزة»)
UPDATE ex_units u SET
    sales_pct   = round(u.contract_pct * p.sales_share / 100, 4),
    manager_pct = round(u.contract_pct * p.manager_share / 100, 4),
    mk_pct      = CASE WHEN EXISTS (SELECT 1 FROM marketing_companies mk WHERE mk.id = u.mk_company_id AND mk.kind = 'commission')
                       THEN round(u.contract_pct * p.mk_campaign_share / 100, 4) ELSE 0 END
  FROM commission_projects p
 WHERE p.id = u.project_id AND u.status IN ('reserving', 'reserved', 'contract_pending', 'cancel_pending') AND u.contracted_at IS NULL;
