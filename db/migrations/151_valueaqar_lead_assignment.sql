-- 151 — Value Aqar hears who has each of its leads (owner, 2027-01-02): given, moved or left without a salesman, whatever the
--   way (the rule, the first one online, the manager, a transfer, a merge). A trigger, so no way is forgotten.
--   The change: partner_changes, kind 'lead' (since 150; its check is widened again here for a database without it), data
--   { event: 'assigned' | 'unassigned', sales, sales_phone, sales_ref, phone, by } — never a stage: that is told apart (150).
--   leads.partner_refs (150) holds the lead's numbers there ('valueaqar:<id>'), or 'valueaqar:phone:<number>' for a client of
--   its WhatsApp whose number there is not known. A lead with neither is not Value Aqar's: nothing is ever written about it.
--   Four databases: leads is crm's, partner_changes realestate's — crm's trigger leaves the command valueaqar.lead_assigned in
--   its outbox (api/src/split/db-commands.ts) and realestate runs va_lead_apply; one database: it runs at once.
--   A failure here never stops the lead being given.
-- Additive, existing rows untouched. Safe to re-run. PostgreSQL 16 and 18.
-- Rollback: DROP TRIGGER IF EXISTS va_lead_assigned ON leads; DROP FUNCTION IF EXISTS va_lead_assigned(), va_lead_apply(jsonb), va_phone(text);

DO $$ BEGIN
  IF to_regclass('public.partner_changes') IS NOT NULL THEN
    ALTER TABLE partner_changes DROP CONSTRAINT IF EXISTS partner_changes_kind_check;
    ALTER TABLE partner_changes ADD CONSTRAINT partner_changes_kind_check CHECK (kind IN ('unit', 'listing', 'project', 'new_unit', 'request', 'lead'));
  END IF;
END $$;

-- digits only, with the country's code: 01012345678 → 201012345678
CREATE OR REPLACE FUNCTION va_phone(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN d = '' THEN NULL WHEN d ~ '^00' THEN substr(d, 3) WHEN d ~ '^01[0125][0-9]{8}$' THEN '2' || d WHEN d ~ '^1[0125][0-9]{8}$' THEN '20' || d ELSE d END
    FROM (SELECT regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g') AS d) x
$$;

-- one change per number of the lead, unless the last one told for it says the same
CREATE OR REPLACE FUNCTION va_lead_apply(p jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r text; d jsonb; was jsonb; e record;
BEGIN
  IF to_regclass('public.partner_changes') IS NULL THEN RETURN; END IF;
  IF p ->> 'to' IS NULL THEN d := jsonb_build_object('event', 'unassigned', 'phone', va_phone(p ->> 'phone'));
  ELSE
    SELECT s.full_name, va_phone(s.phone) AS phone, (SELECT k.external_id FROM partner_agent_links k WHERE k.source = 'valueaqar' AND k.employee_id = s.id LIMIT 1) AS ref
      INTO e FROM employees s WHERE s.id = (p ->> 'to')::uuid;
    IF e.full_name IS NULL THEN RETURN; END IF;
    d := jsonb_strip_nulls(jsonb_build_object('event', 'assigned', 'sales', e.full_name, 'sales_phone', e.phone, 'sales_ref', e.ref, 'phone', va_phone(p ->> 'phone')));
  END IF;
  d := d || jsonb_build_object('by', coalesce((SELECT b.full_name FROM employees b WHERE b.id = (p ->> 'by')::uuid), ''));
  FOR r IN SELECT jsonb_array_elements_text(p -> 'refs') LOOP
    SELECT c.data INTO was FROM partner_changes c WHERE c.source = 'valueaqar' AND c.ref = r AND c.kind = 'lead' AND c.data ? 'event' ORDER BY c.id DESC LIMIT 1;
    IF was IS NOT NULL AND was - 'by' - 'phone' = d - 'by' - 'phone' THEN CONTINUE; END IF;
    INSERT INTO partner_changes (ref, kind, data) VALUES (r, 'lead', d);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION va_lead_assigned() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE refs text[] := NEW.partner_refs; p jsonb;
BEGIN
  IF cardinality(refs) = 0 THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE' AND NEW.assigned_to IS NOT DISTINCT FROM OLD.assigned_to THEN
    -- only numbers just learned: they hear who has the lead already
    refs := ARRAY(SELECT x FROM unnest(NEW.partner_refs) x WHERE NOT (x = ANY (OLD.partner_refs)));
  END IF;
  IF cardinality(refs) = 0 OR (NEW.assigned_to IS NULL AND (TG_OP = 'INSERT' OR OLD.assigned_to IS NULL)) THEN RETURN NULL; END IF;
  p := jsonb_build_object('refs', to_jsonb(refs), 'to', NEW.assigned_to, 'phone', NEW.phone,
    'by', CASE WHEN coalesce(current_setting('leads.auto_assign', true), '') <> '1' THEN NEW.assigned_by END);
  IF to_regclass('public.split_placements') IS NOT NULL THEN
    INSERT INTO outbox (kind, payload, pending) VALUES ('command', jsonb_build_object('name', 'valueaqar.lead_assigned', 'args', jsonb_build_object('lead', p)), '{realestate}');
  ELSE
    PERFORM va_lead_apply(p);
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'va_lead_assigned: %', SQLERRM;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS va_lead_assigned ON leads;
CREATE TRIGGER va_lead_assigned AFTER INSERT OR UPDATE OF assigned_to, partner_refs ON leads FOR EACH ROW EXECUTE FUNCTION va_lead_assigned();
