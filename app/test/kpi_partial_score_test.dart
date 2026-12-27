// «مؤشرات الأداء» (owner 2026-12-25): a score made of some of the KPIs says how much of the weight it covers, and a
// value the app worked out by itself is marked «تلقائي».
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';
import 'package:jph_real_estate_hr/jph/pages/multi_company/kpi_page.dart';

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
Map<String, dynamic> _emp(String id, String name) => {'id': id, 'full_name': name, 'position_name': 'سيلز'};
Map<String, dynamic> _item(String name, num weight, num? ach, String source) =>
    {'id': name, 'nameAr': name, 'weight': weight, 'target': 100, 'actual': ach, 'achievementPercent': ach, 'state': ach == null ? 'not_evaluated' : 'in_progress', 'source': source};

void main() {
  test('partial: anything short of the whole weight', () {
    expect([kpiPartial(75), kpiPartial(100), kpiPartial(null)], [true, false, false]);
  });

  testWidgets('the list and the employee page say how much of the weight the score covers', (t) async {
    SharedPreferences.setMockInitialValues({});
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      if (r.url.path == '/kpi/overview') {
        return _json({'employees': [
          {'employee': _emp('e1', 'سيلز ناقص'), 'status': 'in_progress', 'weightedScore': 40.5, 'kpiCount': 3, 'evaluatedWeight': 75},
          {'employee': _emp('e2', 'سيلز كامل'), 'status': 'completed', 'weightedScore': 90, 'kpiCount': 3, 'evaluatedWeight': 100},
        ]});
      }
      if (r.url.path == '/kpi/employees/e1') {
        return _json({'current': {'weightedScore': 40.5, 'evaluatedWeight': 75, 'items': [_item('عدد المكالمات', 75, 54, 'auto'), _item('تقييم المدير', 25, null, 'manual')]}, 'trend': [], 'canEnter': false, 'change': null});
      }
      return _json({'definitions': [], 'sets': [], 'positions': [], 'roles': [], 'evaluations': []});
    }))..token = 'tok')..permissions = {'kpi.config', 'kpi.read_all'};
    t.view.physicalSize = const Size(400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KpiPage()))));
    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await t.tap(find.text('الأداء'));
    await settle();
    expect(find.text('من 75% من الوزن'), findsOneWidget, reason: 'the whole one says nothing');
    // the highest first; the average is of whoever has a result
    expect(t.getTopRight(find.text('سيلز كامل')).dx, greaterThan(t.getTopRight(find.text('سيلز ناقص')).dx));
    expect(find.text('متوسط الفريق 65.3%'), findsOneWidget);
    // readable on the background it is on, dark or light (WCAG AA: 4.5)
    final dark = Provider.of<AppController>(t.element(find.byType(KpiPage)), listen: false).isDark;
    for (final s in ['من 75% من الوزن', 'سيلز']) {
      final l = t.widget<RichText>(find.descendant(of: find.text(s).first, matching: find.byType(RichText))).text.style!.color!.computeLuminance();
      final b = (dark ? const Color(0xFF3A3A36) : Colors.white).computeLuminance();
      expect(((l > b ? l : b) + 0.05) / ((l > b ? b : l) + 0.05), greaterThan(4.5), reason: s);
    }
    await t.tap(find.text('سيلز ناقص'));
    await settle();
    expect(find.text('محسوبة من 75% بس من الوزن — الباقي لسه ما اتقيّمش'), findsOneWidget);
    expect(find.text('تلقائي'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
