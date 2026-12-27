import 'dart:typed_data';

import '../../widgets/doc_logos.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/pick_squares.dart';
import '../../widgets/side_sheet.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../services/app_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_background.dart';
import '../../services/api_service.dart';
import '../leads/connection_path.dart' show pathSub, pathText;
import '../../widgets/glass_ui.dart';
import 'office_map.dart';
import '../../../core/office_wifi.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «معلومات الشركة»: one card for the company — its logo (printed on every document; a page of its own until 2026-12-27),
/// its name and contacts — then the office on the map and the follow-up switch. The offices here drive geofencing.
class CompanyInfoPage extends StatefulWidget {
  const CompanyInfoPage({super.key});

  /// whoever may edit any of it (the server's canEditCompany): the company's data, its logo, the office
  static bool get canOpen => ApiService.can('settings.manage') || ApiService.can('attendance.config');

  @override
  State<CompanyInfoPage> createState() => _CompanyInfoPageState();
}

class _CompanyInfoPageState extends State<CompanyInfoPage> {
  Map<String, dynamic> _company = {};
  List<Map<String, dynamic>> _offices = [];
  bool _canEdit = false;
  bool _tracking = false;
  bool _loading = true;
  bool _error = false;
  String _errorMessage = '';
  late Future<Uint8List?> _logo = DocLogos.company();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    final res = await ApiService.post({'action': 'get_company_info'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res['success'] == true) {
        _company = ((res['data'] as Map?) ?? {}).cast<String, dynamic>();
        _offices = ((res['offices'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        _canEdit = res['canEdit'] == true;
        _tracking = res['trackingEnabled'] == true;
      } else {
        _error = true;
        _errorMessage = res['message']?.toString() ?? '';
      }
    });
  }

  void _snack(Map<String, dynamic> r) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${r['message'] ?? ''}'),
      backgroundColor: r['success'] == true ? Ar.green : Ar.red,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('معلومات الشركة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()),
          actions: [
            IconButton(tooltip: txs('تحديث'), icon: const Icon(Icons.refresh), onPressed: _loadData),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(AppLocalizations.of(context, 'loading_data'), style: TextStyle(color: JphUi.subOf(context))),
        ]),
      );
    }
    if (_error) {
      return Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.error_outline, size: 48, color: AppColors.error),
          const SizedBox(height: 12),
          Text(_errorMessage.isNotEmpty ? _errorMessage : AppLocalizations.of(context, 'error_occurred'),
              textAlign: TextAlign.center, style: TextStyle(color: JphUi.subOf(context))),
        ]),
      );
    }

    final isDark = Provider.of<AppController>(context).isDark;
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 32),
        children: [
          _card(isDark, _identity(isDark)),
          _contacts(isDark),
          const SizedBox(height: 10),
          _card(isDark, _office(isDark)),
          // the company's switch for following the employees during the shift and ringing on an exit without permission
          if (_canEdit && ApiService.can('settings.manage')) _card(isDark, [_follow(isDark)]),
          Center(child: pathSub(isDark, [
            if ('${_company['currency'] ?? ''}'.isNotEmpty) 'العملة: ${_company['currency']}',
            if (_company['updatedByName'] != null) 'آخر تعديل: ${_company['updatedByName']} — ${_date(_company['updatedAt'])}',
          ].join(' · '))),
        ],
      ),
    );
  }

  Widget _card(bool isDark, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: Glass.tile(isDark, r: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  // ---------------------------------------------------------------------------------------------- the logo and the name
  List<Widget> _identity(bool isDark) => [
        FutureBuilder<Uint8List?>(
          future: _logo,
          // white in both modes, as the paper it is printed on: a logo with black letters is unreadable on the dark glass
          builder: (_, s) => Container(
            height: 118,
            padding: const EdgeInsets.all(12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13), border: Border.all(color: Colors.black12)),
            child: s.connectionState != ConnectionState.done
                ? const CircularProgressIndicator()
                : s.data == null
                    ? const Text('مفيش لوجو لسه — المستندات بتطلع باللوجو الأساسي', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54))
                    : Image.memory(s.data!, fit: BoxFit.contain, semanticLabel: txs('لوجو الشركة')),
          ),
        ),
        const SizedBox(height: 6),
        Text('بيطلع على كل مستندات الشركة: الإيصالات وبيان الراتب.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: JphUi.sub(isDark))),
        const SizedBox(height: 10),
        Text('${_company['name'] ?? txs('الشركة')}', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
        if ('${_company['description'] ?? ''}'.isNotEmpty)
          Text('${_company['description']}', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.5, color: JphUi.sub(isDark))),
        if (_canEdit) ...[
          const SizedBox(height: 12),
          Row(children: [
            FilterTab(isDark: isDark, expand: true, icon: Icons.image_rounded, label: 'غيّر اللوجو', onTap: _changeLogo),
            const SizedBox(width: 8),
            FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.edit_rounded, label: 'عدّل البيانات', onTap: _editCompany),
          ]),
        ],
      ];

  Future<void> _changeLogo() async {
    final img = await DocLogos.pick(context);
    if (img == null || !mounted) return;
    if (await DocLogos.upload(context, '/company/logo', img, ok: 'اتحفظ لوجو الشركة ✅') && mounted) setState(() => _logo = DocLogos.company());
  }

  /// phone, e-mail, address side by side; what is missing is amber, and a tap opens the form
  Widget _contacts(bool isDark) {
    Widget square(IconData icon, String label, Object? value, Color color, {bool ltr = false}) {
      final v = '${value ?? ''}'.trim(), missing = v.isEmpty, c = missing ? Ar.amber : color;
      return Expanded(
        child: InkWell(
          onTap: _canEdit ? _editCompany : null,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 96),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: c.withValues(alpha: 0.11), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withValues(alpha: 0.45))),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 21, color: JphUi.ink(isDark, c)),
              const SizedBox(height: 4),
              pathSub(isDark, label),
              Text(
                missing ? (_canEdit ? 'ناقص — ضيفه' : 'مش متسجل') : v.replaceFirst('@', '\u200B@'), // an address too long for its square breaks at the @
                textAlign: TextAlign.center,
                textDirection: ltr && !missing ? TextDirection.ltr : null,
                style: TextStyle(fontSize: 11.5, height: 1.4, fontWeight: FontWeight.w800, color: missing ? JphUi.ink(isDark, c) : JphUi.text(isDark)),
              ),
            ]),
          ),
        ),
      );
    }

    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        square(Icons.phone_rounded, 'التليفون', _company['phone'], PickSquares.colors[6], ltr: true),
        const SizedBox(width: 8),
        square(Icons.email_rounded, 'البريد', _company['email'], PickSquares.colors[2], ltr: true),
        const SizedBox(width: 8),
        square(Icons.place_rounded, 'العنوان', _company['address'], PickSquares.colors[0]),
      ]),
    );
  }

  // ---------------------------------------------------------------------------------------------- the office
  /// one office only: added once, then edited
  List<Widget> _office(bool isDark) => [
        if (_offices.isEmpty) ...[
          _officeHead(isDark, 'موقع المكتب', true),
          const SizedBox(height: 6),
          pathSub(isDark, 'لسه محددتش مكان المكتب. الموظفين مش هيتتبعوا لحد ما تضيف مكتب.', color: JphUi.ink(isDark, Ar.amber)),
        ] else
          for (final (i, o) in _offices.indexed) ...[
            if (i > 0) const Divider(height: 26),
            _officeHead(isDark, '${o['name']}', o['active'] != false),
            const SizedBox(height: 8),
            ClipRRect(borderRadius: BorderRadius.circular(13), child: SizedBox(height: 230, child: OfficeMap(offices: [o]))),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              _fact(isDark, Icons.pentagon_outlined, officePolygon(o) != null ? 'الحدود مرسومة: ${officePolygon(o)!.length} نقط' : 'دايرة نصف قطرها ${o['radius_m']} متر', true),
              _fact(isDark, Icons.wifi_rounded, _wifi(o) ?? 'واي فاي المكتب مش متسجل', _wifi(o) != null),
              _fact(isDark, Icons.dns_rounded, '${o['ddns_host'] ?? ''}'.isEmpty ? 'الـ DDNS مش متسجل' : 'DDNS: ${o['ddns_host']}', '${o['ddns_host'] ?? ''}'.isNotEmpty),
              _fact(isDark, Icons.my_location_rounded, '${(o['lat'] as num).toStringAsFixed(6)}, ${(o['lng'] as num).toStringAsFixed(6)}', null),
            ]),
            if (_canEdit) ...[const SizedBox(height: 12), _officeButton(isDark, o)],
          ],
        if (_offices.isEmpty && _canEdit) ...[const SizedBox(height: 12), _officeButton(isDark, null)],
      ];

  Widget _officeButton(bool isDark, Map<String, dynamic>? o) => Row(children: [
        FilterTab(isDark: isDark, expand: true, selected: o == null, icon: o == null ? Icons.add_location_alt_rounded : Icons.edit_location_alt_rounded,
            label: o == null ? 'تحديد موقع المكتب' : 'تعديل موقع المكتب', onTap: () => _editOffice(o)),
      ]);

  Widget _officeHead(bool isDark, String name, bool active) => Row(children: [
        Icon(Icons.apartment_rounded, size: 20, color: active ? JphUi.ink(isDark, Ar.accent) : JphUi.sub(isDark)),
        const SizedBox(width: 7),
        Expanded(child: pathText(isDark, name, size: 15, w: FontWeight.w900)),
        if (!active) pathSub(isDark, 'متوقف'),
      ]);

  String? _wifi(Map<String, dynamic> o) {
    final names = ((o['wifi_networks'] as List?) ?? const []).whereType<Map>().map((w) => '${w['ssid'] ?? w['bssid']}').toSet();
    return names.isEmpty ? null : names.join('، ');
  }

  /// [set]: true = in place (green), false = missing (amber), null = plain
  Widget _fact(bool isDark, IconData icon, String text, bool? set) {
    final c = set == null ? Ar.grey : set ? Ar.green : Ar.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: JphUi.ink(isDark, c)),
        const SizedBox(width: 5),
        Flexible(child: pathText(isDark, text, size: 11.5, w: FontWeight.w700)),
      ]),
    );
  }

  // ---------------------------------------------------------------------------------------------- the follow-up
  Widget _follow(bool isDark) => Row(children: [
        Icon(Icons.share_location_rounded, color: _tracking ? JphUi.ink(isDark, Ar.green) : JphUi.sub(isDark)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            pathText(isDark, 'متابعة الموظفين أثناء الشغل'),
            pathSub(isDark, _offices.isEmpty ? 'حدد مكان المكتب الأول — من غيره مفيش متابعة' : _tracking ? 'شغالة — بتقف لوحدها بعد الانصراف' : 'مقفولة'),
          ]),
        ),
        IconButton(
          tooltip: txs('إزاي المتابعة بتشتغل؟'),
          icon: Icon(Icons.info_outline_rounded, size: 21, color: JphUi.sub(isDark)),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('إزاي المتابعة بتشتغل؟'),
              content: const Text('بعد تسجيل الحضور بنتابع مكان الموظف، ولو خرج من حدود المكتب من غير إذن ساعات أو معاينة معتمدة '
                  'الموبايل بتاعه بيرن، وبيوصل تنبيه لمديره العام والمسؤول الإداري. المتابعة بتقف لوحدها بعد الانصراف. '
                  'ولكل موظف «التتبع أثناء الشغل» في ملفه.'),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('تمام'))],
            ),
          ),
        ),
        Switch(
          value: _tracking,
          activeColor: JphUi.primary(isDark),
          onChanged: (v) async {
            final r = await ApiService.post({'action': 'set_tracking', 'enabled': v});
            if (r['success'] == true && mounted) setState(() => _tracking = v);
            _snack(r);
          },
        ),
      ]);

  String _date(Object? iso) {
    final d = DateTime.tryParse('$iso')?.toLocal();
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  InputDecoration _input(String label) => JphUi.field(Theme.of(context).brightness == Brightness.dark, label);

  Future<void> _editCompany() async {
    final name = TextEditingController(text: '${_company['name'] ?? ''}');
    final desc = TextEditingController(text: '${_company['description'] ?? ''}');
    final addr = TextEditingController(text: '${_company['address'] ?? ''}');
    final phone = TextEditingController(text: '${_company['phone'] ?? ''}');
    final email = TextEditingController(text: '${_company['email'] ?? ''}');
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _sheet(ctx, 'تعديل بيانات الشركة', [
        TextField(controller: name, decoration: _input('اسم الشركة')),
        const SizedBox(height: 10),
        TextField(controller: desc, maxLines: 3, decoration: _input('نبذة عن الشركة')),
        const SizedBox(height: 10),
        TextField(controller: addr, decoration: _input('العنوان')),
        const SizedBox(height: 10),
        TextField(controller: phone, keyboardType: TextInputType.phone, decoration: _input('تليفون التواصل الرسمي')),
        const SizedBox(height: 10),
        TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: _input('البريد الرسمي')),
        const SizedBox(height: 16),
        _saveButton(ctx, () async {
          final r = await ApiService.post({'action': 'update_company', 'nameAr': name.text.trim(), 'description': desc.text.trim(),
            'address': addr.text.trim(), 'phone': phone.text.trim(), 'email': email.text.trim()});
          _snack(r);
          if (r['success'] == true && ctx.mounted) Navigator.pop(ctx);
        }),
      ]),
    );
    _loadData();
  }

  Future<void> _editOffice(Map<String, dynamic>? o) async {
    final name = TextEditingController(text: '${o?['name'] ?? 'المكتب الرئيسي'}');
    final radius = TextEditingController(text: '${o?['radius_m'] ?? 100}');
    LatLng? pick = o == null ? null : LatLng((o['lat'] as num).toDouble(), (o['lng'] as num).toDouble());
    bool active = o?['active'] != false;
    final saved = o == null ? null : officePolygon(o);
    // «حدود المكتب»: the real outline of the office, tapped corner by corner on the satellite photo (the default);
    // the circle stays as the fallback for an office without an outline
    bool outline = saved != null || o == null;
    final corners = <LatLng>[...?saved];
    // the office Wi-Fi access points (103): connected to one of them = in the office, next to the location
    final wifi = <Map<String, dynamic>>[
      for (final w in ((o?['wifi_networks'] as List?) ?? const [])) if (w is Map)
        {'bssid': '${w['bssid']}', 'ssid': w['ssid'], 'far': ((w['farSeen'] as List?) ?? const []).length},
    ];
    final wifiBefore = wifi.map((w) => '${w['bssid']}${w['trusted'] == true ? '+' : ''}').join(',');
    // 2026-12-19 (136): the office's dynamic-DNS name — the router keeps it pointing at the office's Internet address; a
    // punch from that address (the iPhone web app on the office Wi-Fi) counts as in the office
    final ddnsBefore = '${o?['ddns_host'] ?? ''}';
    final ddns = TextEditingController(text: ddnsBefore);
    // 2026-12-03: an access point heard far from the office (it travels — a phone hotspot) stops counting by itself; a
    // locally administered address (02:…, 06:…) is often a phone hotspot — a warning before relying on it
    bool localMac(String b) => (int.tryParse(b.substring(0, 2), radix: 16) ?? 0) & 0x02 == 0x02;
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final r = double.tryParse(radius.text) ?? 100;
        return _sheet(ctx, o == null ? 'إضافة مكتب' : 'تعديل المكتب', [
          TextField(controller: name, decoration: _input('اسم المكتب')),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, icon: Icon(Icons.pentagon_outlined), label: Text('حدود المكتب')),
              ButtonSegment(value: false, icon: Icon(Icons.radio_button_unchecked), label: Text('دايرة')),
            ],
            selected: {outline},
            onSelectionChanged: (v) => set(() => outline = v.first),
          ),
          const SizedBox(height: 8),
          Text(
            outline
                ? 'دوس على أركان المكتب على الخريطة واحد ورا التاني بالترتيب حوالين المكتب (3 نقط على الأقل). '
                    'الحضور بيتقبل لما موقع الموبايل يكون جوه الحدود ودقة الـ GPS كويسة.'
                : 'دوس على الخريطة لتحديد مكان المكتب، واكتب نصف قطر الدايرة.',
            style: TextStyle(color: JphUi.subOf(context), height: 1.4),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 320,
              child: OfficeMap(
                pick: pick,
                radius: outline ? null : r,
                draft: outline ? corners : null,
                onTap: (p) => set(() {
                  if (outline) {
                    corners.add(p);
                  } else {
                    pick = p;
                  }
                }),
              ),
            ),
          ),
          if (outline)
            Row(children: [
              Expanded(child: Text('${corners.length} نقط', style: const TextStyle(fontWeight: FontWeight.w600))),
              TextButton.icon(
                icon: const Icon(Icons.undo_rounded),
                label: const Text('رجوع'),
                onPressed: corners.isEmpty ? null : () => set(() => corners.removeLast()),
              ),
              TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('امسح'),
                onPressed: corners.isEmpty ? null : () => set(corners.clear),
              ),
            ]),
          TextButton.icon(
            icon: const Icon(Icons.my_location_rounded),
            label: Text(outline ? 'ضيف موقعي الحالي كركن' : 'استخدم موقعي الحالي'),
            onPressed: () async {
              try {
                var perm = await Geolocator.checkPermission();
                if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
                final pos = await Geolocator.getCurrentPosition(
                    locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)));
                if (pos.accuracy > 30 && ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                      content: Text('دقة الـ GPS دلوقتي ${pos.accuracy.round()} متر — الأفضل تحدد الأركان من صورة القمر الصناعي'),
                      backgroundColor: Ar.amber));
                }
                final here = LatLng(pos.latitude, pos.longitude);
                set(() {
                  if (outline) {
                    corners.add(here);
                  } else {
                    pick = here;
                  }
                });
              } catch (_) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('شغّل الـ GPS واسمح للتطبيق بالموقع'), backgroundColor: Ar.red));
                }
              }
            },
          ),
          if (!outline && pick != null)
            Text('${pick!.latitude.toStringAsFixed(6)}, ${pick!.longitude.toStringAsFixed(6)}', textAlign: TextAlign.center),
          if (!outline) ...[
            const SizedBox(height: 10),
            TextField(
              controller: radius,
              keyboardType: TextInputType.number,
              decoration: _input('نصف قطر الدايرة (متر) — من 5 لـ 5000'),
              onChanged: (_) => set(() {}),
            ),
          ],
          const SizedBox(height: 14),
          const Text('واي فاي المكتب', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text('الموبايل اللي متصل بشبكة من دول، أو سامعها بإشارة قوية حتى لو مش متصل، يتحسب جوه المكتب جنب الـ GPS '
              '(مفيد جوه المبنى لما الـ GPS يضعف). وانت جوه المكتب دوس «ضيف شبكات المكتب اللي حواليا» واختار شبكات المكتب كلها '
              '(كل راوتر بيظهر أكتر من مرة: 2.4 و5 جيجا).',
              style: TextStyle(color: JphUi.subOf(context), height: 1.4)),
          for (final w in wifi)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.wifi_rounded, color: (w['far'] as int? ?? 0) >= 2 && w['trusted'] != true ? Colors.red : null),
              title: Text('${w['ssid'] ?? 'شبكة'}'),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${w['bssid']}', textDirection: TextDirection.ltr),
                if ((w['far'] as int? ?? 0) >= 2 && w['trusted'] != true)
                  const Text('اتسمعت بعيد عن المكتب أكتر من مرة (غالباً هوتسبوت موبايل) — مش بتتحسب حضور. امسحها، أو «ثق فيها» لو متأكد إنها راوتر المكتب.',
                      style: TextStyle(color: Colors.red, fontSize: 12))
                else if ((w['far'] as int? ?? 0) == 1 && w['trusted'] != true)
                  const Text('اتسمعت مرة بعيد عن المكتب — تحت المراقبة', style: TextStyle(color: Colors.orange, fontSize: 12))
                else if (localMac('${w['bssid']}'))
                  const Text('عنوانها شكله هوتسبوت موبايل — اتأكد إنها راوتر المكتب الثابت', style: TextStyle(color: Colors.orange, fontSize: 12)),
              ]),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if ((w['far'] as int? ?? 0) > 0 && w['trusted'] != true)
                  TextButton(onPressed: () => set(() => w['trusted'] = true), child: const Text('ثق فيها')),
                IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () => set(() => wifi.remove(w))),
              ]),
            ),
          TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('ضيف الشبكة اللي أنا متصل بيها'),
            onPressed: () async {
              final c = await OfficeWifi.current();
              if (!ctx.mounted) return;
              if (c == null) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                    content: Text('مش قادرين نقرا الواي فاي — اتأكد إنك متصل بواي فاي المكتب، والموقع (GPS) شغال ومسموح للتطبيق (من موبايل أندرويد)'),
                    backgroundColor: Ar.red));
                return;
              }
              if (wifi.any((w) => w['bssid'] == c.bssid)) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('الشبكة دي متضافة قبل كده')));
                return;
              }
              set(() => wifi.add({'bssid': c.bssid, 'ssid': c.ssid}));
            },
          ),
          // the access points the phone hears here (connected or not): a router has one address per band (2.4 / 5 GHz)
          // and an office often has several — all of them make the follow-up surer indoors
          TextButton.icon(
            icon: const Icon(Icons.wifi_find_rounded),
            label: const Text('ضيف شبكات المكتب اللي حواليا'),
            onPressed: () async {
              final seen = (await OfficeWifi.nearby()).where((s) => s.ageSec <= maxScanAgeSec).toList();
              if (!ctx.mounted) return;
              if (seen.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                    content: Text('مش لاقيين شبكات — اتأكد إن الواي فاي والموقع (GPS) شغالين ومسموحين للتطبيق (من موبايل أندرويد)، وجرّب تاني بعد دقيقة'),
                    backgroundColor: Ar.red));
                return;
              }
              final connected = await OfficeWifi.current();
              if (!ctx.mounted) return;
              final have = {for (final w in wifi) '${w['bssid']}'};
              // pre-selected: the network the phone is connected to, and the loud ones with the same name
              final picked = <String>{
                for (final s in seen)
                  if (!have.contains(s.bssid) &&
                      (s.bssid == connected?.bssid || (connected?.ssid != null && s.ssid == connected!.ssid && s.rssi >= strongRssi)))
                    s.bssid,
              };
              final chosen = await showDialog<Set<String>>(
                context: ctx,
                builder: (dctx) => StatefulBuilder(
                  builder: (dctx, setD) => AlertDialog(
                    title: const Text('شبكات حواليك'),
                    content: SizedBox(
                      width: double.maxFinite,
                      child: ListView(shrinkWrap: true, children: [
                        const Text('اختار شبكات المكتب بس (مش شبكات الجيران). الإشارة الأقوى = الأقرب.',
                            style: TextStyle(fontSize: 12.5)),
                        for (final s in seen.take(25))
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: have.contains(s.bssid) || picked.contains(s.bssid),
                            onChanged: have.contains(s.bssid)
                                ? null
                                : (v) => setD(() => v == true ? picked.add(s.bssid) : picked.remove(s.bssid)),
                            title: Text(s.ssid ?? 'شبكة مخفية'),
                            subtitle: Text('${s.bssid}  •  ${s.rssi} dBm${have.contains(s.bssid) ? '  •  متضافة' : ''}',
                                textDirection: TextDirection.ltr),
                          ),
                      ]),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('إلغاء')),
                      FilledButton(onPressed: () => Navigator.pop(dctx, picked), child: const Text('ضيف')),
                    ],
                  ),
                ),
              );
              if (chosen == null || chosen.isEmpty) return;
              set(() {
                for (final s in seen) {
                  if (chosen.contains(s.bssid) && !wifi.any((w) => w['bssid'] == s.bssid)) wifi.add({'bssid': s.bssid, 'ssid': s.ssid});
                }
              });
            },
          ),
          const SizedBox(height: 16),
          const Text('اسم الـ DDNS بتاع المكتب', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const Text('الاسم اللي الراوتر بيحدّثه (زي No-IP). الموظف اللي بيسجّل وهو على نت المكتب يتحسب جوه المكتب حتى من الآيفون. '
              'سيبه فاضي لو مش مستخدم.', style: TextStyle(color: Ar.grey, fontSize: 12)),
          const SizedBox(height: 8),
          TextField(
            controller: ddns,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: _input('مثلاً office.ddns.net'),
          ),
          const SizedBox(height: 8),
          if (o != null) SwitchListTile(contentPadding: EdgeInsets.zero, value: active, title: const Text('المكتب شغال'), onChanged: (v) => set(() => active = v)),
          const SizedBox(height: 12),
          _saveButton(ctx, () async {
            void err(String m) => ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(m), backgroundColor: Ar.red));
            if (name.text.trim().length < 2) {
              err('اكتب اسم المكتب');
              return;
            }
            LatLng? center = pick;
            int? rm = int.tryParse(radius.text.trim());
            if (outline) {
              if (corners.length < 3) {
                err('ارسم حدود المكتب: 3 نقط على الأقل');
                return;
              }
              // the circle is kept as the fallback: the middle of the outline and a radius that holds all of it
              center = polygonCenter(corners);
              rm = coveringRadius(center, corners);
            } else if (pick == null || rm == null || rm < 5 || rm > 5000) {
              err('حدد المكان على الخريطة واكتب نصف القطر (من 5 لـ 5000 متر)');
              return;
            }
            final res = await ApiService.post({
              'action': 'save_office', if (o != null) 'id': o['id'], 'name': name.text.trim(),
              'lat': center!.latitude, 'lng': center.longitude, 'radiusM': rm, if (o != null) 'active': active,
              if (wifi.map((w) => '${w['bssid']}${w['trusted'] == true ? '+' : ''}').join(',') != wifiBefore)
                'wifi': [for (final w in wifi) {'bssid': w['bssid'], 'ssid': w['ssid'], if (w['trusted'] == true) 'trusted': true}],
              if (ddns.text.trim().toLowerCase() != ddnsBefore) 'ddnsHost': ddns.text.trim(),
              if (outline) 'polygon': [for (final c in corners) {'lat': c.latitude, 'lng': c.longitude}]
              else if (saved != null) 'polygon': null,
            });
            _snack(res);
            if (res['success'] == true && ctx.mounted) Navigator.pop(ctx);
          }),
        ]);
      }),
    );
    _loadData();
  }

  Widget _sheet(BuildContext ctx, String title, List<Widget> children) {
    final isDark = Provider.of<AppController>(ctx, listen: false).isDark;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? Ar.grey.shade900.withOpacity(0.98) : Colors.white.withOpacity(0.98),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Ar.grey.shade400, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ...children,
          ]),
        ),
      ),
    );
  }

  Widget _saveButton(BuildContext ctx, Future<void> Function() onTap) => SizedBox(
        height: 52,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          onPressed: onTap,
          child: const Text('حفظ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16)),
        ),
      );
}
