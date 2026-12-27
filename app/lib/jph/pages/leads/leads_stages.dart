import 'package:flutter/material.dart' hide Text;

import '../../widgets/filter_tab.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import 'connection_path.dart';
import 'leads_api.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// الإعدادات / المراحل (like Elite): every stage with its type, «وقت التنبيه» (the salesman is reminded this long
/// before the follow-up time) and «مدة التأخير» (the lead counts as late only this long after it). New stages can be
/// added; the system's own stages can be renamed and tuned but never removed.
/// Drawn as the path a lead walks (owner, 2026-12-27): the working stages in their order, then the three ways it ends.
class LeadsStagesView extends StatefulWidget {
  final bool isDark;
  const LeadsStagesView({super.key, required this.isDark});

  @override
  State<LeadsStagesView> createState() => _LeadsStagesViewState();
}

String _mins(Object? v) {
  final m = (v as num?)?.toInt() ?? 0;
  if (m == 0) return '—';
  if (m % 1440 == 0) return '${m ~/ 1440} ${tr('يوم')}';
  if (m % 60 == 0) return '${m ~/ 60} ${tr('ساعة')}';
  return '$m ${tr('دقيقة')}';
}

const _palette = ['#7FB4E8', '#F7A928', '#C99A76', '#FF6A3D', '#B28DFF', '#E38BC8', '#4FCF73', '#3FC1C9', '#FF7D6E', '#8F8B84'];

class _LeadsStagesViewState extends State<LeadsStagesView> {
  List<Map<String, dynamic>> _s = [];
  bool _loading = true;
  String? _err;

  bool get isDark => widget.isDark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/leads/stages');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _err = r['success'] == false ? '${r['message']}' : null;
      _s = ll(r['stages']);
    });
    LeadsMeta.clear();
    LeadsMeta.load(fresh: true);
  }

  Future<void> _edit([Map<String, dynamic>? s]) async {
    final name = TextEditingController(text: '${s?['name'] ?? ''}');
    final alert = TextEditingController(text: '${s?['alertMinutes'] ?? 0}');
    final delay = TextEditingController(text: '${s?['delayMinutes'] ?? 0}');
    final sort = TextEditingController(text: '${s?['sort'] ?? ''}');
    var color = '${s?['color'] ?? _palette.first}';
    var needsDate = s?['needsDate'] != false;
    var active = s?['active'] != false;
    final builtin = s?['builtin'] == true;
    final kindAction = s == null || s['kind'] == 'action';
    final ok = await leadForm(context, isDark, s == null ? tr('مرحلة جديدة') : '${tr('المرحلة')}: ${s['name']}', (set) => [
          JphUi.input(isDark: isDark, label: tr('اسم المرحلة'), controller: name, icon: Icons.label_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('وقت التنبيه — قبل المعاد بكام دقيقة'), controller: alert, number: true, icon: Icons.notifications_active_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('مدة التأخير — يبقى متأخر بعد المعاد بكام دقيقة'), controller: delay, number: true, icon: Icons.alarm_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('الترتيب (الأصغر الأول)'), controller: sort, number: true, icon: Icons.sort_rounded, big: false),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in _palette)
              InkWell(
                onTap: () => set(() => color = c),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | int.parse(c.substring(1), radix: 16)),
                    shape: BoxShape.circle,
                    border: Border.all(color: color == c ? JphUi.text(isDark) : Colors.transparent, width: 3),
                  ),
                ),
              ),
          ]),
          if (kindAction)
            SwitchListTile(
              value: needsDate,
              onChanged: (v) => set(() => needsDate = v),
              title: Text(tr('بتطلب معاد متابعة جاية'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          if (!builtin && s != null)
            SwitchListTile(
              value: active,
              onChanged: (v) => set(() => active = v),
              title: Text(active ? tr('شغالة') : tr('موقوفة'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ], () async {
      final body = {
        'name': name.text.trim(),
        'alertMinutes': int.tryParse(alert.text.trim()) ?? 0,
        'delayMinutes': int.tryParse(delay.text.trim()) ?? 0,
        if (int.tryParse(sort.text.trim()) != null) 'sort': int.parse(sort.text.trim()),
        'color': color,
        if (kindAction) 'needsDate': needsDate,
        if (!builtin && s != null) 'active': active,
      };
      final r = s == null
          ? await lpost('/leads/stages', body, ok: tr('اتضافت المرحلة ✅'))
          : await lpost('/leads/stages/${s['key']}', body, method: 'patch', ok: tr('اتحفظ ✅'));
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()));
    if (_err != null) return Text(_err!, style: TextStyle(color: JphUi.sub(isDark)));
    final work = [for (final s in _s) if (!_ends(s)) s], end = [for (final s in _s) if (_ends(s)) s];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, s) in work.indexed) _step(s, i + 1 < work.length ? work[i + 1] : null),
        if (end.isNotEmpty) ...[
          pathText(isDark, tr('وبعدين الليد ينتهي بـ'), size: 15.5, w: FontWeight.w900),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, s) in end.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: _endSquare(s))],
            ]),
          ),
        ],
        const SizedBox(height: 14),
        Row(children: [FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.add_rounded, label: tr('مرحلة جديدة'), onTap: _edit)]),
      ]),
    );
  }

  /// cancelled / reserved / sold: the lead's path stops there
  bool _ends(Map<String, dynamic> s) => const {'lost', 'reserve', 'won'}.contains(s['kind']);

  /// «تنبيه قبلها … · متأخر بعد …», only what is set
  String _times(Map<String, dynamic> s) => [
        if (((s['alertMinutes'] as num?) ?? 0) > 0) '${tr('تنبيه قبلها')} ${_mins(s['alertMinutes'])}',
        if (((s['delayMinutes'] as num?) ?? 0) > 0) '${tr('متأخر بعد')} ${_mins(s['delayMinutes'])}',
      ].join(' · ');

  /// one working stage: its circle, the line to the next one, its times; a tap opens its edit
  Widget _step(Map<String, dynamic> s, Map<String, dynamic>? next) {
    final c = stageColor('${s['key']}'), times = _times(s);
    return Stack(children: [
      if (next != null)
        PositionedDirectional(start: 19, top: 48, bottom: 0, width: 2.5, child: ColoredBox(color: stageColor('${next['key']}'))),
      InkWell(
        onTap: () => _edit(s),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 12),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, color: c.withValues(alpha: 0.16), border: Border.all(color: c, width: 1.6)),
              child: Icon(_icon(s['key']), size: 20, color: JphUi.ink(isDark, c)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                pathText(isDark, '${s['name']}'),
                pathSub(isDark, times.isEmpty ? tr('من غير تنبيه') : times, color: times.isEmpty ? null : JphUi.ink(isDark, Ar.amber)),
              ]),
            ),
            if (s['active'] != true) pill(tr('موقوفة'), Ar.grey),
            Icon(Icons.chevron_right_rounded, color: JphUi.sub(isDark)),
          ]),
        ),
      ),
    ]);
  }

  Widget _endSquare(Map<String, dynamic> s) {
    final c = stageColor('${s['key']}'), times = _times(s);
    return InkWell(
      onTap: () => _edit(s),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: const BoxConstraints(minHeight: 84),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        decoration: BoxDecoration(color: c.withValues(alpha: isDark ? 0.16 : 0.10), borderRadius: BorderRadius.circular(16), border: Border.all(color: c.withValues(alpha: 0.55))),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(_icon(s['key']), size: 24, color: JphUi.ink(isDark, c)),
          const SizedBox(height: 6),
          Text('${s['name']}', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
          if (times.isNotEmpty) Text(times, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, height: 1.4, fontWeight: FontWeight.w700, color: JphUi.ink(isDark, c))),
        ]),
      ),
    );
  }

  IconData _icon(Object? key) => switch ('$key') {
        'new' => Icons.fiber_new_rounded,
        'no_answer' => Icons.phone_missed_rounded,
        'following' => Icons.phone_in_talk_rounded,
        'interested' => Icons.star_rounded,
        'meeting' => Icons.groups_rounded,
        'met' => Icons.event_available_rounded,
        'after_meeting' => Icons.forum_rounded,
        'reschedule' => Icons.update_rounded,
        'cancelled' => Icons.close_rounded,
        'reservation' => Icons.bookmark_added_rounded,
        'done_deal' => Icons.handshake_rounded,
        _ => Icons.label_rounded,
      };
}
