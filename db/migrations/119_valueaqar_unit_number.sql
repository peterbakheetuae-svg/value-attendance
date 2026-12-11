-- 119 — owner 2026-12-11: a Value Aqar unit's «رقم الوحدة» is its number, not its listing code (VA-80). The import took
-- the code before the title, and a mall's units on Value Aqar have their number only in the title (craft zone: F1;
-- alamein spot: G-1-1). The units already imported that way get the number from their title — when the title is a unit
-- number (short, not a description «… م² — الدور …»), the unit is still named by its code, it has no reservation, and
-- the project has no other unit with that number. Everything else is left as it is. Safe to re-run. PostgreSQL 16 / 18.
-- Rollback: none needed (the code stays in external_ref / partner_units); a re-import writes the same number.

DO $$
BEGIN
  IF to_regclass('public.partner_units') IS NULL OR NOT EXISTS (SELECT 1 FROM information_schema.columns
       WHERE table_name = 'ex_inventory' AND column_name = 'external_ref') THEN RETURN; END IF;
  -- our own correction of what Value Aqar sent: not a change to send back to it (116's va_remote())
  PERFORM set_config('va.remote', '1', true);
  UPDATE ex_inventory i SET unit_no = btrim(pu.data->>'title')
    FROM partner_units pu
   WHERE i.external_ref = pu.source || ':' || pu.external_id
     AND pu.source = 'valueaqar'
     AND coalesce(btrim(pu.data->>'unit_no'), '') = '' AND coalesce(btrim(pu.data->>'unit_number'), '') = ''
     AND i.unit_no = btrim(pu.data->>'code')
     AND btrim(pu.data->>'title') <> '' AND length(btrim(pu.data->>'title')) <= 30
     AND pu.data->>'title' !~ '(م²|m²|—)' AND btrim(pu.data->>'title') ~ '^[[:alnum:]]'
     AND NOT EXISTS (SELECT 1 FROM ex_units u WHERE u.inventory_id = i.id OR (u.project_id = i.project_id AND lower(btrim(u.unit_no)) = lower(btrim(i.unit_no))))
     AND NOT EXISTS (SELECT 1 FROM ex_inventory o WHERE o.project_id = i.project_id AND o.id <> i.id
                       AND lower(btrim(o.unit_no)) = lower(btrim(pu.data->>'title')));
END $$;
