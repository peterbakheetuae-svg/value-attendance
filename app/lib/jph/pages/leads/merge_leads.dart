import 'package:flutter/material.dart' hide Text;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/lead_client_picker.dart';
import 'leads_api.dart';
import 'leads_tr.dart';

/// «دمج» (owner 2026-12-28): another lead of the same salesman joins [lead] — the management only (the server decides).
/// Asked only where the two differ: the main phone (the other is kept as a second number), the channel, the project.
/// Everything else of both stays. True when merged.
Future<bool> mergeLeads(BuildContext context, bool isDark, Map<String, dynamic> lead) async {
  final sales = lm(lead['assignedTo']);
  final other = await pickLeadClient(context, isDark,
      title: tr('ادمج مع أنهي ليد؟'), note: '${tr('ليدز')} ${sales['name'] ?? ''} ${tr('بس — الدمج لليدين مع نفس السيلز')}',
      query: {'assignedTo': '${sales['id']}'}, exclude: '${lead['id']}');
  if (other == null || !context.mounted) return false;

  String digits(Object? v) {
    final d = '${v ?? ''}'.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  String? place(Map<String, dynamic> l) => (lm(l['project'])['id'] ?? lm(l['listing'])['id'])?.toString();
  String? channel(Map<String, dynamic> l) => lm(l['channel'])['id']?.toString();
  bool differ(String? a, String? b) => a != null && b != null && a != b;
  final asks = <(String, String, IconData, String, String)>[
    if (digits(lead['phone']) != digits(other['phone']))
      ('phone', tr('الرقم الرئيسي'), Icons.phone_rounded, '${lead['phone']}', '${other['phone']}'),
    if (differ(channel(lead), channel(other)))
      ('channel', tr('القناة'), Icons.hub_rounded, '${lm(lead['channel'])['name']}', '${lm(other['channel'])['name']}'),
    if (differ(place(lead), place(other)))
      ('project', tr('المشروع'), Icons.apartment_rounded, leadPlace(lead) ?? '', leadPlace(other) ?? ''),
  ];
  final chosen = <String, String>{};

  Widget card(Map<String, dynamic> l, String tag, Color color) => Container(
        padding: const EdgeInsets.all(12),
        decoration: JphUi.box(isDark),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tag, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: JphUi.on(color))),
          const SizedBox(height: 4),
          Text('${l['fullName']}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
          Text(['#${l['refNo']}', '${stageNames[l['stage']] ?? l['stageAr'] ?? ''}'].join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
        ]),
      );

  Widget option(StateSetter set, String key, String side, String label) {
    final on = chosen[key] == side;
    return Expanded(
      child: InkWell(
        key: ValueKey('merge-$key-$side'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => set(() => chosen[key] = side),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: on ? JphUi.primary(isDark).withValues(alpha: 0.14) : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? JphUi.primary(isDark) : JphUi.sub(isDark).withValues(alpha: 0.4), width: on ? 1.6 : 1),
          ),
          child: Row(children: [
            Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 18, color: on ? JphUi.primary(isDark) : JphUi.sub(isDark)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: key == 'phone' ? TextDirection.ltr : null,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
            ),
          ]),
        ),
      ),
    );
  }

  return leadForm(context, isDark, tr('دمج ليدين'), (set) => [
        Row(children: [
          Expanded(child: card(lead, tr('اللي هيفضل'), Ar.green)),
          const SizedBox(width: 8),
          Expanded(child: card(other, tr('هيدخل جواه'), Ar.amber)),
        ]),
        for (final (key, title, icon, mine, his) in asks) ...[
          Row(children: [
            Icon(icon, size: 18, color: JphUi.sub(isDark)),
            const SizedBox(width: 6),
            Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
          ]),
          Row(children: [option(set, key, 'this', mine), const SizedBox(width: 8), option(set, key, 'other', his)]),
          if (key == 'phone') Text(tr('الرقم التاني هيتحفظ كرقم إضافي'), style: TextStyle(fontSize: 12, color: JphUi.sub(isDark))),
        ],
        Text(tr('التعليقات والحجوزات والمرفقات والطلبات بتاعت الاتنين هتفضل كلها في الليد ده. الدمج مينفعش يترجع فيه.'),
            style: TextStyle(fontSize: 12.5, height: 1.5, color: JphUi.sub(isDark))),
      ], () async {
    for (final a in asks) {
      if (chosen[a.$1] == null) {
        JphUi.toast(context, {'success': false, 'message': '${tr('اختار')} ${a.$2}'});
        return false;
      }
    }
    final r = await lpost('/leads/${lead['id']}/merge', {'otherId': other['id'], ...chosen}, ok: tr('اتدمجوا في ليد واحد ✅'));
    if (context.mounted) JphUi.toast(context, r);
    return r['success'] == true;
  }, saveLabel: tr('ادمج'), saveIcon: Icons.merge_rounded);
}
