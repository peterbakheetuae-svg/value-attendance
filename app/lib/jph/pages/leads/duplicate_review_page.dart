import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_dialog.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import 'leads_api.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «مراجعة الليد المكرر» (owner, 2026-12-27): the old salesman and the new one face to face — when each got the client, how
/// far it went, what each did with it — and under them the decision: who keeps the client.
/// Pops the server's answer of the decision ({success, leadId}); nothing when the page is left without deciding.
class DuplicateReviewPage extends StatefulWidget {
  final String leadId;
  const DuplicateReviewPage({super.key, required this.leadId});

  @override
  State<DuplicateReviewPage> createState() => _DuplicateReviewPageState();
}

const _oldC = Color(0xFFB28DFF), _newC = Color(0xFF3FC1C9);

class _DuplicateReviewPageState extends State<DuplicateReviewPage> {
  Map<String, dynamic>? _d;
  bool _showNew = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // the stages' colours come with the meta
    final r = await Future.wait([lget('/leads/${widget.leadId}/duplicate-review'), LeadsMeta.load()]);
    if (mounted) setState(() => _d = r[0]);
  }

  static String? _owner(Map<String, dynamic> side) => lm(lm(side['lead'])['assignedTo'])['name'] as String?;
  static String _name(Map<String, dynamic> side) => _owner(side) ?? tr('مش متوزع');
  static String _first(Map<String, dynamic> side) => _owner(side)?.split(' ').first ?? tr('مش متوزع');
  static String _day(Object? iso) => iso == null ? '—' : whenAr(iso, withDay: false).split(' — ').first;

  Future<void> _decide(String decision) async {
    if (_busy) return;
    if (decision == 'move_fresh') {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => GlassAlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Ar.red, size: 34),
          title: Text(tr('السجل القديم هيتشال')),
          content: Text('${tr('كل متابعات العميل القديمة هتتشال، ويفضل بس شغل')} ${_name(lm(_d!['new']))}. ${tr('مش هينفع ترجع فيها.')}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('شيل السجل القديم'))),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _busy = true);
    final r = await lpost('/leads/${widget.leadId}/duplicate-resolve', {'decision': decision}, ok: tr('اتنجز ✅'));
    if (!mounted) return;
    setState(() => _busy = false);
    JphUi.toast(context, r);
    if (r['success'] == true) Navigator.of(context).pop(r);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    final d = _d;
    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(children: [
                JphUi.header(context, isDark: isDark, isRTL: Directionality.of(context) == TextDirection.rtl, title: tr('مراجعة الليد المكرر')),
                if (d == null)
                  const Expanded(child: Center(child: CircularProgressIndicator()))
                else if (d['success'] != true)
                  Expanded(child: Center(child: JphUi.loadFailed('${d['message'] ?? tr('حصل خطأ')}', () { setState(() => _d = null); _load(); })))
                else ...[
                  Expanded(child: _body(isDark, lm(d['old']), lm(d['new']))),
                  _bar(isDark, lm(d['old']), lm(d['new'])),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  TextStyle _ts(bool isDark, double size, {Color? c, FontWeight w = FontWeight.w800}) =>
      TextStyle(fontSize: size, height: 1.45, fontWeight: w, color: c ?? JphUi.text(isDark));

  Widget _body(bool isDark, Map<String, dynamic> old, Map<String, dynamic> neu) {
    final shown = _showNew ? neu : old;
    return ListView(padding: const EdgeInsets.fromLTRB(14, 4, 14, 16), children: [
      _client(isDark, lm(neu['lead'])),
      const SizedBox(height: 10),
      _faceToFace(isDark, old, neu),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _tab(isDark, '${tr('شغل القديم')} · ${ll(old['actions']).length}', _oldC, !_showNew, () => setState(() => _showNew = false))),
        const SizedBox(width: 8),
        Expanded(child: _tab(isDark, '${tr('شغل الجديد')} · ${ll(neu['actions']).length}', _newC, _showNew, () => setState(() => _showNew = true))),
      ]),
      const SizedBox(height: 10),
      Container(
        key: ValueKey('dup-work-${_showNew ? 'new' : 'old'}'),
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 5),
        decoration: JphUi.box(isDark),
        child: Column(children: _timeline(isDark, shown, _showNew ? _newC : _oldC, _showNew)),
      ),
    ]);
  }

  Widget _client(bool isDark, Map<String, dynamic> l) => Container(
        padding: const EdgeInsets.all(13),
        decoration: JphUi.box(isDark),
        child: Row(children: [
          leadAvatar('${l['fullName']}', size: 44),
          const SizedBox(width: 11),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${l['fullName']}', style: _ts(isDark, 16, w: FontWeight.w900)),
              Text('${l['phone']}', textDirection: TextDirection.ltr, style: _ts(isDark, 12, c: JphUi.sub(isDark))),
            ]),
          ),
          JphUi.chip(tr('مستني قرارك'), Ar.amber),
        ]),
      );

  // ------------------------------------------------------------------ the two of them
  Widget _faceToFace(bool isDark, Map<String, dynamic> old, Map<String, dynamic> neu) {
    final o = lm(old['lead']), n = lm(neu['lead']);
    String added(Map<String, dynamic> l) {
      final ago = agoAr(l['createdAt']);
      return '${_day(l['createdAt'])}${ago.endsWith('يوم') ? ' · $ago' : ''}';
    }
    String last(Map<String, dynamic> s) {
      final x = ll(s['actions']).firstOrNull;
      if (x == null) return tr('لسه مفيش');
      return '${_day(x['at'])} · ${x['missed'] == true ? tr('مردّش') : x['stageAr'] ?? tr('تعليق')}';
    }
    String missed(Map<String, dynamic> s) => (s['missed'] ?? 0) == 0 ? tr('ولا مرة') : '${s['missed']}';
    Color missedColor(Map<String, dynamic> s) => (s['missed'] ?? 0) == 0 ? Ar.green : Ar.red;
    String others(Map<String, dynamic> s) => (s['others'] as List? ?? const []).join(tr('، '));
    final rows = <(String, String, String, Color?, Color?)>[
      (tr('اتضاف'), added(o), added(n), null, null),
      (tr('المتابعات'), '${ll(old['actions']).length}', '${ll(neu['actions']).length}', null, null),
      (tr('مردّش'), missed(old), missed(neu), missedColor(old), missedColor(neu)),
      (tr('آخر متابعة'), last(old), last(neu), null, null),
      (tr('المتابعة الجاية'), _day(o['nextAt']), _day(n['nextAt']), null, null),
      if ((old['units'] ?? 0) + (neu['units'] ?? 0) > 0) (tr('الحجوزات'), '${old['units']}', '${neu['units']}', null, null),
      if (others(old).isNotEmpty || others(neu).isNotEmpty)
        (tr('اشتغل معاه كمان'), others(old).isEmpty ? '—' : others(old), others(neu).isEmpty ? '—' : others(neu), null, null),
    ];
    Widget cell(String t, Color? c) =>
        Expanded(child: Text(t, textAlign: TextAlign.center, style: _ts(isDark, 12.5, c: c == null ? null : JphUi.ink(isDark, c))));
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: JphUi.box(isDark),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _person(isDark, old, tr('السيلز القديم'), _oldC),
          Padding(padding: const EdgeInsets.only(top: 12), child: Icon(Icons.compare_arrows_rounded, color: JphUi.sub(isDark))),
          _person(isDark, neu, tr('السيلز الجديد'), _newC),
        ]),
        const SizedBox(height: 7),
        for (final (i, r) in rows.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: i == rows.length - 1 ? null : BoxDecoration(border: Border(bottom: BorderSide(color: JphUi.sub(isDark).withValues(alpha: 0.18)))),
            child: Row(children: [
              cell(r.$2, r.$4),
              SizedBox(width: 92, child: Text(r.$1, textAlign: TextAlign.center, style: _ts(isDark, 11, c: JphUi.sub(isDark)))),
              cell(r.$3, r.$5),
            ]),
          ),
      ]),
    );
  }

  Widget _person(bool isDark, Map<String, dynamic> s, String role, Color c) {
    final l = lm(s['lead']);
    return Expanded(
      child: Column(children: [
        Container(
          width: 46, height: 46, alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: JphUi.statFill(isDark, c), border: Border.all(color: c, width: 2)),
          child: _owner(s) == null
              ? Icon(Icons.person_off_rounded, color: JphUi.ink(isDark, c))
              : Text(_owner(s)!.characters.first, style: _ts(isDark, 19, c: JphUi.ink(isDark, c), w: FontWeight.w900)),
        ),
        const SizedBox(height: 4),
        Text(_name(s), textAlign: TextAlign.center, style: _ts(isDark, 14, w: FontWeight.w900)),
        Text(role, style: _ts(isDark, 11, c: JphUi.sub(isDark))),
        const SizedBox(height: 4),
        JphUi.chip('${tr('وصل لـ')} ${l['stageAr']}', stageColor('${l['stage']}')),
      ]),
    );
  }

  Widget _tab(bool isDark, String label, Color c, bool on, VoidCallback onTap) => Semantics(
        button: true,
        selected: on,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? JphUi.statFill(isDark, c) : null,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: c.withValues(alpha: on ? 1 : 0.5), width: on ? 2 : 1),
            ),
            child: Text(label, style: _ts(isDark, 12.5, c: on ? null : JphUi.sub(isDark))),
          ),
        ),
      );

  // ------------------------------------------------------------------ what one of them did, the newest first
  /// nothing written but that nobody answered
  static bool _bare(Map<String, dynamic> x) =>
      x['missed'] == true && RegExp(r'^\s*(no answer|مردّش|مردش|\.)?\s*$', caseSensitive: false).hasMatch('${x['comment'] ?? ''}');

  List<Widget> _timeline(bool isDark, Map<String, dynamic> s, Color line, bool isNew) {
    final l = lm(s['lead']), acts = ll(s['actions']);
    final events = <Widget Function(bool last)>[];
    void add(String when, String title, Color c, {String by = '', String text = '', String next = ''}) =>
        events.add((last) => _event(isDark, line, when, title, c, by: by, text: text, next: next, last: last));
    String by(Map<String, dynamic> x) => x['byId'] == lm(l['assignedTo'])['id'] ? '' : '${x['byName']}';
    for (var i = 0; i < acts.length; i++) {
      final x = acts[i];
      final next = i == 0 && x['nextAt'] != null ? '${tr('المتابعة الجاية')}: ${whenAr(x['nextAt'])}' : '';
      if (_bare(x)) {
        // «مردّش» again and again by the same person: one line with their number
        var j = i;
        while (j + 1 < acts.length && _bare(acts[j + 1]) && acts[j + 1]['byId'] == x['byId']) { j++; }
        final from = _day(acts[j]['at']), to = _day(x['at']);
        add(from == to ? to : '$from – $to', j == i ? tr('مردّش') : '${tr('مردّش')} × ${j - i + 1}', Ar.grey, by: by(x), next: next);
        i = j;
        continue;
      }
      add(whenAr(x['at'], withDay: false), '${x['stageAr'] ?? tr('تعليق')}${x['missed'] == true ? ' · ${tr('مردّش')}' : ''}', stageColor('${x['stage']}'),
          by: by(x), text: '${x['comment'] ?? ''}', next: next);
    }
    add(whenAr(l['createdAt'], withDay: false), isNew ? tr('اتضاف تاني') : tr('اتضاف أول مرة'), Ar.info,
        by: '${l['createdByName'] ?? ''}',
        text: [lm(l['channel'])['name'], lm(l['project'])['name'] ?? (l['projectPending'] == true ? tr('هيتحدد بعد المكالمة') : null)].nonNulls.join(' · '));
    return [for (final (i, e) in events.indexed) e(i == events.length - 1)];
  }

  Widget _event(bool isDark, Color line, String when, String title, Color c, {required String by, required String text, required String next, required bool last}) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 18,
            child: Column(children: [
              const SizedBox(height: 5),
              Container(width: 11, height: 11, decoration: BoxDecoration(shape: BoxShape.circle, color: c)),
              if (!last) Expanded(child: Container(width: 2, color: line.withValues(alpha: 0.45))),
            ]),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('$title${by.isEmpty ? '' : ' — $by'}', style: _ts(isDark, 12.5, c: JphUi.ink(isDark, c)))),
                  Text(when, style: _ts(isDark, 11, c: JphUi.sub(isDark))),
                ]),
                if (text.trim().isNotEmpty) Text(text, style: _ts(isDark, 12.5, w: FontWeight.w600)),
                if (next.isNotEmpty) Text(next, style: _ts(isDark, 11.5, c: JphUi.ink(isDark, Ar.accent))),
              ]),
            ),
          ),
        ]),
      );

  // ------------------------------------------------------------------ the decision
  Widget _bar(bool isDark, Map<String, dynamic> old, Map<String, dynamic> neu) {
    final o = _first(old), n = _first(neu);
    final choices = [
      ('keep_old', '${tr('يفضل مع')} $o', '${tr('وشغل الجديد يتضم له')}', Icons.person_pin_rounded, _oldC),
      ('move_with_history', '${tr('يروح لـ')} $n', tr('ومعاه السجل كله'), Icons.swap_horiz_rounded, _newC),
      ('move_fresh', '${tr('يبدأ جديد مع')} $n', tr('السجل القديم يتشال'), Icons.fiber_new_rounded, Ar.red),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: JphUi.box(isDark),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('العميل يروح لمين؟'), style: _ts(isDark, 14, w: FontWeight.w900)),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, x) in choices.indexed) ...[
                if (i > 0) const SizedBox(width: 7),
                Expanded(
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      key: ValueKey('dup-${x.$1}'),
                      onTap: _busy ? null : () => _decide(x.$1),
                      borderRadius: BorderRadius.circular(14),
                      child: Opacity(
                        opacity: _busy ? 0.5 : 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                          decoration: BoxDecoration(color: JphUi.statFill(isDark, x.$5), borderRadius: BorderRadius.circular(14), border: Border.all(color: x.$5, width: 1.4)),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Icon(x.$4, size: 21, color: JphUi.ink(isDark, x.$5)),
                            const SizedBox(height: 2),
                            Text(x.$2, textAlign: TextAlign.center, style: _ts(isDark, 12.5, w: FontWeight.w900)),
                            Text(x.$3, textAlign: TextAlign.center, style: _ts(isDark, 10.5, c: JphUi.sub(isDark))),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
