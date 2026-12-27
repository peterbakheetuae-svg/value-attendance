import 'package:flutter/material.dart' hide Text;

import '../../widgets/filter_tab.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../../widgets/pick_squares.dart';
import 'connection_path.dart' show pathText, pathSub;
import 'leads_api.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// الإعدادات / التحكم في الوصول / صلاحيات الأدوار (like Elite): what every role may do on the sales board, then
/// exceptions for one employee (allowed / denied on top of his role). The owner only; the owner role always has all.
/// 2026-12-27 (owner): one role — or one employee — at a time, its permissions in their groups; no table to drag sideways.
class LeadsPermissionsView extends StatefulWidget {
  final bool isDark;
  const LeadsPermissionsView({super.key, required this.isDark});

  @override
  State<LeadsPermissionsView> createState() => _LeadsPermissionsViewState();
}

class _LeadsPermissionsViewState extends State<LeadsPermissionsView> {
  Map<String, dynamic> _d = {};
  bool _loading = true;
  String? _role, _emp;
  bool _people = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/leads/permissions');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _d = r;
    });
  }

  bool get isDark => widget.isDark;

  Future<void> _setRole(String role, String perm, bool on) async {
    final k = '$role/$perm';
    if (_busy.contains(k)) return;
    setState(() {
      _busy.add(k);
      for (final r in ll(_d['roles'])) {
        if (r['key'] == role) {
          final p = List<String>.from((r['perms'] as List?) ?? const []);
          on ? p.add(perm) : p.remove(perm);
          r['perms'] = p;
        }
      }
    });
    final r = await lpost('/leads/permissions/role', {'role': role, 'perm': perm, 'on': on}, method: 'put');
    if (!mounted) return;
    setState(() => _busy.remove(k));
    if (r['success'] != true) {
      JphUi.toast(context, r);
      _load();
    }
  }

  Future<void> _setEmp(String id, String perm, String value) async {
    final r = await lpost('/leads/permissions/employee', {'employeeId': id, 'perm': perm, 'value': value}, method: 'put', ok: tr('اتحفظ ✅'));
    if (!mounted) return;
    JphUi.toast(context, r);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()));
    if (_d['success'] == false) return Text('${_d['message']}', style: TextStyle(color: JphUi.sub(isDark)));
    final perms = ll(_d['perms']);
    final roles = ll(_d['roles']);
    final emps = ll(_d['employees']);
    final role = roles.where((r) => r['key'] == _role).firstOrNull ?? roles.firstOrNull;
    final emp = emps.where((e) => e['id'] == _emp).firstOrNull;
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final p in perms) {
      (groups['${p['group']}'] ??= []).add(p);
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          FilterTab(isDark: isDark, expand: true, selected: !_people, icon: Icons.admin_panel_settings_rounded, label: tr('الأدوار'), onTap: () => setState(() => _people = false)),
          const SizedBox(width: 8),
          FilterTab(isDark: isDark, expand: true, selected: _people, icon: Icons.person_rounded, label: tr('موظف بعينه'), onTap: () => setState(() => _people = true)),
        ]),
        const SizedBox(height: 10),
        pathSub(isDark, _people ? tr('الموظف بياخد صلاحيات دوره، إلا لو سمحت له أو منعته من صلاحية بعينها.') : tr('المالك عنده كل الصلاحيات دايمًا.')),
        const SizedBox(height: 10),
        if (!_people) ...[
          PickSquares(isDark: isDark, items: [
            for (final r in roles)
              PickSquare('${r['name']}', _of(_granted(r, perms), perms.length), PickSquares.roleIcon(r['key'], r['base']),
                  selected: r == role, onTap: () => setState(() => _role = '${r['key']}')),
          ]),
          if (role != null)
            for (final g in groups.entries)
              ..._group(g.key, _of(_granted(role, g.value), g.value.length), [for (final p in g.value) _roleRow(role, p)]),
        ] else ...[
          PickSquares(isDark: isDark, items: [
            for (final e in emps)
              PickSquare('${e['name']}', lm(e['overrides']).isEmpty ? '${e['role'] ?? ''}' : '${tr('استثناءات')}: ${lm(e['overrides']).length}', Icons.person_rounded,
                  selected: e == emp, onTap: () => setState(() => _emp = '${e['id']}')),
          ]),
          if (emp == null)
            Padding(padding: const EdgeInsets.only(top: 14), child: pathSub(isDark, tr('اختار موظف علشان تشوف صلاحياته.')))
          else
            for (final g in groups.entries) ..._group(g.key, '', [for (final p in g.value) _empRow(emp, p, roles)]),
        ],
      ]),
    );
  }

  IconData _groupIcon(String g) => switch (g) {
        'العملاء' => Icons.groups_rounded,
        'البيانات' => Icons.table_chart_rounded,
        'المهام' => Icons.task_alt_rounded,
        'الإعدادات' => Icons.settings_rounded,
        'الصفقات' => Icons.handshake_rounded,
        _ => Icons.key_rounded,
      };

  bool _has(Map<String, dynamic>? role, Map<String, dynamic> p) => ((role?['perms'] as List?) ?? const []).contains(p['key']);
  int _granted(Map<String, dynamic> role, List<Map<String, dynamic>> perms) => perms.where((p) => _has(role, p)).length;
  String _of(int n, int all) => LeadsTr.lang == 'ar' ? '$n من $all' : '$n / $all';

  List<Widget> _group(String name, String count, List<Widget> rows) => [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Row(children: [
            Icon(_groupIcon(name), size: 18, color: JphUi.ink(isDark, Ar.accent)),
            const SizedBox(width: 6),
            Expanded(child: pathText(isDark, tr(name), w: FontWeight.w900)),
            pathSub(isDark, count),
          ]),
        ),
        Container(decoration: Glass.tile(isDark, r: 14), padding: const EdgeInsets.symmetric(vertical: 2), child: Column(children: rows)),
      ];

  Widget _row(String name, bool on, Widget trailing) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: Row(children: [
            Expanded(child: pathText(isDark, tr(name), size: 13.5, w: FontWeight.w700, color: on ? null : JphUi.sub(isDark))),
            const SizedBox(width: 8),
            trailing,
          ]),
        ),
      );

  Widget _roleRow(Map<String, dynamic> role, Map<String, dynamic> p) {
    final on = _has(role, p);
    return MergeSemantics(child: _row('${p['ar']}', on, Switch(value: on, activeColor: JphUi.primary(isDark), onChanged: (v) => _setRole('${role['key']}', '${p['key']}', v))));
  }

  /// what he may do, and from where: his role, or an exception of his own; a tap changes it
  Widget _empRow(Map<String, dynamic> e, Map<String, dynamic> p, List<Map<String, dynamic>> roles) {
    final inherited = _has(roles.where((r) => r['key'] == e['roleKey']).firstOrNull, p);
    final ov = lm(e['overrides'])[p['key']];
    final on = ov == null ? inherited : ov == true;
    final role = '${tr('زي دوره')} (${inherited ? tr('مسموح') : tr('ممنوع')})';
    return _row('${p['ar']}', on, PopupMenuButton<String>(
      tooltip: tr('تعديل'),
      initialValue: ov == null ? 'inherit' : (on ? 'allow' : 'deny'),
      onSelected: (v) => _setEmp('${e['id']}', '${p['key']}', v),
      itemBuilder: (_) => [
        PopupMenuItem(value: 'inherit', child: Text(role)),
        PopupMenuItem(value: 'allow', child: Text(tr('اسمح له'))),
        PopupMenuItem(value: 'deny', child: Text(tr('امنعه'))),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          pill(ov == null ? (on ? tr('مسموح') : tr('ممنوع')) : (on ? tr('استثناء: مسموح') : tr('استثناء: ممنوع')), ov == null ? (on ? Ar.green : Ar.grey) : (on ? Ar.amber : Ar.red)),
          Icon(Icons.expand_more_rounded, size: 20, color: JphUi.sub(isDark)),
        ]),
      ),
    ));
  }
}
