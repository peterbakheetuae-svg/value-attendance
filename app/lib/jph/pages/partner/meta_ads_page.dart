import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../leads/leads_api.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «إعلانات Meta» of a marketing company (db/migrations/122_multi_agency_meta.sql, api/src/modules/meta_agency.ts):
/// the company's OWN Meta connection, the ad accounts / client pages Meta gives it, which of them serve which project,
/// its campaigns (built here or imported from Ads Manager) and what Meta and the CRM report about them.
/// Nothing here holds a token: the server keeps them, sealed, and answers with what the company may see.
///   الربط      — connect / check / disconnect; the approval policy (the company's own sign-in)
///   الأصول     — the businesses, ad accounts, pages and Instagram accounts, and the project ↔ asset assignment
///   الحملات    — drafts → approval → publishing; pause / resume; import; sync
///   التقارير   — Meta-reported vs CRM vs calculated, side by side («—» = not reported, never zero)
class MetaAdsPage extends StatefulWidget {
  const MetaAdsPage({super.key});

  @override
  State<MetaAdsPage> createState() => _MetaAdsPageState();
}

const _lifecycleAr = {
  'DRAFT': 'مسودة', 'PENDING_APPROVAL': 'مستنية موافقة', 'APPROVED': 'معتمدة', 'REJECTED': 'مرفوضة', 'PUBLISHING': 'بتتنشر',
  'ACTIVE': 'شغالة', 'PAUSED': 'موقوفة', 'ARCHIVED': 'مؤرشفة', 'ERROR': 'فيها مشكلة',
};
Color _lifecycleColor(String? s) => switch (s) {
      'ACTIVE' => Ar.green,
      'PAUSED' || 'PENDING_APPROVAL' || 'PUBLISHING' => Ar.amber,
      'ERROR' || 'REJECTED' => Ar.red,
      'APPROVED' => Ar.info,
      _ => Ar.grey,
    };
const _accessAr = {'OWNED': 'ملك الشركة', 'AGENCY_ACCESS': 'صلاحية شريك', 'PENDING': 'مستني موافقة العميل', 'REVOKED': 'اتسحبت', 'UNAVAILABLE': 'مش متاح'};
Color _accessColor(String? a) => switch (a) {
      'OWNED' => Ar.green,
      'AGENCY_ACCESS' => Ar.info,
      'PENDING' => Ar.amber,
      _ => Ar.red,
    };
const _kindAr = {'ad_account': 'حساب إعلانات', 'page': 'صفحة فيسبوك', 'instagram': 'إنستجرام'};
const _objectives = {
  'OUTCOME_LEADS': 'ليدز (فورم فيسبوك)',
  'OUTCOME_TRAFFIC': 'زيارات للموقع',
  'OUTCOME_ENGAGEMENT': 'تفاعل / رسايل واتساب',
  'OUTCOME_SALES': 'مبيعات',
  'OUTCOME_AWARENESS': 'وصول وانتشار',
};
const _ctas = ['SIGN_UP', 'LEARN_MORE', 'APPLY_NOW', 'CONTACT_US', 'GET_QUOTE', 'BOOK_NOW', 'WHATSAPP_MESSAGE', 'CALL_NOW'];

/// a figure Meta reported, or «—» when it did not (never shown as zero)
String _n(Object? v, {int digits = 0}) {
  if (v == null) return '—';
  final d = v is num ? v : num.tryParse('$v');
  if (d == null) return '—';
  return digits == 0 && d == d.roundToDouble() ? d.toInt().toString() : d.toStringAsFixed(digits == 0 ? 2 : digits);
}

/// Meta keeps budgets in the account currency's minor unit (piasters): shown and entered in pounds
String _money(Object? minor, [String? currency]) => minor == null ? '—' : '${((minor as num) / 100).toStringAsFixed(2)} ${currency ?? ''}'.trim();

Widget _box(bool isDark, List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

Widget _head(bool isDark, String t, IconData icon, [Widget? trailing]) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Icon(icon, color: Ar.accent, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(t, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: JphUi.text(isDark)))),
        if (trailing != null) trailing,
      ]),
    );

Widget _line(bool isDark, String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 130, child: Text(label, style: TextStyle(color: JphUi.sub(isDark), fontSize: 13))),
        Expanded(child: Text(value, style: TextStyle(color: JphUi.text(isDark), fontWeight: FontWeight.w700, fontSize: 13))),
      ]),
    );

class _MetaAdsPageState extends State<MetaAdsPage> {
  Map<String, dynamic> _conn = {};
  bool _loading = true;

  Map<String, dynamic> get can => lm(_conn['can']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/partner/meta-ads/connection');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _conn = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    return AppBackground(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: DefaultTabController(
          length: 4,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: Text(tr('إعلانات Meta'), style: const TextStyle(fontWeight: FontWeight.w900)),
              bottom: TabBar(isScrollable: true, tabs: [
                Tab(text: tr('الربط')),
                Tab(text: tr('الأصول')),
                Tab(text: tr('الحملات')),
                Tab(text: tr('التقارير')),
              ]),
            ),
            body: _loading
                ? const Center(child: CircularProgressIndicator())
                : _conn['success'] == false
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('${_conn['message']}', textAlign: TextAlign.center)))
                    : TabBarView(children: [
                        _ConnectionTab(isDark: isDark, conn: _conn, reload: _load),
                        _AssetsTab(isDark: isDark, can: can, connected: _conn['connected'] == true),
                        _CampaignsTab(isDark: isDark, can: can, connected: _conn['connected'] == true),
                        _ReportsTab(isDark: isDark),
                      ]),
          ),
        ),
      ),
    );
  }
}

// ===================================================================== الربط
class _ConnectionTab extends StatefulWidget {
  final bool isDark;
  final Map<String, dynamic> conn;
  final Future<void> Function() reload;
  const _ConnectionTab({required this.isDark, required this.conn, required this.reload});

  @override
  State<_ConnectionTab> createState() => _ConnectionTabState();
}

class _ConnectionTabState extends State<_ConnectionTab> {
  bool _busy = false;
  bool get isDark => widget.isDark;
  Map<String, dynamic> get c => widget.conn;
  Map<String, dynamic> get can => lm(c['can']);

  Future<void> _run(Future<Map<String, dynamic>> Function() f, {bool reload = true}) async {
    setState(() => _busy = true);
    final r = await f();
    if (!mounted) return;
    setState(() => _busy = false);
    JphUi.toast(context, r);
    if (reload) await widget.reload();
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    final r = await lpost('/partner/meta-ads/connection/start', {});
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['success'] == false) return JphUi.toast(context, r);
    if (r['configured'] != true) {
      return JphUi.toast(context, {'success': false, 'message': tr('ربط Meta مش متجهز على السيرفر — كلم إدارة VALUNIVO')});
    }
    // Facebook's own page, in the browser: the code comes back to the server, never through the app
    await openUrl('${r['url']}');
    if (mounted) {
      JphUi.toast(context, {'success': true, 'message': tr('كمّل على فيسبوك، وبعدها ارجع واسحب الصفحة لتحت للتحديث')});
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = '${c['status'] ?? 'not_connected'}';
    final statusAr = {
      'active': 'متربط', 'expired': 'الربط انتهى — اربط تاني', 'revoked': 'الصلاحية اتسحبت من فيسبوك — اربط تاني',
      'disconnected': 'مفصول', 'error': 'فيه مشكلة', 'not_connected': 'مش متربط',
    }[status] ?? status;
    final missing = (c['missingRequired'] as List? ?? const []).map((e) => '$e').toList();
    final missingOpt = (c['missingOptional'] as List? ?? const []).map((e) => '$e').toList();
    return RefreshIndicator(
      onRefresh: widget.reload,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
        _box(isDark, [
          _head(isDark, tr('ربط Meta بتاع الشركة'), Icons.link_rounded, pill(tr(statusAr), status == 'active' ? Ar.green : Ar.red)),
          Text(
            tr('كل شركة بتربط حساب Meta Business بتاعها هي. الحسابات الإعلانية والصفحات اللي فيسبوك مدّيها لشركتك بس هي اللي بتظهر هنا.'),
            style: TextStyle(color: JphUi.sub(isDark), fontSize: 13),
          ),
          const SizedBox(height: 10),
          if (c['configured'] == false)
            Text(tr('ربط Meta مش متجهز على السيرفر لسه.'), style: TextStyle(color: Ar.red, fontWeight: FontWeight.w800)),
          _line(isDark, tr('اتربط في'), whenAr(c['connectedAt'])),
          _line(isDark, tr('الصلاحية لحد'), c['expiresAt'] == null ? '—' : whenAr(c['expiresAt'])),
          if (c['expiringSoon'] == true) Text(tr('الربط هينتهي قريب — اربط تاني'), style: TextStyle(color: Ar.amber, fontWeight: FontWeight.w800)),
          _line(isDark, tr('آخر اكتشاف للأصول'), c['lastDiscoveryAt'] == null ? '—' : agoAr(c['lastDiscoveryAt'])),
          _line(isDark, tr('آخر مزامنة'), c['lastSyncAt'] == null ? '—' : '${agoAr(c['lastSyncAt'])}${c['lastSyncOk'] == false ? ' · ${tr('ناقصة')}' : ''}'),
          if (missing.isNotEmpty) _line(isDark, tr('صلاحيات ناقصة'), missing.join('، ')),
          if (missingOpt.isNotEmpty) _line(isDark, tr('صلاحيات اختيارية ناقصة'), missingOpt.join('، ')),
          if (c['insights'] == false && status == 'active')
            Text(tr('صلاحية ads_read مش متاحة — أرقام الصرف من Meta مش هتظهر'), style: TextStyle(color: Ar.amber, fontSize: 12)),
          if (c['lastError'] != null) ...[
            const SizedBox(height: 6),
            Text('${tr('آخر خطأ')}: ${c['lastError']}', style: TextStyle(color: Ar.red, fontSize: 12)),
          ],
          const SizedBox(height: 12),
          if (can['connection.manage'] == true) ...[
            leadBtn(isDark, status == 'active' ? tr('اربط تاني / غيّر الحساب') : tr('اربط Meta'), Icons.facebook_rounded, _busy ? null : _connect),
            const SizedBox(height: 8),
            if (status == 'active') ...[
              leadBtn(isDark, tr('افحص الربط'), Icons.verified_user_rounded, _busy ? null : () => _run(() => lpost('/partner/meta-ads/connection/check', {})), outline: true),
              const SizedBox(height: 8),
              leadBtn(isDark, tr('اكتشف الأصول تاني'), Icons.travel_explore_rounded, _busy ? null : () => _run(() => lpost('/partner/meta-ads/discover', {})), outline: true),
              const SizedBox(height: 8),
              leadBtn(isDark, tr('افصل الربط'), Icons.link_off_rounded, _busy
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(tr('فصل ربط Meta؟')),
                          content: Text(tr('الحملات الحالية هتفضل شغالة على Meta، بس VALUNIVO مش هيقدر يتابعها أو يسحب ليدزها لحد ما تربط تاني.')),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('لا'))),
                            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('افصل'))),
                          ],
                        ),
                      );
                      if (ok == true) await _run(() => lpost('/partner/meta-ads/connection/disconnect', {}));
                    }, color: Ar.red, outline: true),
            ],
          ] else
            Text(tr('ربط Meta بيتعمل من حساب الشركة أو المدير العام'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 12)),
        ]),
        _box(isDark, [
          _head(isDark, tr('الموافقة قبل النشر'), Icons.rule_rounded),
          Text(
            c['policy'] == 'direct'
                ? tr('مباشر: الميديا باير يقدر ينشر ويعدل الميزانيات من غير موافقة')
                : tr('لازم موافقة: الميديا باير بيجهز الحملة، والمدير أو الشركة يوافق وينشر'),
            style: TextStyle(color: JphUi.text(isDark), fontWeight: FontWeight.w700),
          ),
          if (can['policy.manage'] == true) ...[
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'approval_required', label: Text(tr('لازم موافقة'))),
                ButtonSegment(value: 'direct', label: Text(tr('مباشر'))),
              ],
              selected: {'${c['policy'] ?? 'approval_required'}'},
              onSelectionChanged: _busy ? null : (s) => _run(() => lpost('/partner/meta-ads/policy', {'policy': s.first}, method: 'patch')),
            ),
          ],
        ]),
        _box(isDark, [
          _head(isDark, tr('الأصول اللي اتلقت'), Icons.inventory_2_rounded),
          if (ll(c['assets']).isEmpty) Text(tr('لسه مفيش'), style: TextStyle(color: JphUi.sub(isDark))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in ll(c['assets'])) pill('${tr(_kindAr[a['kind']] ?? '${a['kind']}')} · ${tr(_accessAr[a['access']] ?? '${a['access']}')}: ${a['count']}', _accessColor('${a['access']}')),
          ]),
        ]),
      ]),
    );
  }
}

// ===================================================================== الأصول
class _AssetsTab extends StatefulWidget {
  final bool isDark;
  final Map<String, dynamic> can;
  final bool connected;
  const _AssetsTab({required this.isDark, required this.can, required this.connected});

  @override
  State<_AssetsTab> createState() => _AssetsTabState();
}

class _AssetsTabState extends State<_AssetsTab> {
  List<Map<String, dynamic>> _assets = [], _businesses = [], _projects = [];
  bool _loading = true;
  String? _error;
  bool get isDark => widget.isDark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await lget('/partner/meta-ads/assets');
    final p = await lget('/partner/meta-ads/projects');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = a['success'] == false ? '${a['message']}' : null;
      _assets = ll(a['assets']);
      _businesses = ll(a['businesses']);
      _projects = ll(p['projects']);
    });
  }

  Future<void> _assign(Map<String, dynamic> project) async {
    final chosen = <String>{for (final a in ll(project['assets'])) '${a['id']}'};
    final usable = _assets.where((a) => a['usable'] == true).toList();
    await leadForm(context, isDark, '${tr('أصول مشروع')} ${project['name']}', (set) => [
          Text(tr('اختار الحساب الإعلاني والصفحة (وإنستجرام لو فيه) اللي حملات المشروع ده هتتعمل بيهم'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 13)),
          if (usable.isEmpty) Text(tr('مفيش أصول متاحة — اربط Meta واكتشف الأصول الأول'), style: TextStyle(color: Ar.red)),
          for (final a in usable)
            CheckboxListTile(
              value: chosen.contains('${a['id']}'),
              onChanged: (v) => set(() => v == true ? chosen.add('${a['id']}') : chosen.remove('${a['id']}')),
              title: Text('${a['name'] ?? a['externalId']}'),
              subtitle: Text('${tr(_kindAr[a['kind']] ?? '')} · ${a['externalId']} · ${tr(_accessAr[a['access']] ?? '')}'),
            ),
        ], () async {
      final r = await lpost('/partner/meta-ads/projects/${project['id']}/assets', {'assetIds': chosen.toList()}, method: 'put');
      if (!mounted) return false;
      JphUi.toast(context, r);
      if (r['success'] != false) await _load();
      return r['success'] != false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
        if (_error != null) Text(_error!, style: TextStyle(color: Ar.red)),
        if (!widget.connected) Text(tr('اربط Meta الأول من «الربط»'), style: TextStyle(color: JphUi.sub(isDark))),
        _box(isDark, [
          _head(isDark, tr('المشاريع (مساحات العملاء)'), Icons.apartment_rounded),
          if (_projects.isEmpty) Text(tr('مفيش مشاريع نشطة'), style: TextStyle(color: JphUi.sub(isDark))),
          for (final p in _projects)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${p['name']}', style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
              subtitle: Text(
                [
                  if (p['client'] != null) '${tr('العميل')}: ${p['client']}',
                  '${tr('الحملات')}: ${p['campaigns']}',
                  '${tr('الليدز')}: ${p['leads']}',
                  ll(p['assets']).isEmpty ? tr('مفيش أصول متخصصة') : ll(p['assets']).map((a) => '${a['name']}').join('، '),
                ].join(' · '),
                style: TextStyle(color: JphUi.sub(isDark), fontSize: 12),
              ),
              trailing: widget.can['assets.assign'] == true
                  ? IconButton(tooltip: txs('خصّص الأصول'), icon: const Icon(Icons.tune_rounded), onPressed: () => _assign(p))
                  : null,
            ),
        ]),
        _box(isDark, [
          _head(isDark, tr('بيزنس Meta'), Icons.business_rounded),
          if (_businesses.isEmpty) Text(tr('لسه مفيش'), style: TextStyle(color: JphUi.sub(isDark))),
          for (final b in _businesses) _line(isDark, '${b['name'] ?? b['id']}', '${b['id']} · ${b['verification'] ?? '—'}'),
        ]),
        for (final kind in const ['ad_account', 'page', 'instagram'])
          _box(isDark, [
            _head(isDark, tr(_kindAr[kind]!), kind == 'ad_account' ? Icons.account_balance_wallet_rounded : kind == 'page' ? Icons.flag_rounded : Icons.camera_alt_rounded),
            if (!_assets.any((a) => a['kind'] == kind)) Text(tr('لسه مفيش'), style: TextStyle(color: JphUi.sub(isDark))),
            for (final a in _assets.where((a) => a['kind'] == kind))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${a['name'] ?? a['externalId']}', style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
                      Text(
                        [
                          '${a['externalId']}',
                          if (a['currency'] != null) '${a['currency']}',
                          if (kind == 'page') a['leadgenSubscribed'] == true ? tr('الليدز بتوصل') : tr('الليدز مش متفعلة'),
                          if (ll(a['projects']).isNotEmpty) ll(a['projects']).map((p) => '${p['name']}').join('، '),
                          if (a['lastError'] != null) '${a['lastError']}',
                        ].join(' · '),
                        style: TextStyle(fontSize: 12, color: JphUi.sub(isDark)),
                      ),
                    ]),
                  ),
                  pill(tr(_accessAr[a['access']] ?? '${a['access']}'), _accessColor('${a['access']}')),
                ]),
              ),
          ]),
      ]),
    );
  }
}

// ===================================================================== الحملات
class _CampaignsTab extends StatefulWidget {
  final bool isDark;
  final Map<String, dynamic> can;
  final bool connected;
  const _CampaignsTab({required this.isDark, required this.can, required this.connected});

  @override
  State<_CampaignsTab> createState() => _CampaignsTabState();
}

class _CampaignsTabState extends State<_CampaignsTab> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true, _busy = false;
  bool get isDark => widget.isDark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/partner/meta-ads/campaigns');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = ll(r['campaigns']);
    });
  }

  Future<void> _sync() async {
    setState(() => _busy = true);
    final r = await lpost('/partner/meta-ads/sync', {});
    if (!mounted) return;
    setState(() => _busy = false);
    JphUi.toast(context, r['success'] == false ? r : {'success': true, 'message': '${tr('اتزامن')}: ${lm(r['campaigns'])['checked'] ?? 0} ${tr('حملة')} · ${r['leadsAdded'] ?? 0} ${tr('ليد جديد')}'});
    await _load();
  }

  Future<void> _import() async {
    final assets = ll((await lget('/partner/meta-ads/assets'))['assets']).where((a) => a['kind'] == 'ad_account' && a['usable'] == true).toList();
    final projects = ll((await lget('/partner/meta-ads/projects'))['projects']);
    if (!mounted) return;
    String? account = assets.isEmpty ? null : '${assets.first['id']}';
    String? project;
    await leadForm(context, isDark, tr('استيراد حملات من Ads Manager'), (set) => [
          Text(tr('الحملات الموجودة على الحساب الإعلاني بتتسجل هنا زي ما هي — مفيش حاجة بتتنشر أو تتغير على Meta'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 13)),
          DropdownButtonFormField<String>(
            value: account,
            decoration: JphUi.field(isDark, tr('الحساب الإعلاني')),
            items: [for (final a in assets) DropdownMenuItem(value: '${a['id']}', child: Text('${a['name'] ?? a['externalId']}'))],
            onChanged: (v) => set(() => account = v),
          ),
          DropdownButtonFormField<String?>(
            value: project,
            decoration: JphUi.field(isDark, tr('المشروع (اختياري)')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(tr('من غير مشروع'))),
              for (final p in projects) DropdownMenuItem<String?>(value: '${p['id']}', child: Text('${p['name']}')),
            ],
            onChanged: (v) => set(() => project = v),
          ),
        ], () async {
      if (account == null) return false;
      final r = await lpost('/partner/meta-ads/import', {'adAccountId': account, if (project != null) 'projectId': project});
      if (!mounted) return false;
      JphUi.toast(context, r['success'] == false ? r : {'success': true, 'message': '${tr('اتستورد')}: ${r['imported'] ?? 0} · ${tr('متسجلة قبل كده')}: ${r['unchanged'] ?? 0}'});
      if (r['success'] != false) await _load();
      return r['success'] != false;
    }, saveLabel: tr('استورد'), saveIcon: Icons.download_rounded);
  }

  Future<void> _new() async {
    final created = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _CampaignBuilderPage(isDark: isDark)));
    if (created == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
        if (widget.connected)
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (widget.can['campaign.draft'] == true) dirBtn(isDark, tr('حملة جديدة'), Icons.add_rounded, _new, primary: true),
            if (widget.can['campaign.import'] == true) dirBtn(isDark, tr('استيراد'), Icons.download_rounded, _import),
            dirBtn(isDark, _busy ? tr('لحظة…') : tr('مزامنة مع Meta'), Icons.sync_rounded, _busy ? null : _sync),
          ])
        else
          Text(tr('اربط Meta الأول من «الربط»'), style: TextStyle(color: JphUi.sub(isDark))),
        const SizedBox(height: 12),
        if (_rows.isEmpty) Text(tr('لسه مفيش حملات'), style: TextStyle(color: JphUi.sub(isDark))),
        for (final c in _rows)
          InkWell(
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => _CampaignPage(isDark: isDark, id: '${c['id']}', can: widget.can)));
              _load();
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: JphUi.box(isDark),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${c['name']}', style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
                    Text(
                      [
                        tr(_objectives[c['objective']] ?? '${c['objective'] ?? ''}'),
                        c['origin'] == 'imported' ? tr('مستوردة') : tr('اتعملت هنا'),
                        if (c['metaCampaignId'] != null) 'Meta ${c['metaCampaignId']}',
                        if (c['externalAccess'] == 'lost') tr('مش متاحة على Meta دلوقتي'),
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: JphUi.sub(isDark)),
                    ),
                  ]),
                ),
                pill(tr(_lifecycleAr[c['lifecycle']] ?? '${c['lifecycle']}'), _lifecycleColor('${c['lifecycle']}')),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// one campaign: what VALUNIVO holds and what Meta last said, its ad sets and ads, and the actions the person may take
class _CampaignPage extends StatefulWidget {
  final bool isDark;
  final String id;
  final Map<String, dynamic> can;
  const _CampaignPage({required this.isDark, required this.id, required this.can});

  @override
  State<_CampaignPage> createState() => _CampaignPageState();
}

class _CampaignPageState extends State<_CampaignPage> {
  Map<String, dynamic> _d = {};
  bool _loading = true, _busy = false;
  bool get isDark => widget.isDark;
  Map<String, dynamic> get c => lm(_d['campaign']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/partner/meta-ads/campaigns/${widget.id}');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _d = r;
    });
  }

  Future<void> _act(String path, Map<String, dynamic> body, {String? method}) async {
    setState(() => _busy = true);
    final r = await lpost(path, body, method: method);
    if (!mounted) return;
    setState(() => _busy = false);
    JphUi.toast(context, r);
    await _load();
  }

  Future<void> _reject() async {
    final note = TextEditingController();
    await leadForm(context, isDark, tr('رفض الحملة'), (set) => [
          TextField(controller: note, maxLines: 3, decoration: JphUi.field(isDark, tr('السبب'), multiline: true)),
        ], () async {
      await _act('/partner/meta-ads/campaigns/${widget.id}/reject', {'note': note.text.trim()});
      return true;
    }, saveLabel: tr('ارفض'), saveIcon: Icons.close_rounded);
  }

  Future<void> _budget(String level, String id, Object? current) async {
    final ctl = TextEditingController(text: current == null ? '' : ((current as num) / 100).toStringAsFixed(2));
    await leadForm(context, isDark, tr('تعديل الميزانية اليومية على Meta'), (set) => [
          Text(tr('التعديل بيتبعت لـ Meta الأول، وبيتسجل في السجل باسمك'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 13)),
          JphUi.input(isDark: isDark, label: tr('الميزانية اليومية'), controller: ctl, number: true),
        ], () async {
      final v = double.tryParse(ctl.text.trim());
      if (v == null || v <= 0) return false;
      await _act('/partner/meta-ads/$level/$id/live', {'dailyBudget': (v * 100).round()}, method: 'patch');
      return true;
    });
  }

  Future<void> _image(String creativeId) async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2400, imageQuality: 92);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    final mime = x.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
    await _act('/partner/meta-ads/creatives/$creativeId/image', {'name': x.name, 'mime': mime, 'data': base64Encode(bytes)}, method: 'put');
  }

  Future<void> _status(String level, String id, String status) => _act('/partner/meta-ads/$level/$id/status', {'status': status});

  @override
  Widget build(BuildContext context) {
    final life = '${c['lifecycle'] ?? ''}';
    final can = widget.can;
    final live = c['metaCampaignId'] != null && ['ACTIVE', 'PAUSED'].contains(life);
    final err = lm(c['lastError']);
    return AppBackground(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: Text('${c['name'] ?? tr('الحملة')}')),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _d['success'] == false
                  ? Center(child: Text('${_d['message']}'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 120), children: [
                        _box(isDark, [
                          _head(isDark, tr('الحملة'), Icons.campaign_rounded, pill(tr(_lifecycleAr[life] ?? life), _lifecycleColor(life))),
                          _line(isDark, tr('الهدف'), tr(_objectives[c['objective']] ?? '${c['objective'] ?? '—'}')),
                          _line(isDark, tr('رقمها على Meta'), '${c['metaCampaignId'] ?? tr('لسه ما اتنشرتش')}'),
                          _line(isDark, tr('حالتها على Meta'), '${c['effectiveStatus'] ?? '—'}'),
                          _line(isDark, tr('الميزانية اليومية'), _money(c['dailyBudget'])),
                          if ((c['specialAdCategories'] as List? ?? const []).isNotEmpty) _line(isDark, tr('فئة خاصة'), (c['specialAdCategories'] as List).join('، ')),
                          _line(isDark, tr('آخر مزامنة'), c['lastSyncedAt'] == null ? '—' : agoAr(c['lastSyncedAt'])),
                          _line(isDark, tr('ليدز CRM'), '${lm(_d['crm'])['leads'] ?? 0}'),
                          if (c['externalAccess'] == 'lost') Text(tr('الحملة مش متاحة لشركتك على Meta دلوقتي (اتحذفت أو الصلاحية اتسحبت) — البيانات القديمة محفوظة'), style: TextStyle(color: Ar.red, fontSize: 12)),
                          if (c['decisionNote'] != null) _line(isDark, tr('ملاحظة الموافقة'), '${c['decisionNote']}'),
                          if (err.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(color: Ar.red.withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
                              child: Text(
                                [
                                  '${err['userMessage'] ?? err['message'] ?? ''}',
                                  if (err['code'] != null) 'code ${err['code']}${err['subcode'] != null ? '/${err['subcode']}' : ''}',
                                  if (err['field'] != null) '${err['field']}',
                                ].where((s) => s.isNotEmpty).join(' · '),
                                style: TextStyle(color: Ar.red, fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            if (['DRAFT', 'REJECTED'].contains(life) || (life == 'ERROR' && c['metaCampaignId'] == null))
                              if (can['campaign.submit'] == true) dirBtn(isDark, tr('اطلب الموافقة'), Icons.send_rounded, _busy ? null : () => _act('/partner/meta-ads/campaigns/${widget.id}/submit', {}), primary: true),
                            if (life == 'PENDING_APPROVAL' && can['campaign.approve'] == true) ...[
                              dirBtn(isDark, tr('موافقة'), Icons.check_rounded, _busy ? null : () => _act('/partner/meta-ads/campaigns/${widget.id}/approve', {}), primary: true),
                              dirBtn(isDark, tr('رفض'), Icons.close_rounded, _busy ? null : _reject, color: Ar.red),
                            ],
                            if ((life == 'APPROVED' || life == 'ERROR') && c['origin'] == 'valunivo' && can['campaign.publish'] == true)
                              dirBtn(isDark, life == 'ERROR' ? tr('كمّل النشر') : tr('انشر على Meta'), Icons.rocket_launch_rounded,
                                  _busy ? null : () => _act('/partner/meta-ads/campaigns/${widget.id}/publish', {}), primary: true),
                            if (live && life == 'ACTIVE' && can['campaign.pause'] == true)
                              dirBtn(isDark, tr('وقّف'), Icons.pause_rounded, _busy ? null : () => _status('campaigns', widget.id, 'PAUSED')),
                            if (live && life == 'PAUSED' && can['campaign.edit_live'] == true)
                              dirBtn(isDark, tr('شغّل'), Icons.play_arrow_rounded, _busy ? null : () => _status('campaigns', widget.id, 'ACTIVE')),
                            if (live && c['dailyBudget'] != null && can['campaign.edit_live'] == true)
                              dirBtn(isDark, tr('الميزانية'), Icons.payments_rounded, _busy ? null : () => _budget('campaigns', widget.id, c['dailyBudget'])),
                          ]),
                          if (life == 'PUBLISHING') Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('النشر شغال — الحملة مش هتتحسب منشورة غير لما Meta يأكد'), style: TextStyle(color: Ar.amber, fontSize: 12))),
                        ]),
                        for (final s in ll(_d['adSets']))
                          _box(isDark, [
                            _head(isDark, '${s['name']}', Icons.groups_rounded, Row(mainAxisSize: MainAxisSize.min, children: [
                              if (s['metaAdsetId'] != null && can['campaign.edit_live'] == true && s['dailyBudget'] != null)
                                IconButton(tooltip: txs('الميزانية'), icon: const Icon(Icons.payments_rounded), onPressed: _busy ? null : () => _budget('adsets', '${s['id']}', s['dailyBudget'])),
                              if (s['metaAdsetId'] != null && can['campaign.pause'] == true)
                                IconButton(
                                  tooltip: s['metaStatus'] == 'PAUSED' ? txs('شغّل') : txs('وقّف'),
                                  icon: Icon(s['metaStatus'] == 'PAUSED' ? Icons.play_arrow_rounded : Icons.pause_rounded),
                                  onPressed: _busy || (s['metaStatus'] == 'PAUSED' && can['campaign.edit_live'] != true)
                                      ? null
                                      : () => _status('adsets', '${s['id']}', s['metaStatus'] == 'PAUSED' ? 'ACTIVE' : 'PAUSED'),
                                ),
                            ])),
                            _line(isDark, tr('الميزانية اليومية'), _money(s['dailyBudget'])),
                            _line(isDark, tr('التحسين'), '${s['optimizationGoal'] ?? '—'}'),
                            _line(isDark, tr('الاستهداف'), _targeting(lm(s['targeting']))),
                            _line(isDark, tr('على Meta'), '${s['metaAdsetId'] ?? '—'} · ${s['effectiveStatus'] ?? '—'}'),
                            for (final a in ll(s['ads'])) ...[
                              const Divider(),
                              Text('${a['name']}', style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
                              if (lm(a['creative']).isNotEmpty) ...[
                                Text('${lm(a['creative'])['message'] ?? ''}', style: TextStyle(color: JphUi.sub(isDark), fontSize: 13)),
                                _line(isDark, tr('العنوان'), '${lm(a['creative'])['headline'] ?? '—'}'),
                                _line(isDark, tr('الزرار'), '${lm(a['creative'])['callToAction'] ?? '—'}'),
                                _line(isDark, tr('الصورة'), lm(a['creative'])['hasImage'] == true ? tr('موجودة') : tr('لسه')),
                                if (a['metaAdId'] == null && can['campaign.draft'] == true)
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: TextButton.icon(
                                      onPressed: _busy ? null : () => _image('${lm(a['creative'])['id']}'),
                                      icon: const Icon(Icons.image_rounded),
                                      label: Text(tr('ارفع صورة الإعلان')),
                                    ),
                                  ),
                              ],
                              _line(isDark, tr('على Meta'), '${a['metaAdId'] ?? '—'} · ${a['effectiveStatus'] ?? '—'}'),
                            ],
                          ]),
                      ]),
                    ),
        ),
      ),
    );
  }

  String _targeting(Map<String, dynamic> t) {
    final geo = lm(t['geo_locations']);
    return [
      if (geo['countries'] != null) (geo['countries'] as List).join('، '),
      if (geo['cities'] != null) '${(geo['cities'] as List).length} ${tr('مدينة')}',
      if (t['age_min'] != null || t['age_max'] != null) '${t['age_min'] ?? 18}–${t['age_max'] ?? 65}',
    ].join(' · ');
  }
}

/// «حملة جديدة»: a campaign with one ad set and one ad, saved as a DRAFT (nothing goes to Meta before approval and publishing)
class _CampaignBuilderPage extends StatefulWidget {
  final bool isDark;
  const _CampaignBuilderPage({required this.isDark});

  @override
  State<_CampaignBuilderPage> createState() => _CampaignBuilderPageState();
}

class _CampaignBuilderPageState extends State<_CampaignBuilderPage> {
  bool get isDark => widget.isDark;
  List<Map<String, dynamic>> _assets = [], _projects = [], _crm = [];
  bool _loading = true, _busy = false;
  String? _account, _page, _instagram, _project, _leadCampaign, _error;
  String _objective = 'OUTCOME_LEADS', _cta = 'SIGN_UP', _destination = 'ON_AD';
  bool _housing = true, _startAfter = false;
  final _name = TextEditingController(), _budget = TextEditingController(text: '300'), _countries = TextEditingController(text: 'EG');
  final _ageMin = TextEditingController(text: '25'), _ageMax = TextEditingController(text: '60');
  final _message = TextEditingController(), _headline = TextEditingController(), _link = TextEditingController(), _form = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await lget('/partner/meta-ads/assets');
    final p = await lget('/partner/meta-ads/projects');
    final m = await lget('/partner/meta');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _assets = ll(a['assets']).where((x) => x['usable'] == true).toList();
      _projects = ll(p['projects']);
      _crm = ll(m['campaigns']);
    });
  }

  List<Map<String, dynamic>> _of(String kind) => _assets.where((a) => a['kind'] == kind).toList();

  Future<void> _save() async {
    final budget = double.tryParse(_budget.text.trim());
    final countries = _countries.text.split(RegExp(r'[,،\s]+')).map((s) => s.trim().toUpperCase()).where((s) => s.isNotEmpty).toList();
    final leadForm = _objective == 'OUTCOME_LEADS' && _destination == 'ON_AD';
    final whatsapp = _destination == 'WHATSAPP';
    final body = {
      'adAccountId': _account, 'pageId': _page, if (_instagram != null) 'instagramId': _instagram,
      if (_project != null) 'projectId': _project, if (_leadCampaign != null) 'leadCampaignId': _leadCampaign,
      'campaign': {
        'name': _name.text.trim(), 'objective': _objective, 'specialAdCategories': _housing ? ['HOUSING'] : <String>[], 'startAfterPublish': _startAfter,
      },
      'adSets': [
        {
          'name': '${_name.text.trim()} — ${tr('جمهور')} 1',
          'dailyBudget': budget == null ? null : (budget * 100).round(),
          'destinationType': _destination,
          'targeting': {
            'geo_locations': {'countries': countries},
            if (!_housing) 'age_min': int.tryParse(_ageMin.text.trim()) ?? 18,
            if (!_housing) 'age_max': int.tryParse(_ageMax.text.trim()) ?? 65,
          },
          'ads': [
            {
              'name': '${_name.text.trim()} — ${tr('إعلان')} 1',
              'creative': {
                'name': '${_name.text.trim()} — ${tr('تصميم')} 1',
                'message': _message.text.trim(),
                if (_headline.text.trim().isNotEmpty) 'headline': _headline.text.trim(),
                if (!leadForm && !whatsapp && _link.text.trim().isNotEmpty) 'linkUrl': _link.text.trim(),
                'callToAction': whatsapp ? 'WHATSAPP_MESSAGE' : _cta,
                if (leadForm) 'leadFormId': _form.text.trim(),
                if (whatsapp) 'whatsapp': true,
              },
            },
          ],
        },
      ],
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await lpost('/partner/meta-ads/campaigns', body, ok: tr('اتحفظت كمسودة ✅'));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['success'] == false) {
      final d = lm(r['details']);
      setState(() => _error = [r['message'], if (d['field'] != null) d['field']].join(' · '));
      return;
    }
    JphUi.toast(context, r);
    Navigator.pop(context, true);
  }

  Widget _drop(String label, String? value, List<Map<String, dynamic>> items, ValueChanged<String?> onChanged, {bool optional = false}) =>
      DropdownButtonFormField<String?>(
        value: value,
        isExpanded: true,
        decoration: JphUi.field(isDark, label),
        items: [
          if (optional) DropdownMenuItem<String?>(value: null, child: Text(tr('—'))),
          for (final a in items) DropdownMenuItem<String?>(value: '${a['id']}', child: Text('${a['name'] ?? a['externalId']}', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) {
    final destinations = switch (_objective) {
      'OUTCOME_LEADS' => {'ON_AD': 'فورم فيسبوك', 'WEBSITE': 'الموقع'},
      'OUTCOME_TRAFFIC' => {'WEBSITE': 'الموقع'},
      'OUTCOME_ENGAGEMENT' => {'WHATSAPP': 'رسايل واتساب', 'ON_POST': 'تفاعل مع البوست'},
      'OUTCOME_SALES' => {'WEBSITE': 'الموقع', 'WHATSAPP': 'رسايل واتساب'},
      _ => {'NONE': 'من غير وجهة'},
    };
    if (!destinations.containsKey(_destination)) _destination = destinations.keys.first;
    final gap = const SizedBox(height: 10);
    return AppBackground(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: Text(tr('حملة جديدة'))),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 120), children: [
                  Text(tr('الحملة بتتحفظ مسودة. مفيش حاجة بتروح لـ Meta غير بعد الموافقة والنشر، وبتتعمل موقوفة لحد ما تتأكد.'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 13)),
                  gap,
                  _box(isDark, [
                    _head(isDark, tr('الحملة'), Icons.campaign_rounded),
                    JphUi.input(isDark: isDark, label: tr('اسم الحملة'), controller: _name),
                    gap,
                    DropdownButtonFormField<String>(
                      value: _objective,
                      isExpanded: true,
                      decoration: JphUi.field(isDark, tr('الهدف')),
                      items: [for (final e in _objectives.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
                      onChanged: (v) => setState(() => _objective = v ?? _objective),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _housing,
                      onChanged: (v) => setState(() => _housing = v),
                      title: Text(tr('إعلان عقارات (فئة HOUSING الخاصة)')),
                      subtitle: Text(tr('Meta بيمنع استهداف السن والنوع والمناطق الضيقة في الفئة دي'), style: const TextStyle(fontSize: 12)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _startAfter,
                      onChanged: (v) => setState(() => _startAfter = v),
                      title: Text(tr('شغّلها أول ما النشر يخلص')),
                    ),
                  ]),
                  _box(isDark, [
                    _head(isDark, tr('الحساب والصفحة والمشروع'), Icons.account_tree_rounded),
                    _drop(tr('الحساب الإعلاني'), _account, _of('ad_account'), (v) => setState(() => _account = v)),
                    gap,
                    _drop(tr('صفحة العميل'), _page, _of('page'), (v) => setState(() {
                          _page = v;
                          _instagram = null;
                        })),
                    gap,
                    _drop(tr('إنستجرام (اختياري)'),
                        _instagram,
                        _of('instagram').where((i) => _page == null || i['parentId'] == null || i['parentId'] == _assets.firstWhere((a) => '${a['id']}' == _page, orElse: () => {})['externalId']).toList(),
                        (v) => setState(() => _instagram = v),
                        optional: true),
                    gap,
                    _drop(tr('المشروع'), _project, _projects, (v) => setState(() => _project = v), optional: true),
                    gap,
                    _drop(tr('حملة الـ CRM اللي الليدز تنزل عليها'), _leadCampaign, _crm, (v) => setState(() => _leadCampaign = v), optional: true),
                  ]),
                  _box(isDark, [
                    _head(isDark, tr('الجمهور والميزانية'), Icons.groups_rounded),
                    DropdownButtonFormField<String>(
                      value: _destination,
                      decoration: JphUi.field(isDark, tr('الوجهة')),
                      items: [for (final e in destinations.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
                      onChanged: (v) => setState(() => _destination = v ?? _destination),
                    ),
                    gap,
                    JphUi.input(isDark: isDark, label: tr('الميزانية اليومية (بعملة الحساب)'), controller: _budget, number: true),
                    gap,
                    JphUi.input(isDark: isDark, label: tr('الدول (EG, SA …)'), controller: _countries),
                    if (!_housing) ...[
                      gap,
                      Row(children: [
                        Expanded(child: JphUi.input(isDark: isDark, label: tr('من سن'), controller: _ageMin, number: true)),
                        const SizedBox(width: 8),
                        Expanded(child: JphUi.input(isDark: isDark, label: tr('لحد سن'), controller: _ageMax, number: true)),
                      ]),
                    ],
                  ]),
                  _box(isDark, [
                    _head(isDark, tr('الإعلان'), Icons.image_rounded),
                    TextField(controller: _message, maxLines: 4, decoration: JphUi.field(isDark, tr('نص الإعلان'), multiline: true)),
                    gap,
                    JphUi.input(isDark: isDark, label: tr('العنوان'), controller: _headline),
                    gap,
                    if (_objective == 'OUTCOME_LEADS' && _destination == 'ON_AD')
                      JphUi.input(isDark: isDark, label: tr('رقم فورم الليدز على الصفحة'), controller: _form, number: true)
                    else if (_destination != 'WHATSAPP')
                      JphUi.input(isDark: isDark, label: tr('رابط الموقع (https)'), controller: _link),
                    if (_destination != 'WHATSAPP') ...[
                      gap,
                      DropdownButtonFormField<String>(
                        value: _cta,
                        decoration: JphUi.field(isDark, tr('الزرار')),
                        items: [for (final c in _ctas.where((c) => c != 'WHATSAPP_MESSAGE')) DropdownMenuItem(value: c, child: Text(c))],
                        onChanged: (v) => setState(() => _cta = v ?? _cta),
                      ),
                    ],
                    gap,
                    Text(tr('الصورة بترفعها من صفحة الحملة بعد الحفظ'), style: TextStyle(color: JphUi.sub(isDark), fontSize: 12)),
                  ]),
                  if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: Ar.red, fontWeight: FontWeight.w700))),
                  leadBtn(isDark, _busy ? tr('لحظة…') : tr('احفظ كمسودة'), Icons.save_rounded, _busy ? null : _save),
                ]),
        ),
      ),
    );
  }
}

// ===================================================================== التقارير
class _ReportsTab extends StatefulWidget {
  final bool isDark;
  const _ReportsTab({required this.isDark});

  @override
  State<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<_ReportsTab> {
  Map<String, dynamic> _d = {};
  bool _loading = true;
  int _days = 30;
  bool get isDark => widget.isDark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _day(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

  Future<void> _load() async {
    final now = DateTime.now();
    final r = await lget('/partner/meta-ads/reports', {'from': _day(now.subtract(Duration(days: _days - 1))), 'to': _day(now), 'level': 'campaign'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      _d = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final rows = ll(_d['rows']);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
        Wrap(spacing: 6, children: [
          for (final d in const [7, 30, 90])
            ChoiceChip(
              selected: _days == d,
              label: Text('${tr('آخر')} $d ${tr('يوم')}'),
              onSelected: (_) {
                setState(() => _days = d);
                _load();
              },
            ),
        ]),
        const SizedBox(height: 8),
        Text(tr('«Meta» = اللي Meta بلّغ عنه · «CRM» = ليدز VALUNIVO · «محسوب» = من الاتنين. «—» يعني مفيش بيانات، مش صفر.'),
            style: TextStyle(color: JphUi.sub(isDark), fontSize: 12)),
        const SizedBox(height: 10),
        if (_d['success'] == false) Text('${_d['message']}', style: TextStyle(color: Ar.red)),
        if (rows.isEmpty && _d['success'] != false) Text(tr('مفيش بيانات في الفترة دي'), style: TextStyle(color: JphUi.sub(isDark))),
        if (rows.isNotEmpty)
          _box(isDark, [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(columnSpacing: 18, columns: [
                for (final h in [
                  tr('الحملة'), '${tr('صرف')} (Meta)', '${tr('ظهور')} (Meta)', '${tr('كليكات')} (Meta)', '${tr('ليدز')} (Meta)', '${tr('ليدز')} (CRM)',
                  '${tr('مؤهلين')} (CRM)', 'CTR %', 'CPC', '${tr('تكلفة الليد')} (Meta)', '${tr('تكلفة الليد')} (CRM)',
                ])
                  DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12))),
              ], rows: [
                for (final r in rows)
                  DataRow(cells: [
                    DataCell(Text('${lm(r['campaign'])['name'] ?? r['metaObjectId']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                    DataCell(Text('${_n(lm(r['meta'])['spend'], digits: 2)} ${lm(r['meta'])['currency'] ?? ''}'.trim())),
                    DataCell(Text(_n(lm(r['meta'])['impressions']))),
                    DataCell(Text(_n(lm(r['meta'])['clicks']))),
                    DataCell(Text(_n(lm(r['meta'])['leads']))),
                    DataCell(Text(_n(lm(r['crm'])['leads']))),
                    DataCell(Text(_n(lm(r['crm'])['qualified']))),
                    DataCell(Text(_n(lm(r['calculated'])['ctr'], digits: 2))),
                    DataCell(Text(_n(lm(r['calculated'])['cpc'], digits: 2))),
                    DataCell(Text(_n(lm(r['calculated'])['costPerMetaLead'], digits: 2))),
                    DataCell(Text(_n(lm(r['calculated'])['costPerCrmLead'], digits: 2))),
                  ]),
              ]),
            ),
          ]),
      ]),
    );
  }
}
