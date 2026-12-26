import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/app_controller.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import 'campaign_detail_page.dart';
import 'campaign_spend_page.dart';
import 'leads_api.dart';
import 'leads_list_page.dart';
import 'leads_reports_page.dart' show reportPct;
import 'leads_settings_page.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// لوحة التسويق (GET /marketing/overview — leads.read_all), the owner's choice of 2026-12-26: first what needs a person —
/// each with the button that settles it — then the period's leads, the campaigns, and the connection to Meta.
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
  int _seq = 0;

  bool _isDark = true;
  Color get _open => _isDark ? const Color(0xFF3987E5) : const Color(0xFF2A78D6);
  Color get _won => _isDark ? const Color(0xFF2FA36B) : const Color(0xFF1B8A57);
  Color get _lost => _isDark ? const Color(0xFF85837D) : const Color(0xFFB8B3AA);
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

  // ------------------------------------------------------------------ the numbers
  List<Widget> _body() {
    final totals = lm(_d['totals']), own = lm(_d['noCampaign']);
    final leads = _num(totals['leads']);
    final campaigns = ll(_d['campaigns']);
    final todo = _todo();
    return [
      if (todo.isNotEmpty)
        _card([
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('محتاج منك'), style: _bold.copyWith(fontSize: 17))),
          ...todo,
        ]),
      if (leads == 0) _message(tr('مفيش ليدز في الفترة دي')),
      if (leads > 0) ...[
        _card([
          Text(tr('ليدز الفترة'), style: _sub),
          Text('$leads', style: _bold.copyWith(fontSize: 32)),
          const SizedBox(height: 8),
          Row(children: [
            for (final (i, p) in [(_num(totals['open']), _open), (_num(totals['won']), _won), (_num(totals['lost']), _lost)].where((x) => x.$1 > 0).indexed) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(flex: math.max(1, p.$1.round()), child: Container(height: 18, color: p.$2)),
            ],
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (label, v, c) in [(tr('شغالين عليه'), totals['open'], _open), (tr('حجز أو صفقة'), totals['won'], _won), (tr('اتلغى'), totals['lost'], _lost)])
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
                    const SizedBox(width: 5),
                    Flexible(child: Text(label, style: _sub)),
                  ]),
                  Row(children: [Text('${_num(v)}', style: _bold.copyWith(fontSize: 18)), const SizedBox(width: 6), Flexible(child: Text(reportPct(_num(v), leads), style: _sub))]),
                ]),
              ),
          ]),
        ]),
        Padding(padding: const EdgeInsets.fromLTRB(2, 6, 2, 8), child: Text(tr('الحملات'), style: _bold.copyWith(fontSize: 15.5))),
        _card([
          if (_num(own['leads']) > 0) _source(tr('من غير حملة'), tr('المكتب'), own),
          for (final c in campaigns)
            _source('${c['name']}', c['officeDirect'] == true ? tr('المكتب') : '${c['company'] ?? ''}', c,
                onTap: () => _push(CampaignDetailPage(campaignId: '${c['id']}', name: '${c['name']}'))),
        ]),
      ],
      _meta(),
    ];
  }

  /// where leads came from: its name, whose it is, how many of them were lost, what a lead cost when that is known
  Widget _source(String name, String by, Map<String, dynamic> x, {VoidCallback? onTap}) {
    final n = _num(x['leads']);
    final cost = x['costPerLead'] == null ? null : '${tr('تكلفة الليد')} ${_num(x['costPerLead']).toStringAsFixed(2)} ${x['currency'] ?? ''}'.trim();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: _bold),
            Text([if (by.isNotEmpty) by, '${tr('اتلغى')} \u200E${reportPct(_num(x['lost']), n)}\u200E', if (cost != null) cost].join(' · '), style: _sub),
          ])),
          const SizedBox(width: 8),
          Text('$n', style: _bold.copyWith(fontSize: 18)),
          const SizedBox(width: 5),
          Text(tr('ليد'), style: _sub),
          if (onTap != null) Icon(Icons.chevron_right_rounded, size: 18, color: JphUi.sub(_isDark)),
        ]),
      ),
    );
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
