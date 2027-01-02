import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../core/api.dart' show kApiBaseUrl;
import '../../widgets/glass_ui.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/jph_form_ui.dart';
import 'connection_path.dart';
import 'leads_api.dart';
import 'leads_routing.dart';
import 'leads_whatsapp.dart' show WhatsAppNumbersCard;
import '../login/otp_page.dart';
import '../partner/meta_ads_page.dart';
import 'meta_agencies_office_page.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// إعدادات الليدز / الربط: Value Aqar (a direct channel: its inquiries come in as leads, given by the rule of their
/// property / project / the default one; its projects and units wait here until the office adopts them as تسويق or
/// حصري) and Meta lead ads (every lead form's answers land on a campaign, given to its salesmen as it says).
/// Keys and tokens are written here and never shown back (only the last 4 characters of the key).
class LeadsIntegrationsView extends StatefulWidget {
  final bool isDark;
  const LeadsIntegrationsView({super.key, required this.isDark});

  @override
  State<LeadsIntegrationsView> createState() => _LeadsIntegrationsViewState();
}

class _LeadsIntegrationsViewState extends State<LeadsIntegrationsView> {
  Map<String, dynamic> _d = {};
  Map<String, dynamic> _oauth = {};
  bool _loading = true;
  String _filter = 'new';
  String _lFilter = 'new';   // العقارات الواردة: جديدة / مستوردة

  /// the company's team on Value Aqar with our salesmen (GET /integrations/valueaqar/team); null: not read yet
  Map<String, dynamic>? _team;

  /// the changes waiting for Value Aqar's administration (only its own company's management gets any)
  Map<String, dynamic> _approvals = {};

  /// which connection is shown: meta (فيسبوك) · va (فاليو عقار) · wa (واتساب)
  String _src = 'meta';
  bool _advanced = false;
  /// the step whose list is open (one at a time)
  String? _open;

  bool get isDark => widget.isDark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/integrations');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _d = r;
    });
    if (r['partner'] != true && r['success'] != false) {
      _loadOauth();
      if (r['vaImport'] == true) _loadTeam();
    }
    if (r['success'] != false && lm(r['meta'])['hasToken'] == true) _loadMetaCampaigns();
  }

  /// right after loading (and so right after connecting Facebook): the Meta campaigns the account reaches (for the
  /// «running, not linked» alert and the picker) and each linked campaign's live check
  Future<void> _loadMetaCampaigns() async {
    final results = await Future.wait([lget('/integrations/meta/campaigns'), lget('/integrations/meta/campaigns/health')]);
    if (!mounted) return;
    setState(() {
      final r = results[0];
      _metaList = ll(r['campaigns']);
      _metaErr = '${r['error'] ?? ''}'.isEmpty ? null : '${r['error']}';
      _health = {for (final h in ll(results[1]['campaigns'])) '${h['id']}': h};
    });
  }

  Future<void> _loadTeam() async {
    final r = await Future.wait([lget('/integrations/valueaqar/team'), lget('/integrations/valueaqar/approvals')]);
    if (mounted) setState(() { _team = r[0]; _approvals = r[1]; });
  }

  /// the official Meta connection's state (GET /integrations/meta/oauth/status) — never a token
  Future<void> _loadOauth() async {
    final r = await lget('/integrations/meta/oauth/status');
    if (mounted) setState(() => _oauth = r['success'] == false ? {} : r);
  }

  Future<void> _copy(String text, [String? msg]) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) JphUi.toast(context, {'success': true, 'message': msg ?? tr('اتنسخ ✅')});
  }

  Future<void> _patch(String source, Map<String, dynamic> body) async {
    final r = await lpost('/integrations/$source', body, method: 'patch', ok: tr('اتحفظ ✅'));
    if (mounted) JphUi.toast(context, r);
    _load();
  }

  String _when(Object? iso) {
    final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (t == null) return tr('لسه موصلش حاجة');
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Widget _card(String title, IconData icon, Color color, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: JphUi.box(isDark),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: JphUi.text(isDark)))),
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _line(String label, String value, {bool copy = false, bool mono = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SizedBox(width: 120, child: Text(label, style: TextStyle(color: JphUi.sub(isDark), fontWeight: FontWeight.w700))),
          Expanded(
            child: SelectableText(value,
                style: TextStyle(color: JphUi.text(isDark), fontWeight: FontWeight.w800, fontFamily: mono ? 'monospace' : null, fontSize: mono ? 13 : null)),
          ),
          if (copy) IconButton(tooltip: tr('نسخ'), icon: const Icon(Icons.copy_rounded, size: 18), onPressed: () => _copy(value)),
        ]),
      );

  Widget _status(Map<String, dynamic> x) => Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        pill(x['active'] == true ? tr('شغال') : tr('موقوف'), x['active'] == true ? Ar.green : Ar.grey),
        Text('${tr('آخر استلام')}: ${_when(x['lastAt'])}', style: TextStyle(color: JphUi.sub(isDark))),
        if ('${x['lastError'] ?? ''}'.isNotEmpty) pill('${x['lastError']}', Ar.red, dot: false),
      ]);

  // ------------------------------------------------------------------ Value Aqar
  Future<void> _newKey() async {
    final had = lm(_d['valueaqar'])['hasKey'] == true;
    if (had) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('مفتاح جديد؟')),
          content: Text(tr('المفتاح القديم هيقف فورًا، ولازم صاحب فاليو عقار يحط الجديد في الـ Webhooks.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('لأ'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('أيوه'))),
          ],
        ),
      );
      if (sure != true) return;
    }
    final r = await lpost('/integrations/valueaqar/key', {});
    if (!mounted) return;
    if (r['success'] == false) return JphUi.toast(context, r);
    final key = '${r['key']}';
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('المفتاح — بيظهر مرة واحدة بس')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('انسخه وابعته لصاحب فاليو عقار بطريقة آمنة. مش هيظهر تاني؛ لو ضاع اعمل مفتاح جديد.')),
          const SizedBox(height: 10),
          SelectableText(key, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w800)),
        ]),
        actions: [
          FilledButton.icon(
            onPressed: () {
              _copy(key);
              Navigator.pop(c);
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(tr('نسخ وقفل')),
          ),
        ],
      ),
    );
    _load();
  }

  Future<void> _adopt(Map<String, dynamic> p) async {
    final as = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w900))),
          ListTile(
            leading: Icon(Icons.campaign_rounded, color: Ar.accent),
            title: Text(tr('اعتمده تسويق')),
            subtitle: Text(tr('بنسب التسويق المعتادة — تقدر تغيرها من المشروع')),
            onTap: () => Navigator.pop(c, 'marketing'),
          ),
          ListTile(
            leading: const Icon(Icons.workspace_premium_rounded, color: Ar.green),
            title: Text(tr('اعتمده حصري')),
            subtitle: Text(tr('بنسب الحصري المعتادة — تقدر تغيرها من المشروع')),
            onTap: () => Navigator.pop(c, 'exclusive'),
          ),
        ]),
      ),
    );
    if (as == null) return;
    final r = await lpost('/integrations/projects/${p['id']}/adopt', {'as': as});
    if (mounted) {
      JphUi.toast(context, r['success'] == false ? r : {'success': true, 'message': '${tr('اتعتمد ✅ — الوحدات')}: ${r['units'] ?? 0}'});
    }
    _load();
  }

  bool _syncing = false;
  /// «مزامنة دلوقتي»: what already arrived from Value Aqar and is not in yet (projects, units, pictures)
  Future<void> _resync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final r = await lpost('/integrations/valueaqar/resync', {});
    if (!mounted) return;
    setState(() => _syncing = false);
    JphUi.toast(context, r['success'] == false ? r : {
      'success': true,
      'message': '${tr('مشاريع')}: ${r['projects'] ?? 0} · ${tr('وحدات')}: ${r['units'] ?? 0} · ${tr('صور')}: ${r['photos'] ?? 0}'
          '${(r['left'] ?? 0) == 0 ? '' : ' — ${tr('لسه فيه باقي، دوس تاني')}'}',
    });
    _load();
  }

  Future<void> _ignore(Map<String, dynamic> p, bool undo) async {
    final r = await lpost('/integrations/projects/${p['id']}/ignore', {'undo': undo}, ok: undo ? tr('رجع للجديد') : tr('اتجاهل'));
    if (mounted) JphUi.toast(context, r);
    _load();
  }

  Widget _project(Map<String, dynamic> p) {
    final st = '${p['status']}';
    final proj = lm(p['project']);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: JphUi.sub(isDark).withValues(alpha: 0.25)), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['name'] ?? p['externalId']}', style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
            Text(
              [
                if ('${p['developer'] ?? ''}'.isNotEmpty) '${p['developer']}',
                if ('${p['location'] ?? ''}'.isNotEmpty) '${p['location']}',
                '${tr('وحدات')}: ${p['units'] ?? 0}',
              ].join(' · '),
              style: TextStyle(color: JphUi.sub(isDark)),
            ),
            if (st == 'adopted' && proj.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: pill('${proj['kind'] == 'exclusive' ? tr('حصري') : tr('تسويق')} · ${proj['name']}', proj['kind'] == 'exclusive' ? Ar.green : Ar.accent),
              ),
          ]),
        ),
        if (st == 'new') ...[
          filterTabBtn(isDark, tr('اعتماد'), Icons.check_rounded, () => _adopt(p), primary: true),
          IconButton(tooltip: tr('تجاهل'), icon: const Icon(Icons.visibility_off_rounded), onPressed: () => _ignore(p, false)),
        ],
        if (st == 'ignored') TextButton(onPressed: () => _ignore(p, true), child: Text(tr('رجّعه'))),
      ]),
    );
  }

  // ------------------------------------------------------------------ Value Aqar properties → إعادة بيع / إيجار (112)
  static const _finishing = {'none': 'بدون تشطيب', 'semi': 'نص تشطيب', 'full': 'تشطيب كامل', 'super_lux': 'سوبر لوكس', 'ultra_super_lux': 'الترا سوبر لوكس'};
  String _kindAr(String k) => switch (k) { 'rental' => tr('إيجار'), 'resale' => tr('إعادة بيع'), _ => tr('مش محدد') };

  /// «استيراد»: the fields as Value Aqar sent them, to review / complete, then into «إعادة بيع» or «إيجار»
  Future<void> _importListing(Map<String, dynamic> x) async {
    final d = lm(x['draft']);
    String kind = '${x['kind']}' == 'rental' || '${x['kind']}' == 'resale' ? '${x['kind']}' : (lm(x['imported'])['kind'] ?? '').toString();
    String fin = _finishing.containsKey('${d['finishing']}') ? '${d['finishing']}' : '';
    final ag = lm(x['agent']);
    String? by = lm(ag['employee'])['id']?.toString();
    String num0(Object? v) => v == null ? '' : (v is num && v == v.roundToDouble() ? v.toInt().toString() : '$v');
    final title = TextEditingController(text: '${d['title'] ?? ''}');
    final address = TextEditingController(text: '${d['address'] ?? ''}');
    final area = TextEditingController(text: num0(d['area']));
    final price = TextEditingController(text: num0(d['price']));
    final desc = TextEditingController(text: '${d['description'] ?? ''}');
    final ownerName = TextEditingController(text: '${d['ownerName'] ?? ''}');
    final ownerPhone = TextEditingController(text: '${d['ownerPhone'] ?? ''}');
    Widget drop<T>(String label, T? value, Map<T, String> items, void Function(T?) on, {Key? key}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: DropdownButtonFormField<T>(
            key: key,
            initialValue: value,
            isExpanded: true,
            decoration: JphUi.field(isDark, label),
            items: [for (final e in items.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
            onChanged: on,
          ),
        );
    final ok = await leadForm(context, isDark, '${tr('استيراد من فاليو عقار')} — ${x['code']}', (set) => [
          if (x['imported'] != null)
            Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text(tr('متستورد قبل كده — الحفظ هيحدّث نفس العقار، مش هيعمل واحد تاني'), style: TextStyle(color: Ar.accent, fontWeight: FontWeight.w700))),
          drop<String>(tr('النوع'), kind.isEmpty ? null : kind, {'resale': tr('إعادة بيع'), 'rental': tr('إيجار')}, (v) => set(() => kind = v ?? ''),
              key: const ValueKey('va-import-kind')),
          JphUi.input(isDark: isDark, label: tr('اسم / نوع العقار'), controller: title, icon: Icons.home_work_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('العنوان'), controller: address, icon: Icons.place_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('المساحة (م²)'), controller: area, number: true, icon: Icons.square_foot_rounded, big: false),
          JphUi.input(isDark: isDark, label: kind == 'rental' ? tr('الإيجار الشهري (جنيه)') : tr('السعر (جنيه)'), controller: price, number: true, icon: Icons.payments_rounded, big: false),
          drop<String>(tr('التشطيب'), fin.isEmpty ? null : fin, {for (final e in _finishing.entries) e.key: tr(e.value)}, (v) => set(() => fin = v ?? '')),
          JphUi.input(isDark: isDark, label: tr('التفاصيل'), controller: desc, icon: Icons.notes_rounded, big: true),
          JphUi.input(isDark: isDark, label: tr('اسم المالك'), controller: ownerName, icon: Icons.person_rounded, big: false),
          JphUi.input(isDark: isDark, label: tr('موبايل المالك'), controller: ownerPhone, number: true, icon: Icons.phone_rounded, big: false),
          drop<String>(tr('مسجّل باسم'), by, {for (final e in _people) '${e['id']}': '${e['name']}'}, (v) => set(() => by = v)),
          if ((x['photos'] ?? 0) > 0) Text('${tr('هيتنقل معاه صور')}: ${x['photos']}', style: TextStyle(color: JphUi.sub(isDark))),
        ], () async {
      if (kind.isEmpty) {
        JphUi.toast(context, {'success': false, 'message': tr('اختار إعادة بيع ولا إيجار')});
        return false;
      }
      final r = await lpost('/integrations/listings/${Uri.encodeComponent('${x['externalId']}')}/import', {
        'kind': kind,
        'title': title.text.trim(), 'address': address.text.trim(),
        if (area.text.trim().isNotEmpty) 'area': num.tryParse(area.text.replaceAll(',', '').trim()),
        if (price.text.trim().isNotEmpty) 'price': num.tryParse(price.text.replaceAll(',', '').trim()),
        if (fin.isNotEmpty) 'finishing': fin,
        'description': desc.text.trim(), 'ownerName': ownerName.text.trim(), 'ownerPhone': ownerPhone.text.trim(),
        if (by != null) 'listedBy': by,
      }, ok: tr('اتستورد ✅'));
      if (mounted) {
        JphUi.toast(context, r['success'] == false
            ? r
            : {'success': true, 'message': '${r['duplicate'] == true ? tr('اتحدّث ✅') : tr('اتستورد ✅')}${(r['photos'] ?? 0) > 0 ? ' — ${tr('صور')}: ${r['photos']}' : ''}'});
      }
      return r['success'] != false;
    }, saveLabel: tr('استيراد'), saveIcon: Icons.download_rounded);
    if (ok) _load();
  }

  Widget _listingTile(Map<String, dynamic> x) {
    final d = lm(x['draft']);
    final imp = lm(x['imported']);
    final ag = lm(x['agent']);
    final emp = lm(ag['employee']);
    final kind = imp.isNotEmpty ? '${imp['kind']}' : '${x['kind']}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: JphUi.sub(isDark).withValues(alpha: 0.25)), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${d['title'] ?? x['code']}', style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
            Text([
              '${tr('كود')}: ${x['code']}',
              if ('${d['address'] ?? ''}'.isNotEmpty) '${d['address']}',
              if (d['area'] != null) '${d['area']} ${tr('م²')}',
              if (d['price'] != null) '${d['price']} ${tr('جنيه')}',
            ].join(' · '), style: TextStyle(color: JphUi.sub(isDark))),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: [
              pill(_kindAr(kind), kind == 'rental' ? Ar.info : (kind == 'resale' ? Ar.green : Ar.grey)),
              if (ag.isNotEmpty) pill(emp.isNotEmpty ? '${tr('السيلز')}: ${emp['name']}' : '${tr('حساب فاليو عقار')}: ${ag['name']?.toString().isNotEmpty == true ? ag['name'] : ag['id']}',
                  emp.isNotEmpty ? Ar.accent : Ar.grey),
              if (imp.isNotEmpty) pill(imp['status'] == 'withdrawn' ? tr('اتشال من العرض') : tr('متستورد'), imp['status'] == 'withdrawn' ? Ar.grey : Ar.green),
            ]),
          ]),
        ),
        if (imp.isEmpty || imp['status'] == 'available')
          filterTabBtn(isDark, imp.isEmpty ? tr('استيراد') : tr('تحديث'), Icons.download_rounded, () => _importListing(x), primary: imp.isEmpty),
      ]),
    );
  }

  /// asks for the code Value Aqar sent to an account; [send] answers with what the server said
  Future<bool> _askCode(String who, Future<Map<String, dynamic>> Function(String code) send) {
    final code = TextEditingController();
    return leadForm(context, isDark, tr('كود التأكيد'), (set) => [
          Text('${tr('وصل كود من 6 أرقام في إشعارات الحساب ده على فاليو عقار')}: $who', style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('الكود'), controller: code, icon: Icons.pin_rounded, number: true, big: false),
        ], () async {
      final r = await send(code.text.trim());
      if (mounted) JphUi.toast(context, r);
      return r['success'] != false;
    }, saveLabel: tr('تأكيد الربط'), saveIcon: Icons.link_rounded);
  }

  /// the company links its own Value Aqar account: its number, then the code that account received
  Future<void> _linkCompany() async {
    final phone = TextEditingController();
    var name = '';
    final sent = await leadForm(context, isDark, tr('ربط حساب الشركة'), (set) => [
          Text(tr('اكتب رقم الموبايل المسجل بيه حساب شركتك على فاليو عقار. هيوصل كود في إشعارات الحساب هناك عشان نتأكد إنه حسابك.'), style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('رقم حساب الشركة'), controller: phone, icon: Icons.phone_rounded, number: true, big: false),
        ], () async {
      final r = await lpost('/integrations/valueaqar/connect', {'phone': phone.text.trim()});
      if (r['success'] == false && mounted) JphUi.toast(context, r);
      name = '${r['company'] ?? ''}';
      return r['success'] != false;
    }, saveLabel: tr('ابعت الكود'), saveIcon: Icons.send_rounded);
    if (!sent || !mounted) return;
    if (await _askCode(name, (code) => lpost('/integrations/valueaqar/connect/confirm', {'phone': phone.text.trim(), 'code': code}, ok: tr('حساب الشركة اتربط ✅')))) _load();
  }

  Widget _salesPicker(String? value, ValueChanged<String?> onChanged, {bool none = false}) => DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: JphUi.field(isDark, tr('السيلز على فاليو نيفو')),
        items: [
          if (none) DropdownMenuItem<String>(value: '', child: Text(tr('— فك الربط —'))),
          for (final e in _people) DropdownMenuItem<String>(value: '${e['id']}', child: Text('${e['name']}', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      );

  /// a salesman with an account of his own on Value Aqar: linked once he gives the code sent to him
  Future<void> _linkOwnAccount() async {
    final phone = TextEditingController();
    String? emp;
    var name = '';
    final sent = await leadForm(context, isDark, tr('سيلز بحساب مستقل'), (set) => [
          Text(tr('هيوصل للسيلز كود على حسابه في فاليو عقار. لو موافق يديهولك، وبعدها إعلاناته وليدزها توصل للشركة باسمه.'), style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('رقم حساب السيلز على فاليو عقار'), controller: phone, icon: Icons.phone_rounded, number: true, big: false),
          _salesPicker(emp, (v) => set(() => emp = v)),
        ], () async {
      if (emp == null) {
        JphUi.toast(context, {'success': false, 'message': tr('اختار السيلز')});
        return false;
      }
      final r = await lpost('/integrations/valueaqar/people', {'phone': phone.text.trim()});
      if (r['success'] == false && mounted) JphUi.toast(context, r);
      name = '${r['name'] ?? ''}';
      return r['success'] != false;
    }, saveLabel: tr('ابعت الكود'), saveIcon: Icons.send_rounded);
    if (!sent || !mounted) return;
    if (await _askCode(name, (code) => lpost('/integrations/valueaqar/people/confirm',
        {'phone': phone.text.trim(), 'code': code, 'employeeId': emp}, ok: tr('السيلز اتربط ✅')))) _load();
  }

  Future<bool> _saveAgent(Map<String, dynamic> a, String? emp) async {
    final r = await lpost('/integrations/valueaqar/agents', {'externalId': a['externalId'], 'employeeId': (emp ?? '').isEmpty ? null : emp},
        method: 'put', ok: tr('اتحفظ ✅'));
    if (mounted) JphUi.toast(context, r);
    return r['success'] != false;
  }

  /// one of the team on Value Aqar ↔ one of our salespeople (his properties come in under his name)
  Future<void> _linkAgent(Map<String, dynamic> a) async {
    final had = lm(a['employee'])['id']?.toString();
    String? emp = had ?? lm(a['suggest'])['id']?.toString();
    if (emp != null && !_people.any((e) => '${e['id']}' == emp)) emp = null;
    final ok = await leadForm(context, isDark, '${tr('ربط')} ${a['name']}', (set) => [
          Text(tr('إعلاناته على فاليو عقار وليدزها هتبقى باسم السيلز اللي تختاره. كل سيلز له حساب واحد.'), style: TextStyle(color: JphUi.sub(isDark))),
          _salesPicker(emp, (v) => set(() => emp = v), none: had != null),
        ], () async => emp != null && await _saveAgent(a, emp));
    if (ok) _load();
  }

  List<Widget> _vaListings() {
    final all = ll(_d['listings']);
    final shown = all.where((x) => (x['imported'] != null) == (_lFilter == 'imported')).toList();
    return [
      Text(tr('كل عقار بكوده على فاليو عقار — لو استوردته تاني بيتحدّث نفس العقار.'), style: TextStyle(color: JphUi.sub(isDark))),
      const SizedBox(height: 6),
      filterTabRow([
        for (final (k, l) in [('new', tr('جديدة')), ('imported', tr('متستوردة'))])
          FilterTab(isDark: isDark, expand: true, selected: _lFilter == k,
              label: '$l (${all.where((x) => (x['imported'] != null) == (k == 'imported')).length})',
              onTap: () => setState(() => _lFilter = k)),
      ]),
      const SizedBox(height: 8),
      if (shown.isEmpty) Text(tr('مفيش'), style: TextStyle(color: JphUi.sub(isDark))),
      for (final x in shown) _listingTile(x),
    ];
  }

  Future<void> _decide(Map<String, dynamic> x, bool ok) async {
    final r = await lpost('/integrations/valueaqar/approvals/${x['id']}', {'ok': ok}, ok: ok ? tr('اتوافق — ظهر على فاليو عقار ✅') : tr('اترفض — فاليو عقار زي ما هو'));
    if (!mounted) return;
    JphUi.toast(context, r);
    _loadTeam();
  }

  static const _fieldAr = {'state': 'الحالة', 'price': 'السعر', 'area_m2': 'المساحة', 'floor': 'الدور', 'unit_type': 'النوع', 'unit_no': 'رقم الوحدة',
      'title': 'العنوان', 'description': 'الوصف', 'name': 'الاسم'};
  static const _stateAr = {'available': 'متاحة', 'reserved': 'محجوزة', 'sold': 'مباعة', 'rented': 'مؤجرة', 'withdrawn': 'تتشال من العرض', 'inactive': 'موقوفة', 'unavailable': 'موقوفة'};

  /// a change asked by a company: what it is there now → what it would be
  Widget _approval(Map<String, dynamic> x) {
    final before = lm(x['before']), wait = x['status'] == 'waiting';
    String show(String k, Object? v) => '${v ?? ''}'.isEmpty ? tr('مفيش') : k == 'state' ? tr(_stateAr['$v'] ?? '$v')
        : k == 'price' ? '$v'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',') : '$v';
    final changes = {if ('${x['state'] ?? ''}'.isNotEmpty) 'state': x['state'], ...lm(x['data'])};
    return pathTile(isDark, state: wait ? PathState.wait : null, [
      pathText(isDark, x['kind'] == 'new_unit' ? '${tr('وحدة جديدة في')} ${x['label']}' : '${x['label']}'),
      pathSub(isDark, [if ('${x['company'] ?? ''}'.isNotEmpty) '${x['company']}', _short(x['createdAt'] ?? x['created_at']),
        if (!wait) '${x['status'] == 'approved' ? tr('اتوافق عليه') : tr('اترفض')} · ${x['decided_by'] ?? ''}'].join(' · ')),
      const SizedBox(height: 4),
      for (final e in changes.entries)
        if (x['kind'] == 'new_unit' || show(e.key, before[e.key]) != show(e.key, e.value))
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(x['kind'] == 'new_unit' ? '${tr(_fieldAr[e.key] ?? e.key)}: ${show(e.key, e.value)}' : '${tr(_fieldAr[e.key] ?? e.key)}: ${tr('من')} ${show(e.key, before[e.key])} ${tr('إلى')} ${show(e.key, e.value)}',
                maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: JphUi.text(isDark))),
          ),
      if (wait) ...[
        const SizedBox(height: 8),
        Wrap(children: [
          filterTabBtn(isDark, tr('موافقة'), Icons.check_rounded, () => _decide(x, true), primary: true),
          filterTabBtn(isDark, tr('رفض'), Icons.close_rounded, () => _decide(x, false), color: Ar.red),
        ]),
      ],
    ]);
  }

  /// the accounts to show: the team as Value Aqar has it, else those its properties came from
  List<Map<String, dynamic>> get _agents => ll(_team?['people'] ?? _d['agents']);

  List<Widget> _vaAgents() {
    final agents = _agents, linked = lm(_d['valueaqar'])['company'] != null;
    return [
      if (_team?['success'] == false) pathFault(isDark, '${_team!['message']}', fix: tr('جرّب تاني'), icon: Icons.refresh_rounded, onFix: _loadTeam),
      if (!linked) pathFault(isDark, tr('اربط حساب الشركة الأول عشان فريقها يظهر هنا'), state: PathState.wait, fix: tr('ربط حساب الشركة'), icon: Icons.link_rounded, onFix: _linkCompany),
      if (linked && agents.isEmpty) Text(tr('مفيش حد في فريق الشركة على فاليو عقار لسه — ضيفهم هناك، أو اربط سيلز بحساب مستقل.'), style: TextStyle(color: JphUi.sub(isDark))),
      for (final a in agents)
        pathTile(isDark, state: lm(a['employee']).isEmpty ? PathState.wait : null, [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              pathText(isDark, '${(a['name'] ?? '').toString().isNotEmpty ? a['name'] : a['externalId']}'),
              pathSub(isDark, [
                lm(a['employee']).isEmpty ? tr('مش مربوط بسيلز') : '${tr('السيلز')}: ${lm(a['employee'])['name']}',
                a['kind'] == 'member' ? tr('عضو في الفريق') : tr('حساب مستقل'),
                '${tr('عقارات')}: ${a['properties'] ?? 0}',
              ].join(' · ')),
            ])),
            pathIcon(isDark, Icons.edit_rounded, tr('ربط حساب'), () => _linkAgent(a)),
          ]),
          if (lm(a['suggest']).isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: filterTabBtn(isDark, '${tr('نفس الرقم — اربطه بـ')} ${lm(a['suggest'])['name']}', Icons.link_rounded,
                  () async { if (await _saveAgent(a, '${lm(a['suggest'])['id']}')) _load(); }, primary: true),
            ),
          ],
        ]),
      if (linked) ...[
        const SizedBox(height: 10),
        Align(alignment: AlignmentDirectional.centerStart, child: filterTabBtn(isDark, tr('سيلز بحساب مستقل'), Icons.person_add_alt_1_rounded, _linkOwnAccount)),
      ],
    ];
  }

  // ------------------------------------------------------------------ Meta
  /// «اربط بحساب فيسبوك»: the official Facebook Login dialog opens in the browser; the server finishes the connection
  Future<void> _connectFacebook() async {
    final r = await lpost('/integrations/meta/oauth/start', {});
    if (!mounted) return;
    if (r['success'] == false) return JphUi.toast(context, r);
    if (r['configured'] != true) {
      final missing = ((r['missing'] as List?) ?? const []).join('، ');
      return JphUi.toast(context, {'success': false, 'message': '${tr('ربط فيسبوك مش متجهز على السيرفر — ناقص')}: $missing'});
    }
    await openUrl('${r['url']}');
    if (mounted) JphUi.toast(context, {'success': true, 'message': tr('كمّل في المتصفح، وبعدها ارجع هنا ودوس «حدّث الحالة»')});
  }

  /// one Facebook page (a page token) or all the pages of a user token: each kept with its own token, subscribed to leads
  Future<void> _addPage() async {
    final t = TextEditingController();
    final ok = await leadForm(context, isDark, tr('ربط صفحة فيسبوك'), (set) => [
          Text(tr('الصق توكن الصفحة (Page access token) أو توكن حسابك (User token) وهيتربط كل الصفحات اللي عليه. بيتحفظ عندنا ومش بيظهر تاني.'),
              style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('Access token'), controller: t, icon: Icons.key_rounded, big: false),
        ], () async {
      final r = await lpost('/integrations/meta/pages', {'accessToken': t.text.trim()}, ok: tr('اتربطت ✅'));
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  Future<void> _removePage(Map<String, dynamic> p) async {
    final r = await lpost('/integrations/meta/pages/${p['id']}/remove', {}, ok: tr('اتشالت'));
    if (mounted) JphUi.toast(context, r);
    _load();
  }

  Future<void> _syncNow() async {
    final r = await lpost('/integrations/meta/sync', {});
    if (!mounted) return;
    JphUi.toast(context, r['success'] == false ? r : {'success': true, 'message': '${tr('دخل')} ${r['added'] ?? 0} ${tr('ليد جديد من Meta')}'});
    _load();
  }

  /// a new Verify token: Meta's webhook settings must then get the new one — so only after the code e-mailed to you
  Future<void> _newVerifyToken() async {
    if ('${lm(_d['meta'])['verifyToken'] ?? ''}'.isEmpty) return _patch('meta', {'newVerifyToken': true});
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Verify token جديد؟')),
        content: Text(tr('القديم هيقف: لو حد عدّل إعدادات الـ Webhooks في تطبيقات Meta لازم يحط الجديد. هيوصلك كود على إيميلك للتأكيد.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('لأ'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('ابعت الكود'))),
        ],
      ),
    );
    if (sure != true) return;
    final r = await lpost('/integrations/meta/verify-token/code', {});
    if (!mounted) return;
    if (r['success'] == false) return JphUi.toast(context, r);
    final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => OtpPage(
          identifier: '',
          sentTo: '${r['sentTo'] ?? ''}',
          verify: (code) => lpost('/integrations/meta', {'newVerifyToken': true, 'code': code}, method: 'patch'),
          resend: () => lpost('/integrations/meta/verify-token/code', {}, ok: tr('اتبعت كود جديد ✅')),
        )));
    if (done == true && mounted) JphUi.toast(context, {'success': true, 'message': tr('اتعمل Verify token جديد ✅')});
    _load();
  }

  Future<void> _token() async {
    final t = TextEditingController();
    final ok = await leadForm(context, isDark, tr('توكن Meta'), (set) => [
          Text(tr('الصق هنا الـ Page / System User access token. بيتحفظ عندنا ومش بيظهر تاني.'), style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('Access token'), controller: t, icon: Icons.key_rounded, big: false),
        ], () async {
      final r = await lpost('/integrations/meta', {'accessToken': t.text.trim()}, method: 'patch', ok: tr('اتحفظ ✅'));
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  Future<void> _form(Map<String, dynamic> c) async {
    final f = TextEditingController(text: '${c['metaFormId'] ?? ''}');
    final ok = await leadForm(context, isDark, '${tr('فورم Meta للحملة')}: ${c['name']}', (set) => [
          Text(tr('رقم الـ Lead Form من Meta (Ads Manager ← Forms library). سيبه فاضي عشان تشيل الربط.'), style: TextStyle(color: JphUi.sub(isDark))),
          JphUi.input(isDark: isDark, label: tr('Form ID'), controller: f, number: true, icon: Icons.dynamic_form_rounded, big: false),
        ], () async {
      final r = await lpost('/integrations/meta/forms', {'campaignId': c['id'], 'formId': f.text.trim()}, method: 'patch', ok: tr('اتحفظ ✅'));
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  // ------------------------------------------------------------------ توزيع ليدز فاليو عقار
  List<Map<String, dynamic>> get _people => ll(_d['people']);

  Future<void> _editRoute({Map<String, dynamic>? rule, String target = 'default'}) async {
    final r = rule ?? const <String, dynamic>{};
    var t = '${r['target'] ?? target}';
    String? ext = r['externalId'] == null ? null : '${r['externalId']}';
    final projects = ll(_d['projects']).where((p) => p['status'] != 'deleted').toList();
    final props = ll(_d['properties']);
    final title = t == 'default' ? tr('التوزيع الافتراضي لفاليو عقار') : rule == null ? tr('قاعدة توزيع جديدة') : '${tr('توزيع')}: ${r['label']}';
    final ok = await editRoute(context, isDark, title, _people,
        mode: '${r['mode'] ?? 'online'}',
        selected: [for (final x in (r['assignees'] as List? ?? const [])) '$x'],
        header: rule != null || t == 'default'
            ? null
            : (set) => [
                  filterTabRow([
                    FilterTab(isDark: isDark, expand: true, icon: Icons.apartment_rounded, label: tr('مشروع'), selected: t == 'project',
                        onTap: () => set(() { t = 'project'; ext = null; })),
                    FilterTab(isDark: isDark, expand: true, icon: Icons.home_work_rounded, label: tr('عقار'), selected: t == 'property',
                        onTap: () => set(() { t = 'property'; ext = null; })),
                  ]),
                  refPicker(
                    context,
                    isDark,
                    t == 'project' ? tr('المشروع على فاليو عقار') : tr('العقار على فاليو عقار'),
                    t == 'project' ? Icons.apartment_rounded : Icons.home_work_rounded,
                    t == 'project'
                        ? [for (final p in projects) {'id': '${p['externalId']}', 'name': '${p['name'] ?? p['externalId']}'}]
                        : [for (final p in props) {'id': '${p['externalId']}', 'name': [p['name'], if ('${p['location'] ?? ''}'.isNotEmpty) p['location']].join(' · ')}],
                    ext,
                    (v) => set(() => ext = v),
                    allowNone: false,
                  ),
                  if ((t == 'project' ? projects : props).isEmpty)
                    Text(t == 'project' ? tr('لسه مفيش مشاريع واصلة من فاليو عقار') : tr('لسه مفيش عقارات واصلة من فاليو عقار'),
                        style: TextStyle(color: JphUi.sub(isDark))),
                ],
        save: (mode, ids) async {
          if (t != 'default' && (ext == null || ext!.isEmpty)) {
            JphUi.toast(context, {'success': false, 'message': tr('اختار المشروع / العقار')});
            return false;
          }
          final res = await lpost('/integrations/routes', {'target': t, 'externalId': t == 'default' ? '' : ext, 'mode': mode, 'assignees': ids},
              method: 'put', ok: tr('اتحفظ ✅'));
          if (mounted) JphUi.toast(context, res);
          return res['success'] != false;
        });
    if (ok) _load();
  }

  Future<void> _removeRoute(Map<String, dynamic> r) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('تشيل القاعدة دي؟')),
        content: Text('${r['label']} — ${tr('ليدزه هتمشي على التوزيع الافتراضي')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('لأ'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('أيوه'))),
        ],
      ),
    );
    if (sure != true) return;
    final res = await lpost('/integrations/routes/${r['id']}/remove', {}, ok: tr('اتشالت'));
    if (mounted) JphUi.toast(context, res);
    _load();
  }

  Widget _routeTile(Map<String, dynamic> r, {bool isDefault = false}) {
    final ids = [for (final x in (r['assignees'] as List? ?? const [])) '$x'];
    final t = '${r['target'] ?? 'default'}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        border: Border.all(color: (isDefault ? Ar.accent : JphUi.sub(isDark)).withValues(alpha: isDefault ? 0.6 : 0.25)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        leading: Icon(isDefault ? Icons.alt_route_rounded : t == 'project' ? Icons.apartment_rounded : Icons.home_work_rounded, color: Ar.accent),
        title: Text(isDefault ? tr('التوزيع الافتراضي (أي استفسار ملوش قاعدة)') : '${t == 'project' ? tr('مشروع') : tr('عقار')}: ${r['label']}',
            style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
        subtitle: Text(r.isEmpty ? tr('مش متحدد — الليدز تنزل من غير سيلز والمدير يتنبّه') : routeSummary('${r['mode']}', ids, _people)),
        trailing: isDefault || r.isEmpty
            ? const Icon(Icons.edit_rounded, size: 18)
            : IconButton(tooltip: tr('شيل'), icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _removeRoute(r)),
        onTap: () => _editRoute(rule: r.isEmpty ? null : r, target: t),
      ),
    );
  }

  List<Widget> _routes() {
    final rs = ll(_d['routes']);
    final def = rs.firstWhere((r) => r['target'] == 'default', orElse: () => <String, dynamic>{});
    final rest = rs.where((r) => r['target'] != 'default').toList();
    return [
      Text(tr('حدد لكل مشروع أو عقار السيلز اللي يستقبل ليدزه: سيلز واحد، أو بالدور على المتصلين، أو بالدور على الكل. أي استفسار ملوش قاعدة بيمشي على التوزيع الافتراضي.'),
          style: TextStyle(color: JphUi.sub(isDark))),
      const SizedBox(height: 8),
      _routeTile(def, isDefault: true),
      for (final r in rest) _routeTile(r),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: filterTabBtn(isDark, tr('قاعدة لمشروع / عقار'), Icons.add_rounded, () => _editRoute(target: 'project')),
      ),
    ];
  }

  Future<void> _campaignRoute(Map<String, dynamic> c) async {
    final ok = await editRoute(context, isDark, '${tr('توزيع ليدز الحملة')}: ${c['name']}', _people,
        mode: '${c['mode'] ?? 'turn'}',
        selected: [for (final x in (c['assignees'] as List? ?? const [])) '$x'],
        save: (mode, ids) async {
          final res = await lpost('/integrations/campaigns/${c['id']}', {'mode': mode, 'assignees': ids}, method: 'patch', ok: tr('اتحفظ ✅'));
          if (mounted) JphUi.toast(context, res);
          return res['success'] != false;
        });
    if (ok) _load();
  }

  // ------------------------------------------------------------------ Meta campaigns → our campaigns
  List<Map<String, dynamic>> _metaList = [];
  String? _metaErr;
  Map<String, Map<String, dynamic>> _health = {};

  /// Meta's campaign state in words (effective_status)
  String _stateLabel(String s) => switch (s.toUpperCase()) {
        'ACTIVE' => tr('شغالة'),
        'PAUSED' || 'CAMPAIGN_PAUSED' || 'ADSET_PAUSED' => tr('متوقفة'),
        'ARCHIVED' => tr('متأرشفة'),
        'DELETED' => tr('ممسوحة'),
        'IN_PROCESS' || 'PENDING_REVIEW' => tr('بتتراجع'),
        'WITH_ISSUES' || 'DISAPPROVED' => tr('فيها مشكلة'),
        '' => '',
        _ => s,
      };

  /// one linked Meta campaign's live state under its campaign: read and how many leads it brought, or Meta's refusal
  Widget _healthLine(String id) {
    final h = _health[id];
    if (h == null) return const SizedBox.shrink();
    final name = '${h['name'] ?? ''}'.isNotEmpty ? '${h['name']}' : _metaName(id);
    final leads = (h['leads'] as num? ?? 0).toInt();
    final good = h['ok'] == true;
    final unknown = h['ok'] == null;
    final color = good ? Ar.green : unknown ? Ar.amber : Ar.red;
    final state = _stateLabel('${h['status'] ?? ''}');
    final text = good
        ? '$name${state.isEmpty ? '' : ' ($state)'} — ${tr('متوصلة')}، ${leads == 0 ? tr('لسه مجاش منها ليدز') : '${tr('جابت')} $leads ${tr('ليد')}'}'
        : '$name — ${tr('مش قادرين نقرا الحملة دي')}: ${h['error'] ?? ''}${leads > 0 ? ' (${tr('جابت قبل كده')} $leads ${tr('ليد')})' : ''}';
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 40, bottom: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(good ? Icons.check_circle_rounded : Icons.error_rounded, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: good ? JphUi.text(isDark) : color))),
      ]),
    );
  }

  /// the running Meta campaigns that feed none of ours (their leads would not come in) — shown right after connecting
  List<Widget> _unlinkedRunning() {
    final linked = {for (final c in ll(_d['campaigns'])) for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'};
    final rows = _metaList.where((m) => '${m['status']}'.toUpperCase() == 'ACTIVE' && !linked.contains('${m['id']}')).toList();
    if (rows.isEmpty) return const [];
    return [
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Ar.amber.withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${tr('فيه')} ${rows.length} ${tr('حملة شغالة على فيسبوك مش مربوطة بحملة من حملاتنا — ليدزها مش هتدخل:')}',
              style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
          for (final m in rows)
            Text('• ${'${m['name']}'.isEmpty ? m['id'] : m['name']}${'${m['account'] ?? ''}'.isEmpty ? '' : ' · ${m['account']}'}',
                style: TextStyle(color: JphUi.sub(isDark))),
          const SizedBox(height: 4),
          Text(_d['partner'] == true ? tr('اربطها من زرار «حملات Meta» (أيقونة فيسبوك) جنب الحملة بتاعتها تحت.') : tr('اربطها من «⋮» جنب الحملة بتاعتها ← «حملات Meta».'), style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
        ]),
      ),
    ];
  }

  String _metaName(String id) {
    for (final m in [..._metaList, ...ll(_d['metaSeen'])]) {
      if ('${m['id']}' == id && '${m['name'] ?? ''}'.isNotEmpty) return '${m['name']}';
    }
    return id;
  }

  /// Meta campaigns leads came from that are linked to none of ours (their leads were not added)
  List<Widget> _unlinkedSeen() {
    final linked = {for (final c in ll(_d['campaigns'])) for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'};
    final rows = ll(_d['metaSeen']).where((m) => !linked.contains('${m['id']}') && (m['skipped'] as num? ?? 0) > 0).toList();
    if (rows.isEmpty) return const [];
    return [
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Ar.amber.withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('حملات Meta وصل منها ليدز ومش مربوطة (الليدز دي مدخلتش):'), style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
          for (final m in rows)
            Text('• ${'${m['name']}'.isEmpty ? m['id'] : m['name']} (${m['id']}) — ${m['skipped']} ${tr('ليد')}', style: TextStyle(color: JphUi.sub(isDark))),
        ]),
      ),
    ];
  }

  /// a marketing company adds a campaign (linked to itself by the server) or edits one it added: name, the EXISTING
  /// project and channel it runs on, the Meta ad account and Value page(s) it advertises from (only ones the company
  /// selected in «إعلانات Meta»), and on / off. The Meta campaign itself is linked from «إعلانات Meta».
  Future<void> _partnerCampaign([Map<String, dynamic>? row]) async {
    final opt = await lget('/partner/campaigns/options');
    // the full campaign (project, channel, Meta account / pages) — the list above carries only its name and state
    final full = row == null ? null : ll((await lget('/partner/campaigns'))['campaigns']).where((x) => '${x['id']}' == '${row['id']}').firstOrNull;
    if (!mounted) return;
    if (opt['success'] == false) return JphUi.toast(context, opt);
    if (row != null && full == null) return JphUi.toast(context, {'success': false, 'message': tr('الحملة مش موجودة')});
    final c = full;
    final projects = ll(opt['projects']), channels = ll(opt['channels']), accounts = ll(opt['adAccounts']), pages = ll(opt['pages']);
    final name = TextEditingController(text: c == null ? '' : '${c['name']}');
    // a new campaign starts on; an existing one keeps its own state unless the switch is changed here
    final wasActive = c == null ? true : c['active'] != false;
    var active = wasActive;
    String? project = c?['projectId'] as String?, channel = c?['channelId'] as String?, account = c?['metaAdAccountId'] as String?;
    if (project != null && !projects.any((p) => '${p['id']}' == project)) project = null;
    if (channel != null && !channels.any((p) => '${p['id']}' == channel)) channel = null;
    if (account != null && !accounts.any((p) => '${p['id']}' == account)) account = null;
    final chosenPages = <String>{for (final p in (c?['metaPageIds'] as List? ?? const [])) if (pages.any((x) => '${x['id']}' == '$p')) '$p'};
    final ok = await leadForm(context, isDark, c == null ? tr('حملة جديدة') : '${tr('تعديل الحملة')} ${c['name']}', (set) => [
          TextField(controller: name, decoration: InputDecoration(labelText: tr('اسم الحملة'))),
          DropdownButtonFormField<String?>(
            value: project,
            decoration: JphUi.field(isDark, tr('المشروع')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(tr('من غير مشروع'))),
              for (final p in projects) DropdownMenuItem<String?>(value: '${p['id']}', child: Text('${p['name']}')),
            ],
            onChanged: (v) => set(() => project = v),
          ),
          DropdownButtonFormField<String?>(
            value: channel,
            decoration: JphUi.field(isDark, tr('القناة')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(c == null ? tr('فيسبوك (الافتراضي)') : tr('من غير قناة'))),
              for (final p in channels) DropdownMenuItem<String?>(value: '${p['id']}', child: Text('${p['name']}')),
            ],
            onChanged: (v) => set(() => channel = v),
          ),
          if (opt['metaInstalled'] == true) ...[
            DropdownButtonFormField<String?>(
              value: account,
              decoration: JphUi.field(isDark, tr('حساب إعلانات Meta')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('مش محدد'))),
                for (final a in accounts) DropdownMenuItem<String?>(value: '${a['id']}', child: Text('${a['name'] ?? ''} · act_${a['id']}')),
              ],
              onChanged: (v) => set(() => account = v),
            ),
            if (pages.isNotEmpty) Text(tr('صفحات Value اللي بتعلن عليها'), style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
            for (final p in pages)
              CheckboxListTile(
                dense: true,
                value: chosenPages.contains('${p['id']}'),
                onChanged: (v) => set(() => v == true ? chosenPages.add('${p['id']}') : chosenPages.remove('${p['id']}')),
                title: Text('${p['name'] ?? p['id']}'),
              ),
            if (accounts.isEmpty || pages.isEmpty)
              Text(tr('حساب الإعلانات وصفحات Value بيتختاروا الأول من «إعلانات Meta» في صفحة الشركة'), style: TextStyle(fontSize: 12, color: JphUi.sub(isDark))),
          ],
          if (c != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: active,
              onChanged: (v) => set(() => active = v),
              title: Text(tr('شغالة')),
              subtitle: Text(tr('لو وقفتها مش هتستقبل ليدز جديدة')),
            ),
          Text(tr('الحملة بتتربط بشركتك تلقائي، والإدارة بتختار السيلز اللي بيستقبلوا ليدزها. حملة Meta نفسها بتتربط من «إعلانات Meta».'),
              style: TextStyle(color: JphUi.sub(isDark))),
        ], () async {
      final body = <String, dynamic>{
        'name': name.text.trim(),
        if (c != null && active != wasActive) 'active': active,
        if (c == null || project != c['projectId']) 'projectId': project,
        if (channel != null || (c != null && c['channelId'] != null)) 'channelId': channel,
        if (opt['metaInstalled'] == true) ...{'metaAdAccountId': account, 'metaPageIds': chosenPages.toList()},
      };
      final r = c == null
          ? await lpost('/partner/campaigns', body, ok: tr('اتضافت الحملة ✅'))
          : await lpost('/partner/campaigns/${c['id']}', body, method: 'patch', ok: tr('اتحفظ ✅'));
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  Future<void> _metaLink(Map<String, dynamic> c) async {
    // a marketing company links ITS Meta campaigns from «إعلانات Meta» (its own Meta connection, checked server-side);
    // typing a Meta campaign id here is the office's tool only — the server refuses a company's unheld id anyway
    if (_d['partner'] == true) {
      final ids = [for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'];
      final open = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${tr('حملات Meta لـ')} ${c['name']}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ids.isEmpty ? tr('مش مربوطة بحملات Meta لسه.') : ids.map(_metaName).join('\n')),
            const SizedBox(height: 10),
            Text(tr('الربط بيتعمل من «إعلانات Meta»: بتختار حساب الإعلانات بتاع شركتك، وتربط حملة Ads Manager بالحملة دي.'),
                style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إغلاق'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('افتح إعلانات Meta'))),
          ],
        ),
      );
      if (open == true && mounted) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const MetaAdsPage()));
        _load();
      }
      return;
    }
    if (_metaList.isEmpty && _metaErr == null) {
      final r = await lget('/integrations/meta/campaigns');
      _metaList = ll(r['campaigns']);
      _metaErr = '${r['error'] ?? ''}'.isEmpty ? null : '${r['error']}';
    }
    if (!mounted) return;
    final chosen = {for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'};
    final options = <String, String>{};
    final states = <String, String>{};
    // the list comes running-first from the server; the campaigns only seen in leads come after it
    for (final m in [..._metaList, ...ll(_d['metaSeen'])]) {
      final id = '${m['id']}';
      options.putIfAbsent(id, () => '${m['name'] ?? ''}'.isEmpty ? id : '${m['name']}${m['account'] != null ? ' · ${m['account']}' : ''}');
      if (m['status'] != null) states.putIfAbsent(id, () => '${m['status']}');
    }
    for (final id in chosen) {
      options.putIfAbsent(id, () => id);
    }
    final manual = TextEditingController();
    // 133: the ads (Ad ID) whose WhatsApp messages come to this campaign — for an ad account Meta won't answer about
    final adIds = TextEditingController(text: [for (final m in (c['metaAdIds'] as List? ?? const [])) '$m'].join('\n'));
    final ok = await leadForm(context, isDark, '${tr('حملات Meta لـ')} ${c['name']}', (set) => [
          Text(tr('اختار حملات Meta اللي ليدزها تنزل على الحملة دي. حملة Meta بتتربط بحملة واحدة بس من حملاتنا.'),
              style: TextStyle(color: JphUi.sub(isDark))),
          if (_metaErr != null)
            Text('${tr('مقدرناش نجيب الحملات من Meta')}: $_metaErr — ${tr('تقدر تكتب رقم الحملة بإيدك')}',
                style: const TextStyle(fontSize: 12.5, color: Ar.red)),
          for (final e in options.entries)
            CheckboxListTile(
              dense: true,
              value: chosen.contains(e.key),
              onChanged: (v) => set(() => v == true ? chosen.add(e.key) : chosen.remove(e.key)),
              title: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text.rich(TextSpan(children: [
                if (_stateLabel(states[e.key] ?? '').isNotEmpty)
                  TextSpan(
                      text: '${_stateLabel(states[e.key]!)}  ',
                      style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: (states[e.key] ?? '').toUpperCase() == 'ACTIVE' ? Ar.green : JphUi.sub(isDark))),
                TextSpan(text: e.key),
              ])),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          Row(children: [
            Expanded(child: JphUi.input(isDark: isDark, label: tr('رقم حملة Meta (Campaign ID)'), controller: manual, number: true, icon: Icons.tag_rounded, big: false)),
            IconButton(
              icon: const Icon(Icons.add_circle_rounded),
              onPressed: () {
                final id = manual.text.replaceAll(RegExp(r'\D'), '');
                if (id.length < 3) return;
                set(() {
                  options.putIfAbsent(id, () => id);
                  chosen.add(id);
                  manual.clear();
                });
              },
            ),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: adIds,
            minLines: 2,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            decoration: JphUi.field(isDark, tr('أرقام إعلانات واتساب (Ad ID)'), multiline: true),
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: JphUi.text(isDark)),
          ),
          Text(tr('اكتب رقم في كل سطر.'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
          Text(tr('العميل اللي يبعت واتساب من إعلان من دول ينزل على الحملة دي، حتى لو حساب الإعلانات مش متشارك معانا. الإعلان بيتربط بحملة واحدة بس.'),
              style: TextStyle(fontSize: 12, color: JphUi.sub(isDark))),
        ], () async {
      final r = await lpost('/leads/campaigns/${c['id']}/partner', {
        'metaCampaignIds': chosen.toList(),
        'metaAdIds': adIds.text.split(RegExp(r'[^0-9]+')).where((x) => x.length >= 3).toSet().toList(),
      }, method: 'patch', ok: tr('اتحفظ ✅'));
      if (r['success'] == true) _health = {};
      if (mounted) JphUi.toast(context, r);
      return r['success'] == true;
    });
    if (ok) _load();
  }

  // ------------------------------------------------------------------ خط سير الليد (the office's view)
  VoidCallback _toggle(String k) => () => setState(() => _open = _open == k ? null : k);
  VoidCallback get _toggleAdvanced => () => setState(() => _advanced = !_advanced);
  List<String> _idsOf(Map<String, dynamic> x) => [for (final e in (x['assignees'] as List? ?? const [])) '$e'];

  /// «23:58» today, else «26/12 23:58»
  String _short(Object? iso) {
    final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (t == null) return tr('لسه');
    final n = DateTime.now();
    final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return t.year == n.year && t.month == n.month && t.day == n.day ? hm : '${t.day}/${t.month} $hm';
  }

  /// what is wrong with the Facebook connection itself (each once, in words); empty: it works
  List<String> _fbFaults(List<Map<String, dynamic>> campaigns) {
    if (_oauth.isEmpty) return const [];
    List<Object?> l(String k) => ((_oauth[k] as List?) ?? const []).cast<Object?>();
    // a refusal about one linked campaign is shown on that campaign, not here again
    final linked = [for (final c in campaigns) for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'];
    bool own(String e) => e.isNotEmpty && !linked.any((id) => _health[id]?['ok'] == false && e.contains(id));
    final err = '${_oauth['lastError'] ?? ''}', err2 = '${lm(_d['meta'])['lastError'] ?? ''}';
    return [
      if (_oauth['configured'] != true) '${tr('الربط الرسمي مش متجهز على السيرفر — ناقص')}: ${l('missing').join('، ')}',
      if (_oauth['state'] == 'authorization_pending') tr('مستني تكمّل الربط على فيسبوك'),
      if (_oauth['tokenValid'] == false) tr('الربط انتهى أو اتلغى من فيسبوك — اعمل إعادة ربط'),
      if (l('missingRequired').isNotEmpty) '${tr('صلاحيات مطلوبة ناقصة — اعمل إعادة ربط واسمح بيها')}: ${l('missingRequired').join('، ')}',
      if (lm(_oauth['insights'])['available'] == false) tr('أرقام الإعلانات (الصرف والتكلفة) مش متاحة: صلاحية ads_read ما اتسمحتش — الليدز شغالة عادي؛ اعمل إعادة ربط واسمح بيها'),
      if (own(err)) err,
      if (own(err2) && err2 != err) err2,
    ];
  }

  Widget _fbPath() {
    final meta = lm(_d['meta']);
    final pages = ll(_d['metaPages']), campaigns = ll(_d['campaigns']);
    final connected = _oauth['connected'] == true, hasToken = meta['hasToken'] == true, on = meta['active'] == true;
    final faults = _fbFaults(campaigns);
    final badPages = pages.where((p) => p['subscribed'] != true || '${p['lastError'] ?? ''}'.isNotEmpty).toList();
    return ConnectionPath(
      isDark: isDark,
      steps: [
        PathStep(
          icon: Icons.facebook_rounded,
          state: !on ? PathState.off : !connected && !hasToken ? PathState.bad : faults.isNotEmpty ? PathState.wait : PathState.ok,
          title: tr('حساب فيسبوك'),
          sub: '${!on ? tr('موقوف') : connected || hasToken ? tr('متربط') : tr('مش متربط')} · ${tr('آخر سحب')} ${_short(_oauth['lastSyncAt'])}',
          actions: [pathIcon(isDark, Icons.refresh_rounded, tr('حدّث الحالة'), _load)],
          children: [
            for (final f in faults) pathFault(isDark, f, state: PathState.wait),
            if ((!connected && !hasToken || faults.isNotEmpty) && _oauth['configured'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Align(alignment: AlignmentDirectional.centerStart, child: FilterTab(isDark: isDark, icon: Icons.facebook_rounded,
                    label: connected ? tr('إعادة الربط بفيسبوك') : tr('اربط بحساب فيسبوك'), onTap: _connectFacebook)),
              ),
          ],
        ),
        PathStep(
          icon: Icons.flag_rounded,
          state: pages.isEmpty || badPages.isNotEmpty ? PathState.bad : PathState.ok,
          title: pages.isEmpty ? tr('لسه مفيش صفحات') : '${tr('صفحات فيسبوك المربوطة')}: ${pages.length}',
          sub: pages.isEmpty ? '' : badPages.isEmpty ? tr('الليدز بتوصل منهم كلهم') : '${tr('فيها مشكلة')}: ${badPages.length}',
          children: [if (pages.isNotEmpty) _pageSquares(pages)],
        ),
        if (campaigns.isEmpty) PathStep(icon: Icons.ads_click_rounded, state: PathState.off, title: tr('لسه مفيش حملات')),
        for (final c in campaigns) _fbCampaign(c),
      ],
      actionLabel: tr('اسحب الليدز دلوقتي'),
      actionIcon: Icons.download_rounded,
      onAction: _syncNow,
      advancedOpen: _advanced,
      onAdvanced: _toggleAdvanced,
      advanced: [
        _status({...meta, 'lastError': null}),
        const SizedBox(height: 8),
        _line(tr('Callback URL'), '$kApiBaseUrl/public/hooks/meta', copy: true, mono: true),
        _line(tr('Verify token'), '${meta['verifyToken'] ?? ''}', copy: true, mono: true),
        _line(tr('Access token'), hasToken ? tr('متحفظ ✅') : tr('لسه متحطش')),
        const SizedBox(height: 6),
        Wrap(children: [
          filterTabBtn(isDark, connected ? tr('إعادة الربط بفيسبوك') : tr('اربط بحساب فيسبوك'), Icons.facebook_rounded, _oauth['configured'] == true ? _connectFacebook : null),
          filterTabBtn(isDark, tr('Meta للشركات'), Icons.groups_rounded,
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MetaAgenciesOfficePage()))),
          filterTabBtn(isDark, tr('ربط بتوكن (متقدم)'), Icons.add_link_rounded, _addPage),
          filterTabBtn(isDark, hasToken ? tr('غيّر التوكن') : tr('حط التوكن'), Icons.key_rounded, _token),
          filterTabBtn(isDark, tr('Verify token جديد'), Icons.refresh_rounded, _newVerifyToken),
          filterTabBtn(isDark, on ? tr('إيقاف') : tr('تشغيل'), Icons.power_settings_new_rounded, () => _patch('meta', {'active': !on}), color: on ? Ar.red : null),
        ]),
      ],
    );
  }

  static String _pageName(Map<String, dynamic> p) => '${p['name'] ?? ''}'.isEmpty ? '${p['id']}' : '${p['name']}';
  static bool _pageOk(Map<String, dynamic> p) => p['subscribed'] == true && '${p['lastError'] ?? ''}'.isEmpty;

  /// each Facebook page in its own square (owner 2026-12-27): three a row, green or red; a tap opens the page
  Widget _pageSquares(List<Map<String, dynamic>> pages) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: LayoutBuilder(builder: (_, box) {
          final w = (box.maxWidth - 16) / 3;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in pages)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _pageSheet(p),
                child: Container(
                  width: w,
                  height: 132,
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                  decoration: _pageOk(p)
                      ? Glass.tile(isDark)
                      : BoxDecoration(
                          color: pathColor(isDark, PathState.bad).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: pathColor(isDark, PathState.bad).withValues(alpha: 0.6))),
                  child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Icon(Icons.facebook_rounded, size: 28, color: isDark ? const Color(0xFF7FB4E8) : const Color(0xFF1877F2)),
                    Expanded(child: Center(child: Text(_pageName(p), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, height: 1.35, color: JphUi.text(isDark))))),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: pathText(isDark, _pageOk(p) ? tr('شغالة') : tr('فيها مشكلة'), size: 12.5,
                          color: pathColor(isDark, _pageOk(p) ? PathState.ok : PathState.bad)),
                    ),
                  ]),
                ),
              ),
          ]);
        }),
      );

  /// one page: its state, and taking it off (said plainly before it is done)
  Future<void> _pageSheet(Map<String, dynamic> p) async {
    final ok = _pageOk(p), err = '${p['lastError'] ?? ''}';
    await leadForm(context, isDark, _pageName(p), (set) => [
          pathTile(isDark, state: ok ? PathState.ok : PathState.bad, [
            pathText(isDark, ok ? tr('شغالة — الليدز بتوصل منها') : p['subscribed'] == true ? tr('فيها مشكلة') : tr('مش مشترك'),
                color: pathColor(isDark, ok ? PathState.ok : PathState.bad)),
            if (err.isNotEmpty) pathSub(isDark, err),
          ]),
          _line(tr('رقم الصفحة'), '${p['id']}', copy: true),
          pathSub(isDark, tr('لو شيلتها ليدزها مش هتدخل عندنا لحد ما تتربط تاني. الليدز القديمة بتفضل زي ما هي.')),
        ], () async {
      await _removePage(p);
      return true;
    }, saveLabel: tr('شيل الصفحة'), saveIcon: Icons.link_off_rounded, saveColor: const Color(0xFFB3261E));
  }

  PathStep _fbCampaign(Map<String, dynamic> c) {
    final ids = [for (final m in (c['metaCampaignIds'] as List? ?? const [])) '$m'];
    final broken = ids.where((id) => _health[id]?['ok'] == false).toList();
    final unlinked = ids.isEmpty && c['metaFormId'] == null && (c['metaAdIds'] as List? ?? const []).isEmpty;
    final who = _idsOf(c);
    final leads = ids.fold<int>(0, (t, id) => t + ((_health[id]?['leads'] as num?) ?? 0).toInt());
    final state = broken.isNotEmpty || unlinked ? PathState.bad : who.isEmpty ? PathState.wait : PathState.ok;
    return PathStep(
      icon: Icons.ads_click_rounded,
      state: state,
      title: '${c['name']}',
      sub: unlinked ? '' : leads == 0 ? tr('لسه مجاش منها ليدز') : '${tr('جابت')} $leads ${tr('ليد')}',
      actions: [
        PopupMenuButton<String>(
          tooltip: tr('خيارات الحملة'),
          icon: Icon(Icons.more_vert_rounded, color: JphUi.sub(isDark)),
          onSelected: (v) => v == 'meta' ? _metaLink(c) : _form(c),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'meta', child: Text(tr('حملات Meta'))),
            PopupMenuItem(value: 'form', child: Text(tr('فورم Meta'))),
          ],
        ),
      ],
      children: [
        if (broken.isNotEmpty)
          pathFault(isDark, '${tr('مش قادرين نقرا الحملة دي من Meta — راجع رقمها أو صلاحية الحساب عليها')} (${broken.join('، ')})',
              fix: tr('صحّح الرقم'), onFix: () => _metaLink(c)),
        if (unlinked) pathFault(isDark, tr('مش مربوطة بحملة على Meta — ليدزها مش هتدخل'), fix: tr('اربطها'), icon: Icons.add_link_rounded, onFix: () => _metaLink(c)),
        _receivers('${c['mode']}', who, () => _campaignRoute(c)),
      ],
    );
  }

  /// who gets the leads, and the pencil that changes it
  Widget _receivers(String mode, List<String> ids, VoidCallback edit) => pathTile(isDark, state: ids.isEmpty ? PathState.wait : null, [
        Row(children: [
          Icon(Icons.groups_rounded, size: 22, color: ids.isEmpty ? pathColor(isDark, PathState.wait) : JphUi.sub(isDark)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (ids.isNotEmpty) pathText(isDark, '${tr('السيلز اللي بيستقبلوا')}: ${ids.length}'),
            pathSub(isDark, routeSummary(mode, ids, _people)),
          ])),
          pathIcon(isDark, Icons.edit_rounded, tr('التوزيع على السيلز'), edit),
        ]),
      ]);

  Widget _vaPath() {
    final va = lm(_d['valueaqar']);
    final on = va['active'] == true, hasKey = va['hasKey'] == true, err = '${va['lastError'] ?? ''}';
    final projects = ll(_d['projects']), listings = ll(_d['listings']), agents = _agents;
    final company = '${va['company'] ?? ''}';
    final asks = ll(_approvals['items']), waiting = asks.where((x) => x['status'] == 'waiting').length;
    int n(String s) => projects.where((p) => p['status'] == s).length;
    final fresh = listings.where((x) => x['imported'] == null).length;
    final loose = agents.where((a) => lm(a['employee']).isEmpty).toList();
    final def = ll(_d['routes']).where((x) => x['target'] == 'default').firstOrNull ?? <String, dynamic>{};
    final rules = ll(_d['routes']).where((x) => x['target'] != 'default').length;
    return ConnectionPath(
      isDark: isDark,
      steps: [
        PathStep(
          icon: Icons.apartment_rounded,
          state: err.isNotEmpty ? PathState.bad : !hasKey ? PathState.wait : on ? PathState.ok : PathState.off,
          title: company.isEmpty ? tr('حساب الشركة على فاليو عقار') : company,
          sub: '${!hasKey ? tr('مش متربط') : on ? tr('متربط') : tr('موقوف')} · ${tr('آخر استلام')} ${_short(va['lastAt'])}',
          actions: [pathIcon(isDark, Icons.refresh_rounded, tr('حدّث الحالة'), _load)],
          children: [
            if (va['company'] == null)
              pathFault(isDark, hasKey ? tr('الربط شغال بالطريقة القديمة — اربط حساب الشركة عشان تقدر تربط فريقها') : tr('اربط حساب شركتك عشان عقاراتها وليدزها توصل هنا'),
                  state: PathState.wait, fix: tr('ربط حساب الشركة'), icon: Icons.link_rounded, onFix: _linkCompany),
            if (err.isNotEmpty) pathFault(isDark, err),
          ],
        ),
        if (_approvals['admin'] == true) PathStep(
          icon: Icons.fact_check_rounded,
          state: waiting > 0 ? PathState.wait : PathState.ok,
          title: waiting > 0 ? '${tr('تعديلات مستنية موافقتك')}: $waiting' : tr('الموافقات'),
          sub: waiting > 0 ? tr('مش هتظهر على فاليو عقار غير لما توافق') : tr('مفيش حاجة مستنية'),
          open: _open == 'approvals',
          onToggle: _toggle('approvals'),
          children: _open == 'approvals'
              ? [const SizedBox(height: 8), if (asks.isEmpty) Text(tr('مفيش'), style: TextStyle(color: JphUi.sub(isDark))), for (final x in asks) _approval(x)]
              : const [],
        ),
        PathStep(
          icon: Icons.location_city_rounded,
          state: n('new') > 0 ? PathState.wait : PathState.ok,
          title: '${tr('المشاريع')}: ${n('adopted')} ${tr('معتمدة')}',
          sub: n('new') > 0 ? '${n('new')} ${tr('مستنية قرارك')}' : tr('مفيش حاجة مستنية'),
          open: _open == 'projects',
          onToggle: _toggle('projects'),
          children: _open == 'projects' ? [const SizedBox(height: 8), ..._vaProjects()] : const [],
        ),
        if (_d['vaImport'] == true) PathStep(
          icon: Icons.home_work_rounded,
          state: fresh > 0 ? PathState.wait : PathState.ok,
          title: fresh > 0 ? '${tr('عقارات جديدة مستنية الاستيراد')}: $fresh' : tr('كل العقارات متستوردة'),
          sub: '${listings.length - fresh} ${tr('متستوردة')} · ${tr('إعادة بيع وإيجار')}',
          open: _open == 'listings',
          onToggle: _toggle('listings'),
          children: _open == 'listings' ? [const SizedBox(height: 8), ..._vaListings()] : const [],
        ),
        if (_d['vaImport'] == true) PathStep(
          icon: Icons.badge_rounded,
          state: loose.isNotEmpty ? PathState.wait : PathState.ok,
          title: '${tr('فريق السيلز')}: ${agents.length - loose.length} ${tr('مربوط من')} ${agents.length}',
          sub: loose.isEmpty ? tr('كلهم مربوطين بسيلز') : '${tr('مش مربوط بسيلز')}: ${[for (final a in loose) '${a['name'] ?? a['externalId']}'].join('، ')}',
          open: _open == 'agents',
          onToggle: _toggle('agents'),
          children: _open == 'agents' ? [const SizedBox(height: 8), ..._vaAgents()] : const [],
        ),
        PathStep(
          icon: Icons.alt_route_rounded,
          state: _idsOf(def).isEmpty ? PathState.wait : PathState.ok,
          title: tr('توزيع الليدز'),
          sub: rules == 0 ? tr('كل الاستفسارات بنفس التوزيع') : '${tr('قواعد لمشاريع / عقارات')}: $rules',
          open: _open == 'routes',
          onToggle: _toggle('routes'),
          children: _open == 'routes'
              ? [const SizedBox(height: 8), ..._routes()]
              : [_receivers('${def['mode']}', _idsOf(def), () => _editRoute(rule: def.isEmpty ? null : def, target: 'default'))],
        ),
      ],
      actionLabel: _syncing ? tr('جاري المزامنة…') : tr('مزامنة دلوقتي'),
      actionIcon: Icons.sync_rounded,
      onAction: hasKey && !_syncing ? _resync : null,
      advancedOpen: _advanced,
      onAdvanced: _toggleAdvanced,
      advanced: [
        _line(tr('رابط الـ Webhook'), '$kApiBaseUrl/public/hooks/valueaqar', copy: true, mono: true),
        _line(tr('الهيدر'), 'x-value-key', copy: true, mono: true),
        _line(tr('المفتاح'), hasKey ? '${va['keyHint']}' : tr('لسه متعملش')),
        const SizedBox(height: 6),
        Wrap(children: [
          if (va['company'] == null)
            filterTabBtn(isDark, hasKey ? tr('مفتاح جديد') : tr('اعمل مفتاح'), Icons.key_rounded, _newKey)
          else
            filterTabBtn(isDark, tr('ربط حساب تاني'), Icons.link_rounded, _linkCompany),
          filterTabBtn(isDark, on ? tr('إيقاف') : tr('تشغيل'), Icons.power_settings_new_rounded, () => _patch('valueaqar', {'active': !on}), color: on ? Ar.red : null),
        ]),
      ],
    );
  }

  List<Widget> _vaProjects() {
    final projects = ll(_d['projects']);
    final shown = projects.where((p) => p['status'] == _filter).toList();
    return [
      filterTabRow([
        for (final (k, l) in [('new', tr('جديدة')), ('adopted', tr('معتمدة')), ('ignored', tr('متجاهلة'))])
          FilterTab(isDark: isDark, expand: true, selected: _filter == k, label: '$l (${projects.where((p) => p['status'] == k).length})',
              onTap: () => setState(() => _filter = k)),
      ]),
      const SizedBox(height: 8),
      if (shown.isEmpty) Text(tr('مفيش'), style: TextStyle(color: JphUi.sub(isDark))),
      for (final p in shown) _project(p),
    ];
  }

  Widget _officeView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        filterTabRow([
          for (final (k, l, ic) in [
            ('meta', tr('فيسبوك'), Icons.facebook_rounded),
            ('va', tr('فاليو عقار'), Icons.apartment_rounded),
            ('wa', tr('واتساب'), Icons.chat_rounded),
          ])
            FilterTab(isDark: isDark, expand: true, icon: ic, label: l, selected: _src == k,
                onTap: () => setState(() { _src = k; _open = null; _advanced = false; })),
        ]),
        const SizedBox(height: 12),
        if (_src == 'meta') ...[
          ..._unlinkedRunning(),
          ..._unlinkedSeen(),
          if (_unlinkedRunning().isNotEmpty || _unlinkedSeen().isNotEmpty) const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: JphUi.box(isDark),
          child: switch (_src) { 'va' => _vaPath(), 'wa' => WhatsAppNumbersCard(isDark: isDark, people: _people), _ => _fbPath() },
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()));
    if (_d['success'] == false) return Text('${_d['message']}', style: TextStyle(color: JphUi.sub(isDark)));
    // a marketing company: only Meta, and on its own campaigns only the choice of their Meta campaigns
    if (_d['partner'] != true) return _officeView();
    final meta = lm(_d['meta']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('الربط'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
      Text(tr('الليدز ومشاريع فاليو عقار وإعلانات Meta بتنزل لوحدها.'), style: TextStyle(color: JphUi.sub(isDark))),
      const SizedBox(height: 10),
      _card(tr('إعلانات Meta (فيسبوك وإنستجرام)'), Icons.facebook_rounded, const Color(0xFF1877F2), [
        _status(meta),
        const SizedBox(height: 8),
        _line(tr('Access token'), meta['hasToken'] == true ? tr('متحفظ ✅') : tr('لسه متحطش')),
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFF1877F2).withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
          child: Text(tr('بيدخل بس ليدز حملات Meta اللي انت ربطتها بحملة من حملاتنا (تحت). أي حملة تانية على حافظة الأعمال مش بتدخل.'),
              style: TextStyle(fontWeight: FontWeight.w700, color: JphUi.text(isDark))),
        ),
        const Divider(height: 26),
        Text(tr('كل حملة: حملات Meta اللي بتغذيها والسيلز اللي بيستقبلوا'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
        Text(tr('الليد بينزل على الحملة اللي حملة Meta بتاعته (أو فورمه) مربوطة بيها، ويتوزع على السيلز بتوع الحملة بالطريقة اللي تختارها.'),
            style: TextStyle(color: JphUi.sub(isDark))),
        ..._unlinkedRunning(),
        ..._unlinkedSeen(),
        Align(alignment: AlignmentDirectional.centerStart,
            child: filterTabBtn(isDark, tr('حملة جديدة'), Icons.add_rounded, () => _partnerCampaign(), primary: true)),
        const SizedBox(height: 6),
        for (final c in ll(_d['campaigns'])) ...[
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.ads_click_rounded),
            title: Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text([
              (c['metaCampaignIds'] as List? ?? const []).isEmpty
                  ? tr('حملات Meta: مش مربوطة')
                  : '${tr('حملات Meta')}: ${[for (final m in (c['metaCampaignIds'] as List)) _metaName('$m')].join('، ')}',
              if (c['metaFormId'] != null) 'Form ${c['metaFormId']}',
              if (c['active'] == false) tr('موقوفة'),
            ].join('\n')),
            trailing: Wrap(children: [
              IconButton(tooltip: tr('حملات Meta'), icon: const Icon(Icons.facebook_rounded, size: 20, color: Color(0xFF1877F2)), onPressed: () => _metaLink(c)),
              if (c['createdByCompany'] == true)
                IconButton(tooltip: tr('تعديل الحملة'), icon: const Icon(Icons.edit_rounded, size: 18), onPressed: () => _partnerCampaign(c)),
            ]),
            onTap: () => _metaLink(c),
          ),
          // under it: each of its Meta campaigns checked live (read + its leads, or Meta's refusal and why)
          for (final m in (c['metaCampaignIds'] as List? ?? const [])) _healthLine('$m'),
        ],
      ]),
    ]);
  }
}
