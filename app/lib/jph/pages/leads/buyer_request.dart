import 'package:flutter/material.dart' hide Text;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/lead_client_picker.dart';
import 'leads_api.dart';

/// What a client is looking for — the same request on his page («طلبات المشتري») and in «مطلوب» of the
/// projects page (server: lead_requests, 144).
const requestPurposes = {'buy': 'شراء', 'rent': 'إيجار', 'summer': 'مصيف'};
Color requestColor(Object? purpose) => switch (purpose) { 'rent' => Ar.info, 'summer' => Ar.amber, _ => Ar.green };

/// what the most he pays is called: a price, a month's rent, a night's
String requestPriceLabel(Object? purpose) => switch (purpose) { 'rent' => tr('أقصى إيجار في الشهر'), 'summer' => tr('أقصى سعر لليلة'), _ => tr('أقصى سعر') };

/// 200.0 → 200
String _n(Object v) => '$v'.replaceFirst(RegExp(r'\.0+$'), '');

String requestArea(Map<String, dynamic> rq) => switch ((rq['minArea'], rq['maxArea'])) {
      (null, null) => '',
      (final a?, null) => 'من ${_n(a)} م²',
      (null, final b?) => 'لحد ${_n(b)} م²',
      (final a, final b) => '${_n(a)} - ${_n(b)} م²',
    };

/// The request's form. [lead] null (the «مطلوب» tab): the client is chosen from the leads or added as a new one.
Future<bool> editBuyerRequest(BuildContext context, bool isDark, {Map<String, dynamic>? lead, Map<String, dynamic>? request, bool canCreateLead = false}) async {
  final meta = await LeadsMeta.load();
  if (!context.mounted) return false;
  final rq = request;
  Map<String, dynamic>? client = lead;
  var isNew = false;
  String? madeLead; // a new client is added once, even when his request is refused and sent again
  String purpose = '${rq?['purpose'] ?? 'buy'}', payment = '${rq?['payment'] ?? 'any'}';
  String? project = rq?['projectId']?.toString() ?? lm(lead?['project'])['id']?.toString();
  TextEditingController c(String k) => TextEditingController(text: rq?[k] == null ? '' : '${rq![k]}');
  final name = TextEditingController(), phone = TextEditingController(), type = c('unitType'), place = c('place'), floor = c('floor'),
      minA = c('minArea'), maxA = c('maxArea'), price = c('maxPrice'), notes = c('notes');
  return leadForm(context, isDark, lead == null ? tr('طلب جديد') : tr('طلب العميل'), (set) => [
        if (lead == null) ...[
          if (canCreateLead)
            SegmentedButton<bool>(
              segments: [ButtonSegment(value: false, label: Text(tr('عميل موجود'))), ButtonSegment(value: true, label: Text(tr('عميل جديد')))],
              selected: {isNew},
              onSelectionChanged: madeLead != null ? null : (s) => set(() => isNew = s.first),
            ),
          if (isNew) ...[
            JphUi.input(isDark: isDark, label: tr('اسم العميل'), controller: name, icon: Icons.person_rounded, big: false),
            JphUi.input(isDark: isDark, label: tr('الموبايل'), controller: phone, icon: Icons.phone_rounded, number: true, big: false),
          ] else
            leadClientField(context, isDark, client, (v) => set(() => client = v)),
        ],
        SegmentedButton<String>(
          segments: [for (final p in requestPurposes.entries) ButtonSegment(value: p.key, label: Text(tr(p.value)))],
          selected: {purpose},
          onSelectionChanged: (s) => set(() => purpose = s.first),
        ),
        JphUi.input(isDark: isDark, label: tr('نوع العقار (شقة / محل / أرض …)'), controller: type, icon: Icons.category_rounded, big: false),
        JphUi.input(isDark: isDark, label: tr('المكان (المدينة / الحي)'), controller: place, icon: Icons.place_rounded, big: false),
        if (purpose == 'buy') refPicker(context, isDark, tr('مشروع معيّن (اختياري)'), Icons.apartment_rounded, ll(meta['projects']), project, (v) => set(() => project = v)),
        JphUi.input(isDark: isDark, label: tr('الدور (اختياري)'), controller: floor, icon: Icons.layers_rounded, big: false),
        Row(children: [
          Expanded(child: JphUi.input(isDark: isDark, label: tr('أقل مساحة'), controller: minA, number: true, suffix: tr('م²'), big: false)),
          const SizedBox(width: 8),
          Expanded(child: JphUi.input(isDark: isDark, label: tr('أقصى مساحة'), controller: maxA, number: true, suffix: tr('م²'), big: false)),
        ]),
        JphUi.input(isDark: isDark, label: requestPriceLabel(purpose), controller: price, number: true, suffix: tr('جنيه'), icon: Icons.payments_rounded, big: false),
        if (purpose == 'buy')
          SegmentedButton<String>(
            segments: [ButtonSegment(value: 'any', label: Text(tr('أي طريقة'))), ButtonSegment(value: 'cash', label: Text(tr('كاش'))),
              ButtonSegment(value: 'installments', label: Text(tr('تقسيط')))],
            selected: {payment},
            onSelectionChanged: (s) => set(() => payment = s.first),
          ),
        JphUi.input(isDark: isDark, label: tr('ملاحظات'), controller: notes, icon: Icons.notes_rounded, big: false),
      ], () async {
    bool refuse(String m) {
      JphUi.toast(context, {'success': false, 'message': m});
      return false;
    }
    num? n(TextEditingController c) => num.tryParse(c.text.replaceAll(',', '').trim());
    if (isNew ? name.text.trim().length < 2 || phone.text.trim().length < 7 : client == null) return refuse(isNew ? tr('اكتب الاسم والموبايل') : tr('اختار العميل'));
    final pid = purpose == 'buy' ? project : null;
    if (type.text.trim().isEmpty && place.text.trim().isEmpty && pid == null) return refuse(tr('اكتب نوع العقار أو المكان'));
    if (isNew && madeLead == null) {
      final r = await lpost('/leads', {'fullName': name.text.trim(), 'phone': phone.text.trim(), 'kind': 'fresh', if (pid == null) 'projectLater': true else 'projectId': pid});
      if (r['success'] != true) {
        if (context.mounted) JphUi.toast(context, isDuplicateRefusal(r) ? {...r, 'message': '${r['message']} — ${tr('اختاره من «عميل موجود»')}'} : r);
        return false;
      }
      madeLead = '${lm(r['lead'])['id']}';
    }
    final r = await lpost('/leads/${madeLead ?? client!['id']}/request', {
      'purpose': purpose, 'unitType': type.text.trim(), 'place': place.text.trim(), 'projectId': pid, 'floor': floor.text.trim(),
      'minArea': n(minA), 'maxArea': n(maxA), 'maxPrice': n(price), 'payment': purpose == 'buy' ? payment : 'any', 'notes': notes.text.trim(),
      if (lead == null) 'fromTab': true else if (rq?['id'] != null) 'id': rq!['id'],
    }, ok: tr('اتحفظ الطلب ✅'));
    if (context.mounted) JphUi.toast(context, r);
    return r['success'] == true;
  });
}

/// «اقفل الطلب» / «افتحه تاني»
Future<bool> setRequestOpen(BuildContext context, Object? leadId, bool open, {Object? id}) async {
  final r = await lpost('/leads/$leadId/request/status', {'open': open, if (id != null) 'id': id}, ok: open ? tr('الطلب اتفتح تاني ✅') : tr('الطلب اتقفل ✅'));
  if (context.mounted) JphUi.toast(context, r);
  return r['success'] == true;
}
