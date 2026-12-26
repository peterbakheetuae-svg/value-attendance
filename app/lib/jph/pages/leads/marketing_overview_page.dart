import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/app_controller.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/report_bars.dart';
import '../../widgets/stat_grid.dart';
import 'campaign_detail_page.dart';
import 'campaign_spend_page.dart';
import 'leads_api.dart';
import 'leads_list_page.dart';
import 'leads_reports_page.dart' show reportPct;
import 'leads_settings_page.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// لوحة التسويق (GET /marketing/overview — leads.read_all), the owner's choice of 2026-12-26 — three views of one period:
///  المطلوب منك: what needs a person, each with the button that settles it, then the summary and the connection to Meta ·
///  نظرة عامة: the leads day by day, the campaigns, who received them ·
///  شركات التسويق: one company at a time — what it brought, at what cost, against the others.
/// A value the server does not know is left out or said, never shown as 0.
class MarketingOverviewPage extends StatefulWidget {
  const MarketingOverviewPage({super.key});

  @override
  State<MarketingOverviewPage> createState() => _MarketingOverviewPageState();
}

const qualityNames = {
  'unreviewed': 'لسه متصنفش',
  'qualified': 'مؤهل',
  'not_qualified': 'غير مؤهل',
  'invalid_contact': 'رقم غلط',
  'duplicate': 'مكرر',
  'unreachable': 'مبيردش',
};

Color qualityColor(String q) => switch (q) {
      'qualified' => Ar.green,
      'unreviewed' => Ar.grey,
      'duplicate' || 'unreachable' => Ar.amber,
      _ => Ar.red,
    };

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

class _MarketingOverviewPageState extends State<MarketingOverviewPage> {
  late DateTime _from = DateTime(DateTime.now().year, DateTime.now().month, 1), _to = DateTime.now();
  Map<String, dynamic> _d = {};
  bool _loading = true;
  int _seq = 0, _tab = 0;
  String? _company;

  bool _isDark = true;
  Color get _open => barOpen(_isDark);
  Color get _won => barWon(_isDark);
  Color get _lost => barLost(_isDark);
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
    final r = await lget('/marketing/overview', {'from': _day(_from), 'to': _day(_to)});
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _d = r;
    });
  }

  Future<void> _push(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    _isDark = context.watch<AppController>().isDark;
    return LeadsShell(
      isDark: _isDark,
      title: tr('لوحة التسويق'),
      child: LayoutBuilder(builder: (context, box) {
        final side = math.max(14.0, (box.maxWidth - 900) / 2); // a wide screen keeps a readable column
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: EdgeInsets.fromLTRB(side, 4, side, 60), children: [
            JphUi.picker(
              isDark: _isDark, icon: Icons.date_range_rounded, iconColor: Ar.accent, label: tr('الفترة'),
              value: '${_from.day}/${_from.month}/${_from.year}  ←  ${_to.day}/${_to.month}/${_to.year}',
              onTap: () async {
                final r = await JphUi.pickRange(context, _isDark, _from, _to);
                if (r == null) return;
                _from = r.start;
                _to = r.end;
                _load();
              },
            ),
            const SizedBox(height: 10),
            if (_loading && _d.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
            if (!_loading && _d['success'] == false) _message('${_d['message'] ?? tr('حصل خطأ')}'),
            if (_d.isNotEmpty && _d['success'] != false) ..._body(),
          ]),
        );
      }),
    );
  }

  Widget _message(String text) => Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(text, textAlign: TextAlign.center, style: _sub)));

  Widget _card(List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: JphUi.box(_isDark),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  // ------------------------------------------------------------------ what needs a person
  List<Widget> _todo() {
    final totals = lm(_d['totals']), wrong = ll(_d['wrongMetaId']);
    final unreviewed = _num(lm(totals['byQuality'])['unreviewed']);
    final free = ll(_d['campaigns']).where((c) => c['expenses'] == null && c['spend'] == null).toList();
    final config = ApiService.can('leads.config');
    return [
      for (final c in wrong)
        _need(const Icon(Icons.link_off_rounded), tr('رقم حملة ميتا غلط'), '${c['name']}: ${tr('صرف الإعلانات مش بيوصل')}', tr('صلّح'),
            config ? () => _push(LeadsSettingsPage(campaignId: '${c['id']}')) : null),
      if (unreviewed > 0)
        _need(Text('$unreviewed'), tr('ليد لسه ما اتصنفش'), tr('من غير التصنيف مش هتعرف الحملة اللي بتجيب عميل جد'), tr('صنّف'),
            () => _push(LeadsListPage(activity: 'unreviewed', activityTitle: tr('لسه متصنفش'), from: _day(_from), to: _day(_to)))),
      if (free.isNotEmpty)
        _need(const Icon(Icons.payments_rounded), tr('حملات من غير مصروف متسجل'), free.map((c) => c['name']).join('، '), tr('سجّل'),
            ProjectMarketingPage.canOpen
                ? () async {
                    final id = free.length == 1
                        ? '${free.first['id']}'
                        : await JphUi.sheet<String>(context, _isDark, tr('مصروف أنهي حملة؟'), [for (final c in free) ('${c['id']}', '${c['name']}', Icons.ads_click_rounded)]);
                    if (id == null || !mounted) return;
                    _push(CampaignSpendPage(campaignId: id, name: '${free.firstWhere((c) => '${c['id']}' == id)['name']}'));
                  }
                : null),
    ];
  }

  Widget _need(Widget mark, String title, String body, String action, VoidCallback? onTap) {
    final ink = JphUi.ink(_isDark, Ar.accent);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: JphUi.sub(_isDark).withOpacity(0.2)))),
      child: Row(children: [
        Container(
          width: 46, height: 46,
          padding: const EdgeInsets.all(5),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: JphUi.statFill(_isDark, Ar.accent), borderRadius: BorderRadius.circular(13)),
          child: IconTheme(
            data: IconThemeData(color: ink),
            child: FittedBox(fit: BoxFit.scaleDown, child: DefaultTextStyle.merge(style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: ink), child: mark)),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: _bold),
          Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: _sub),
        ])),
        if (onTap != null) ...[
          const SizedBox(width: 8),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              backgroundColor: JphUi.statFill(_isDark, Ar.accent), foregroundColor: ink, minimumSize: const Size(58, 44), padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(action, style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ],
      ]),
    );
  }

  // ------------------------------------------------------------------ the three views
  List<Widget> _body() {
    final todo = _todo();
    final leads = _num(lm(_d['totals'])['leads']);
    return [
      barTabs(_isDark, [
        (tr('المطلوب منك'), Icons.checklist_rounded, todo.length),
        (tr('نظرة عامة'), Icons.insights_rounded, 0),
        (tr('شركات التسويق'), Icons.apartment_rounded, 0),
      ], _tab, (i) => setState(() => _tab = i)),
      const SizedBox(height: 10),
      if (_tab == 0) ...[
        if (todo.isEmpty) _message(tr('مفيش حاجة مطلوبة منك 👌')),
        if (todo.isNotEmpty) _card([Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('محتاج منك'), style: _bold.copyWith(fontSize: 17))), ...todo]),
        if (leads > 0) _summary(),
        _meta(),
      ] else if (leads == 0)
        _message(tr('مفيش ليدز في الفترة دي'))
      else if (_tab == 1)
        ..._overview()
      else
        ..._companies(),
    ];
  }

  Widget _title(String t) => Padding(padding: const EdgeInsets.fromLTRB(2, 6, 2, 8), child: Text(t, style: _bold.copyWith(fontSize: 15.5)));
  Widget _grid(List<(String, String, String?)> boxes) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: StatGrid(children: [for (final (l, v, h) in boxes) StatBox(isDark: _isDark, label: l, value: v, hint: h)]),
      );

  Widget _dot(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 5),
        Flexible(child: Text(label, style: _sub)),
      ]);

  Widget _summary() {
    final totals = lm(_d['totals']), leads = _num(totals['leads']);
    final parts = [(tr('شغالين عليه'), _num(totals['open']), _open), (tr('حجز أو صفقة'), _num(totals['won']), _won), (tr('اتلغى'), _num(totals['lost']), _lost)];
    return _card([
      Text(tr('ليدز الفترة'), style: _sub),
      Text('$leads', style: _bold.copyWith(fontSize: 32)),
      const SizedBox(height: 8),
      barSplit([for (final p in parts) (p.$2, p.$3)], h: 18),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (label, v, c) in parts)
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _dot(c, label),
              Row(children: [Text('$v', style: _bold.copyWith(fontSize: 18)), const SizedBox(width: 6), Flexible(child: Text(reportPct(v, leads), style: _sub))]),
            ]),
          ),
      ]),
    ]);
  }

  // ------------------------------------------------------------------ نظرة عامة
  int get _length => DateTime.utc(_to.year, _to.month, _to.day).difference(DateTime.utc(_from.year, _from.month, _from.day)).inDays + 1;

  /// (the values, their labels): a column a day, or a month when the period is longer than 45 days
  (List<num>, List<String>) _days() {
    final by = {for (final x in ll(_d['byDay'])) '${x['day']}': _num(x['leads'])};
    final n = _length;
    if (n <= 45) {
      final days = [for (var i = 0; i < n; i++) DateTime(_from.year, _from.month, _from.day + i)];
      final step = n <= 10 ? 1 : (n / 6).ceil();
      return ([for (final d in days) by[_day(d)] ?? 0], [for (final (i, d) in days.indexed) i % step == 0 ? '${d.day}/${d.month}' : '']);
    }
    final months = <String, num>{};
    for (var d = DateTime(_from.year, _from.month); !d.isAfter(_to); d = DateTime(d.year, d.month + 1)) {
      months['${d.year}-${two(d.month)}'] = 0;
    }
    by.forEach((day, v) => months.update(day.substring(0, 7), (x) => x + v, ifAbsent: () => v));
    return (months.values.toList(), [for (final m in months.keys) '${int.parse(m.substring(5))}/${m.substring(2, 4)}']);
  }

  List<Widget> _overview() {
    final totals = lm(_d['totals']), own = lm(_d['noCampaign']);
    final leads = _num(totals['leads']), from = leads - _num(own['leads']), won = _num(totals['won']);
    final (values, labels) = _days();
    final people = ll(_d['employees']);
    return [
      _grid([
        (tr('ليدز'), '$leads', null),
        (tr('من الحملات'), '$from', '${reportPct(from, leads)} ${tr('من كل الليدز')}'),
        (tr('حجز أو صفقة'), '$won', '${reportPct(won, leads)} ${tr('من كل الليدز')}'),
      ]),
      _title(_length > 45 ? tr('ليدز') : tr('الليدز يوم بيوم')),
      _card([barColumns(_isDark, values, labels, allNumbers: values.length <= 10, h: 130)]),
      _title(tr('الحملات')),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
        child: Wrap(spacing: 16, runSpacing: 4, children: [_dot(_open, tr('شغالين عليه')), _dot(_won, tr('حجز أو صفقة')), _dot(_lost, tr('اتلغى'))]),
      ),
      if (_num(own['leads']) > 0) _campaign(tr('من غير حملة'), tr('المكتب'), own),
      for (final c in ll(_d['campaigns'])) _campaign('${c['name']}', _companyName(c), c, onTap: () => _push(CampaignDetailPage(campaignId: '${c['id']}', name: '${c['name']}'))),
      if (people.isNotEmpty) ...[
        _title(tr('راحت لمين؟')),
        _card([for (final p in people) barRank(_isDark, '${p['name']}', _num(p['leads']), _num(people.first['leads']))]),
      ],
    ];
  }

  String _companyName(Map<String, dynamic> c) => c['companyId'] == null ? tr('المكتب') : '${c['company'] ?? ''}';

  /// leads · booked or done · cancelled · still worked on
  (num, num, num, num) _parts(Map<String, dynamic> x) {
    // the leads outside campaigns come with their bookings and deals together in «won»; a campaign's are apart
    final n = _num(x['leads']), won = _num(x['reservations']) + _num(x['won']), lost = _num(x['lost']);
    return (n, won, lost, n - won - lost);
  }

  Widget _campaign(String name, String by, Map<String, dynamic> x, {VoidCallback? onTap}) {
    final (n, won, lost, open) = _parts(x);
    Widget part(String l, num v) => Text.rich(TextSpan(text: '$l ', style: _sub, children: [TextSpan(text: '$v', style: _bold.copyWith(fontSize: 13))]));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: _card([
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: _bold.copyWith(fontSize: 15.5)), if (by.isNotEmpty) Text(by, style: _sub)])),
          Text('$n', style: _bold.copyWith(fontSize: 18)),
          const SizedBox(width: 5),
          Text(tr('ليد'), style: _sub),
          if (onTap != null) Icon(Icons.chevron_right_rounded, size: 18, color: JphUi.sub(_isDark)),
        ]),
        const SizedBox(height: 9),
        barSplit([(open, _open), (won, _won), (lost, _lost)]),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 4, children: [part(tr('شغالين عليه'), open), part(tr('حجز أو صفقة'), won), part(tr('اتلغى'), lost)]),
      ]),
    );
  }

  // ------------------------------------------------------------------ شركات التسويق
  /// who brought leads: the companies, and the office (its own campaigns and the leads of no campaign), the most first
  List<({String id, String name, num leads, num won, num lost, List<Map<String, dynamic>> campaigns})> _sources() {
    final by = <String, List<Map<String, dynamic>>>{};
    for (final c in ll(_d['campaigns'])) {
      by.putIfAbsent('${c['companyId'] ?? ''}', () => []).add(c);
    }
    final own = lm(_d['noCampaign']);
    if (_num(own['leads']) > 0) by.putIfAbsent('', () => []);
    final out = [
      for (final e in by.entries)
        () {
          final all = [for (final c in e.value) _parts(c), if (e.key.isEmpty) _parts(own)];
          num sum(num Function((num, num, num, num)) f) => all.fold<num>(0, (a, x) => a + f(x));
          return (id: e.key, name: e.key.isEmpty ? tr('المكتب') : _companyName(e.value.first), leads: sum((x) => x.$1), won: sum((x) => x.$2), lost: sum((x) => x.$3), campaigns: e.value);
        }(),
    ];
    // a company to hold to account comes before the office's own
    return out..sort((a, b) => a.id.isEmpty != b.id.isEmpty ? (a.id.isEmpty ? 1 : -1) : b.leads.compareTo(a.leads));
  }

  /// what a campaign cost in pounds: its recorded expenses, else Meta's spend when it is in pounds; null = not known
  num? _cost(Map<String, dynamic> c) => c['expenses'] != null ? _num(c['expenses']) : (c['spend'] != null && c['currency'] == 'EGP' ? _num(c['spend']) : null);

  List<Widget> _companies() {
    final all = _sources();
    if (all.isEmpty) return [_message(tr('مفيش ليدز في الفترة دي'))];
    final x = all.firstWhere((s) => s.id == _company, orElse: () => all.first);
    final total = _num(lm(_d['totals'])['leads']);
    final known = [for (final c in x.campaigns) if (_cost(c) != null) c];
    final cost = known.isEmpty ? null : known.fold<num>(0, (a, c) => a + _cost(c)!);
    // the cost is divided by the leads of the campaigns it paid for, never by leads whose cost is not known
    final paidLeads = known.fold<num>(0, (a, c) => a + _parts(c).$1), paidWon = known.fold<num>(0, (a, c) => a + _parts(c).$2);
    String each(num n) => cost == null || n == 0 ? '—' : JphUi.money(num.parse((cost / n).toStringAsFixed(2)));
    final unknown = x.campaigns.length - known.length;
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(spacing: 7, runSpacing: 7, children: [
          for (final s in all)
            InkWell(
              key: ValueKey('company-${s.id}'),
              borderRadius: BorderRadius.circular(13),
              onTap: () => setState(() => _company = s.id),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: s.id == x.id ? JphUi.statFill(_isDark, Ar.accent) : JphUi.sub(_isDark).withOpacity(0.10),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: s.id == x.id ? Ar.accent : JphUi.sub(_isDark).withOpacity(0.25), width: s.id == x.id ? 2 : 1),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _bold.copyWith(fontWeight: FontWeight.w700))),
                  const SizedBox(width: 6),
                  Text('${s.leads}', style: _sub),
                ]),
              ),
            ),
        ]),
      ),
      _card([
        Row(children: [
          Expanded(flex: 3, child: Text(x.name, style: _bold.copyWith(fontSize: 18))),
          const SizedBox(width: 8),
          Flexible(flex: 2, child: Text('${reportPct(x.leads, total)} ${tr('من كل الليدز')}', textAlign: TextAlign.end, style: _sub)),
        ]),
        const SizedBox(height: 12),
        barMeasure(_isDark, tr('ليدز'), x.leads, x.leads, _open),
        barMeasure(_isDark, tr('شغالين عليه'), x.leads - x.won - x.lost, x.leads, _open),
        barMeasure(_isDark, tr('حجز أو صفقة'), x.won, x.leads, _won),
        barMeasure(_isDark, tr('اتلغى'), x.lost, x.leads, _lost),
      ]),
      if (x.campaigns.isNotEmpty) ...[
        _title(tr('بكام؟')),
        _grid([(tr('الصرف'), cost == null ? '—' : JphUi.money(cost), null), (tr('تكلفة الليد'), each(paidLeads), null), (tr('تكلفة الحجز'), each(paidWon), null)]),
        if (unknown > 0)
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 10), child: Text('${tr('حملات صرفها مش معروف')}: $unknown', style: _sub)),
        _title(tr('الحملات')),
        for (final c in x.campaigns) _campaign('${c['name']}', '', c, onTap: () => _push(CampaignDetailPage(campaignId: '${c['id']}', name: '${c['name']}'))),
      ],
      if (all.length > 1) ...[
        _title(tr('مين بيجيب عملاء أحسن؟')),
        _card([
          Row(children: [
            const Expanded(flex: 4, child: SizedBox()),
            for (final h in [tr('ليدز'), tr('نسبة الحجز'), tr('نسبة الإلغاء')]) Expanded(flex: 3, child: Text(h, textAlign: TextAlign.center, style: _sub)),
          ]),
          for (final s in all)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                Expanded(flex: 4, child: Text(s.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: _bold.copyWith(color: s.id == x.id ? JphUi.ink(_isDark, Ar.accent) : null))),
                for (final v in ['${s.leads}', reportPct(s.won, s.leads), reportPct(s.lost, s.leads)]) Expanded(flex: 3, child: Text(v, textAlign: TextAlign.center, style: _bold)),
              ]),
            ),
        ]),
      ],
    ];
  }

  Widget _meta() {
    final it = lm(_d['integration']);
    final on = it['connected'] == true && it['active'] == true;
    final c = JphUi.ink(_isDark, on ? Ar.green : Ar.red);
    return _card([
      Row(children: [
        Text(tr('ميتا'), style: _bold.copyWith(fontSize: 15.5)),
        const SizedBox(width: 10),
        Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Expanded(child: Text(on ? tr('متوصلة') : tr('مش متوصلة'), style: TextStyle(fontWeight: FontWeight.w800, color: c))),
        Text('${tr('صفحات')} ${it['subscribedPages'] ?? 0}/${it['pages'] ?? 0}', style: _sub),
      ]),
      const SizedBox(height: 5),
      Text([
        '${tr('آخر ليد')}: ${it['lastWebhookAt'] == null ? '—' : agoAr(it['lastWebhookAt'])}',
        '${tr('آخر مزامنة')}: ${it['lastSyncAt'] == null ? '—' : agoAr(it['lastSyncAt'])}',
      ].join(' · '), style: _sub),
      if (on && it['insightsAvailable'] == false)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(tr('أرقام الإعلانات (الصرف والتكلفة) مش متاحة: صلاحية ads_read ما اتسمحتش. الأرقام اللي تحت (لو فيه) قديمة ومش بتتحدث.'), style: _sub.copyWith(color: JphUi.ink(_isDark, Ar.amber))),
        ),
      // a wrong campaign ID is said above, with its button; any other trouble is said here
      if ('${it['lastError'] ?? ''}'.isNotEmpty && ll(_d['wrongMetaId']).isEmpty)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text('${it['lastError']}', style: _sub.copyWith(color: JphUi.ink(_isDark, Ar.red)))),
    ]);
  }
}
