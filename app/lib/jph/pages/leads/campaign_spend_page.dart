import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/app_controller.dart';
import '../../services/api_service.dart';
import '../../widgets/glass_ui.dart' show Ar;
import '../../widgets/jph_form_ui.dart';
import '../cash/payout_tabs.dart' show pickSignedReceipt;
import 'leads_api.dart';

/// 120 (owner, 2026-12-11): a campaign's money from every side.
///  • [CampaignSpendPage]: its real expenses (from the cashbox) against its planned budget, what it brought, the ad budget
///    handed to its marketing company and what the company reported it spent, its split between projects.
///  • [ProjectMarketingPage]: what a project spent on its campaigns (by item / channel / company / month).
///  • [CompanyStatementPage]: a marketing company's fee / commission, the ad budget it holds, every movement.

num _n(Object? v) => num.tryParse('${v ?? 0}') ?? 0;
String _m(Object? v) => JphUi.money(v);
String _day(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

Widget _stat(bool isDark, String label, String value, {Color? color, String? hint}) => Container(
      width: 170,
      padding: const EdgeInsets.all(12),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color ?? JphUi.text(isDark))),
        if (hint != null) Text(hint, style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark))),
      ]),
    );

Widget _title(bool isDark, String t, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
      child: Row(children: [
        Expanded(child: Text(t, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: JphUi.text(isDark)))),
        if (trailing != null) trailing,
      ]),
    );

Widget _row(bool isDark, String title, String sub, String amount, {Color? color, VoidCallback? onTap, bool faded = false, IconData icon = Icons.receipt_long_rounded}) =>
    Opacity(
      opacity: faded ? 0.5 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: JphUi.box(isDark),
        child: ListTile(
          onTap: onTap,
          leading: Icon(icon, color: color ?? JphUi.primary(isDark)),
          title: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
          subtitle: sub.isEmpty ? null : Text(sub, style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          trailing: Text(amount, style: TextStyle(fontWeight: FontWeight.w900, color: color ?? JphUi.text(isDark))),
        ),
      ),
    );

String _ratio(Object? v) => v == null ? '—' : _m(v);

// ==================================================================== the campaign
class CampaignSpendPage extends StatefulWidget {
  final String campaignId;
  final String name;
  const CampaignSpendPage({super.key, required this.campaignId, required this.name});

  @override
  State<CampaignSpendPage> createState() => _CampaignSpendPageState();
}

class _CampaignSpendPageState extends State<CampaignSpendPage> {
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/campaigns/${widget.campaignId}/spend');
    if (mounted) setState(() => _d = r);
  }

  Map<String, dynamic> get _can => (_d?['can'] as Map?)?.cast<String, dynamic>() ?? const {};

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    final d = _d;
    return LeadsShell(
      isDark: isDark,
      title: 'مصروفات ${widget.name}',
      fab: _can['addExpense'] == true
          ? FloatingActionButton.extended(onPressed: () => _addExpense(isDark), icon: const Icon(Icons.add_rounded), label: const Text('إضافة مصروف'))
          : null,
      child: d == null
          ? const Center(child: CircularProgressIndicator())
          : d['success'] != true
              ? Center(child: Text('${d['message'] ?? 'مش متاح'}'))
              : RefreshIndicator(onRefresh: _load, child: _body(isDark, d)),
    );
  }

  Widget _body(bool isDark, Map<String, dynamic> d) {
    final c = (d['campaign'] as Map).cast<String, dynamic>();
    final res = (d['results'] as Map).cast<String, dynamic>();
    final by = (d['byItem'] as Map).cast<String, dynamic>();
    final budget = _n(d['budget']);
    final withCo = _n(d['withCompany']);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 110), children: [
      Text([c['channelName'], c['projectName'], c['companyName']].where((x) => x != null).join(' • '),
          style: TextStyle(color: JphUi.sub(isDark))),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _stat(isDark, 'الميزانية المخططة', budget > 0 ? _m(budget) : 'مش متحددة'),
        _stat(isDark, 'اتصرف فعلاً', _m(d['spent']), color: Ar.red.shade400,
            hint: d['budgetUsedPct'] == null ? null : '${d['budgetUsedPct']}% من الميزانية'),
        if (budget > 0) _stat(isDark, 'الباقي من الميزانية', _m(d['budgetLeft']), color: _n(d['budgetLeft']) < 0 ? Ar.red.shade400 : Ar.green),
        if (_n(d['waiting']) > 0) _stat(isDark, 'مستني موافقة / إيصال', _m(d['waiting']), color: Colors.orange),
      ]),
      _title(isDark, 'اتصرف على إيه'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final it in ll(d['items'])) _stat(isDark, '${it['name']}', _m(by[it['key']])),
      ]),
      if (c['companyId'] != null) ...[
        _title(isDark, 'ميزانية الإعلانات مع ${c['companyName']}',
            trailing: _can['report'] == true
                ? TextButton.icon(onPressed: () => _addReport(isDark), icon: const Icon(Icons.fact_check_rounded, size: 18), label: const Text('تقرير صرف الشركة'))
                : null),
        Wrap(spacing: 10, runSpacing: 10, children: [
          _stat(isDark, 'اتسلّم للشركة', _m(d['handedToCompany'])),
          _stat(isDark, 'الشركة صرفته (حسب تقريرها)', _m(d['reportedByCompany'])),
          _stat(isDark, withCo < 0 ? 'الشركة صرفت زيادة (لها)' : 'لسه مع الشركة', _m(withCo.abs()),
              color: withCo > 0 ? Colors.orange : withCo < 0 ? Ar.red.shade400 : Ar.green),
        ]),
      ],
      _title(isDark, 'النتيجة'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _stat(isDark, 'عملاء محتملين', '${res['leads']}', hint: 'تكلفة العميل: ${_ratio(res['costPerLead'])}'),
        _stat(isDark, 'حجوزات', '${res['reservations']}', hint: 'تكلفة الحجز: ${_ratio(res['costPerReservation'])}'),
        _stat(isDark, 'تعاقدات', '${res['deals']}', hint: 'تكلفة التعاقد: ${_ratio(res['costPerDeal'])}'),
        _stat(isDark, 'العمولة', _m(res['commission']), color: Ar.green, hint: res['roi'] == null ? null : 'العائد ${res['roi']}%'),
      ]),
      _title(isDark, 'المشاريع',
          trailing: _can['split'] == true
              ? TextButton.icon(onPressed: () => _split(isDark), icon: const Icon(Icons.call_split_rounded, size: 18), label: const Text('توزيع على مشاريع'))
              : null),
      for (final p in ll(d['projects'])) _row(isDark, '${p['name']}', '${p['sharePct']}%', _m(p['spent']), icon: Icons.apartment_rounded),
      if (ll(d['projects']).isEmpty) Text('الحملة مش مربوطة بمشروع', style: TextStyle(color: JphUi.sub(isDark))),
      _title(isDark, 'المصروفات'),
      if (ll(d['expenses']).isEmpty) Text('مفيش مصروفات على الحملة لسه', style: TextStyle(color: JphUi.sub(isDark))),
      for (final x in ll(d['expenses']))
        _row(isDark, '${x['itemAr']} — ${x['beneficiary'] ?? ''}', '${whenAr(x['occurredAt'])} • ${x['statusAr']}${x['companyName'] == null ? '' : ' • ${x['companyName']}'}',
            _m(x['amount']), faded: x['status'] != 'posted', color: x['item'] == 'ad_budget' ? Colors.orange : null),
      if (ll(d['reports']).isNotEmpty) ...[
        _title(isDark, 'تقارير صرف الشركة'),
        for (final x in ll(d['reports']))
          _row(isDark, x['status'] == 'void' ? 'تقرير صرف (اتلغى)' : 'تقرير صرف',
              [if (x['periodFrom'] != null) 'من ${x['periodFrom']}${x['periodTo'] == null ? '' : ' لـ ${x['periodTo']}'}', if ('${x['note'] ?? ''}'.isNotEmpty) '${x['note']}',
                if (x['voidReason'] != null) 'اتلغى: ${x['voidReason']}'].join(' • '),
              _m(x['amount']), icon: Icons.fact_check_rounded, faded: x['status'] == 'void',
              onTap: x['status'] == 'void' || _can['report'] != true ? null : () => _voidReport(isDark, x)),
      ],
    ]);
  }

  Future<void> _addExpense(bool isDark) async {
    final c = (_d!['campaign'] as Map).cast<String, dynamic>();
    final items = ll(_d!['items']);
    String item = c['companyId'] != null ? 'ad_budget' : 'content';
    String method = 'cash';
    final amount = TextEditingController(), who = TextEditingController(), note = TextEditingController();
    final office = ApiService.can('cash.office');
    final ok = await leadForm(context, isDark, 'مصروف على ${c['name']}', (set) => [
          refPicker(context, isDark, 'البند', Icons.category_rounded,
              [for (final it in items) if (it['key'] != 'ad_budget' || c['companyId'] != null) {'id': it['key'], 'name': it['name']}], item,
              (v) => set(() => item = v ?? item), allowNone: false),
          if (item == 'ad_budget')
            Text('ميزانية الإعلانات بتتسلّم لـ«${c['companyName']}» وبتفضل معاها لحد ما تقدّم تقرير بالصرف. محتاج صورة إيصال الاستلام الموقّع.',
                style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: 'المبلغ', controller: amount, number: true, suffix: 'جنيه', icon: Icons.payments_rounded),
          if (item != 'ad_budget') JphUi.input(isDark: isDark, label: 'اتدفع لمين', controller: who, icon: Icons.person_rounded),
          refPicker(context, isDark, 'اتدفع منين', Icons.account_balance_rounded,
              const [{'id': 'cash', 'name': 'نقدي'}, {'id': 'bank', 'name': 'تحويل بنكي'}], method, (v) => set(() => method = v ?? 'cash'), allowNone: false),
          JphUi.input(isDark: isDark, label: 'ملاحظة (اختياري)', controller: note, icon: Icons.notes_rounded),
        ], () async {
      final a = num.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;
      if (a <= 0) {
        JphUi.toast(context, {'success': false, 'message': 'اكتب المبلغ'});
        return false;
      }
      String? receipt;
      if (item == 'ad_budget') {
        receipt = await pickSignedReceipt(context);
        if (receipt == null) return false;
      }
      final name = items.firstWhere((x) => x['key'] == item, orElse: () => const {})['name'] ?? 'مصروف حملة';
      final r = await lpost('/cash/expenses', {
        'cashbox': office ? 'office' : 'hr', 'amount': a, 'category': 'إعلانات', 'reason': '$name — ${c['name']}',
        'beneficiary': item == 'ad_budget' ? '${c['companyName']}' : (who.text.trim().length < 2 ? '$name' : who.text.trim()),
        'notes': note.text.trim(), 'paymentMethod': method, 'campaignId': c['id'], 'campaignItem': item,
        if (item == 'ad_budget') 'marketingCompanyId': c['companyId'],
        if (receipt != null) 'attachment': receipt,
      }, ok: 'اتسجل المصروف ✅');
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  Future<void> _addReport(bool isDark) async {
    final amount = TextEditingController(), note = TextEditingController();
    DateTime? from, to;
    Future<DateTime?> pick(DateTime? v) => showDatePicker(context: context, initialDate: v ?? DateTime.now(), firstDate: DateTime(2024), lastDate: DateTime(2035));
    final ok = await leadForm(context, isDark, 'تقرير صرف الشركة', (set) => [
          Text('اللي الشركة صرفته فعلاً من ميزانية الإعلانات (من مدير الإعلانات). الباقي بيفضل محسوب معاها.',
              style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: 'المبلغ اللي اتصرف', controller: amount, number: true, suffix: 'جنيه', icon: Icons.payments_rounded),
          JphUi.picker(isDark: isDark, icon: Icons.event_rounded, iconColor: Ar.accent, label: 'من', value: from == null ? 'اختياري' : _day(from!), onTap: () async {
            final d = await pick(from);
            if (d != null) set(() => from = d);
          }),
          JphUi.picker(isDark: isDark, icon: Icons.event_busy_rounded, iconColor: Ar.accent, label: 'لـ', value: to == null ? 'اختياري' : _day(to!), onTap: () async {
            final d = await pick(to);
            if (d != null) set(() => to = d);
          }),
          JphUi.input(isDark: isDark, label: 'ملاحظة (اختياري)', controller: note, icon: Icons.notes_rounded),
        ], () async {
      final a = num.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;
      if (a <= 0) {
        JphUi.toast(context, {'success': false, 'message': 'اكتب المبلغ'});
        return false;
      }
      final r = await lpost('/campaigns/${widget.campaignId}/spend-reports', {
        'amount': a, if (from != null) 'periodFrom': _day(from!), if (to != null) 'periodTo': _day(to!), 'note': note.text.trim(),
      }, ok: 'اتسجل تقرير الصرف ✅');
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  Future<void> _voidReport(bool isDark, Map<String, dynamic> x) async {
    final reason = TextEditingController();
    final ok = await leadForm(context, isDark, 'إلغاء تقرير الصرف (${_m(x['amount'])})', (set) => [
          JphUi.input(isDark: isDark, label: 'السبب', controller: reason, icon: Icons.notes_rounded),
        ], () async {
      final r = await lpost('/campaigns/${widget.campaignId}/spend-reports/${x['id']}/void', {'reason': reason.text.trim()}, ok: 'اتلغى ✅');
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    }, saveLabel: 'إلغاء التقرير', saveIcon: Icons.block_rounded);
    if (ok) _load();
  }

  Future<void> _split(bool isDark) async {
    final meta = await LeadsMeta.load(fresh: true);
    if (!mounted) return;
    final projects = ll(meta['projects']);
    final cur = ll(_d!['projects']);
    final rows = <(String?, TextEditingController)>[
      for (final p in cur) ('${p['projectId']}', TextEditingController(text: '${p['sharePct']}')),
    ];
    while (rows.length < 2) {
      rows.add((null, TextEditingController()));
    }
    final ok = await leadForm(context, isDark, 'توزيع الحملة على المشاريع', (set) => [
          Text('لما الحملة تبقى لأكتر من مشروع: نسبة كل مشروع من مصروفها (المجموع 100%). لمشروع واحد سيب الحملة على مشروعها.',
              style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          for (var i = 0; i < rows.length; i++)
            Row(children: [
              Expanded(
                flex: 3,
                child: refPicker(context, isDark, 'المشروع ${i + 1}', Icons.apartment_rounded, projects, rows[i].$1,
                    (v) => set(() => rows[i] = (v, rows[i].$2))),
              ),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: JphUi.input(isDark: isDark, label: 'النسبة', controller: rows[i].$2, number: true, suffix: '%', big: false)),
            ]),
          TextButton.icon(onPressed: () => set(() => rows.add((null, TextEditingController()))), icon: const Icon(Icons.add_rounded), label: const Text('مشروع كمان')),
          if (cur.length > 1)
            TextButton.icon(
              onPressed: () => set(() => rows..clear()),
              icon: const Icon(Icons.undo_rounded),
              label: const Text('رجّعها لمشروع واحد (امسح التوزيع)'),
            ),
        ], () async {
      final shares = [
        for (final r in rows)
          if (r.$1 != null && (num.tryParse(r.$2.text.trim()) ?? 0) > 0) {'projectId': r.$1, 'sharePct': num.parse(r.$2.text.trim())},
      ];
      final r = await lpost('/campaigns/${widget.campaignId}/projects', {'shares': shares}, method: 'put', ok: 'اتحفظ التوزيع ✅');
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }
}

// ==================================================================== the project
class ProjectMarketingPage extends StatefulWidget {
  final String projectId;
  final String name;
  const ProjectMarketingPage({super.key, required this.projectId, required this.name});

  /// who sees the campaigns' money: whoever works a cashbox or sets up the campaigns (the server checks the same)
  static bool get canOpen => ApiService.can('cash.office') || ApiService.can('cash.hr_operate') || ApiService.can('leads.config');

  @override
  State<ProjectMarketingPage> createState() => _ProjectMarketingPageState();
}

class _ProjectMarketingPageState extends State<ProjectMarketingPage> {
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/campaigns/by-project/${widget.projectId}');
    if (mounted) setState(() => _d = r);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    final d = _d;
    return LeadsShell(
      isDark: isDark,
      title: 'التسويق — ${widget.name}',
      child: d == null
          ? const Center(child: CircularProgressIndicator())
          : d['success'] != true
              ? Center(child: Text('${d['message'] ?? 'مش متاح'}'))
              : RefreshIndicator(onRefresh: _load, child: _body(isDark, d)),
    );
  }

  Widget _body(bool isDark, Map<String, dynamic> d) {
    final t = (d['totals'] as Map).cast<String, dynamic>();
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 60), children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        _stat(isDark, 'المشروع صرف على التسويق', _m(t['spent']), color: Ar.red.shade400),
        _stat(isDark, 'الميزانية المخططة', _m(t['budget'])),
        if (_n(t['withCompany']) != 0) _stat(isDark, 'ميزانية إعلانات لسه مع الشركات', _m(t['withCompany']), color: Colors.orange),
        _stat(isDark, 'عملاء محتملين', '${t['leads']}', hint: 'تكلفة العميل: ${_ratio(t['costPerLead'])}'),
        _stat(isDark, 'حجوزات', '${t['reservations']}', hint: 'تكلفة الحجز: ${_ratio(t['costPerReservation'])}'),
        _stat(isDark, 'تعاقدات', '${t['deals']}', hint: 'تكلفة التعاقد: ${_ratio(t['costPerDeal'])}'),
        _stat(isDark, 'العمولة', _m(t['commission']), color: Ar.green, hint: t['roi'] == null ? null : 'العائد ${t['roi']}%'),
      ]),
      _title(isDark, 'الحملات'),
      if (ll(d['campaigns']).isEmpty) Text('مفيش حملات على المشروع ده', style: TextStyle(color: JphUi.sub(isDark))),
      for (final c in ll(d['campaigns']))
        _row(isDark, '${c['name']}${_n(c['sharePct']) < 100 ? ' (${c['sharePct']}%)' : ''}',
            [c['channelName'], c['companyName'], '${c['leads']} عميل', '${c['deals']} تعاقد'].where((x) => x != null).join(' • '),
            _m(c['spent']), icon: Icons.ads_click_rounded, faded: c['active'] == false,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CampaignSpendPage(campaignId: '${c['id']}', name: '${c['name']}')))),
      _title(isDark, 'على إيه'),
      for (final x in ll(d['byItem'])) if (_n(x['spent']) > 0) _row(isDark, '${x['name']}', '', _m(x['spent']), icon: Icons.category_rounded),
      _title(isDark, 'حسب القناة'),
      for (final x in ll(d['byChannel'])) _row(isDark, '${x['name']}', '', _m(x['spent']), icon: Icons.campaign_rounded),
      _title(isDark, 'حسب شركة التسويق'),
      for (final x in ll(d['byCompany'])) _row(isDark, '${x['name']}', '', _m(x['spent']), icon: Icons.business_center_rounded),
      if (ll(d['byMonth']).isNotEmpty) ...[
        _title(isDark, 'حسب الشهر'),
        for (final x in ll(d['byMonth'])) _row(isDark, JphUi.monthAr('${x['month']}'), '', _m(x['spent']), icon: Icons.calendar_month_rounded),
      ],
    ]);
  }
}

// ==================================================================== the marketing company
class CompanyStatementPage extends StatefulWidget {
  final String companyId;
  final String name;
  const CompanyStatementPage({super.key, required this.companyId, required this.name});

  static bool get canOpen => ApiService.can('cash.office') || ApiService.can('cash.hr_operate');

  @override
  State<CompanyStatementPage> createState() => _CompanyStatementPageState();
}

class _CompanyStatementPageState extends State<CompanyStatementPage> {
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/marketing-companies/${widget.companyId}/statement');
    if (mounted) setState(() => _d = r);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    final d = _d;
    return LeadsShell(
      isDark: isDark,
      title: 'كشف حساب ${widget.name}',
      child: d == null
          ? const Center(child: CircularProgressIndicator())
          : d['success'] != true
              ? Center(child: Text('${d['message'] ?? 'مش متاح'}'))
              : RefreshIndicator(onRefresh: _load, child: _body(isDark, d)),
    );
  }

  Widget _body(bool isDark, Map<String, dynamic> d) {
    final fee = (d['fee'] as Map?)?.cast<String, dynamic>();
    final ads = (d['ads'] as Map).cast<String, dynamic>();
    final withCo = _n(ads['withCompany']);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 60), children: [
      if (fee != null) ...[
        _title(isDark, 'أتعاب الشركة (${fee['kindAr']})'),
        if (fee['kind'] == 'commission')
          Wrap(spacing: 10, runSpacing: 10, children: [
            _stat(isDark, 'عمولتها المستحقة', _m(fee['earned'])),
            _stat(isDark, 'اتصرف لها', _m(fee['paid'])),
            if (_n(fee['waiting']) > 0) _stat(isDark, 'مستني', _m(fee['waiting']), color: Colors.orange),
            _stat(isDark, 'لها', _m(fee['left']), color: _n(fee['left']) > 0 ? Ar.red.shade400 : Ar.green),
          ])
        else ...[
          Wrap(spacing: 10, runSpacing: 10, children: [
            _stat(isDark, 'الراتب الشهري', _m(fee['monthlyFee'])),
            _stat(isDark, 'لها (شهور مش متصرفة)', _m(fee['left']), color: _n(fee['left']) > 0 ? Ar.red.shade400 : Ar.green),
          ]),
          const SizedBox(height: 8),
          for (final m in ll(fee['months']))
            _row(isDark, JphUi.monthAr('${m['month']}'), 'اتصرف ${_m(m['paid'])}${_n(m['waiting']) > 0 ? ' • مستني ${_m(m['waiting'])}' : ''}',
                _n(m['left']) > 0 ? 'لها ${_m(m['left'])}' : 'خالص', color: _n(m['left']) > 0 ? Ar.red.shade400 : Ar.green, icon: Icons.calendar_month_rounded),
        ],
      ],
      _title(isDark, 'ميزانية الإعلانات'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _stat(isDark, 'اتسلّم لها', _m(ads['handed'])),
        _stat(isDark, 'صرفته (حسب تقاريرها)', _m(ads['reported'])),
        _stat(isDark, withCo < 0 ? 'صرفت زيادة (لها)' : 'لسه معاها', _m(withCo.abs()),
            color: withCo > 0 ? Colors.orange : withCo < 0 ? Ar.red.shade400 : Ar.green),
      ]),
      const SizedBox(height: 8),
      for (final c in ll(ads['campaigns']))
        _row(isDark, '${c['name']}', 'اتسلّم ${_m(c['handed'])} • صرفت ${_m(c['reported'])}${c['projectName'] == null ? '' : ' • ${c['projectName']}'}',
            _n(c['withCompany']) == 0 ? 'متسوّية' : _n(c['withCompany']) > 0 ? 'معاها ${_m(c['withCompany'])}' : 'لها ${_m(-_n(c['withCompany']))}',
            color: _n(c['withCompany']) > 0 ? Colors.orange : null, icon: Icons.ads_click_rounded,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CampaignSpendPage(campaignId: '${c['id']}', name: '${c['name']}')))),
      _title(isDark, 'كل الحركات'),
      if (ll(d['moves']).isEmpty) Text('مفيش حركات لسه', style: TextStyle(color: JphUi.sub(isDark))),
      for (final m in ll(d['moves']))
        _row(isDark, '${m['whatAr']}${m['campaignName'] == null ? '' : ' — ${m['campaignName']}'}',
            [whenAr(m['at']), if (m['statusAr'] != null) '${m['statusAr']}', if (m['status'] == 'void') 'اتلغى'].join(' • '),
            _m(m['amount']), faded: m['status'] != 'posted' && m['status'] != 'recorded',
            icon: m['type'] == 'spend_report' ? Icons.fact_check_rounded : Icons.payments_rounded,
            color: m['type'] == 'spend_report' ? Ar.green : null),
    ]);
  }
}
