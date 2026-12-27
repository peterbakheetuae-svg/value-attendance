import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../services/app_controller.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_background.dart';
import '../../widgets/glass_ui_widgets.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/filter_tab.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/pick_squares.dart';
import '../../widgets/side_sheet.dart';
import '../leads/connection_path.dart' show pathSub, pathText;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';
import '../../widgets/app_search_field.dart';

/// «إعدادات الشركة ← الوظايف والصلاحيات» (one page for both since 2026-12-27, owner): the company's positions — added, renamed,
/// stopped — with what each may do, individual exceptions, comparing two positions and the change history. Someone who
/// manages positions but not permissions («positions.manage» alone) sees the positions only. Everything here is enforced by the server too (it refuses changing
/// your own permissions, granting what you do not hold, and taking the last «إدارة الصلاحيات» away).
class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key});
  static bool get canOpen => ApiService.can('positions.manage') || _canGrant;
  static bool get _canGrant => ApiService.can('roles.manage');

  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

const _baseRoles = {
  'sales_employee': 'موظف مبيعات',
  'sales_manager': 'مدير مبيعات',
  'hr_manager': 'موارد بشرية',
  'accountant': 'محاسب',
  'manager': 'المدير',
};

Future<Map<String, dynamic>> _get(String path, [Map<String, String?>? q]) =>
    ApiService.post({'action': 'cash_get', 'path': path, if (q != null) 'query': q});
Future<Map<String, dynamic>> _put(String path, Map<String, dynamic> body, {String ok = 'اتحفظ ✅', bool post = false}) =>
    ApiService.post({'action': 'cash_post', 'path': path, 'body': body, 'ok': ok, if (!post) 'method': 'put'});

class _Perm {
  final String key, module, name, desc;
  final bool sensitive, available, delegable;
  _Perm(Map m)
      : key = '${m['key']}',
        module = '${m['module']}',
        name = '${m['nameAr']}',
        desc = '${m['descAr'] ?? ''}',
        sensitive = m['sensitive'] == true,
        available = m['available'] == true,
        delegable = m['delegable'] == true;
}

class _PermissionsPageState extends State<PermissionsPage> {
  bool _loading = true, _people = false, _canManage = false, _saving = false;
  String _error = '', _q = '';
  List<Map<String, dynamic>> _modules = [];
  List<_Perm> _perms = [];
  List<Map<String, dynamic>> _roles = [], _emps = [];

  /// the position shown, its permissions as they will be saved, the sections opened
  String? _key;
  Set<String> _next = {};
  final Set<String> _open = {};

  Map<String, dynamic>? get _role => _roles.where((r) => r['key'] == _key).firstOrNull;
  Set<String> _permsOf(Map<String, dynamic>? r) => ((r?['perms'] as List?) ?? const []).map((e) => '$e').toSet();
  Set<String> get _granted => _next.difference(_permsOf(_role));
  Set<String> get _revoked => _permsOf(_role).difference(_next);
  int get _changes => _granted.length + _revoked.length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static List<Map<String, dynamic>> _maps(Object? l) => ((l as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();

  Future<void> _load() async {
    final grant = PermissionsPage._canGrant;
    final r = await Future.wait([
      ApiService.post({'action': 'get_roles'}),
      if (grant) ...[_get('/permissions/registry'), _get('/permissions/roles'), _get('/permissions/employees')],
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      final bad = r.where((x) => x['success'] != true).firstOrNull;
      if (bad != null) {
        _error = '${bad['message'] ?? ''}';
        return;
      }
      _error = '';
      _canManage = r[0]['canManagePositions'] == true;
      if (grant) {
        _modules = _maps(r[1]['modules']);
        // only keys this database has (a key waiting for its migration is not offered)
        _perms = _maps(r[1]['permissions']).map(_Perm.new).where((p) => p.available).toList();
        _emps = _maps(r[3]['employees']);
      }
      final locks = {for (final x in grant ? _maps(r[2]['roles']) : const <Map<String, dynamic>>[]) x['key']: x};
      _roles = [
        for (final x in _maps(r[0]['roles']))
          {
            ...x,
            'nameAr': x['name_ar'],
            'employees': x['employee_count'] ?? 0,
            'perms': locks[x['key']]?['perms'] ?? x['permissions'] ?? const [],
            'editable': locks[x['key']]?['editable'] == true,
            'lockedReason': locks[x['key']]?['lockedReason'],
          },
      ];
      if (_role == null) _key = _roles.firstOrNull?['key'] as String?;
      _next = _permsOf(_role);
    });
  }

  String _moduleName(String k) => '${_modules.firstWhere((m) => m['key'] == k, orElse: () => {'nameAr': k})['nameAr']}';

  /// leaving changes that were not saved is asked first
  Future<bool> _mayLeave() async {
    if (_changes == 0) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('فيه تغييرات ماتحفظتش'),
        content: Text('غيّرت $_changes صلاحية في «${_role?['nameAr']}» ولسه ماحفظتش. لو كمّلت هتتلغي.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('ارجع')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('الغيها')),
        ],
      ),
    );
    if (ok == true && mounted) setState(() => _next = _permsOf(_role));
    return ok == true;
  }

  Future<void> _pick(String key) async {
    if (key == _key || !await _mayLeave() || !mounted) return;
    setState(() {
      _key = key;
      _next = _permsOf(_role);
    });
  }

  Future<void> _then(VoidCallback f) async {
    if (await _mayLeave() && mounted) f();
  }

  void _page(String title, Widget body) => Navigator.push(context, MaterialPageRoute(builder: (_) => _SubPage(title: title, child: body)));

  Future<void> _save() async {
    final role = _role;
    if (role == null || _saving) return;
    final grant = _granted.toList(), revoke = _revoked.toList();
    final changed = _perms.where((p) => grant.contains(p.key) || revoke.contains(p.key)).toList();
    if (!await confirmSensitive(changed, 'هتتغير صلاحيات «${role['nameAr']}» لكل موظفيه (${role['employees']}):')) return;
    setState(() => _saving = true);
    final r = await _put('/permissions/roles/${role['key']}', {'grant': grant, 'revoke': revoke, 'confirm': true});
    if (!mounted) return;
    setState(() => _saving = false);
    snack(r);
    if (r['success'] == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<AppController>(context).isDark;
    final grant = PermissionsPage._canGrant;
    return PopScope(
      canPop: _changes == 0,
      onPopInvokedWithResult: (did, _) async {
        if (!did && await _mayLeave() && context.mounted) Navigator.pop(context);
      },
      child: AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: const Text('الوظايف والصلاحيات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
            actions: [
              if (grant && !_loading && _error.isEmpty) ...[
                IconButton(tooltip: txs('مقارنة'), icon: const Icon(Icons.compare_arrows_rounded), onPressed: () => _page('مقارنة بين وظيفتين', _CompareTab(state: this))),
                IconButton(tooltip: txs('سجل التغييرات'), icon: const Icon(Icons.history_rounded), onPressed: () => _page('سجل التغييرات', const _AuditTab())),
              ],
              IconButton(tooltip: txs('تحديث'), icon: const Icon(Icons.refresh), onPressed: () => _then(_load)),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error.isNotEmpty
                  ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error, textAlign: TextAlign.center)))
                  : Column(children: [
                      if (grant)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                          child: Row(children: [
                            FilterTab(isDark: isDark, expand: true, selected: !_people, icon: Icons.work_rounded, label: 'الوظايف', onTap: () => setState(() => _people = false)),
                            const SizedBox(width: 8),
                            FilterTab(isDark: isDark, expand: true, selected: _people, icon: Icons.person_rounded, label: 'الموظفين', onTap: () => _then(() => setState(() => _people = true))),
                          ]),
                        ),
                      Expanded(child: _people ? _EmployeesTab(state: this) : ListView(padding: const EdgeInsets.fromLTRB(14, 0, 14, 32), children: _positions(isDark))),
                      if (_changes > 0) _saveBar(isDark),
                    ]),
        ),
      ),
    );
  }

  Widget _saveBar(bool isDark) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          padding: const EdgeInsets.all(10),
          decoration: JphUi.box(isDark),
          child: Row(children: [
            FilterTab(isDark: isDark, expand: true, selected: true, icon: Icons.check_rounded, label: _saving ? 'لحظة…' : 'احفظ ($_changes)', onTap: _saving ? null : _save),
            const SizedBox(width: 8),
            FilterTab(isDark: isDark, icon: Icons.undo_rounded, label: 'تراجع', onTap: _saving ? null : () => setState(() => _next = _permsOf(_role))),
          ]),
        ),
      );

  // ---------------------------------------------------------------------------------------------- the positions
  List<Widget> _positions(bool isDark) {
    final role = _role;
    return [
      PickSquares(isDark: isDark, minTile: 112, items: [
        for (final r in _roles)
          PickSquare('${r['nameAr']}', '${r['employees']} موظف · ${(r['perms'] as List).length} صلاحية', PickSquares.roleIcon(r['key'], r['base_key']),
              selected: r['key'] == _key, onTap: () => _pick('${r['key']}')),
        if (_canManage) PickSquare('وظيفة جديدة', '', Icons.add_rounded, color: Ar.grey, onTap: () => _then(() => _editPosition(null))),
      ]),
      if (role != null) ...[
        const SizedBox(height: 3),
        _head(isDark, role),
        if (_modules.isNotEmpty) ...[
          const SizedBox(height: 10),
          AppSearchField(hint: 'ابحث باسم الصلاحية أو القسم', onChanged: (v) => setState(() => _q = v.trim())),
          const SizedBox(height: 10),
          for (final m in _modules) ?_module(isDark, role, m),
        ],
      ],
    ];
  }

  Color _color(Map<String, dynamic> role) => PickSquares.colorAt(_roles.indexOf(role));

  Widget _head(bool isDark, Map<String, dynamic> role) {
    final c = _color(role), people = _emps.where((e) => e['roleKey'] == role['key']).toList();
    final lock = switch (role['lockedReason']) {
      'owner' => 'المالك عنده كل الصلاحيات دايمًا.',
      'own_profile' => 'دي وظيفتك: مش ممكن تعدّل صلاحياتك بنفسك.',
      _ => null,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: Glass.tile(isDark, r: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(PickSquares.roleIcon(role['key'], role['base_key']), color: JphUi.ink(isDark, c)),
          const SizedBox(width: 8),
          Expanded(child: pathText(isDark, '${role['nameAr']}', size: 16, w: FontWeight.w900)),
          // a system role is renamed by whoever manages the permissions only (the server's rule)
          if (_canManage && (role['builtin'] != true || PermissionsPage._canGrant))
            IconButton(tooltip: txs('تعديل الوظيفة'), icon: Icon(Icons.edit_rounded, size: 20, color: JphUi.ink(isDark, Ar.accent)), onPressed: () => _then(() => _editPosition(role))),
        ]),
        pathSub(isDark, [
          if (_perms.isEmpty) '${(role['perms'] as List).length} صلاحية' else '${_next.length} من ${_perms.length} صلاحية',
          if (role['base_name_ar'] != null) 'مبنية على ${role['base_name_ar']}',
          if (_emps.isEmpty) '${role['employees']} موظف',
        ].join(' · ')),
        if ('${role['description'] ?? ''}'.isNotEmpty) pathSub(isDark, '${role['description']}'),
        if (lock != null) pathSub(isDark, lock, color: JphUi.ink(isDark, Ar.amber)),
        if (_emps.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (people.isEmpty)
            pathSub(isDark, 'مفيش موظفين عليها')
          else
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in people)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(16)),
                  child: pathText(isDark, '${e['name']}', size: 12, w: FontWeight.w700),
                ),
            ]),
        ],
      ]),
    );
  }

  static const _moduleIcons = {
    'employees': Icons.badge_rounded, 'attendance': Icons.fingerprint_rounded, 'requests': Icons.event_note_rounded, 'performance': Icons.insights_rounded,
    'custody': Icons.inventory_2_rounded, 'finance': Icons.payments_rounded, 'cash': Icons.account_balance_wallet_rounded, 'commissions': Icons.percent_rounded,
    'sales': Icons.apartment_rounded, 'leads': Icons.groups_rounded, 'forms': Icons.description_rounded, 'notifications': Icons.notifications_rounded,
    'settings': Icons.settings_rounded,
  };

  /// one section: how much of it the position has; opened, a switch per permission (null: nothing in it matches the search)
  Widget? _module(bool isDark, Map<String, dynamic> role, Map<String, dynamic> m) {
    final key = '${m['key']}', all = _perms.where((p) => p.module == key).toList();
    final shown = _q.isEmpty || '${m['nameAr']}'.contains(_q) ? all : all.where((p) => p.name.contains(_q) || p.desc.contains(_q) || p.key.contains(_q)).toList();
    if (shown.isEmpty) return null;
    final n = all.where((p) => _next.contains(p.key)).length, open = _q.isNotEmpty || _open.contains(key);
    final editable = role['editable'] == true && !_saving;
    final mine = shown.where((p) => p.delegable).toList(), allOn = mine.every((p) => _next.contains(p.key));
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: Glass.tile(isDark, r: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => _open.contains(key) ? _open.remove(key) : _open.add(key)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: [
              Row(children: [
                Icon(_moduleIcons[key] ?? Icons.key_rounded, size: 19, color: n == 0 ? JphUi.sub(isDark) : JphUi.ink(isDark, Ar.accent)),
                const SizedBox(width: 9),
                Expanded(child: pathText(isDark, '${m['nameAr']}', size: 13.5, color: n == 0 ? JphUi.sub(isDark) : null)),
                pathSub(isDark, '$n من ${all.length}'),
                Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: JphUi.sub(isDark)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: n / all.length, minHeight: 5, color: _color(role), backgroundColor: JphUi.sub(isDark).withValues(alpha: 0.22)),
              ),
            ]),
          ),
        ),
        if (open) ...[
          if (editable && mine.length > 1)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => setState(() => _next = allOn ? _next.difference(mine.map((p) => p.key).toSet()) : {..._next, ...mine.map((p) => p.key)}),
                child: Text(allOn ? 'إلغاء كل القسم' : 'تحديد كل القسم'),
              ),
            ),
          for (final p in shown)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: pathText(isDark, p.name, size: 13.5, w: FontWeight.w700)),
                        if (p.sensitive) const Padding(padding: EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.shield_outlined, size: 15, color: Ar.amber)),
                      ]),
                      if (p.desc.isNotEmpty || !p.delegable)
                        Text([if (p.desc.isNotEmpty) p.desc, if (!p.delegable) 'مش معاك، فمش ممكن تديها'].join(' — '), style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark))),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: _next.contains(p.key),
                    activeColor: JphUi.primary(isDark),
                    onChanged: !editable || !p.delegable ? null : (v) => setState(() => _next = v ? {..._next, p.key} : _next.difference({p.key})),
                  ),
                ]),
              ),
            ),
        ],
      ]),
    );
  }

  InputDecoration _input(String label) => JphUi.field(Theme.of(context).brightness == Brightness.dark, label);

  Future<void> _editPosition(Map<String, dynamic>? r) async {
    final name = TextEditingController(text: '${r?['name_ar'] ?? ''}');
    final nameEn = TextEditingController(text: '${r?['name_en'] ?? ''}');
    final desc = TextEditingController(text: '${r?['description'] ?? ''}');
    String base = 'sales_employee';
    bool active = r?['active'] != false;
    final isDark = Provider.of<AppController>(context, listen: false).isDark;
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Padding(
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
              Text(r == null ? 'وظيفة جديدة' : 'تعديل الوظيفة', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(controller: name, decoration: _input('اسم الوظيفة *')),
              const SizedBox(height: 10),
              TextField(controller: nameEn, decoration: _input('الاسم بالإنجليزي')),
              const SizedBox(height: 10),
              TextField(controller: desc, maxLines: 2, decoration: _input('وصف مختصر')),
              const SizedBox(height: 10),
              if (r == null)
                DropdownButtonFormField<String>(
                  value: base,
                  decoration: _input('بتتبع أي دور في النظام؟ *'),
                  items: _baseRoles.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                  onChanged: (v) => set(() => base = v ?? base),
                ),
              if (r != null && r['builtin'] != true)
                Material(type: MaterialType.transparency, child: SwitchListTile(contentPadding: EdgeInsets.zero, value: active, title: const Text('الوظيفة شغالة'),
                    subtitle: const Text('لو وقفتها هتختفي من التطبيق كله. لازم مايكونش عليها موظفين.'), onChanged: (v) => set(() => active = v))),
              const SizedBox(height: 16),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () async {
                    if (name.text.trim().length < 2) {
                      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('اكتب اسم الوظيفة'), backgroundColor: Ar.red));
                      return;
                    }
                    final res = r == null
                        ? await ApiService.post({'action': 'add_position', 'nameAr': name.text.trim(), 'nameEn': nameEn.text.trim(), 'baseKey': base, 'description': desc.text.trim()})
                        : await ApiService.post({'action': 'update_position', 'key': r['key'], 'nameAr': name.text.trim(),
                            if (nameEn.text.trim().isNotEmpty) 'nameEn': nameEn.text.trim(), 'description': desc.text.trim(),
                            if (r['builtin'] != true) 'active': active});
                    snack(res);
                    if (res['success'] == true && ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('حفظ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16)),
                ),
              ),
            ]),
          ),
        ),
      )),
    );
    _load();
  }

  void snack(Map<String, dynamic> r) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${r['message'] ?? ''}'), backgroundColor: r['success'] == true ? Ar.green : Ar.red));
  }

  /// sensitive permissions are confirmed before anything is sent
  Future<bool> confirmSensitive(List<_Perm> changed, String what) async {
    final s = changed.where((p) => p.sensitive).toList();
    if (s.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تأكيد تغيير صلاحيات حساسة'),
        content: Text('$what\n\n${s.map((p) => '• ${p.name}').join('\n')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد')),
        ],
      ),
    );
    return ok == true;
  }

  /// grouped, searchable list of permissions (one ExpansionTile per module)
  Widget matrix({
    required String query,
    required Widget Function(_Perm p) row,
  }) {
    final q = query.trim();
    final byModule = <String, List<_Perm>>{};
    for (final p in _perms) {
      if (q.isNotEmpty && !p.name.contains(q) && !p.key.contains(q) && !_moduleName(p.module).contains(q) && !p.desc.contains(q)) continue;
      byModule.putIfAbsent(p.module, () => []).add(p);
    }
    final order = _modules.map((m) => '${m['key']}').toList();
    final keys = byModule.keys.toList()..sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    return Column(children: [
      for (final m in keys)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: q.isNotEmpty,
                tilePadding: EdgeInsets.zero,
                title: Text(_moduleName(m), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${byModule[m]!.length} صلاحية', style: const TextStyle(fontSize: 12)),
                children: [
                  ...byModule[m]!.map(row),
                ],
              ),
            ),
          ),
        ),
    ]);
  }
}

Widget _permTitle(_Perm p) => Row(children: [
      Flexible(child: Text(p.name)),
      if (p.sensitive) const Padding(padding: EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.shield_outlined, size: 15, color: Ar.amber)),
    ]);

/// «مقارنة» / «سجل التغييرات»: opened from the icons at the top
class _SubPage extends StatelessWidget {
  final String title;
  final Widget child;
  const _SubPage({required this.title, required this.child});

  @override
  Widget build(BuildContext context) => AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          body: child,
        ),
      );
}

// ------------------------------------------------------------------------------------------------ individual employees
class _EmployeesTab extends StatefulWidget {
  final _PermissionsPageState state;
  const _EmployeesTab({required this.state});
  @override
  State<_EmployeesTab> createState() => _EmployeesTabState();
}

class _EmployeesTabState extends State<_EmployeesTab> {
  List<Map<String, dynamic>> _list = [];
  bool _loading = true;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await _get('/permissions/employees', {'q': _q});
    if (!mounted) return;
    setState(() {
      _loading = false;
      _list = ((r['employees'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      AppSearchField(hint: 'ابحث باسم الموظف أو كوده', onChanged: (v) { _q = v; _load(); }),
      const SizedBox(height: 10),
      if (_loading) const Center(child: CircularProgressIndicator()),
      for (final e in _list)
        ListTile(
          title: Text('${e['name']}'),
          subtitle: Text([
            '${e['roleName']}',
            if ((e['granted'] ?? 0) > 0) '+${e['granted']} ممنوحة',
            if ((e['denied'] ?? 0) > 0) '−${e['denied']} ممنوعة',
          ].join(' • ')),
          trailing: const Icon(Icons.chevron_left_rounded),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => _EmployeeEditor(state: widget.state, id: '${e['id']}')));
            _load();
          },
        ),
    ]);
  }
}

class _EmployeeEditor extends StatefulWidget {
  final _PermissionsPageState state;
  final String id;
  const _EmployeeEditor({required this.state, required this.id});
  @override
  State<_EmployeeEditor> createState() => _EmployeeEditorState();
}

class _EmployeeEditorState extends State<_EmployeeEditor> {
  Map<String, dynamic>? _d;
  String _q = '';
  bool _onlyEffective = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await _get('/permissions/employees/${widget.id}');
    if (mounted) setState(() => _d = r['success'] == true ? r : {'error': r['message']});
  }

  Future<void> _set(_Perm p, String value) async {
    if (!await widget.state.confirmSensitive([p], 'تغيير صلاحية حساسة لـ ${_d?['employee']?['name']}:')) return;
    final r = await _put('/permissions/employees/${widget.id}', {'perm': p.key, 'value': value, 'confirm': true});
    widget.state.snack(r);
    _load();
  }

  Future<void> _reset() async {
    final ov = ((_d?['overrides'] as Map?) ?? const {}).keys.map((k) => '$k').toSet();
    if (ov.isEmpty) return;
    final changed = widget.state._perms.where((p) => ov.contains(p.key)).toList();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('رجوع لصلاحيات المسمى'),
      content: Text('هيتشال ${ov.length} استثناء فردي، والموظف يرجع لصلاحيات مسماه بالظبط.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
        ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد')),
      ],
    ));
    if (ok != true) return;
    final r = await _put('/permissions/employees/${widget.id}/reset', {'confirm': changed.isNotEmpty}, ok: 'رجع لصلاحيات المسمى ✅', post: true);
    widget.state.snack(r);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final emp = (d?['employee'] as Map?) ?? const {};
    final inherited = ((d?['inherited'] as List?) ?? const []).map((e) => '$e').toSet();
    final effective = ((d?['effective'] as List?) ?? const []).map((e) => '$e').toSet();
    final ov = ((d?['overrides'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final editable = d?['editable'] == true;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent, elevation: 0,
          title: Text('${emp['name'] ?? ''}'),
          actions: [if (editable && ov.isNotEmpty) TextButton(onPressed: _reset, child: const Text('رجوع للمسمى'))],
        ),
        body: d == null
            ? const Center(child: CircularProgressIndicator())
            : d['error'] != null
                ? Center(child: Text('${d['error']}'))
                : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                    Text('المسمى: ${emp['roleName']} • ${effective.length} صلاحية فعلية • ${ov.length} استثناء فردي'),
                    if (!editable)
                      Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                          d['lockedReason'] == 'self' ? 'دي صلاحياتك: مش ممكن تعدّلها بنفسك.' : 'حساب المالك عنده كل الصلاحيات دايمًا (مسار الاسترداد).',
                          style: const TextStyle(color: Ar.amber))),
                    const SizedBox(height: 6),
                    Wrap(spacing: 10, children: [
                      _Legend(color: AppColors.primary, text: 'موروث من المسمى'),
                      _Legend(color: Ar.green, text: 'ممنوح فرديًا'),
                      _Legend(color: Ar.red, text: 'ممنوع فرديًا'),
                    ]),
                    const SizedBox(height: 8),
                    AppSearchField(hint: 'ابحث باسم الصلاحية أو القسم', onChanged: (v) => setState(() => _q = v)),
                    SwitchListTile(contentPadding: EdgeInsets.zero, value: _onlyEffective, title: const Text('اعرض الصلاحيات الفعلية بس'),
                        onChanged: (v) => setState(() => _onlyEffective = v)),
                    widget.state.matrix(
                      query: _q,
                      row: (p) {
                        if (_onlyEffective && !effective.contains(p.key)) return const SizedBox.shrink();
                        final o = ov[p.key];
                        final on = effective.contains(p.key);
                        final color = o == 'allow' ? Ar.green : o == 'deny' ? Ar.red : on ? AppColors.primary : Ar.grey;
                        final src = o == 'allow' ? 'ممنوح فرديًا' : o == 'deny' ? 'ممنوع فرديًا' : inherited.contains(p.key) ? 'موروث من المسمى' : 'مش ممنوح';
                        return ListTile(
                          dense: true, contentPadding: EdgeInsets.zero,
                          leading: Icon(on ? Icons.check_circle_rounded : Icons.block_rounded, color: color, size: 20),
                          title: _permTitle(p),
                          subtitle: Text(src, style: TextStyle(fontSize: 11, color: color)),
                          trailing: !editable || !p.delegable
                              ? null
                              : DropdownButton<String>(
                                  value: o ?? 'inherit',
                                  underline: const SizedBox.shrink(),
                                  items: const [
                                    DropdownMenuItem(value: 'inherit', child: Text('حسب المسمى')),
                                    DropdownMenuItem(value: 'allow', child: Text('سماح')),
                                    DropdownMenuItem(value: 'deny', child: Text('منع')),
                                  ],
                                  onChanged: (v) { if (v != null && v != (o ?? 'inherit')) _set(p, v); },
                                ),
                        );
                      },
                    ),
                  ]),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String text;
  const _Legend({required this.color, required this.text});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 10, color: color), const SizedBox(width: 4), Text(text, style: const TextStyle(fontSize: 11)),
      ]);
}

// ------------------------------------------------------------------------------------------------ compare two profiles
class _CompareTab extends StatefulWidget {
  final _PermissionsPageState state;
  const _CompareTab({required this.state});
  @override
  State<_CompareTab> createState() => _CompareTabState();
}

class _CompareTabState extends State<_CompareTab> {
  String? _a, _b;

  @override
  Widget build(BuildContext context) {
    final roles = widget.state._roles;
    Set<String> permsOf(String? k) => ((roles.firstWhere((r) => r['key'] == k, orElse: () => {'perms': []})['perms'] as List?) ?? const [])
        .map((e) => '$e').toSet();
    final pa = permsOf(_a), pb = permsOf(_b);
    DropdownButtonFormField<String> pick(String? v, ValueChanged<String?> on, String label) => DropdownButtonFormField<String>(
          value: v, isExpanded: true,
          decoration: InputDecoration(labelText: txs(label), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), isDense: true),
          items: roles.map((r) => DropdownMenuItem(value: '${r['key']}', child: Text('${r['nameAr']}'))).toList(),
          onChanged: on,
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      pick(_a, (v) => setState(() => _a = v), 'الوظيفة الأولى'),
      const SizedBox(height: 10),
      pick(_b, (v) => setState(() => _b = v), 'الوظيفة التانية'),
      const SizedBox(height: 12),
      if (_a != null && _b != null) ...[
        Text('مشتركة: ${pa.intersection(pb).length} • في الأول بس: ${pa.difference(pb).length} • في التاني بس: ${pb.difference(pa).length}'),
        const SizedBox(height: 8),
        widget.state.matrix(
          query: '',
          row: (p) {
            final ia = pa.contains(p.key), ib = pb.contains(p.key);
            if (ia == ib) return const SizedBox.shrink();
            return ListTile(
              dense: true, contentPadding: EdgeInsets.zero,
              title: _permTitle(p),
              trailing: Text(ia ? 'الأول بس' : 'التاني بس', style: TextStyle(color: ia ? AppColors.primary : Ar.amber)),
            );
          },
        ),
      ],
    ]);
  }
}

// ------------------------------------------------------------------------------------------------ change history
class _AuditTab extends StatefulWidget {
  const _AuditTab();
  @override
  State<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<_AuditTab> {
  List<Map<String, dynamic>>? _rows;

  @override
  void initState() {
    super.initState();
    _get('/permissions/audit').then((r) {
      if (mounted) setState(() => _rows = ((r['entries'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList());
    });
  }

  String _v(dynamic x) {
    final v = x is Map ? '${x['value'] ?? ''}' : '';
    return const {'on': 'ممنوحة', 'off': 'مش ممنوحة', 'allow': 'سماح', 'deny': 'منع', 'inherit': 'حسب المسمى'}[v] ?? v;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) return const Center(child: Text('مفيش تغييرات لسه'));
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      itemCount: rows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final r = rows[i];
        final after = r['after'];
        final perm = after is Map ? '${after['perm'] ?? ''}' : '';
        final at = DateTime.tryParse('${r['at']}')?.toLocal();
        return ListTile(
          dense: true,
          title: Text('${r['targetName'] ?? r['entityId']} — ${perm.isEmpty ? r['action'] : perm}'),
          subtitle: Text([
            if (perm.isNotEmpty) '${_v(r['before'])} ← ${_v(after)}',
            'بواسطة ${r['actorName'] ?? '—'}',
            if (at != null) '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
          ].join(' • ')),
        );
      },
    );
  }
}
