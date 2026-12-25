import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/stat_grid.dart';
import 'campaign_spend_page.dart';
import 'lead_page.dart';
import 'leads_api.dart';
import 'leads_extra.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// تقارير الليدز (of a period), in three groups so every report is in sight without a sideways scroll (owner 2026-12-25):
///  الفريق: a salesman's work, hour by hour, who received the leads, the year ·
///  المصادر: the channels, the campaigns (cost / CPL / CPA / ROI) ·
///  العملاء: the stages, who is late on which lead, the cancel reasons.
class LeadsReportsPage extends StatefulWidget {
  const LeadsReportsPage({super.key});

  @override
  State<LeadsReportsPage> createState() => _LeadsReportsPageState();
}

enum _R { sales, hourly, dist, yearly, channels, campaigns, stages, delays, reasons }

/// a report as a table for Excel: the kind for the export log, the file's name, the head, the rows
typedef _Sheet = (String, String, List<String>, List<List<String>>);

num _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
String _s(num v) => '${v.round()}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// 2.2% · 38% · «—» when there is nothing to divide by
String reportPct(num a, num b) {
  if (b == 0) return '—';
  final v = a * 100 / b;
  return '${v < 10 && v != v.roundToDouble() ? v.toStringAsFixed(1) : v.round()}%';
}

class _LeadsReportsPageState extends State<LeadsReportsPage> {
  late DateTime _from = DateTime(DateTime.now().year, DateTime.now().month, 1), _to = DateTime.now();
  Map<String, dynamic> _d = {}, _hourly = {}, _dist = {}, _yearly = {};
  String? _yearPerson;
  bool _loading = true;
  int _seq = 0, _yearSeq = 0;
  _R _tab = _R.sales;

  /// what is chosen inside a report (the salesman, the channel, the campaign, whose late clients), by its key
  final Map<_R, String> _pick = {};
  String _yearKey = 'calls';

  static const _groups = [
    ('الفريق', Icons.groups_rounded, [(_R.sales, 'مندوب المبيعات'), (_R.hourly, 'ساعة بساعة'), (_R.dist, 'التوزيع'), (_R.yearly, 'السنوي')]),
    ('المصادر', Icons.campaign_rounded, [(_R.channels, 'القنوات'), (_R.campaigns, 'الحملات')]),
    ('العملاء', Icons.filter_alt_rounded, [(_R.stages, 'المراحل'), (_R.delays, 'التأخير'), (_R.reasons, 'أسباب الإلغاء')]),
  ];

  bool _isDark = true;
  Color get _open => _isDark ? const Color(0xFF3987E5) : const Color(0xFF2A78D6);
  Color get _won => _isDark ? const Color(0xFF2FA36B) : const Color(0xFF1B8A57);
  Color get _lost => _isDark ? const Color(0xFF85837D) : const Color(0xFF8F8D86);
  Color get _hand => _isDark ? const Color(0xFFD95926) : const Color(0xFFD9531E);
  TextStyle get _sub => TextStyle(fontSize: 12.5, color: JphUi.sub(_isDark));
  TextStyle get _bold => TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(_isDark));

  String _day(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() => _loading = true);
    final q = {'from': _day(_from), 'to': _day(_to)};
    final r = await Future.wait([lget('/leads/reports', q), lget('/leads/reports/hourly', q), lget('/leads/reports/distribution', q), LeadsMeta.load()]);
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _d = r[0];
      _hourly = r[1];
      _dist = r[2];
    });
    _yearPerson ??= _people.isEmpty ? null : '${_people.first['id']}';
    _loadYearly();
  }

  Future<void> _loadYearly() async {
    final seq = ++_yearSeq;
    final r = await lget('/leads/reports/yearly', {'year': '${_to.year}', 'employeeId': _yearPerson});
    if (mounted && seq == _yearSeq) setState(() => _yearly = r);
  }

  /// the salesmen, the busiest first
  List<Map<String, dynamic>> get _people => ll(_d['sales'])..sort((a, b) => _n(b['actions']).compareTo(_n(a['actions'])));

  // ------------------------------------------------------------------ the page
  @override
  Widget build(BuildContext context) {
    _isDark = context.watch<AppController>().isDark;
    final isDark = _isDark;
    return LeadsShell(
      isDark: isDark,
      title: tr('تقارير السيلز'),
      child: LayoutBuilder(builder: (context, box) {
        final side = math.max(14.0, (box.maxWidth - 900) / 2); // a wide screen keeps a readable column
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: EdgeInsets.fromLTRB(side, 4, side, 60), children: [
            Row(children: [
              Expanded(
                child: JphUi.picker(
                  isDark: isDark, icon: Icons.date_range_rounded, iconColor: Ar.accent, label: tr('الفترة'),
                  value: '${_from.day}/${_from.month}/${_from.year}  ←  ${_to.day}/${_to.month}/${_to.year}',
                  onTap: () async {
                    final r = await JphUi.pickRange(context, isDark, _from, _to);
                    if (r == null) return;
                    _from = r.start;
                    _to = r.end;
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                key: const ValueKey('report-export'),
                tooltip: tr('تصدير'),
                onPressed: _loading || _d['success'] == false || _sheet.$4.isEmpty ? null : _export,
                icon: Icon(Icons.file_download_rounded, color: Ar.accent),
                style: IconButton.styleFrom(minimumSize: const Size(50, 50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              ),
            ]),
            const SizedBox(height: 10),
            ..._tabs(),
            const SizedBox(height: 12),
            if (_loading) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
            if (!_loading && _d['success'] == false) Text('${_d['message']}', style: _sub),
            if (!_loading && _d['success'] != false) ...(switch (_tab) {
              _R.sales => _salesTab(),
              _R.hourly => _hourlyTab(),
              _R.dist => _distTab(),
              _R.yearly => _yearlyTab(),
              _R.channels => _channelsTab(),
              _R.campaigns => _campaignsTab(),
              _R.stages => _stagesTab(),
              _R.delays => _delaysTab(),
              _R.reasons => _reasonsTab(),
            }),
          ]),
        );
      }),
    );
  }

  /// the three groups, then the reports of the chosen one
  List<Widget> _tabs() {
    final g = _groups.firstWhere((x) => x.$3.any((r) => r.$1 == _tab));
    return [
      Container(
        padding: const EdgeInsets.all(5),
        decoration: JphUi.box(_isDark),
        child: Row(children: [
          for (final x in _groups)
            Expanded(
              child: InkWell(
                key: ValueKey('report-group-${x.$1}'),
                borderRadius: BorderRadius.circular(14),
                onTap: x == g ? null : () => setState(() => _tab = x.$3.first.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 44,
                  decoration: BoxDecoration(color: x == g ? Ar.accent : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(x.$2, size: 19, color: x == g ? Colors.white : Ar.accent),
                    const SizedBox(width: 6),
                    Flexible(child: Text(tr(x.$1), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, color: x == g ? Colors.white : JphUi.text(_isDark)))),
                  ]),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      Row(children: [
        for (final (r, name) in g.$3)
          Expanded(
            child: InkWell(
              key: ValueKey('report-${r.name}'),
              onTap: () => setState(() => _tab = r),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: r == _tab ? Ar.accent : JphUi.sub(_isDark).withOpacity(0.25), width: r == _tab ? 3 : 1))),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tr(name), maxLines: 1,
                      style: TextStyle(fontSize: 14, fontWeight: r == _tab ? FontWeight.w900 : FontWeight.w600, color: r == _tab ? JphUi.text(_isDark) : JphUi.sub(_isDark))),
                ),
              ),
            ),
          ),
      ]),
    ];
  }

  // ------------------------------------------------------------------ the pieces
  Widget _card(List<Widget> children) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: JphUi.box(_isDark),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
        child: Text(t, style: _bold.copyWith(fontSize: 15.5)),
      );

  Widget _head(String name, String note) => Row(children: [
        Expanded(flex: 3, child: Text(name, style: _bold.copyWith(fontSize: 18))),
        const SizedBox(width: 8),
        Flexible(flex: 2, child: Text(note, textAlign: TextAlign.end, style: _sub)),
      ]);

  Widget _empty(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(t, style: _sub));

  Widget _box(String label, String value, [String? hint]) => StatBox(isDark: _isDark, label: label, value: value, hint: hint);

  Widget _grid(List<Widget> boxes) => Padding(padding: const EdgeInsets.only(bottom: 10), child: StatGrid(children: boxes));

  /// the choices of a report: (key, name, its number)
  Widget _chips(List<(String, String, String)> items, String on, void Function(String) pick) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(spacing: 7, runSpacing: 7, children: [
          for (final (k, name, count) in items)
            Semantics(
              button: true,
              selected: k == on,
              child: InkWell(
                key: ValueKey('pick-$k'),
                borderRadius: BorderRadius.circular(13),
                onTap: () => pick(k),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: k == on ? Ar.accent.withOpacity(0.18) : JphUi.sub(_isDark).withOpacity(0.10),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: k == on ? Ar.accent : JphUi.sub(_isDark).withOpacity(0.25), width: k == on ? 2 : 1),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: JphUi.text(_isDark)))),
                    if (count.isNotEmpty) ...[const SizedBox(width: 6), Text(count, style: _sub)],
                  ]),
                ),
              ),
            ),
        ]),
      );

  Widget _fill(num v, num max, Color c, {double h = 14}) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: max <= 0 || v <= 0 ? 0 : (v / max).clamp(0.012, 1).toDouble(),
          child: Container(height: h, decoration: BoxDecoration(color: c, borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)))),
        ),
      );

  /// a measure: its name and number, its bar under them
  Widget _measure(String label, num v, num max, Color c, {String? note}) => Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(label, style: TextStyle(color: JphUi.text(_isDark))),
                if (note != null) Text(note, style: _sub),
              ]),
            ),
            const SizedBox(width: 8),
            Text(_s(v), style: _bold.copyWith(fontSize: 16)),
          ]),
          const SizedBox(height: 4),
          _fill(v, max, c),
        ]),
      );

  /// one line of a comparison: the name, its bar, its number at the end of it
  Widget _rank(String label, num v, num max, {VoidCallback? onTap, bool on = false}) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: onTap == null ? 34 : 42),
          child: Row(children: [
            Expanded(
              flex: 4,
              child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w900 : FontWeight.w600, color: on ? Ar.accent : JphUi.text(_isDark))),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 6, child: _fill(v, max, _open)),
            SizedBox(width: 46, child: Text(_s(v), textAlign: TextAlign.end, style: _bold)),
          ]),
        ),
      );

  Widget _versus(String label, String v, String others) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(flex: 3, child: Text(label, style: TextStyle(color: JphUi.text(_isDark)))),
          Expanded(flex: 3, child: Text(v, style: _bold)),
          Expanded(flex: 4, child: Text(others, textAlign: TextAlign.end, style: _sub)),
        ]),
      );

  /// parts of one whole, a thin gap between them
  Widget _split(List<(num, Color)> parts, {double h = 12}) => Row(children: [
        for (final (i, p) in parts.where((x) => x.$1 > 0).indexed) ...[
          if (i > 0) const SizedBox(width: 2),
          Expanded(flex: math.max(1, p.$1.round()), child: Container(height: h, color: p.$2)),
        ],
      ]);

  Widget _dot(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 5),
        Flexible(child: Text(label, style: _sub)),
      ]);

  Widget _columns(List<num> v, List<String> labels, {bool allNumbers = true}) {
    final max = v.fold<num>(0, (a, b) => b > a ? b : a);
    return Column(children: [
      SizedBox(
        height: 150,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final x in v)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (x > 0 && (allNumbers || x == max))
                  SizedBox(height: 20, child: FittedBox(fit: BoxFit.scaleDown, child: Text(_s(x), style: _bold.copyWith(fontSize: 12.5)))),
                Container(
                  height: max == 0 || x == 0 ? 0 : math.max(2, 126 * x / max).toDouble(),
                  constraints: const BoxConstraints(maxWidth: 24),
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  decoration: BoxDecoration(color: _open, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                ),
              ]),
            ),
        ]),
      ),
      Container(height: 1, color: JphUi.sub(_isDark).withOpacity(0.4)),
      const SizedBox(height: 5),
      Row(children: [
        for (final l in labels)
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: FittedBox(fit: BoxFit.scaleDown, child: Text(l, style: _sub.copyWith(fontSize: 11.5))))),
      ]),
    ]);
  }

  Widget _note(IconData icon, String title, String body, {String? action, VoidCallback? onTap}) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: JphUi.box(_isDark).copyWith(border: Border.all(color: Ar.accent.withOpacity(0.5))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, color: Ar.accent),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: _bold), Text(body, style: _sub)])),
          ]),
          if (action != null) ...[const SizedBox(height: 10), leadBtn(_isDark, action, Icons.add_rounded, onTap)],
        ]),
      );

  /// a rate written after Arabic words: the mark keeps its «%» on the right side of the number
  String _after(String pct) => '\u200E$pct\u200E';

  /// minutes as people say them: 45 د · 4 س 12 د · 2 يوم 3 س
  String _wait(num minutes) {
    final m = minutes.round(), h = m ~/ 60, d = h ~/ 24;
    if (d > 0) return '$d ${tr('يوم')}${h % 24 == 0 ? '' : ' ${h % 24} ${tr('س')}'}';
    return h > 0 ? '$h ${tr('س')}${m % 60 == 0 ? '' : ' ${m % 60} ${tr('د')}'}' : '$m ${tr('د')}';
  }

  String _hour(int h) => '${h == 0 ? 12 : h > 12 ? h - 12 : h}${h < 12 ? tr('ص') : tr('م')}';

  /// under a column: the hour alone; «ص / م» on the first one and at noon only
  String _tick(int h, int first) => h == first || h == 12 ? _hour(h) : '${h == 0 ? 12 : h > 12 ? h - 12 : h}';

  /// the row chosen in this report, or its first
  Map<String, dynamic> _chosen(_R r, List<Map<String, dynamic>> rows, String Function(Map<String, dynamic>) key) =>
      rows.firstWhere((x) => key(x) == _pick[r], orElse: () => rows.first);

  // ------------------------------------------------------------------ الفريق
  List<Widget> _salesTab() {
    final s = _people;
    if (s.isEmpty) return [_empty(tr('مفيش أكشنات في الفترة دي'))];
    final x = _chosen(_R.sales, s, (p) => '${p['id']}');
    // compared with whoever worked in the period (an account with nothing in it would only pull the average down)
    final others = s.where((p) => p['id'] != x['id'] && (_n(p['actions']) > 0 || _n(p['openLeads']) > 0)).toList();
    num avg(String k) => others.isEmpty ? 0 : others.fold<num>(0, (a, p) => a + _n(p[k])) / others.length;
    final replied = others.where((p) => p['firstResponseMin'] != null).toList();
    final all = _n(x['actions']);
    return [
      _chips([for (final p in s) ('${p['id']}', '${p['name']}', _s(_n(p['actions'])))], '${x['id']}', (k) => setState(() => _pick[_R.sales] = k)),
      _card([
        _head('${x['name']}', '${tr('اتوزع عليه')} ${_s(_n(x['assigned']))}'),
        const SizedBox(height: 12),
        _measure(tr('أكشنات'), all, all, _open),
        _measure(tr('ردّ'), _n(x['answered']), all, _open),
        _measure(tr('مردّش'), _n(x['noAnswer']), all, _lost),
        _measure(tr('اجتماع'), _n(x['meetings']), all, _open),
        _measure(tr('إلغاء'), _n(x['cancelled']), all, _lost),
      ]),
      _title(tr('النتيجة')),
      _grid([_box(tr('حجوزات'), _s(_n(x['reservations']))), _box(tr('تعاقدات'), _s(_n(x['deals']))), _box(tr('قيمة التعاقدات'), JphUi.money(x['dealsValue']))]),
      _title(tr('شغله دلوقتي')),
      _grid([
        _box(tr('مفتوح'), _s(_n(x['openLeads']))),
        _box(tr('متأخر'), _s(_n(x['overdue'])), _n(x['openLeads']) == 0 ? null : '${reportPct(_n(x['overdue']), _n(x['openLeads']))} ${tr('من المفتوح')}'),
        _box(tr('أول رد'), x['firstResponseMin'] == null ? '—' : _wait(_n(x['firstResponseMin']))),
      ]),
      if (others.isNotEmpty) ...[
        _title(tr('مقارنة بباقي الفريق')),
        _card([
          _versus(tr('أكشنات'), _s(all), '${tr('متوسط الباقي')} ${_s(avg('actions'))}'),
          _versus(tr('متأخر'), _s(_n(x['overdue'])), '${tr('متوسط الباقي')} ${_s(avg('overdue'))}'),
          if (x['firstResponseMin'] != null && replied.isNotEmpty)
            _versus(tr('أول رد'), _wait(_n(x['firstResponseMin'])),
                '${tr('متوسط الباقي')} ${_wait(replied.fold<num>(0, (a, p) => a + _n(p['firstResponseMin'])) / replied.length)}'),
        ]),
      ],
      Text(tr('«أول رد»: متوسط الوقت من توزيع الليد لحد أول أكشن عليه.'), style: _sub),
    ];
  }

  List<Widget> _hourlyTab() {
    final ppl = ll(_hourly['people'])..sort((a, b) => _n(b['total']).compareTo(_n(a['total'])));
    if (ppl.isEmpty) return [_empty(tr('مفيش أكشنات في الفترة دي'))];
    num at(Map<String, dynamic> p, int h) => _n((p['hours'] as List)[h]);
    final team = [for (var h = 0; h < 24; h++) ppl.fold<num>(0, (a, p) => a + at(p, h))];
    final total = team.fold<num>(0, (a, b) => a + b);
    if (total == 0) return [_empty(tr('مفيش أكشنات في الفترة دي'))];
    final first = team.indexWhere((x) => x > 0), last = team.lastIndexWhere((x) => x > 0);
    final hours = [for (var h = first; h <= last; h++) h];
    final peak = team.indexOf(team.reduce((a, b) => a > b ? a : b));
    // the seven hours in a row with the most work
    var start = 0;
    num best = -1;
    for (var h = 0; h <= 17; h++) {
      final n = team.sublist(h, h + 7).fold<num>(0, (a, b) => a + b);
      if (n > best) {
        best = n;
        start = h;
      }
    }
    final max = [for (final p in ppl) for (final h in hours) at(p, h)].reduce((a, b) => a > b ? a : b);
    return [
      _grid([
        _box(tr('أكشنات'), _s(total)),
        _box(tr('أكتر ساعة'), _hour(peak), '${_s(team[peak])} ${tr('أكشن')}'),
        _box('${_hour(start)} ← ${_hour((start + 7) % 24)}', reportPct(best, total), tr('من الشغل')),
      ]),
      _title(tr('الفريق كله على مدار اليوم')),
      _card([_columns([for (final h in hours) team[h]], [for (final h in hours) _tick(h, first)], allNumbers: false)]),
      _title(tr('كل واحد شغال إمتى؟')),
      _card([
        Row(children: [
          const SizedBox(width: 74),
          for (final h in hours) Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: Text(_tick(h, first), style: _sub.copyWith(fontSize: 11)))),
        ]),
        const SizedBox(height: 4),
        for (final p in ppl)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(children: [
              SizedBox(
                width: 74,
                child: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: JphUi.text(_isDark))),
              ),
              for (final h in hours)
                Expanded(
                  child: Tooltip(
                    message: '${p['name']} · ${_hour(h)}: ${_s(at(p, h))}',
                    child: Container(
                      height: 34,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: at(p, h) == 0 ? null : _open.withOpacity(0.15 + 0.6 * math.sqrt(at(p, h) / max)),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(at(p, h) == 0 ? '·' : _s(at(p, h)), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: at(p, h) == 0 ? JphUi.sub(_isDark) : JphUi.text(_isDark)))),
                    ),
                  ),
                ),
            ]),
          ),
      ]),
      Text(tr('كل ما اللون يقوى، الأكشنات أكتر.'), style: _sub),
    ];
  }

  List<Widget> _distTab() {
    final ppl = ll(_dist['people'])..sort((a, b) => _n(b['total']).compareTo(_n(a['total'])));
    if (ppl.isEmpty) return [_empty(tr('مفيش توزيع في الفترة دي'))];
    // the server names the campaign's own form «فورم الحملة»; every other name is a person
    num form(Map<String, dynamic> p) => ll(p['from']).where((f) => f['name'] == 'فورم الحملة').fold<num>(0, (a, f) => a + _n(f['n']));
    final total = ppl.fold<num>(0, (a, p) => a + _n(p['total'])), forms = ppl.fold<num>(0, (a, p) => a + form(p));
    final max = _n(ppl.first['total']);
    return [
      _grid([
        _box(tr('اتوزع'), _s(total), '${tr('على')} ${ppl.length}'),
        _box(tr('فورم الحملة'), _s(forms), reportPct(forms, total)),
        _box(tr('بالإيد'), _s(total - forms), reportPct(total - forms, total)),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
        child: Wrap(spacing: 16, runSpacing: 4, children: [_dot(_open, tr('فورم الحملة')), _dot(_hand, tr('حد وزّعها بالإيد'))]),
      ),
      for (final p in ppl)
        _card([
          Row(children: [
            Expanded(child: Text('${p['name']}', style: _bold.copyWith(fontSize: 15.5))),
            Text(_s(_n(p['total'])), style: _bold.copyWith(fontSize: 17)),
            const SizedBox(width: 6),
            Text(tr('ليد'), style: _sub),
          ]),
          const SizedBox(height: 9),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(widthFactor: (_n(p['total']) / max).clamp(0.02, 1).toDouble(), child: _split([(form(p), _open), (_n(p['total']) - form(p), _hand)])),
          ),
          const SizedBox(height: 8),
          Text(ll(p['from']).map((f) => '${tr('${f['name']}')} ${f['n']}').join(' · '), style: _sub),
          if (_n(p['turn']) + _n(p['auto']) + _n(p['moved']) > 0)
            Text([
              if (_n(p['turn']) > 0) '${tr('بالدور')} ${p['turn']}',
              if (_n(p['auto']) > 0) '${tr('سحب أوتوماتيك')} ${p['auto']}',
              if (_n(p['moved']) > 0) '${tr('اتنقل من زميل')} ${p['moved']}',
            ].join(' · '), style: _sub),
        ]),
    ];
  }

  static const _yearKeys = [('calls', 'أكشنات'), ('leads', 'ليدز'), ('meetings', 'ميتنجات'), ('meetings_done', 'وصل الميتنج'), ('reservations', 'حجوزات'), ('deals', 'تعاقدات')];
  static const _monthNames = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

  List<Widget> _yearlyTab() {
    final people = _people, months = ll(_yearly['months']);
    if (_yearly['success'] == false) return [_empty('${_yearly['message']}')];
    // up to this month; the months before he started are left out (at least six stay)
    final now = DateTime.now(), end = _n(_yearly['year']) == now.year ? math.min(now.month, months.length) : months.length;
    final started = months.indexWhere((m) => _yearKeys.any((k) => _n(m[k.$1]) > 0));
    final from = math.max(0, math.min(started < 0 ? end - 6 : started, end - 6));
    final shown = [for (var i = from; i < end; i++) i];
    num sum(String k) => months.fold<num>(0, (a, m) => a + _n(m[k]));
    final label = _yearKeys.firstWhere((k) => k.$1 == _yearKey).$2;
    return [
      if (people.isNotEmpty)
        _chips([for (final p in people) ('${p['id']}', '${p['name']}', '')], _yearPerson ?? '', (k) {
          setState(() => _yearPerson = k);
          _loadYearly();
        }),
      if (months.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
      if (months.isNotEmpty) ...[
        _chips([for (final (k, name) in _yearKeys) (k, tr(name), '')], _yearKey, (k) => setState(() => _yearKey = k)),
        _card([
          Text('${tr(label)} — ${lm(_yearly['employee'])['name'] ?? ''} ${_yearly['year'] ?? ''}', style: _bold.copyWith(fontSize: 15.5)),
          const SizedBox(height: 8),
          _columns([for (final i in shown) _n(months[i][_yearKey])], [for (final i in shown) tr(_monthNames[i % 12])]),
        ]),
        _title(tr('مجموع السنة')),
        _grid([for (final (k, name) in _yearKeys) _box(tr(name), _s(sum(k)))]),
      ],
    ];
  }

  // ------------------------------------------------------------------ المصادر
  /// a channel's clients: still worked on · booked or done · cancelled (together: all of them)
  (num, num, num) _parts(Map<String, dynamic> x) {
    final st = lm(x['stages']);
    final won = _n(st['reservation']) + _n(st['done_deal']), lost = _n(st['cancelled']);
    return (_n(x['leads']) - won - lost, won, lost);
  }

  List<Widget> _channelsTab() {
    final ch = ll(_d['channels']);
    if (ch.isEmpty) return [_empty(tr('مفيش ليدز في الفترة دي'))];
    final x = _chosen(_R.channels, ch, (c) => '${c['id']}');
    final total = ch.fold<num>(0, (a, b) => a + _n(b['leads'])), leads = _n(x['leads']);
    final (open, won, lost) = _parts(x);
    final others = ch.where((c) => c['id'] != x['id']).toList();
    final oLeads = total - leads;
    final oWon = others.fold<num>(0, (a, c) => a + _parts(c).$2), oLost = others.fold<num>(0, (a, c) => a + _parts(c).$3);
    return [
      _chips([for (final c in ch) ('${c['id']}', '${c['name']}', _s(_n(c['leads'])))], '${x['id']}', (k) => setState(() => _pick[_R.channels] = k)),
      _card([
        _head('${x['name']}', '${reportPct(leads, total)} ${tr('من كل الليدز')}'),
        const SizedBox(height: 12),
        _measure(tr('كل الليدز'), leads, leads, _open),
        _measure(tr('شغالين عليه'), open, leads, _open),
        _measure(tr('حجز أو صفقة'), won, leads, _won),
        _measure(tr('اتلغى'), lost, leads, _lost),
      ]),
      _title(tr('شغالين عليه في أنهي مرحلة؟')),
      _grid([
        for (final s in stageNames.entries)
          if (!const ['cancelled', 'reservation', 'done_deal'].contains(s.key)) _box(s.value, _s(_n(lm(x['stages'])[s.key]))),
        _box(tr('وحدات محجوزة'), _s(_n(x['reservations']))),
      ]),
      if (oLeads > 0) ...[
        _title(tr('مقارنة بباقي القنوات')),
        _card([
          _versus(tr('نسبة الحجز'), reportPct(won, leads), '${tr('باقي القنوات')} ${_after(reportPct(oWon, oLeads))}'),
          _versus(tr('نسبة الإلغاء'), reportPct(lost, leads), '${tr('باقي القنوات')} ${_after(reportPct(oLost, oLeads))}'),
        ]),
      ],
    ];
  }

  List<Widget> _campaignsTab() {
    final c = ll(_d['campaigns'])..sort((a, b) => _n(b['leads']).compareTo(_n(a['leads'])));
    if (c.isEmpty) return [_empty(tr('مفيش حملات في الفترة دي — ضيفها من الإعدادات'))];
    final x = _chosen(_R.campaigns, c, (r) => '${r['id']}');
    final total = c.fold<num>(0, (a, b) => a + _n(b['leads'])), leads = _n(x['leads']), max = math.max(leads, math.max(_n(x['reservations']), _n(x['deals'])));
    final free = _n(x['cost']) == 0;
    void pick(String k) => setState(() => _pick[_R.campaigns] = k);
    return [
      _chips([for (final r in c) ('${r['id']}', '${r['name']}', _s(_n(r['leads'])))], '${x['id']}', pick),
      _card([
        _head('${x['name']}', '${reportPct(leads, total)} ${tr('من ليدز الحملات')}'),
        if (x['channelName'] != null || x['projectName'] != null) Text([x['channelName'], x['projectName']].where((v) => v != null).join(' • '), style: _sub),
        const SizedBox(height: 12),
        _measure(tr('ليدز'), leads, max, _open),
        _measure(tr('حجوزات'), _n(x['reservations']), max, _won),
        _measure(tr('تعاقدات'), _n(x['deals']), max, _won),
      ]),
      _title(tr('الفلوس')),
      _grid([
        _box(tr('التكلفة'), JphUi.money(x['cost'])),
        _box(tr('تكلفة الليد'), free || x['cpl'] == null ? '—' : JphUi.money(x['cpl'])),
        _box(tr('تكلفة التعاقد'), free || x['cpa'] == null ? '—' : JphUi.money(x['cpa'])),
        _box(tr('المبيعات'), JphUi.money(x['salesValue'])),
        _box(tr('عمولتنا'), JphUi.money(x['commission'])),
        _box(tr('العائد'), x['roi'] == null ? '—' : '${x['roi']}%'),
      ]),
      if (free)
        _note(Icons.info_rounded, tr('الحملة دي مالهاش مصروف متسجل'), tr('من غيره مش هنعرف تكلفة الليد ولا العائد.'),
            action: ProjectMarketingPage.canOpen ? tr('سجّل مصروف الحملة') : null,
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => CampaignSpendPage(campaignId: '${x['id']}', name: '${x['name']}')));
              if (mounted) _load();
            }),
      _title(tr('مقارنة الحملات بعدد الليدز')),
      _card([for (final r in c) _rank('${r['name']}', _n(r['leads']), _n(c.first['leads']), on: r['id'] == x['id'], onTap: () => pick('${r['id']}'))]),
      Text(tr('العائد = (عمولتنا من التعاقدات − تكلفة الحملة) ÷ التكلفة.'), style: _sub),
    ];
  }

  // ------------------------------------------------------------------ العملاء
  List<Widget> _stagesTab() {
    final f = lm(_d['funnel']);
    final total = f.values.fold<num>(0, (a, b) => a + _n(b));
    if (total == 0) return [_empty(tr('مفيش ليدز في الفترة دي'))];
    final booked = _n(f['reservation']), done = _n(f['done_deal']), lost = _n(f['cancelled']), won = booked + done, open = total - won - lost;
    final stages = [
      for (final s in stageNames.entries)
        if (!const ['cancelled', 'reservation', 'done_deal'].contains(s.key)) (s.value, _n(f[s.key])),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [
      _card([
        Text(tr('العملاء اللي اتضافوا في الفترة'), style: _sub),
        Text(_s(total), style: _bold.copyWith(fontSize: 32)),
        const SizedBox(height: 8),
        _split([(open, _open), (won, _won), (lost, _lost)], h: 18),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (label, v, c) in [(tr('شغالين عليه'), open, _open), (tr('حجز أو صفقة'), won, _won), (tr('اتلغى'), lost, _lost)])
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _dot(c, label),
                Row(children: [Text(_s(v), style: _bold.copyWith(fontSize: 18)), const SizedBox(width: 6), Text(reportPct(v, total), style: _sub)]),
              ]),
            ),
        ]),
      ]),
      _title(tr('اللي شغالين عليهم واقفين فين؟')),
      _card([for (final s in stages) _rank(s.$1, s.$2, stages.first.$2)]),
      _title(tr('وصلوا للآخر')),
      _grid([_box(stageNames['reservation'] ?? tr('حجز'), _s(booked)), _box(stageNames['done_deal'] ?? tr('صفقة مكتملة'), _s(done)), _box(stageNames['cancelled'] ?? tr('إلغاء'), _s(lost))]),
    ];
  }

  List<Widget> _delaysTab() {
    final d = ll(_d['delays']);
    if (d.isEmpty) return [_empty(tr('مفيش متابعات متأخرة 👌'))];
    final by = <String, int>{};
    for (final x in d) {
      by['${x['salesName']}'] = (by['${x['salesName']}'] ?? 0) + 1;
    }
    final people = by.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final who = by.containsKey(_pick[_R.delays]) ? _pick[_R.delays]! : people.first.key;
    final mine = d.where((x) => '${x['salesName']}' == who).toList()..sort((a, b) => _n(b['hours']).compareTo(_n(a['hours'])));
    return [
      _card([
        Text(tr('متابعات متأخرة دلوقتي'), style: _sub),
        // the server sends the 300 oldest at most
        Text(d.length >= 300 ? '+300' : '${d.length}', style: _bold.copyWith(fontSize: 32)),
        Text('${people.first.key}: ${_after(reportPct(people.first.value, d.length))}', style: _sub),
      ]),
      _title(tr('عند مين؟')),
      _card([for (final p in people) _rank(p.key, p.value, people.first.value, on: p.key == who, onTap: () => setState(() => _pick[_R.delays] = p.key))]),
      _title('$who — ${tr('الأقدم الأول')}'),
      for (final x in mine)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => openLead(context, '${x['leadId']}'),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: JphUi.box(_isDark),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${x['leadName']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: _bold.copyWith(fontSize: 15)),
                    Text('${x['stageAr']} · ${tr('كان المفروض')} ${whenAr(x['nextAt'])}', style: _sub),
                  ]),
                ),
                const SizedBox(width: 8),
                Column(children: [
                  Text(_n(x['hours']) >= 24 ? '${_n(x['hours']) ~/ 24}' : '${x['hours']}', style: _bold.copyWith(fontSize: 18)),
                  Text(_n(x['hours']) >= 24 ? tr('يوم') : tr('ساعة'), style: _sub),
                ]),
                if ('${x['phone'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  IconButton.outlined(tooltip: tr('اتصال'), onPressed: () => callPhone('${x['phone']}', leadId: x['leadId']), icon: Icon(Icons.phone_rounded, color: Ar.accent)),
                ],
              ]),
            ),
          ),
        ),
    ];
  }

  List<Widget> _reasonsTab() {
    final r = ll(_d['cancelReasons']);
    if (r.isEmpty) return [_empty(tr('مفيش إلغاءات في الفترة دي'))];
    final total = r.fold<num>(0, (a, b) => a + _n(b['n'])), top = _n(r.first['n']);
    return [
      _card([
        Text(tr('عملاء اتلغوا في الفترة'), style: _sub),
        Text(_s(total), style: _bold.copyWith(fontSize: 32)),
        Text('${reportPct(top, total)} — «${r.first['name']}»', style: TextStyle(color: JphUi.text(_isDark))),
      ]),
      _title(tr('اتلغوا ليه؟')),
      _card([for (final x in r) _measure('${x['name']}', _n(x['n']), top, _open, note: reportPct(_n(x['n']), total))]),
      if (r.first['name'] == 'مش مهتم' && top * 2 > total)
        _note(Icons.lightbulb_rounded, tr('«مش مهتم» سبب عام'), tr('لو اتقسم (السعر · المكان · التشطيب · نظام الدفع) هتعرف بيرفضوا ليه.')),
    ];
  }

  // ------------------------------------------------------------------ → Excel (and the export log): every column of the open report
  Future<void> _export() async {
    final (kind, name, head, rows) = _sheet;
    await exportTable(context, kind, '$name ${_day(_from)} - ${_day(_to)}', head, rows, filters: {'from': _day(_from), 'to': _day(_to)});
  }

  _Sheet get _sheet {
    String n(Object? v) => '${v ?? 0}';
    String opt(Object? v, {bool money = false}) => v == null ? '—' : money ? JphUi.money(v) : '$v%';
    final person = tr('مندوب المبيعات');
    switch (_tab) {
      case _R.sales:
        return ('sales', tr('تقرير السيلز'),
          [person, tr('اتوزع عليه'), tr('أكشنات'), tr('ردّ'), tr('مردّش'), tr('اجتماع'), tr('إلغاء'), tr('حجوزات'), tr('تعاقدات'), tr('قيمة التعاقدات'), tr('مفتوح'), tr('متأخر'), tr('أول رد (دقيقة)')],
          [
            for (final x in _people)
              ['${x['name']}', n(x['assigned']), n(x['actions']), n(x['answered']), n(x['noAnswer']), n(x['meetings']), n(x['cancelled']), n(x['reservations']),
                n(x['deals']), JphUi.money(x['dealsValue']), n(x['openLeads']), n(x['overdue']), x['firstResponseMin'] == null ? '—' : n(x['firstResponseMin'])],
          ]);
      case _R.hourly:
        return ('hourly', tr('الشغل ساعة بساعة'), [person, for (var h = 0; h < 24; h++) _hour(h), tr('المجموع')],
          [for (final p in ll(_hourly['people'])) ['${p['name']}', for (var h = 0; h < 24; h++) '${(p['hours'] as List)[h]}', '${p['total']}']]);
      case _R.dist:
        return ('distribution', tr('تقرير التوزيع'), [person, tr('اتوزع عليه'), tr('بالدور'), tr('سحب أوتوماتيك'), tr('اتنقل من زميل'), tr('من مين')],
          [for (final p in ll(_dist['people'])) ['${p['name']}', '${p['total']}', '${p['turn']}', '${p['auto']}', '${p['moved']}', ll(p['from']).map((f) => '${f['name']}: ${f['n']}').join(tr('، '))]]);
      case _R.yearly:
        return ('yearly', 'الأداء السنوي ${lm(_yearly['employee'])['name'] ?? ''}',
          [tr('الشهر'), tr('اتوزع عليه'), tr('أكشنات'), tr('ميتنجات'), tr('وصل الميتنج'), tr('حجوزات'), tr('تعاقدات')],
          [
            for (final (i, m) in ll(_yearly['months']).indexed)
              [tr(_monthNames[i % 12]), '${m['leads']}', '${m['calls']}', '${m['meetings']}', '${m['meetings_done']}', '${m['reservations']}', '${m['deals']}'],
          ]);
      case _R.channels:
        final ch = ll(_d['channels']);
        final total = ch.fold<num>(0, (a, b) => a + _n(b['leads']));
        return ('channels', tr('تقرير القنوات'), [tr('القناة'), tr('ليدز'), '%', ...stageNames.values, tr('حجوزات')],
          [for (final x in ch) ['${x['name']}', '${x['leads']}', reportPct(_n(x['leads']), total), for (final k in stageNames.keys) n(lm(x['stages'])[k]), n(x['reservations'])]]);
      case _R.campaigns:
        return ('campaigns', tr('تقرير الحملات'),
          [tr('الحملة'), tr('القناة'), tr('التكلفة'), tr('ليدز'), tr('تكلفة الليد'), tr('حجوزات'), tr('تعاقدات'), tr('تكلفة التعاقد'), tr('المبيعات'), tr('عمولتنا'), tr('العائد')],
          [
            for (final x in ll(_d['campaigns']))
              ['${x['name']}', '${x['channelName'] ?? '—'}', JphUi.money(x['cost']), '${x['leads']}', opt(x['cpl'], money: true), '${x['reservations']}', '${x['deals']}',
                opt(x['cpa'], money: true), JphUi.money(x['salesValue']), JphUi.money(x['commission']), opt(x['roi'])],
          ]);
      case _R.stages:
        final f = lm(_d['funnel']);
        return ('stages', tr('المراحل'), [tr('المرحلة'), tr('العدد')], [for (final s in stageNames.entries) [s.value, n(f[s.key])]]);
      case _R.delays:
        return ('delays', tr('تقرير التأخير'), [person, tr('العميل'), tr('المرحلة'), tr('كان المفروض'), tr('متأخر')],
          [
            for (final x in ll(_d['delays']))
              ['${x['salesName']}', '${x['leadName']}', '${x['stageAr']}', whenAr(x['nextAt']), _n(x['hours']) >= 24 ? '${_n(x['hours']) ~/ 24} يوم' : '${x['hours']} ساعة'],
          ]);
      case _R.reasons:
        return ('reasons', tr('أسباب الإلغاء'), [tr('السبب'), tr('العدد')], [for (final x in ll(_d['cancelReasons'])) ['${x['name']}', n(x['n'])]]);
    }
  }
}
