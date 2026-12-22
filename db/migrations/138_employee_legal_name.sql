-- 138 — an employee's legal name and gender (rollback: ALTER TABLE employees DROP COLUMN legal_name, DROP COLUMN gender)
-- (2026-12-22, owner): «الاسم القانوني» is what every printed / issued document carries (payslip, custody, confidentiality,
-- vouchers …); the display name (full_name) stays on every screen. NULL = not entered: the document prints full_name
-- (api/src/lib/doc-name.ts). gender (ذكر / أنثى) is shown on the employee page only; NULL = not chosen.
-- Additive; applied to the four databases (employees is copied from core to the other three).
ALTER TABLE employees ADD COLUMN IF NOT EXISTS legal_name text;
ALTER TABLE employees ADD COLUMN IF NOT EXISTS gender text CHECK (gender IN ('male', 'female'));
