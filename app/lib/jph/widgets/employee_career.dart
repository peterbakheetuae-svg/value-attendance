import 'package:flutter/material.dart' hide Text;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

import '../pages/leads/leads_api.dart' show lget, ll, lpost;
import '../services/api_service.dart';
import 'glass_dialog.dart';
import 'jph_form_ui.dart';

/// «المدير العام»: one person or more (149). [all] = the owners / managers, [ids] = the chosen ones in their order.
class GeneralManagersField extends StatelessWidget {
  final bool isDark;
  final List<Map<String, dynamic>> all;
  final List<String> ids;
  final String fallback;
  final ValueChanged<List<String>>? onChanged;
  const GeneralManagersField({super.key, required this.isDark, required this.all, required this.ids, this.fallback = '', this.onChanged});

  @override
  Widget build(BuildContext context) {
    final names = [for (final id in ids) ...all.where((m) => m['id'] == id).map((m) => '${m['name']}')].join('، ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: JphUi.picker(
        isDark: isDark,
        icon: Icons.account_tree_rounded,
        iconColor: isDark ? Colors.white70 : Colors.black54,
        label: 'المدير العام (واحد أو أكتر)',
        value: names.isNotEmpty ? names : (fallback.isNotEmpty ? fallback : 'غير محدد'),
        onTap: onChanged == null ? null : () => _pick(context),
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final sel = [...ids];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => GlassAlertDialog(
          title: const Text('المدير العام'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final m in all)
              CheckboxListTile(
                value: sel.contains(m['id']),
                title: Text('${m['name']}', style: TextStyle(color: JphUi.text(isDark), fontWeight: FontWeight.w700)),
                onChanged: (v) => set(() => v == true ? sel.add('${m['id']}') : sel.remove(m['id'])),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تمام')),
          ],
        ),
      ),
    );
    if (ok == true) onChanged!(sel);
  }
}

/// «المسار الوظيفي»: what he was and what he became, by whom and when — and «ترقية لتيم ليدر» for a salesperson.
class EmployeeCareerBox extends StatefulWidget {
  final bool isDark;
  final String employeeId, name, positionKey;
  final bool canPromote;
  final VoidCallback? onPromoted;
  const EmployeeCareerBox({super.key, required this.isDark, required this.employeeId, required this.name, required this.positionKey,
      this.canPromote = false, this.onPromoted});
  @override
  State<EmployeeCareerBox> createState() => _EmployeeCareerBoxState();
}

class _EmployeeCareerBoxState extends State<EmployeeCareerBox> {
  List<Map<String, dynamic>> _items = [];
  late bool _sales = widget.positionKey == 'sales_employee';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await lget('/employees/${widget.employeeId}/positions');
    if (mounted && r['success'] != false) setState(() => _items = ll(r['items']));
  }

  Future<void> _promote() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassAlertDialog(
        title: const Text('ترقية لتيم ليدر'),
        content: Text('ترقية ${widget.name} من سيلز لتيم ليدر؟ كل الليدز والحجوزات والعمولات القديمة هتفضل زي ما هي، وهيقدر يشوف ليدز فريقه.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ترقية')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await lpost('/employees/${widget.employeeId}', {'position': 'team_leader'}, method: 'patch', ok: 'اتعملت الترقية ✅');
    if (!mounted) return;
    JphUi.toast(context, r);
    setState(() {
      _busy = false;
      if (r['success'] == true) _sales = false;
    });
    if (r['success'] != true) return;
    widget.onPromoted?.call();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.timeline_rounded, color: JphUi.primary(isDark)),
          const SizedBox(width: 8),
          Expanded(child: Text('المسار الوظيفي', style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark)))),
        ]),
        for (final (i, x) in _items.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 5, left: 8, right: 4),
                child: Icon(i == 0 ? Icons.circle : Icons.circle_outlined, size: 11, color: i == 0 ? JphUi.primary(isDark) : JphUi.sub(isDark)),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x['from'] == null ? 'بداية الشغل: ${x['to']}' : 'كان ${x['from']} وبقى ${x['to']}',
                      style: TextStyle(fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
                  Text(x['byName'] == null ? JphUi.date(x['at']) : '${JphUi.date(x['at'])} — بواسطة ${x['byName']}',
                      style: TextStyle(fontSize: 12, color: JphUi.sub(isDark))),
                ]),
              ),
            ]),
          ),
        if (_sales && widget.canPromote && ApiService.can('employee.edit')) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _promote,
            icon: const Icon(Icons.military_tech_rounded),
            label: const Text('ترقية لتيم ليدر'),
          ),
        ],
      ]),
    );
  }
}
