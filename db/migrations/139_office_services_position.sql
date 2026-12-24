-- 139 — «خدمات مكتبية» (office services): a position that has attendance and leave only (owner, 2026-12-24).
-- It holds no permission; the server also closes every page that needs none (projects, wallet, financial requests …) for
-- this key: officeServicesRoute in api/src/auth/context.ts. Additive, safe to re-run.
-- A position someone already made by hand with this name keeps its people and permissions, under «… (قديم)».
-- Four databases: `roles` belongs to core. In the other three it is a read-only copy (split_replica_guard refuses even an
-- UPDATE of no row), so this does nothing there and core's own capture sends them the row.
-- Rollback (once nobody is in it): UPDATE roles SET active = false WHERE key = 'office_services';
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.roles'::regclass AND tgname = 'split_replica_guard') THEN RETURN; END IF;
  UPDATE roles SET name_ar = 'خدمات مكتبية (قديم)' WHERE name_ar = 'خدمات مكتبية' AND NOT builtin AND key <> 'office_services';
  INSERT INTO roles (key, name_ar, name_en, rank, base_key, builtin, description)
  VALUES ('office_services', 'خدمات مكتبية', 'Office services', 9, 'sales_employee', false,
          'حضور وانصراف وإجازات فقط — باقي صفحات التطبيق مقفولة')
  ON CONFLICT (key) DO NOTHING;
END $$;
