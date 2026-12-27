import 'package:flutter/material.dart' hide Text;

import 'jph_form_ui.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// Squares one of which is chosen (a position, a role, an employee — owner, 2026-12-27): its icon, its name, a line under it.
class PickSquare {
  final String name, sub;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  /// null: the next colour of the row
  final Color? color;
  const PickSquare(this.name, this.sub, this.icon, {this.selected = false, required this.onTap, this.color});
}

/// as many in a row as [minTile] allows (3 to 8) — every square of a row the same height
class PickSquares extends StatelessWidget {
  final bool isDark;
  final double minTile;
  final List<PickSquare> items;
  const PickSquares({super.key, required this.isDark, required this.items, this.minTile = 84});

  static const colors = [Color(0xFFB28DFF), Color(0xFFE38BC8), Color(0xFF7FB4E8), Color(0xFFF7A928), Color(0xFF3FC1C9), Color(0xFFFF6A3D), Color(0xFF4FCF73), Color(0xFFC99A76)];
  static Color colorAt(int i) => colors[i % colors.length];

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final n = (c.maxWidth / minTile).floor().clamp(3, 8);
        return Column(children: [
          for (var i = 0; i < items.length; i += n)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var j = i; j < i + n; j++) ...[
                    if (j > i) const SizedBox(width: 7),
                    Expanded(child: j < items.length ? _square(items[j], items[j].color ?? colorAt(j)) : const SizedBox()),
                  ],
                ]),
              ),
            ),
        ]);
      });

  Widget _square(PickSquare s, Color c) => Semantics(
        button: true,
        selected: s.selected,
        child: InkWell(
          onTap: s.onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 92),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            decoration: BoxDecoration(
              color: c.withValues(alpha: s.selected ? 0.30 : 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.withValues(alpha: s.selected ? 1 : 0.35), width: s.selected ? 2 : 1),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(s.icon, size: 20, color: JphUi.ink(isDark, c)),
              const SizedBox(height: 3),
              Text(s.name, textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, height: 1.3, fontWeight: FontWeight.w800, color: JphUi.text(isDark))),
              if (s.sub.isNotEmpty)
                Text(s.sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, height: 1.4, fontWeight: FontWeight.w700, color: JphUi.sub(isDark))),
            ]),
          ),
        ),
      );

  /// a position of the company takes its own icon, else its base role's
  static IconData roleIcon(Object? key, [Object? base]) {
    IconData? of(Object? k) => switch ('$k') {
          'owner' => Icons.workspace_premium_rounded,
          'manager' => Icons.shield_rounded,
          'hr_manager' => Icons.diversity_3_rounded,
          'accountant' => Icons.calculate_rounded,
          'admin_officer' => Icons.assignment_ind_rounded,
          'sales_manager' => Icons.supervisor_account_rounded,
          'sales_employee' => Icons.person_rounded,
          'office_services' => Icons.room_service_rounded,
          _ => null,
        };
    return of(key) ?? of(base) ?? Icons.badge_rounded;
  }
}
