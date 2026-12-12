-- rollback of 125_r2_only_refs.sql. Refuses while anything 125 added holds data (a receipt in R2, a form's data, an
-- image row, a file record of a new category): rolling back then would lose a reference, so it is never done silently.
-- Never run by tests against a real database other than a throw-away one.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM wallet_attachments WHERE content_file_id IS NOT NULL)
     OR EXISTS (SELECT 1 FROM employee_documents WHERE form_data IS NOT NULL)
     OR (to_regclass('public.project_form_images') IS NOT NULL AND EXISTS (SELECT 1 FROM project_form_images))
     OR (to_regclass('public.app_doc_images') IS NOT NULL AND EXISTS (SELECT 1 FROM app_doc_images))
     OR EXISTS (SELECT 1 FROM file_objects WHERE category IN ('wallet_attachment', 'form_image', 'doc_image') OR mime = 'image/gif') THEN
    RAISE EXCEPTION '125 rollback refused: R2 references / form data created under 125 exist (move them back first)' USING ERRCODE = '55000';
  END IF;
END $$;
DROP TRIGGER IF EXISTS wallet_attachments_file_ref ON wallet_attachments;
DROP TRIGGER IF EXISTS wallet_attachments_file_protect ON wallet_attachments;
DROP TRIGGER IF EXISTS wallet_attachments_file_ref_truncate ON wallet_attachments;
ALTER TABLE wallet_attachments DROP CONSTRAINT IF EXISTS wallet_attachments_file_source;
ALTER TABLE wallet_attachments DROP CONSTRAINT IF EXISTS wallet_attachments_mime_check;
ALTER TABLE wallet_attachments ADD CONSTRAINT wallet_attachments_mime_check CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf'));
DROP INDEX IF EXISTS wallet_attachments_content_file_id_one;
ALTER TABLE wallet_attachments DROP COLUMN IF EXISTS content_file_id;
ALTER TABLE wallet_attachments ALTER COLUMN content SET NOT NULL;
ALTER TABLE employee_documents DROP CONSTRAINT IF EXISTS employee_documents_form_data_json;
ALTER TABLE employee_documents DROP CONSTRAINT IF EXISTS employee_documents_file_source;
ALTER TABLE employee_documents ADD CONSTRAINT employee_documents_file_source CHECK (num_nonnulls(content, content_file_id) = 1);
ALTER TABLE employee_documents DROP COLUMN IF EXISTS form_data;
DROP TABLE IF EXISTS project_form_images;
DROP TABLE IF EXISTS app_doc_images;
-- file_is_referenced / the constraints of file_objects: as 091 left them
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
    ELSE RAISE EXCEPTION 'unknown file category %', cat;
  END CASE;
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE %I = $1)', tbl, col) INTO hit USING fid;
  RETURN hit;
END $$;
ALTER TABLE file_objects DROP CONSTRAINT IF EXISTS file_objects_category_check;
ALTER TABLE file_objects ADD CONSTRAINT file_objects_category_check CHECK (category IN ('employee_photo', 'employee_document',
  'attendance_selfie', 'advance_attachment', 'receipt_attachment', 'expense_attachment', 'cash_attachment', 'adjustment_attachment',
  'unit_sale_attachment', 'lead_attachment', 'unit_file', 'marketing_company_file', 'project_image', 'developer_image', 'listing_photo',
  'company_logo'));
ALTER TABLE file_objects DROP CONSTRAINT IF EXISTS file_objects_mime_check;
ALTER TABLE file_objects ADD CONSTRAINT file_objects_mime_check CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf',
  'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'));
INSERT INTO schema_migration_rollbacks (name, reason) VALUES ('125_r2_only_refs.sql', 'rolled back (125_rollback.sql) before any 125 reference existed');
-- the schema_migrations row of 125 (if it was applied by migrate-core) is KEPT on purpose, as 091's
