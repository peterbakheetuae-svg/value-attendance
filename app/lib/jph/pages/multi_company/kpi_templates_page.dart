import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../services/app_controller.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/app_background.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/pick_squares.dart';
import '../leads/connection_path.dart' show pathSub, pathText;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «KPI ← المؤشرات ← ابدأ من قالب» (100) — GET /kpi/templates, POST /kpi/templates/:id/apply.
/// A template is only a suggestion: the person gives every weight and target (the server invents none), only the
/// template's own KPIs can be used, an inactive KPI cannot be (it stays inactive — activate it from the KPI screen),
/// and applying creates the position's new KPI set (weights total 100). The server is the only judge: its refusal is
/// shown as it says it.
/// Opened from the position it is for, its weights and targets on the page itself (owner, 2026-12-27).
class KpiTemplatesView extends StatefulWidget {
  const KpiTemplatesView({super.key, required this.roleKey, this.current = 0, this.onApplied});

  /// this position's templates only
  final String roleKey;

  /// how many KPIs the position has now: applying replaces them, so it is asked first
  final int current;
  final VoidCallback? onApplied;

  @override
  State<KpiTemplatesView> createState() => _KpiTemplatesViewState();
}

/// «ابدأ من قالب»: opened from a position on «KPI»; closes with true once applied
class KpiTemplatePage extends StatelessWidget {
  final String roleKey, roleName;
  final int current;
  const KpiTemplatePage({super.key, required this.roleKey, required this.roleName, this.current = 0});

  @override
  Widget build(BuildContext context) => AppBackground(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: Text('قالب مؤشرات: $roleName', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()),
            ),
            body: KpiTemplatesView(roleKey: roleKey, current: current, onApplied: () => Navigator.of(context).pop(true)),
          ),
        ),
      );
}

/// one KPI line of the apply form
class KpiTemplateLine {
  KpiTemplateLine(this.kpiId, this.name, {required this.active});
  final String kpiId, name;
  final bool active;
  bool use = false;
  String weight = '', target = '';
}

double? _n(String s) => double.tryParse(s.trim().replaceAll('٫', '.'));

/// the total of the chosen weights, rounded to cents as the server does
double kpiTemplateTotal(List<KpiTemplateLine> lines) =>
    (lines.where((l) => l.use).fold<double>(0, (t, l) => t + (_n(l.weight) ?? 0)) * 100).round() / 100;

/// ready to send: at least one KPI, each chosen one active with a weight and a target above zero, weights total 100
bool kpiTemplateReady(List<KpiTemplateLine> lines) {
  final chosen = lines.where((l) => l.use).toList();
  if (chosen.isEmpty || chosen.length > 20) return false;
  for (final l in chosen) {
    final w = _n(l.weight), t = _n(l.target);
    if (!l.active || w == null || w <= 0 || w > 100 || t == null || t <= 0) return false;
  }
  return kpiTemplateTotal(lines) == 100;
}

class _KpiTemplatesViewState extends State<KpiTemplatesView> {
  bool _loading = true, _installed = false, _busy = false, _showOff = false;
  String? _loadError, _id;
  List<Map<String, dynamic>> _templates = const [];

  /// what was typed for each template: kept while another one is looked at
  final Map<String, List<KpiTemplateLine>> _lines = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final r = await ApiService.post({'action': 'kpi_templates'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r['success'] != true) {
        _loadError = '${r['message'] ?? 'حدث خطأ غير متوقع'}';
        return;
      }
      _installed = r['installed'] == true;
      _templates = ((r['templates'] as List?) ?? const []).whereType<Map>().map((t) => t.cast<String, dynamic>()).where((t) => t['role_key'] == widget.roleKey).toList();
      for (final t in _templates) {
        _lines['${t['id']}'] ??= [
          for (final i in ((t['items'] as List?) ?? const []).whereType<Map>())
            KpiTemplateLine('${i['kpiId']}', '${i['nameAr'] ?? i['key']}', active: i['active'] == true),
        ];
      }
    });
  }

  Future<void> _send(Map<String, dynamic> t) async {
    final id = '${t['id']}', lines = _lines[id]!;
    if (_busy || !kpiTemplateReady(lines)) return; // one request at a time
    if (widget.current > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('القالب هيبدّل المؤشرات الحالية'),
          content: Text('الوظيفة دي عليها ${widget.current} مؤشر شغال. لو طبّقت القالب هيتبدّلوا باللي اخترته هنا. الشهور اللي فاتت بتفضل زي ما هي.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('بدّلها')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    final r = await ApiService.post({
      'action': 'kpi_template_apply',
      'id': id,
      'items': [
        for (final l in lines.where((l) => l.use)) {'kpiId': l.kpiId, 'weight': _n(l.weight), 'target': _n(l.target)},
      ],
    });
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${r['message'] ?? ''}'),
      backgroundColor: r['success'] == true ? Ar.green : Ar.red,
    ));
    if (r['success'] != true) return;
    widget.onApplied?.call(); // closes the page: it is still drawn while it slides away, so nothing is cleared
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    if (_loading && _templates.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_loadError!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('حاول تاني')),
          ]),
        ),
      );
    }
    if (!_installed || _templates.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('مفيش قوالب KPI على السيرفر', textAlign: TextAlign.center)));
    }
    return ListView(padding: const EdgeInsets.fromLTRB(14, 4, 14, 32), children: _content(isDark));
  }

  List<Widget> _content(bool isDark) {
    final t = _templates.where((x) => '${x['id']}' == _id).firstOrNull ?? _templates.first;
    final lines = _lines['${t['id']}']!, on = lines.where((l) => l.active).toList(), off = lines.where((l) => !l.active).toList();
    final chosen = lines.where((l) => l.use).toList(), ready = kpiTemplateReady(lines);
    final role = '${t['role_name'] ?? t['role_key']}';
    return [
      if (_templates.length > 1) PickSquares(isDark: isDark, minTile: 112, items: [
        for (final x in _templates)
          PickSquare('${x['name']}', '${_lines['${x['id']}']!.where((l) => l.active).length} جاهز من ${_lines['${x['id']}']!.length}', PickSquares.roleIcon(x['role_key']),
              selected: x == t, onTap: () => setState(() => _id = '${x['id']}')),
      ]),
      const SizedBox(height: 3),
      if (t['applied_at'] != null)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: pathSub(isDark, 'القالب ده اتطبّق قبل كده. لو طبّقته تاني هيعمل مجموعة جديدة.', color: JphUi.ink(isDark, Ar.green))),
      _total(isDark, chosen),
      for (final l in on) _line(isDark, '${t['id']}', l, l.use ? PickSquares.colorAt(chosen.indexOf(l)) : null),
      if (on.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: pathSub(isDark, 'مفيش ولا مؤشر مفعّل في القالب ده.')),
      if (off.isNotEmpty) _inactive(isDark, off),
      const SizedBox(height: 4),
      Row(key: const ValueKey('kpi-template-send'), children: [
        FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.check_rounded, label: _busy ? 'لحظة…' : 'طبّق على «$role»', onTap: ready && !_busy ? () => _send(t) : null),
      ]),
      const SizedBox(height: 6),
      pathSub(isDark, ready ? widget.current > 0 ? 'هيبدّل الـ ${widget.current} مؤشر الشغالين على «$role».' : 'هيعمل مؤشرات «$role» من القالب ده.' : 'علشان تطبّق: كل مؤشر تختاره ليه وزن ومستهدف، والمجموع 100%.'),
    ];
  }

  Widget _tile(bool isDark, Widget child, {double pad = 12}) =>
      Container(margin: const EdgeInsets.only(bottom: 8), padding: EdgeInsets.all(pad), decoration: Glass.tile(isDark, r: 14), child: child);

  /// how the 100% is shared: a piece per chosen KPI in its own colour, what is still free in grey
  Widget _total(bool isDark, List<KpiTemplateLine> chosen) {
    final total = kpiTemplateTotal(chosen), left = 100 - total;
    String f(num v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
    final color = JphUi.ink(isDark, total == 100 ? Ar.green : total > 100 ? Ar.red : Ar.amber);
    final parts = [
      for (final (i, l) in chosen.indexed)
        if ((_n(l.weight) ?? 0) > 0) (PickSquares.colorAt(i), _n(l.weight)!),
    ];
    return _tile(
      isDark,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: pathText(isDark, 'توزيع الـ 100%', size: 15, w: FontWeight.w900)),
          pathText(isDark, total == 100 ? 'مظبوط 100%' : total > 100 ? 'زيادة ${f(total - 100)}%' : 'فاضل ${f(left)}%', color: color),
        ]),
        const SizedBox(height: 9),
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: SizedBox(
            height: 22,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (c, w) in parts)
                Expanded(
                  flex: (w * 100).round().clamp(1, 1000000),
                  child: Container(
                    margin: const EdgeInsetsDirectional.only(end: 2),
                    alignment: Alignment.center,
                    color: c,
                    child: w < 6 ? null : Text(f(w), maxLines: 1, style: const TextStyle(fontSize: 11.5, height: 1, fontWeight: FontWeight.w900, color: Color(0xFF1B1B1B))),
                  ),
                ),
              if (left > 0) Expanded(flex: (left * 100).round().clamp(1, 1000000), child: ColoredBox(color: JphUi.sub(isDark).withValues(alpha: 0.22))),
            ]),
          ),
        ),
      ]),
    );
  }

  /// one KPI: a tap chooses it, then its weight and its target beside it
  Widget _line(bool isDark, String template, KpiTemplateLine l, Color? c) => _tile(
        isDark,
        pad: 6,
        Row(children: [
          Expanded(
            child: Semantics(
              checked: l.use,
              child: InkWell(
                key: ValueKey('kpi-template-use-${l.kpiId}'),
                borderRadius: BorderRadius.circular(10),
                onTap: _busy ? null : () => setState(() => l.use = !l.use),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(children: [
                    const SizedBox(width: 5),
                    Icon(l.use ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded, size: 23, color: c == null ? JphUi.sub(isDark) : JphUi.ink(isDark, c)),
                    const SizedBox(width: 9),
                    Expanded(child: pathText(isDark, l.name, size: 13.5, color: l.use ? null : JphUi.sub(isDark))),
                  ]),
                ),
              ),
            ),
          ),
          if (l.use) ...[
            _field(isDark, template, 'weight', l, 'الوزن %', l.weight, (v) => l.weight = v),
            const SizedBox(width: 6),
            _field(isDark, template, 'target', l, 'المستهدف', l.target, (v) => l.target = v),
          ],
        ]),
      );

  Widget _field(bool isDark, String template, String what, KpiTemplateLine l, String label, String value, ValueChanged<String> set) => SizedBox(
        width: 78,
        // the same KPI may be in two templates: the box belongs to this one
        key: ValueKey('$template-$what-${l.kpiId}'),
        child: TextFormField(
          key: ValueKey('kpi-template-$what-${l.kpiId}'),
          initialValue: value,
          enabled: !_busy,
          textAlign: TextAlign.center,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: JphUi.text(isDark)),
          decoration: JphUi.field(isDark, label, dense: true).copyWith(
            labelStyle: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
          ),
          onChanged: (v) => setState(() => set(v)),
        ),
      );

  Widget _inactive(bool isDark, List<KpiTemplateLine> off) => _tile(
        isDark,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => setState(() => _showOff = !_showOff),
            child: Row(children: [
              Icon(Icons.lock_outline_rounded, size: 19, color: JphUi.sub(isDark)),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                pathText(isDark, 'مؤشرات لسه مش مفعّلة: ${off.length}', size: 13.5, color: JphUi.sub(isDark)),
                pathSub(isDark, 'تتفعّل الأول من شاشة المؤشرات'),
              ])),
              Icon(_showOff ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: JphUi.sub(isDark)),
            ]),
          ),
          if (_showOff) ...[const SizedBox(height: 6), for (final l in off) pathSub(isDark, '• ${l.name}')],
        ]),
      );
}
