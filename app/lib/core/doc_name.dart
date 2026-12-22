/// «الاسم القانوني»: the name an employee carries on anything printed or issued. The ONE place that reads it in the app.
///
/// The API sends it next to the display name as «<key>OnDocs» (api/src/lib/doc-name.ts — his legal name, else his
/// display name). Screens keep showing [key]; a document writes docName(row, key). An answer without it (an older
/// record, a server not updated yet) prints the display name — never a blank.
String docName(Map? row, [String key = 'name']) {
  final legal = '${row?['${key}OnDocs'] ?? ''}'.trim();
  return legal.isNotEmpty ? legal : '${row?[key] ?? ''}';
}
