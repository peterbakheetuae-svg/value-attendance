import '../../widgets/side_sheet.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import '../../services/app_controller.dart';
import '../../services/api_service.dart';
import '../../services/jph_bridge.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_ui_widgets.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/pick_squares.dart';
import '../leads/connection_path.dart' show pathSub, pathText;
import '../../widgets/glass_ui.dart';
import 'kpi_periods_page.dart' show KpiMonthsView;
import 'kpi_templates_page.dart' show KpiTemplatePage;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «KPI» — everything about performance on one page (owner, 2026-12-27; it was three pages): the sections as squares —
/// 1) KPIs per job position (set by hand or started from a template), 2) employee performance (targets, actuals,
/// achievement, trend), 3) evaluations (manager / HR, comments, history) — and «قفل الشهور» as a small button at the top.
/// Whoever sees nobody else's performance gets his own and his evaluations only.
/// Missing results are never shown as zero: they show as "لم يُقيَّم".
class KpiPage extends StatefulWidget {
  const KpiPage({super.key, this.section, this.months = false, this.now});

  /// opens on this section (positions / performance / evaluations)
  final KpiSection? section;

  /// opens on «قفل الشهور»
  final bool months;

  /// for tests: «today» (the running month can not be closed)
  final DateTime? now;

  /// the menu entries: whoever sets the KPIs or sees others' performance, and those who close the months
  static bool get canOpen => _seesOthers || ApiService.ownerOrAdminOfficer;
  static bool get _seesOthers => ApiService.can('kpi.config') || ApiService.can('kpi.read_all') || ApiService.can('kpi.read_team');

  @override
  State<KpiPage> createState() => _KpiPageState();
}

enum KpiSection { positions, performance, evaluations }

const _measure = {'count': 'عدد', 'percent': 'نسبة %', 'amount_egp': 'مبلغ (ج.م)', 'score': 'درجة'};
const _dims = {
  'discipline': 'الانضباط',
  'attendance': 'الحضور',
  'communication': 'التواصل',
  'followUp': 'المتابعة',
  'teamwork': 'العمل الجماعي',
  'salesPerformance': 'أداء المبيعات',
  'initiative': 'المبادرة',
  'professionalBehavior': 'السلوك المهني',
};
const _dimCols = {
  'discipline': 'discipline', 'attendance': 'attendance', 'communication': 'communication', 'followUp': 'follow_up',
  'teamwork': 'teamwork', 'salesPerformance': 'sales_performance', 'initiative': 'initiative', 'professionalBehavior': 'professional_behavior',
};

String _two(int v) => v.toString().padLeft(2, '0');
String _monthKey(DateTime d) => '${d.year}-${_two(d.month)}';
const _monthsAr = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
String _monthLabel(String period) {
  final d = DateTime.tryParse(period.length == 7 ? '$period-01' : period);
  return d == null ? period : '${_monthsAr[d.month - 1]} ${d.year}';
}
/// only some of the KPIs have a value: how much of the 100% weight they cover is shown beside the score
bool kpiPartial(Object? evaluatedWeight) => evaluatedWeight is num && evaluatedWeight < 99.99;

String _num(Object? v) {
  final n = num.tryParse('${v ?? ''}');
  if (n == null) return '—';
  return n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
}

void _snack(BuildContext context, Map<String, dynamic> r) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text('${r['message'] ?? ''}'),
    backgroundColor: r['success'] == true ? Ar.green : Ar.red,
  ));
}

Widget _sheet(BuildContext ctx, String title, List<Widget> children) {
  final isDark = Provider.of<AppController>(ctx, listen: false).isDark;
  return Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
    child: Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.9),
      decoration: BoxDecoration(
        color: isDark ? Ar.grey.shade900.withOpacity(0.98) : Colors.white.withOpacity(0.98),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Material(type: MaterialType.transparency, child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Ar.grey.shade400, borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          ...children,
        ]),
      )),
    ),
  );
}

Widget _primaryButton(String label, VoidCallback onTap, {Color? color}) => SizedBox(
      height: 52,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(backgroundColor: color ?? AppColors.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16)),
      ),
    );

/// Same picker + bottom-sheet list as every other list in the app.
Widget _pick(BuildContext ctx, String label, IconData icon, String? value, Map<String, String> options, ValueChanged<String> onChanged) {
  final isDark = Provider.of<AppController>(ctx, listen: false).isDark;
  return JphUi.picker(
    isDark: isDark,
    icon: icon,
    iconColor: Ar.accent,
    label: label,
    value: options[value] ?? 'اختار',
    onTap: () async {
      final v = await JphUi.sheet<String>(ctx, isDark, label, [for (final e in options.entries) (e.key, e.value, icon)],
          selected: value, icon: icon);
      if (v != null) onChanged(v);
    },
  );
}

// the app's field (JphUi.field) — the theme's outline; the label floats into it
InputDecoration _input(String label) => InputDecoration(labelText: txs(label), floatingLabelBehavior: FloatingLabelBehavior.auto);

class _KpiPageState extends State<KpiPage> with SingleTickerProviderStateMixin {
  final List<KpiSection> _sections = [if (KpiPage.canOpen) KpiSection.positions, KpiSection.performance, KpiSection.evaluations];
  late final TabController _tabs = TabController(length: _sections.length, vsync: this, initialIndex: _sections.indexOf(widget.section ?? _sections.first).clamp(0, _sections.length - 1));
  late bool _months = widget.months && KpiPage.canOpen;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  static (String, IconData, Color) _look(KpiSection x) => switch (x) {
        KpiSection.positions => ('المؤشرات', Icons.work_rounded, const Color(0xFFFF6A3D)),
        KpiSection.performance => ('الأداء', Icons.insights_rounded, const Color(0xFF4FCF73)),
        KpiSection.evaluations => ('التقييمات', Icons.star_rounded, const Color(0xFFF7A928)),
      };

  void _about() {
    final (title, text) = _months
        ? ('قفل الشهور', 'الشهر المقفول مفيش فيه تعديل ولا إعادة حساب. الفتح محتاج سبب مكتوب، وكل قفل وفتح بيتسجّل. الشهر الجاري بيتقفل بعد ما يخلص.')
        : switch (_sections[_tabs.index]) {
            KpiSection.positions => ('المؤشرات', 'لكل وظيفة مؤشرات بأوزان مجموعها 100% وهدف شهري لكل مؤشر. أي تعديل بيعمل نسخة جديدة، والشهور اللي فاتت بتفضل زي ما هي.'),
            KpiSection.performance => ('الأداء', 'نسبة كل موظف من أهداف وظيفته في الشهر. لو فيه مؤشرات لسه ماتقيّمتش بيتكتب النسبة محسوبة من كام في المية من الوزن.'),
            KpiSection.evaluations => ('التقييمات', 'تقييم الموظف بالنجوم على 8 نقط مع تعليق وخطة تحسين. المسودة مابتظهرش للموظف غير لما تتنشر.'),
          };
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('تمام'))],
      ),
    );
  }

  void _go(int i) {
    if (_months) setState(() => _months = false);
    _tabs.animateTo(i);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    return AppBackground(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: const Text('KPI', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
            actions: [
              if (KpiPage.canOpen)
                Center(child: FilterTab(isDark: isDark, selected: _months, icon: Icons.event_available_rounded, label: 'قفل الشهور', onTap: () => setState(() => _months = !_months))),
              IconButton(tooltip: txs('شرح'), icon: const Icon(Icons.info_outline_rounded), onPressed: _about),
            ],
          ),
          body: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: AnimatedBuilder(
                animation: _tabs,
                builder: (_, __) => GlassTileGrid(isDark: isDark, cols: _sections.length, items: [
                  for (final (i, x) in _sections.indexed)
                    GlassTileItem(_look(x).$1, _look(x).$2, _look(x).$3, selected: !_months && _tabs.index == i, onTap: () => _go(i)),
                ]),
              ),
            ),
            Expanded(
              child: _months
                  ? KpiMonthsView(now: widget.now)
                  // a swipe right / left moves between the sections too
                  : TabBarView(controller: _tabs, children: [
                      for (final x in _sections)
                        switch (x) {
                          KpiSection.positions => const _PositionsTab(),
                          KpiSection.performance => const _PerformanceTab(),
                          KpiSection.evaluations => const _EvaluationsTab(),
                        },
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}

Widget _tile(bool isDark, Widget child, {double pad = 12}) =>
    Container(margin: const EdgeInsets.only(bottom: 8), padding: EdgeInsets.all(pad), decoration: Glass.tile(isDark, r: 14), child: child);

/// green from the target up, amber from 70, red below, grey while there is no result
Color _scoreColor(num? v) => v == null ? Ar.grey : v >= 100 ? Ar.green : v >= 70 ? Ar.amber : Ar.red;

/// a result as a ring; no result is a dash, never a zero
Widget _ring(bool isDark, num? v, {double size = 56, double font = 12}) => SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(value: ((v ?? 0) / 100).clamp(0, 1).toDouble(), strokeWidth: 5, strokeCap: StrokeCap.round,
              color: _scoreColor(v), backgroundColor: JphUi.sub(isDark).withValues(alpha: 0.22)),
        ),
        MediaQuery.withNoTextScaling(child: Text(v == null ? '—' : '${_num(v)}%', style: TextStyle(fontSize: font, height: 1, fontWeight: FontWeight.w900, color: JphUi.ink(isDark, _scoreColor(v))))),
      ]),
    );

// ============================================================ 1) KPIs per job position
class _PositionsTab extends StatefulWidget {
  const _PositionsTab();
  @override
  State<_PositionsTab> createState() => _PositionsTabState();
}

class _PositionsTabState extends State<_PositionsTab> {
  List<Map<String, dynamic>> _positions = [], _defs = [], _sets = [];
  bool _canConfig = false, _loading = true;
  String _error = '';
  String? _key;

  /// the positions a template exists for
  Set<String> _templates = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _l(Object? v) => ((v as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await ApiService.post({'action': 'kpi_setup'});
    final t = r['canConfig'] == true ? await ApiService.post({'action': 'kpi_templates'}) : const <String, dynamic>{};
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = r['success'] == true ? '' : '${r['message'] ?? ''}';
      _positions = _l(r['positions']).where((p) => p['key'] != 'owner').toList();
      _defs = _l(r['definitions']);
      _sets = _l(r['sets']);
      _canConfig = r['canConfig'] == true;
      _templates = _l(t['templates']).map((x) => '${x['role_key']}').toSet();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error.isNotEmpty) return Center(child: Text(_error));
    final isDark = Provider.of<AppController>(context).isDark;
    // opens on the first position that has KPIs
    final p = _positions.where((x) => x['key'] == _key).firstOrNull ?? _positions.where((x) => _setOf(x) != null).firstOrNull ?? _positions.firstOrNull;
    final set = p == null ? null : _setOf(p), items = _l(set?['items']);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 32),
        children: [
          PickSquares(isDark: isDark, items: [
            for (final x in _positions)
              PickSquare('${x['name_ar']}', _setOf(x) == null ? 'مفيش مؤشرات' : '${_l(_setOf(x)!['items']).length} مؤشر', PickSquares.roleIcon(x['key'], x['base_key']),
                  selected: x == p, onTap: () => setState(() => _key = '${x['key']}')),
          ]),
          const SizedBox(height: 3),
          if (p != null)
            _tile(
              isDark,
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: pathText(isDark, '${p['name_ar']}', size: 16, w: FontWeight.w900)),
                  if (set != null) pathSub(isDark, '${items.length} مؤشر · نسخة ${set['version']}'),
                ]),
                if (set == null)
                  pathSub(isDark, 'لسه مفيش مؤشرات للوظيفة دي، فموظفيها مالهمش نسبة أداء.')
                else ...[
                  const SizedBox(height: 9),
                  _weights(items),
                  const SizedBox(height: 6),
                  for (final (i, k) in items.indexed) _kpi(isDark, k, PickSquares.colorAt(i)),
                ],
              ]),
            ),
          if (_canConfig && p != null)
            Row(children: [
              FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.tune_rounded, label: set == null ? 'حدد المؤشرات' : 'عدّل المؤشرات', onTap: () => _editSet(p, items)),
              if (_templates.contains(p['key'])) ...[
                const SizedBox(width: 8),
                FilterTab(isDark: isDark, expand: true, icon: Icons.view_list_rounded, label: 'ابدأ من قالب', onTap: () => _fromTemplate(p, items.length)),
              ],
            ]),
        ],
      ),
    );
  }

  Map<String, dynamic>? _setOf(Map<String, dynamic> p) => _sets.where((s) => s['position_key'] == p['key']).firstOrNull;

  /// how the 100% is shared: a piece per KPI, in the colour of its square below
  Widget _weights(List<Map<String, dynamic>> items) => ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: SizedBox(
          height: 22,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, k) in items.indexed)
              if (((k['weight'] as num?) ?? 0) > 0)
                Expanded(
                  flex: ((k['weight'] as num) * 100).round().clamp(1, 1000000),
                  child: Container(
                    margin: EdgeInsetsDirectional.only(end: i == items.length - 1 ? 0 : 2),
                    alignment: Alignment.center,
                    color: PickSquares.colorAt(i),
                    child: (k['weight'] as num) < 8
                        ? null
                        : Text(_num(k['weight']), maxLines: 1, style: const TextStyle(fontSize: 11.5, height: 1, fontWeight: FontWeight.w900, color: Color(0xFF1B1B1B))),
                  ),
                ),
          ]),
        ),
      );

  Widget _kpi(bool isDark, Map<String, dynamic> k, Color c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Container(width: 11, height: 11, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 9),
          Expanded(flex: 7, child: pathText(isDark, '${k['nameAr']}', size: 13.5, w: FontWeight.w700)),
          const SizedBox(width: 8),
          Expanded(flex: 4, child: pathSub(isDark, 'الهدف ${_num(k['target'])}${k['measurementType'] == 'percent' ? '%' : k['measurementType'] == 'count' ? '' : ' ${_measure[k['measurementType']] ?? ''}'}')),
          // the weights one under the other
          SizedBox(width: 46, child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: pathText(isDark, '${_num(k['weight'])}%', w: FontWeight.w900))),
        ]),
      );

  Future<void> _fromTemplate(Map<String, dynamic> p, int current) async {
    final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => KpiTemplatePage(roleKey: '${p['key']}', roleName: '${p['name_ar']}', current: current)));
    if (done == true) _load();
  }

  Future<void> _newDefinition() async {
    final name = TextEditingController();
    String type = 'count';
    bool higher = true;
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => _sheet(ctx, 'مؤشر أداء جديد', [
            TextField(controller: name, decoration: _input('اسم المؤشر *')),
            const SizedBox(height: 10),
            _pick(ctx, 'طريقة القياس', Icons.straighten_rounded, type, _measure, (v) => set(() => type = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: higher, title: const Text('كل ما الرقم يزيد يبقى أحسن'), onChanged: (v) => set(() => higher = v)),
            const SizedBox(height: 12),
            _primaryButton('حفظ', () async {
              if (name.text.trim().length < 2) return;
              final r = await ApiService.post({'action': 'kpi_add_definition', 'nameAr': name.text.trim(), 'measurementType': type, 'higherIsBetter': higher});
              if (ctx.mounted) {
                _snack(ctx, r);
                if (r['success'] == true) Navigator.pop(ctx);
              }
            }),
          ])),
    );
    await _load();
  }

  Future<void> _editSet(Map<String, dynamic> pos, List<Map<String, dynamic>> current) async {
    final chosen = <String, (TextEditingController, TextEditingController)>{
      for (final i in current) '${i['kpiId']}': (TextEditingController(text: _num(i['weight'])), TextEditingController(text: _num(i['target']))),
    };
    String? error;
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final total = chosen.values.fold<double>(0, (s, c) => s + (double.tryParse(c.$1.text) ?? 0));
        return _sheet(ctx, 'مؤشرات وظيفة ${pos['name_ar']}', [
          Text('اختار المؤشرات وحدد الوزن (المجموع 100%) والهدف الشهري', style: TextStyle(color: JphUi.subOf(context))),
          const SizedBox(height: 8),
          ..._defs.map((d) {
            final id = '${d['id']}';
            final on = chosen.containsKey(id);
            return Column(children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: on,
                title: Text('${d['name_ar']}'),
                subtitle: Text(_measure[d['measurement_type']] ?? ''),
                onChanged: (v) => set(() => v == true
                    ? chosen[id] = (TextEditingController(), TextEditingController())
                    : chosen.remove(id)),
              ),
              if (on)
                Row(children: [
                  Expanded(child: TextField(controller: chosen[id]!.$1, keyboardType: TextInputType.number, decoration: _input('الوزن %'), onChanged: (_) => set(() {}))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: chosen[id]!.$2, keyboardType: TextInputType.number, decoration: _input('الهدف'))),
                ]),
              const SizedBox(height: 6),
            ]);
          }),
          TextButton.icon(
            onPressed: () async {
              await _newDefinition();
              if (ctx.mounted) set(() {}); // the new one is in the list, what was typed stays
            },
            icon: const Icon(Icons.add_chart_rounded),
            label: const Text('مؤشر جديد'),
          ),
          Text('مجموع الأوزان: ${_num(total)}%', textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w700, color: (total - 100).abs() < 0.01 ? Ar.green : Ar.amber)),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: Ar.red))),
          const SizedBox(height: 12),
          _primaryButton('حفظ المؤشرات', () async {
            final items = <Map<String, dynamic>>[];
            for (final e in chosen.entries) {
              final w = double.tryParse(e.value.$1.text), t = double.tryParse(e.value.$2.text);
              if (w == null || w <= 0 || t == null || t <= 0) {
                set(() => error = 'اكتب وزن وهدف أكبر من صفر لكل مؤشر');
                return;
              }
              items.add({'kpiId': e.key, 'weight': w, 'target': t});
            }
            if (items.isEmpty || (total - 100).abs() > 0.01) {
              set(() => error = 'لازم مؤشر واحد على الأقل ومجموع الأوزان 100%');
              return;
            }
            final r = await ApiService.post({'action': 'kpi_save_set', 'positionKey': pos['key'], 'name': 'مؤشرات ${pos['name_ar']}', 'items': items});
            if (ctx.mounted) {
              _snack(ctx, r);
              if (r['success'] == true) Navigator.pop(ctx);
            }
          }),
        ]);
      }),
    );
    _load();
  }
}

// ============================================================ 2) employee performance
class _PerformanceTab extends StatefulWidget {
  const _PerformanceTab();
  @override
  State<_PerformanceTab> createState() => _PerformanceTabState();
}

class _PerformanceTabState extends State<_PerformanceTab> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool get _canSeeOthers => JphBridge.session.has('kpi.read_all') || JphBridge.session.has('kpi.read_team');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_canSeeOthers) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final r = await ApiService.post({'action': 'kpi_overview', 'month': _monthKey(_month)});
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = ((r['employees'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    });
  }

  void _go(int by) {
    setState(() => _month = DateTime(_month.year, _month.month + by));
    _load();
  }

  Widget _monthBar(bool isDark) => _tile(
        isDark,
        pad: 2,
        Row(children: [
          IconButton(tooltip: txs('الشهر اللي قبله'), icon: const Icon(Icons.chevron_right), onPressed: () => _go(-1)),
          Expanded(child: Center(child: pathText(isDark, _monthLabel(_monthKey(_month))))),
          IconButton(tooltip: txs('الشهر اللي بعده'), icon: const Icon(Icons.chevron_left), onPressed: () => _go(1)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    if (!_canSeeOthers) {
      return ListView(padding: const EdgeInsets.fromLTRB(14, 2, 14, 32), children: [
        _monthBar(isDark),
        _EmployeeKpiView(key: ValueKey(_monthKey(_month)), employeeId: JphBridge.myId, month: _monthKey(_month)),
      ]);
    }
    // the highest first, whoever has no result last
    final rows = [..._rows]..sort((a, b) => ((b['weightedScore'] as num?) ?? -1).compareTo((a['weightedScore'] as num?) ?? -1));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 32),
        children: [
          _monthBar(isDark),
          if (_loading)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (rows.isEmpty)
            Center(child: pathSub(isDark, 'مفيش موظفين للعرض'))
          else ...[
            ?_average(isDark, rows),
            LayoutBuilder(builder: (context, c) {
              final n = (c.maxWidth / 118).floor().clamp(2, 8);
              return Column(children: [
                for (var i = 0; i < rows.length; i += n)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var j = i; j < i + n; j++) ...[if (j > i) const SizedBox(width: 8), Expanded(child: j < rows.length ? _person(isDark, rows[j]) : const SizedBox())],
                      ]),
                    ),
                  ),
              ]);
            }),
          ],
        ],
      ),
    );
  }

  /// the average of whoever has a result, and how much of the weight it rests on (null: nobody has one)
  Widget? _average(bool isDark, List<Map<String, dynamic>> rows) {
    final done = rows.where((x) => x['weightedScore'] is num).toList();
    if (done.isEmpty) return null;
    final avg = done.fold<double>(0, (t, x) => t + (x['weightedScore'] as num)) / done.length;
    final weights = done.map((x) => _num(x['evaluatedWeight'])).toSet(), partial = done.any((x) => kpiPartial(x['evaluatedWeight']));
    return _tile(
      isDark,
      Row(children: [
        _ring(isDark, avg, size: 58, font: 13),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            pathText(isDark, 'متوسط الفريق ${_num(avg)}%', size: 15, w: FontWeight.w900),
            pathSub(isDark, [
              '${done.length} من ${rows.length} ليهم نتيجة',
              if (partial) weights.length == 1 ? 'محسوب من ${weights.first}% بس من الوزن' : 'فيه مؤشرات لسه ماتقيّمتش',
            ].join(' · ')),
          ]),
        ),
      ]),
    );
  }

  Widget _person(bool isDark, Map<String, dynamic> x) {
    final e = (x['employee'] as Map).cast<String, dynamic>(), score = x['weightedScore'] as num?;
    final sub = TextStyle(fontSize: 11.5, height: 1.4, fontWeight: FontWeight.w700, color: JphUi.sub(isDark));
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _EmployeeKpiPage(employee: e, month: _monthKey(_month)))).then((_) => _load()),
        child: Container(
          decoration: Glass.tile(isDark, r: 14),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            _ring(isDark, score),
            const SizedBox(height: 7),
            Text('${e['full_name']}', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
            Text('${e['position_name'] ?? e['job_title'] ?? ''}', textAlign: TextAlign.center, style: sub),
            if (score == null)
              Text(x['kpiCount'] == 0 ? 'بدون مؤشرات' : 'لم يُقيَّم', textAlign: TextAlign.center, style: sub)
            else if (kpiPartial(x['evaluatedWeight']))
              Text('من ${_num(x['evaluatedWeight'])}% من الوزن', textAlign: TextAlign.center, style: sub),
          ]),
        ),
      ),
    );
  }
}

class _EmployeeKpiPage extends StatelessWidget {
  final Map<String, dynamic> employee;
  final String month;
  const _EmployeeKpiPage({required this.employee, required this.month});

  @override
  Widget build(BuildContext context) => AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: Text('${employee['full_name']}')),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            _EmployeeKpiView(employeeId: '${employee['id']}', month: month),
          ]),
        ),
      );
}

/// One employee, one month: KPI items, overall score, change vs. last month, 6-month trend chart.
class _EmployeeKpiView extends StatefulWidget {
  final String employeeId;
  final String month;
  const _EmployeeKpiView({super.key, required this.employeeId, required this.month});
  @override
  State<_EmployeeKpiView> createState() => _EmployeeKpiViewState();
}

class _EmployeeKpiViewState extends State<_EmployeeKpiView> {
  Map<String, dynamic>? _d;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ApiService.post({'action': 'kpi_employee', 'id': widget.employeeId, 'month': widget.month});
    if (!mounted) return;
    setState(() {
      _d = r['success'] == true ? r : null;
      _error = r['success'] == true ? '' : '${r['message'] ?? ''}';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error.isNotEmpty) return Center(child: Text(_error));
    if (_d == null) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
    final cur = (_d!['current'] as Map).cast<String, dynamic>();
    final items = ((cur['items'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    final trend = ((_d!['trend'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    final canEnter = _d!['canEnter'] == true;
    final score = cur['weightedScore'];
    final change = _d!['change'];
    if (items.isEmpty) {
      return GlassCard(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text('مفيش مؤشرات أداء محددة لوظيفة الموظف ده', textAlign: TextAlign.center, style: TextStyle(color: JphUi.subOf(context))),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GlassCard(
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('الأداء العام', style: TextStyle(fontWeight: FontWeight.w600)),
            Text(score == null ? 'لم يُقيَّم بعد' : '${_num(score)}%',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: AppColors.primary)),
            // a part of the KPIs only is known yet: the score is said to be of that part, never read as the whole performance
            if (score != null && kpiPartial(cur['evaluatedWeight']))
              Text('محسوبة من ${_num(cur['evaluatedWeight'])}% بس من الوزن — الباقي لسه ما اتقيّمش', style: const TextStyle(fontSize: 12)),
          ])),
          if (change != null)
            Column(children: [
              Icon((change as num) >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded, color: change >= 0 ? Ar.green : AppColors.error),
              Text('${change >= 0 ? '+' : ''}${_num(change)}% عن الشهر اللي فات', style: const TextStyle(fontSize: 11)),
            ]),
        ]),
      ),
      const SizedBox(height: 12),
      GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('آخر 6 شهور', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          SizedBox(
            height: 130,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: trend.map((t) {
              final v = (t['weightedScore'] as num?)?.toDouble();
              final h = v == null ? 4.0 : (v.clamp(0, 120) / 120 * 96).toDouble().clamp(4.0, 96.0);
              return Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(v == null ? '—' : _num(v), style: const TextStyle(fontSize: 10)),
                const SizedBox(height: 2),
                Container(
                  height: h, margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: v == null ? Ar.grey.withOpacity(0.3) : AppColors.primary.withOpacity(0.8),
                    borderRadius: BorderRadius.circular(6)),
                ),
                const SizedBox(height: 4),
                Text(_monthLabel('${t['period']}').split(' ').first, style: const TextStyle(fontSize: 9), overflow: TextOverflow.ellipsis),
              ]));
            }).toList()),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      ...items.map((i) {
        final ach = i['achievementPercent'];
        final state = '${i['state']}';
        final stateAr = {'not_evaluated': 'لم يُقيَّم', 'in_progress': 'جاري', 'completed': 'مكتمل', 'below_target': 'أقل من الهدف'}[state] ?? state;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: GestureDetector(
            onTap: canEnter ? () => _enter(i) : null,
            child: GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${i['nameAr']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  if (i['source'] == 'auto') ...[JphUi.chip('تلقائي', Ar.info), const SizedBox(width: 6)],
                  Text('وزن ${_num(i['weight'])}%', style: const TextStyle(fontSize: 12)),
                  if (canEnter) const Padding(padding: EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.edit_outlined, size: 16)),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: Text('الهدف: ${_num(i['target'])}')),
                  Expanded(child: Text('المحقق: ${i['actual'] == null ? '—' : _num(i['actual'])}')),
                  Text(ach == null ? stateAr : '${_num(ach)}%',
                      style: TextStyle(fontWeight: FontWeight.w800, color: ach == null ? Ar.grey : (ach as num) >= 100 ? Ar.green : Ar.amber)),
                ]),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: GrowTo(value: ach == null ? 0 : ((ach as num) / 100).clamp(0, 1).toDouble(), builder: (v) => LinearProgressIndicator(
                    minHeight: 8,
                    value: v,
                    backgroundColor: Ar.grey.withOpacity(0.2),
                    color: ach != null && ach >= 100 ? Ar.green : AppColors.primary,
                  )),
                ),
              ]),
            ),
          ),
        );
      }),
    ]);
  }

  Future<void> _enter(Map<String, dynamic> i) async {
    final actual = TextEditingController(text: i['actual'] == null ? '' : _num(i['actual']));
    String state = i['state'] == 'below_target' ? 'completed' : '${i['state']}';
    if (state == 'not_evaluated') state = 'in_progress';
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => _sheet(ctx, '${i['nameAr']}', [
            Text('الهدف: ${_num(i['target'])}', textAlign: TextAlign.center),
            const SizedBox(height: 10),
            TextField(controller: actual, keyboardType: TextInputType.number, decoration: _input('المحقق فعلياً')),
            const SizedBox(height: 10),
            _pick(ctx, 'الحالة', Icons.flag_rounded, state, const {
              'in_progress': 'جاري (الشهر لسه)',
              'completed': 'مكتمل',
              'not_evaluated': 'مسح النتيجة (لم يُقيَّم)',
            }, (v) => set(() => state = v)),
            const SizedBox(height: 14),
            _primaryButton('حفظ', () async {
              final v = double.tryParse(actual.text.trim());
              if (state != 'not_evaluated' && (v == null || v < 0)) return;
              final r = await ApiService.post({'action': 'kpi_enter', 'id': i['id'], 'state': state, 'actual': v});
              if (ctx.mounted) {
                _snack(ctx, r);
                if (r['success'] == true) Navigator.pop(ctx);
              }
            }),
          ])),
    );
    _load();
  }
}

// ============================================================ 3) evaluations
class _EvaluationsTab extends StatefulWidget {
  const _EvaluationsTab();
  @override
  State<_EvaluationsTab> createState() => _EvaluationsTabState();
}

class _EvaluationsTabState extends State<_EvaluationsTab> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool get _canWrite => JphBridge.session.has('evaluation.write_all') || JphBridge.session.has('evaluation.write_team');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await ApiService.post({'action': 'eval_list'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = ((r['evaluations'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 32),
        children: [
          if (_canWrite) ...[
            Row(children: [FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.rate_review_rounded, label: 'تقييم جديد', onTap: _newEvaluation)]),
            const SizedBox(height: 10),
          ],
          if (_loading)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (_rows.isEmpty)
            _tile(
              isDark,
              pad: 22,
              Column(children: [
                Icon(Icons.star_outline_rounded, size: 40, color: JphUi.ink(isDark, Ar.amber)),
                const SizedBox(height: 8),
                pathText(isDark, 'مفيش تقييمات لسه'),
                if (_canWrite)
                  Text('قيّم الموظف بالنجوم على 8 نقط، وانشره له أو احفظه مسودة.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.5, color: JphUi.sub(isDark))),
              ]),
            ),
          for (final e in _rows) _evaluation(isDark, e),
        ],
      ),
    );
  }

  Widget _evaluation(bool isDark, Map<String, dynamic> e) {
    final pub = e['status'] == 'published';
    final kind = {'manager': 'المدير المباشر', 'hr': 'الموارد البشرية', 'owner': 'المالك'}[e['evaluator_kind']] ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _show(e),
      child: _tile(
        isDark,
        Row(children: [
          _ring(isDark, e['overallPercent'] as num?, size: 50, font: 11.5),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              pathText(isDark, '${e['employee_name']}'),
              pathSub(isDark, '${_monthLabel('${e['period']}'.substring(0, 7))} · $kind: ${e['evaluator_name']}'),
              pathSub(isDark, pub ? 'اتنشر للموظف' : 'مسودة', color: JphUi.ink(isDark, pub ? Ar.green : Ar.amber)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: JphUi.sub(isDark)),
        ]),
      ),
    );
  }

  Future<void> _show(Map<String, dynamic> e) async {
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _sheet(ctx, '${e['employee_name']} — ${_monthLabel('${e['period']}'.substring(0, 7))}', [
        ..._dims.entries.map((d) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(d.value)),
                ...List.generate(5, (i) => Icon(i < ((e[_dimCols[d.key]] as num?) ?? 0) ? Icons.star_rounded : Icons.star_outline_rounded, color: Ar.amber, size: 20)),
              ]),
            )),
        if ('${e['feedback'] ?? ''}'.isNotEmpty) ...[const SizedBox(height: 10), const Text('التعليق', style: TextStyle(fontWeight: FontWeight.w700)), Text('${e['feedback']}')],
        if ('${e['improvement_plan'] ?? ''}'.isNotEmpty) ...[const SizedBox(height: 10), const Text('خطة التحسين', style: TextStyle(fontWeight: FontWeight.w700)), Text('${e['improvement_plan']}')],
        if (e['status'] != 'published' && e['evaluator_id'] == JphBridge.myId) ...[
          const SizedBox(height: 16),
          _primaryButton('نشر التقييم للموظف', () async {
            final r = await ApiService.post({'action': 'eval_publish', 'id': e['id']});
            if (ctx.mounted) {
              _snack(ctx, r);
              if (r['success'] == true) Navigator.pop(ctx);
            }
          }, color: Ar.green),
        ],
      ]),
    );
    _load();
  }

  Future<void> _newEvaluation() async {
    final now = DateTime.now();
    final ov = await ApiService.post({'action': 'kpi_overview', 'month': _monthKey(now)});
    if (!mounted) return;
    final emps = ((ov['employees'] as List?) ?? const []).whereType<Map>().map((m) => (m['employee'] as Map).cast<String, dynamic>()).toList();
    if (emps.isEmpty) {
      _snack(context, {'success': false, 'message': 'مفيش موظفين تقدر تقيّمهم'});
      return;
    }
    String empId = '${emps.first['id']}';
    String month = _monthKey(now);
    final scores = <String, int>{for (final k in _dims.keys) k: 3};
    final feedback = TextEditingController();
    final plan = TextEditingController();
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        Future<void> save(bool publish) async {
          final r = await ApiService.post({'action': 'eval_save', 'employeeId': empId, 'month': month, 'scores': scores,
            'feedback': feedback.text.trim(), 'improvementPlan': plan.text.trim(), 'publish': publish});
          if (ctx.mounted) {
            _snack(ctx, r);
            if (r['success'] == true) Navigator.pop(ctx);
          }
        }
        return _sheet(ctx, 'تقييم أداء', [
          _pick(ctx, 'الموظف', Icons.badge_rounded, empId, {for (final e in emps) '${e['id']}': '${e['full_name']}'},
              (v) => set(() => empId = v)),
          const SizedBox(height: 10),
          _pick(ctx, 'الشهر', Icons.calendar_month_rounded, month, {
            for (final m in List.generate(3, (i) => _monthKey(DateTime(now.year, now.month - i)))) m: _monthLabel(m),
          }, (v) => set(() => month = v)),
          const SizedBox(height: 8),
          ..._dims.entries.map((d) => Row(children: [
                Expanded(child: Text(d.value)),
                ...List.generate(5, (i) => GestureDetector(
                      onTap: () => set(() => scores[d.key] = i + 1),
                      child: Icon(i < scores[d.key]! ? Icons.star_rounded : Icons.star_outline_rounded, color: Ar.amber, size: 28),
                    )),
              ])),
          const SizedBox(height: 10),
          TextField(controller: feedback, maxLines: 3, decoration: _input('تعليق التقييم')),
          const SizedBox(height: 10),
          TextField(controller: plan, maxLines: 2, decoration: _input('خطة التحسين')),
          const SizedBox(height: 16),
          _primaryButton('حفظ ونشر للموظف', () => save(true)),
          const SizedBox(height: 8),
          SizedBox(height: 48, child: OutlinedButton(
            style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: () => save(false), child: const Text('حفظ كمسودة'))),
        ]);
      }),
    );
    _load();
  }
}
