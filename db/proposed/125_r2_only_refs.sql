-- 125 — R2-only file storage, step 1 of 3: the references and metadata the remaining Postgres-stored files need.
-- PROPOSED: not applied anywhere; production only with the owner's approval. ADDITIVE ONLY: no row is changed, no
-- column dropped, nothing cleared. Needs 091 (file_objects). Safe to re-run. PostgreSQL 16 and 18.
--
--   126 (enforcement) forbids new content in every legacy column once the backfill (124) is verified;
--   127 (removal) drops the legacy columns after the owner's approval. Neither is part of this file.
--
-- What it adds:
--   1. file categories wallet_attachment (core), form_image (finance: project forms), doc_image (core: app documents);
--      image/gif becomes an accepted type (by its own bytes, like the others).
--   2. wallet_attachments.content_file_id (the receipt in R2); content becomes nullable; exactly one source.
--   3. employee_documents.form_data (jsonb): the generated forms (custody receipt, client intro) are structured
--      application data, not files; they move out of the bytea column (126 moves the 2 existing rows).
--   4. project_form_images / app_doc_images: one row per distinct image (SHA-256) a template or document refers to as
--      <img src="va-file:form_image/<uuid>"> / "va-file:doc_image/<uuid>". The image row holds the file's reference
--      (ref_count 1) for as long as any document may show it: never deleted.
--
-- Rollback: db/proposed/125_rollback.sql (refuses while any new column / table holds data).

DO $$ BEGIN
  IF to_regclass('public.file_objects') IS NULL THEN
    RAISE EXCEPTION '125 needs 091 (file_objects) installed first' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM schema_migration_rollbacks WHERE name = '125_r2_only_refs.sql' AND reinstated_at IS NULL) THEN
    RAISE EXCEPTION '125_r2_only_refs.sql was rolled back on purpose (schema_migration_rollbacks); only an approved reinstatement migration may re-apply it'
      USING ERRCODE = '55000';
  END IF;
END $$;

-- 1. categories and types --------------------------------------------------------------------------------------------
ALTER TABLE file_objects DROP CONSTRAINT IF EXISTS file_objects_category_check;
ALTER TABLE file_objects ADD CONSTRAINT file_objects_category_check CHECK (category IN ('employee_photo', 'employee_document',
  'attendance_selfie', 'advance_attachment', 'receipt_attachment', 'expense_attachment', 'cash_attachment', 'adjustment_attachment',
  'unit_sale_attachment', 'lead_attachment', 'unit_file', 'marketing_company_file', 'project_image', 'developer_image', 'listing_photo',
  'company_logo', 'wallet_attachment', 'form_image', 'doc_image'));
ALTER TABLE file_objects DROP CONSTRAINT IF EXISTS file_objects_mime_check;
ALTER TABLE file_objects ADD CONSTRAINT file_objects_mime_check CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'image/gif',
  'application/pdf', 'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'));

-- access_class is a generated column (091); PostgreSQL 17+ can change its expression in place. On 16 the new
-- categories read NULL there (nothing in the API reads access_class; authorization is by the business row).
DO $$ BEGIN
  IF current_setting('server_version_num')::int >= 170000
     AND NOT EXISTS (SELECT 1 FROM pg_attrdef d JOIN pg_attribute a ON a.attrelid = d.adrelid AND a.attnum = d.adnum
                      WHERE d.adrelid = 'file_objects'::regclass AND a.attname = 'access_class'
                        AND pg_get_expr(d.adbin, d.adrelid) LIKE '%doc_image%') THEN
    EXECUTE $x$ALTER TABLE file_objects ALTER COLUMN access_class SET EXPRESSION AS (CASE category
      WHEN 'employee_photo' THEN 'hr' WHEN 'employee_document' THEN 'hr' WHEN 'attendance_selfie' THEN 'attendance'
      WHEN 'advance_attachment' THEN 'payroll' WHEN 'receipt_attachment' THEN 'finance' WHEN 'expense_attachment' THEN 'finance'
      WHEN 'cash_attachment' THEN 'finance' WHEN 'adjustment_attachment' THEN 'payroll' WHEN 'unit_sale_attachment' THEN 'contract'
      WHEN 'lead_attachment' THEN 'crm' WHEN 'unit_file' THEN 'contract' WHEN 'marketing_company_file' THEN 'contract'
      WHEN 'project_image' THEN 'business' WHEN 'developer_image' THEN 'business' WHEN 'listing_photo' THEN 'business'
      WHEN 'company_logo' THEN 'internal' WHEN 'wallet_attachment' THEN 'finance' WHEN 'form_image' THEN 'contract'
      WHEN 'doc_image' THEN 'internal' END)$x$;
  END IF;
END $$;

-- 4 (first: the reference function below names them). Template / document images -------------------------------------
CREATE TABLE IF NOT EXISTS project_form_images (
  file_id     uuid PRIMARY KEY REFERENCES file_objects(id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  sha256      text NOT NULL UNIQUE CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  -- a copied logo: the file it was copied from (developer_image / company_logo; another database after the split,
  -- so no foreign key) — the next document reuses the copy without downloading the logo again
  source_file_id uuid UNIQUE,
  mime        text NOT NULL CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'image/gif')),
  size_bytes  integer NOT NULL CHECK (size_bytes BETWEEN 1 AND 2000000),
  created_by  uuid REFERENCES employees(id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS app_doc_images (
  file_id     uuid PRIMARY KEY REFERENCES file_objects(id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  sha256      text NOT NULL UNIQUE CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  -- a copied logo: the file it was copied from (developer_image / company_logo; another database after the split,
  -- so no foreign key) — the next document reuses the copy without downloading the logo again
  source_file_id uuid UNIQUE,
  mime        text NOT NULL CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'image/gif')),
  size_bytes  integer NOT NULL CHECK (size_bytes BETWEEN 1 AND 2000000),
  created_by  uuid REFERENCES employees(id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS project_form_images_created_by ON project_form_images (created_by);
CREATE INDEX IF NOT EXISTS app_doc_images_created_by ON app_doc_images (created_by);
COMMENT ON TABLE project_form_images IS 'R2 images of project-form templates / documents (125): referenced from HTML as va-file:form_image/<file_id>; never deleted.';
COMMENT ON TABLE app_doc_images IS 'R2 images of app document templates (125): referenced from HTML as va-file:doc_image/<file_id>; never deleted.';

-- 2. wallet receipts ---------------------------------------------------------------------------------------------------
ALTER TABLE wallet_attachments ADD COLUMN IF NOT EXISTS content_file_id uuid REFERENCES file_objects(id) ON DELETE RESTRICT ON UPDATE RESTRICT;
CREATE UNIQUE INDEX IF NOT EXISTS wallet_attachments_content_file_id_one ON wallet_attachments (content_file_id) WHERE content_file_id IS NOT NULL;
ALTER TABLE wallet_attachments ALTER COLUMN content DROP NOT NULL;
ALTER TABLE wallet_attachments DROP CONSTRAINT IF EXISTS wallet_attachments_mime_check;
ALTER TABLE wallet_attachments ADD CONSTRAINT wallet_attachments_mime_check
  CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf'));

-- 3. structured form data ----------------------------------------------------------------------------------------------
ALTER TABLE employee_documents ADD COLUMN IF NOT EXISTS form_data jsonb;

-- every reference of every category (091's function plus the three new ones)
CREATE OR REPLACE FUNCTION file_is_referenced(fid uuid, cat text) RETURNS boolean LANGUAGE plpgsql VOLATILE AS $$
DECLARE tbl text; col text; hit boolean;
BEGIN
  CASE cat
    WHEN 'employee_photo' THEN tbl := 'employees'; col := 'photo_file_id';
    WHEN 'employee_document' THEN tbl := 'employee_documents'; col := 'content_file_id';
    WHEN 'attendance_selfie' THEN tbl := 'attendance_selfies'; col := 'image_file_id';
    WHEN 'advance_attachment' THEN tbl := 'advance_requests'; col := 'attachment_file_id';
    WHEN 'receipt_attachment' THEN tbl := 'cash_receipts'; col := 'attachment_file_id';
    WHEN 'expense_attachment' THEN tbl := 'cash_expenses'; col := 'attachment_file_id';
    WHEN 'cash_attachment' THEN tbl := 'cash_attachments'; col := 'attachment_file_id';
    WHEN 'adjustment_attachment' THEN tbl := 'salary_adjustments'; col := 'attachment_file_id';
    WHEN 'unit_sale_attachment' THEN tbl := 'unit_sales'; col := 'attachment_file_id';
    WHEN 'lead_attachment' THEN tbl := 'lead_attachments'; col := 'data_file_id';
    WHEN 'unit_file' THEN tbl := 'ex_unit_files'; col := 'data_file_id';
    WHEN 'marketing_company_file' THEN tbl := 'marketing_company_files'; col := 'data_file_id';
    WHEN 'project_image' THEN tbl := 'project_images'; col := 'data_file_id';
    WHEN 'developer_image' THEN tbl := 'developer_images'; col := 'data_file_id';
    WHEN 'listing_photo' THEN tbl := 'brokerage_listing_photos'; col := 'data_file_id';
    WHEN 'company_logo' THEN tbl := 'company_assets'; col := 'data_file_id';
    WHEN 'wallet_attachment' THEN tbl := 'wallet_attachments'; col := 'content_file_id';
    WHEN 'form_image' THEN tbl := 'project_form_images'; col := 'file_id';
    WHEN 'doc_image' THEN tbl := 'app_doc_images'; col := 'file_id';
    ELSE RAISE EXCEPTION 'unknown file category %', cat;
  END CASE;
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE %I = $1)', tbl, col) INTO hit USING fid;
  RETURN hit;
END $$;

DO $$ BEGIN
  -- wallet: exactly one source (the bytes, until the backfill, or the R2 file)
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'wallet_attachments_file_source') THEN
    ALTER TABLE wallet_attachments ADD CONSTRAINT wallet_attachments_file_source CHECK (num_nonnulls(content, content_file_id) = 1);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'wallet_attachments_file_ref' AND tgrelid = 'wallet_attachments'::regclass) THEN
    CREATE TRIGGER wallet_attachments_file_ref AFTER INSERT OR UPDATE OF content_file_id, size_bytes, mime OR DELETE ON wallet_attachments
      FOR EACH ROW EXECUTE FUNCTION file_ref_sync('wallet_attachment', 'content_file_id', 'size_bytes', 'mime');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'wallet_attachments_file_protect' AND tgrelid = 'wallet_attachments'::regclass) THEN
    CREATE TRIGGER wallet_attachments_file_protect BEFORE TRUNCATE ON wallet_attachments
      FOR EACH STATEMENT EXECUTE FUNCTION file_protect_truncate('content_file_id');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'wallet_attachments_file_ref_truncate' AND tgrelid = 'wallet_attachments'::regclass) THEN
    CREATE TRIGGER wallet_attachments_file_ref_truncate AFTER TRUNCATE ON wallet_attachments
      FOR EACH STATEMENT EXECUTE FUNCTION file_ref_truncate('wallet_attachment');
  END IF;

  -- employee documents: a file in Postgres (legacy), a file in R2, or a generated form's structured data — one of them
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'employee_documents_file_source'
                   AND pg_get_constraintdef(oid) LIKE '%form_data%') THEN
    ALTER TABLE employee_documents DROP CONSTRAINT IF EXISTS employee_documents_file_source;
    ALTER TABLE employee_documents ADD CONSTRAINT employee_documents_file_source CHECK (num_nonnulls(content, content_file_id, form_data) = 1);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'employee_documents_form_data_json') THEN
    ALTER TABLE employee_documents ADD CONSTRAINT employee_documents_form_data_json
      CHECK (form_data IS NULL OR (mime = 'application/json' AND jsonb_typeof(form_data) = 'object'));
  END IF;

  -- template / document images: the image row holds its file's one reference
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'project_form_images_file_ref' AND tgrelid = 'project_form_images'::regclass) THEN
    CREATE TRIGGER project_form_images_file_ref AFTER INSERT OR UPDATE OF file_id, size_bytes, mime OR DELETE ON project_form_images
      FOR EACH ROW EXECUTE FUNCTION file_ref_sync('form_image', 'file_id', 'size_bytes', 'mime');
    CREATE TRIGGER project_form_images_file_protect BEFORE TRUNCATE ON project_form_images
      FOR EACH STATEMENT EXECUTE FUNCTION file_protect_truncate('file_id');
    CREATE TRIGGER project_form_images_file_ref_truncate AFTER TRUNCATE ON project_form_images
      FOR EACH STATEMENT EXECUTE FUNCTION file_ref_truncate('form_image');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'app_doc_images_file_ref' AND tgrelid = 'app_doc_images'::regclass) THEN
    CREATE TRIGGER app_doc_images_file_ref AFTER INSERT OR UPDATE OF file_id, size_bytes, mime OR DELETE ON app_doc_images
      FOR EACH ROW EXECUTE FUNCTION file_ref_sync('doc_image', 'file_id', 'size_bytes', 'mime');
    CREATE TRIGGER app_doc_images_file_protect BEFORE TRUNCATE ON app_doc_images
      FOR EACH STATEMENT EXECUTE FUNCTION file_protect_truncate('file_id');
    CREATE TRIGGER app_doc_images_file_ref_truncate AFTER TRUNCATE ON app_doc_images
      FOR EACH STATEMENT EXECUTE FUNCTION file_ref_truncate('doc_image');
  END IF;
END $$;
