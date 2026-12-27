import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../services/app_controller.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../leads/connection_path.dart' show pathSub, pathText;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «KPI ← قفل الشهور» (proposed 100) — GET /kpi/periods, POST /kpi/periods/:month/close | reopen.
/// The server is the only truth: it locks the month, refuses a second / contradictory request, and says who may
/// close / reopen (`canManage`: the owner and the administrative officer, by role key). After every attempt — done
/// or refused — the list is read again from the server. One request at a time from this screen.
/// The months one under the other on a line, green while open and red once closed (owner, 2026-12-27).
class KpiMonthsView extends StatefulWidget {
  const KpiMonthsView({super.key, this.now});

  /// for tests: «today» (the running month can not be closed)
  final DateTime? now;

  @override
  State<KpiMonthsView> createState() => _KpiMonthsViewState();
}

const _monthsAr = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
String _two(int v) => v.toString().padLeft(2, '0');

/// the finished months the screen offers, newest first (the running month is never closable)
List<String> kpiClosableMonths(DateTime now, {int count = 12}) {
  final out = <String>[];
  var y = now.year, m = now.month;
  for (var i = 0; i < count; i++) {
    m--;
    if (m == 0) {
      m = 12;
      y--;
    }
    out.add('$y-${_two(m)}');
  }
  return out;
}

String kpiMonthLabel(String month) {
  final p = month.split('-');
  final m = p.length > 1 ? int.tryParse(p[1]) : null;
  return m == null || m < 1 || m > 12 ? month : '${_monthsAr[m - 1]} ${p[0]}';
}

/// the reopen reason the server accepts: 5–500 characters after trimming
bool kpiReopenReasonOk(String s) => s.trim().length >= 5 && s.trim().length <= 500;

class _KpiMonthsViewState extends State<KpiMonthsView> {
  bool _loading = true, _installed = false, _canManage = false;
  String? _loadError;
  /// the month a request is running for (every action button is disabled meanwhile)
  String? _busy;
  Map<String, Map<String, dynamic>> _byMonth = {};

  /// the months whose whole history is shown
  final Set<String> _log = {};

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
    final r = await ApiService.post({'action': 'kpi_periods'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r['success'] != true) {
        _loadError = '${r['message'] ?? 'حدث خطأ غير متوقع'}';
        return;
      }
      _installed = r['installed'] == true;
      _canManage = r['canManage'] == true;
      _byMonth = {
        for (final p in ((r['periods'] as List?) ?? const []).whereType<Map>())
          '${p['period']}'.substring(0, 7): p.cast<String, dynamic>(),
      };
    });
  }

  Future<void> _run(String month, Map<String, dynamic> request) async {
    if (_busy != null) return; // one request at a time
    setState(() => _busy = month);
    final r = await ApiService.post(request);
    if (!mounted) return;
    if (r['success'] != true && r['status'] == 403) _canManage = false;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${r['message'] ?? ''}'),
      backgroundColor: r['success'] == true ? Ar.green : Ar.red,
    ));
    // done or refused (e.g. someone else closed it a moment ago): the server's state is shown again
    await _load();
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _close(String month) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('قفل ${kpiMonthLabel(month)}'),
        content: const Text('هيتحسب الشهر آخر مرة وبعدها يتقفل: مفيش تعديل ولا إعادة حساب لحد ما يتفتح تاني.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('قفل الشهر')),
        ],
      ),
    );
    if (ok == true) await _run(month, {'action': 'kpi_period_close', 'month': month});
  }

  Future<void> _reopen(String month) async {
    final ctl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('فتح ${kpiMonthLabel(month)}'),
          content: TextField(
            key: const ValueKey('kpi-reopen-reason'),
            controller: ctl,
            maxLength: 500,
            maxLines: 3,
            onChanged: (_) => setLocal(() {}),
            decoration: InputDecoration(labelText: txs('سبب الفتح (5 حروف على الأقل)')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: kpiReopenReasonOk(ctl.text) ? () => Navigator.pop(ctx, ctl.text.trim()) : null,
              child: const Text('فتح الشهر'),
            ),
          ],
        ),
      ),
    );
    if (reason != null) await _run(month, {'action': 'kpi_period_reopen', 'month': month, 'reason': reason});
  }

  String _when(Object? v) {
    final d = DateTime.tryParse('${v ?? ''}')?.toLocal();
    return d == null ? '' : '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
  }

  /// one month: its circle, the line to the older one, its state, and the button
  Widget _month(bool isDark, String month, String? older) {
    final p = _byMonth[month], closed = p?['status'] == 'closed';
    final history = ((p?['history'] as List?) ?? const []).whereType<Map>().toList();
    final last = history.lastOrNull, open = _log.contains(month);
    final c = closed ? Ar.red : Ar.green;
    String line(Map h) => [h['action'] == 'close' ? 'اتقفل' : 'اتفتح', '${h['by'] ?? '—'}', _when(h['at']), if (h['reason'] != null) '${h['reason']}'].join(' • ');
    return Stack(children: [
      if (older != null)
        PositionedDirectional(start: 18, top: 42, bottom: 0, width: 2.5, child: ColoredBox(color: _byMonth[older]?['status'] == 'closed' ? Ar.red : Ar.green)),
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(shape: BoxShape.circle, color: c.withValues(alpha: 0.16), border: Border.all(color: c, width: 1.6)),
            child: Icon(closed ? Icons.lock_rounded : Icons.lock_open_rounded, size: 18, color: JphUi.ink(isDark, c)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              pathText(isDark, kpiMonthLabel(month)),
              pathSub(isDark, closed ? 'مقفول' : 'مفتوح', color: JphUi.ink(isDark, c)),
              if (closed && p?['closed_by_name'] != null)
                pathSub(isDark, 'اتقفل بواسطة ${p!['closed_by_name']} — ${_when(p['closed_at'])}')
              else if (last != null)
                pathSub(isDark, line(last)),
              if (history.length > 1)
                InkWell(
                  onTap: () => setState(() => open ? _log.remove(month) : _log.add(month)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: pathSub(isDark, open ? 'اخفي السجل' : 'السجل كله (${history.length})', color: JphUi.ink(isDark, Ar.accent)),
                  ),
                ),
              if (open) for (final h in history) pathSub(isDark, line(h)),
            ]),
          ),
          if (_canManage) ...[
            const SizedBox(width: 8),
            if (_busy == month)
              const Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
            else
              FilterTab(
                key: ValueKey('kpi-${closed ? 'reopen' : 'close'}-$month'),
                isDark: isDark,
                icon: closed ? Icons.lock_open_rounded : Icons.lock_rounded,
                label: closed ? 'افتح' : 'اقفل',
                onTap: _busy != null ? null : () => closed ? _reopen(month) : _close(month),
              ),
          ],
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    final months = kpiClosableMonths(widget.now ?? DateTime.now());
    if (_loading && _byMonth.isEmpty) return const Center(child: CircularProgressIndicator());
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
    if (!_installed) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('قفل الشهور لسه مش متفعّل على السيرفر', textAlign: TextAlign.center)));
    }
    return ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 32), children: [
      if (!_canManage) Padding(padding: const EdgeInsets.only(bottom: 12), child: pathSub(isDark, 'عرض فقط — قفل وفتح الشهور للمالك والمسؤول الإداري بس')),
      for (final (i, m) in months.indexed) _month(isDark, m, i + 1 < months.length ? months[i + 1] : null),
    ]);
  }
}
