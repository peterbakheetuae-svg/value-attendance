-- 150 — Value Aqar for every company (owner, 2027-01-02): a company links its own account there, and its salesmen theirs;
--   what is done with a lead of Value Aqar shows there; all of its properties come in; one the office does not work on is hidden.
--   integrations.company_ref / company_name: the company's account there (NULL: linked by a key pasted by hand, as before).
--   integrations.alt_key_hash / alt_key_until: a second key accepted for a few minutes while a new one takes over, so nothing
--     sent in between is refused.
--   leads.partner_refs: the lead's numbers on Value Aqar (one client may ask more than once); partner_sent / partner_told: the
--     state Value Aqar was last told, and up to which action.
--   partner_changes: a new kind, «lead».
--   brokerage_listings.external_by: who posted it there when that is nobody of ours (listed_by is then only who brought it in:
--     no share of a sale); hidden_at / hidden_by: «مش شغالين عليه» — hidden here, untouched on Value Aqar.
-- Four databases: additive, existing rows untouched (partner_changes' check only widens). Safe to re-run. PostgreSQL 16 and 18.
-- Rollback: ALTER TABLE integrations DROP COLUMN IF EXISTS company_ref, DROP COLUMN IF EXISTS company_name, DROP COLUMN IF EXISTS alt_key_hash, DROP COLUMN IF EXISTS alt_key_until;
--   ALTER TABLE leads DROP COLUMN IF EXISTS partner_refs, DROP COLUMN IF EXISTS partner_sent, DROP COLUMN IF EXISTS partner_told;
--   ALTER TABLE brokerage_listings DROP COLUMN IF EXISTS external_by, DROP COLUMN IF EXISTS hidden_at, DROP COLUMN IF EXISTS hidden_by;
--   (delete the kind = 'lead' rows first) ALTER TABLE partner_changes DROP CONSTRAINT partner_changes_kind_check, ADD CONSTRAINT partner_changes_kind_check CHECK (kind IN ('unit', 'listing', 'project', 'new_unit', 'request'));
ALTER TABLE integrations ADD COLUMN IF NOT EXISTS company_ref text, ADD COLUMN IF NOT EXISTS company_name text,
  ADD COLUMN IF NOT EXISTS alt_key_hash text, ADD COLUMN IF NOT EXISTS alt_key_until timestamptz;
ALTER TABLE leads ADD COLUMN IF NOT EXISTS partner_refs text[] NOT NULL DEFAULT '{}', ADD COLUMN IF NOT EXISTS partner_sent text,
  ADD COLUMN IF NOT EXISTS partner_told timestamptz;
CREATE INDEX IF NOT EXISTS leads_partner ON leads (updated_at) WHERE partner_refs <> '{}';
DO $$ BEGIN
  IF to_regclass('public.partner_changes') IS NOT NULL THEN
    ALTER TABLE partner_changes DROP CONSTRAINT IF EXISTS partner_changes_kind_check;
    ALTER TABLE partner_changes ADD CONSTRAINT partner_changes_kind_check CHECK (kind IN ('unit', 'listing', 'project', 'new_unit', 'request', 'lead'));
  END IF;
  IF to_regclass('public.brokerage_listings') IS NOT NULL THEN
    ALTER TABLE brokerage_listings ADD COLUMN IF NOT EXISTS external_by text, ADD COLUMN IF NOT EXISTS hidden_at timestamptz, ADD COLUMN IF NOT EXISTS hidden_by uuid;
  END IF;
END $$;
