/**
 * «الاسم القانوني» (138): the name of an employee on anything printed or issued — his legal name, else his display name.
 * The ONE place that decides it on the API: every query that feeds a document selects docNameSql() next to full_name and
 * sends it as «<key>OnDocs» beside the display name (the app reads it with core/doc_name.dart); screens keep full_name.
 *
 * Read through to_jsonb so a database without 138 yet answers with the display name instead of failing.
 */
export const docNameSql = (e = 'e') => `COALESCE(NULLIF(btrim(to_jsonb(${e}) ->> 'legal_name'), ''), ${e}.full_name)`;
