// «مؤشرات الأداء والتقييم» (owner 2026-12-27): one position at a time with how its 100% is shared, a ring per employee, and
// the evaluations; what is saved is exactly what was typed.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/multi_company/kpi_page.dart';
import 'package:jph_real_estate_hr/jph/pages/multi_company/kpi_periods_page.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

final calls = <String>[];
List evaluations = [];
final client = MockClient((r) async {
  if (r.method != 'GET') calls.add('${r.method} ${r.url.path} ${r.body}');
  return http.Response.bytes(utf8.encode(jsonEncode(switch (r.url.path) {
    '/positions' => {'positions': [
        {'key': 'owner', 'name_ar': 'المالك'}, {'key': 'manager', 'name_ar': 'المدير'}, {'key': 'x', 'name_ar': 'وظيفة اسمها طويل شوية', 'base_key': 'accountant'}, {'key': 'sales_employee', 'name_ar': 'سيلز'}]},
    '/kpi/definitions' => {'definitions': [{'id': 'k1', 'name_ar': 'المكالمات', 'measurement_type': 'count', 'active': true}, {'id': 'k2', 'name_ar': 'الحضور', 'measurement_type': 'percent', 'active': true}]},
    '/kpi/sets' => {'sets': [{'position_key': 'sales_employee', 'name': 'x', 'version': 3, 'items': [
        {'kpiId': 'k1', 'nameAr': 'المكالمات', 'target': 200, 'weight': 95, 'measurementType': 'count'}, {'kpiId': 'k2', 'nameAr': 'الحضور', 'target': 100, 'weight': 5, 'measurementType': 'percent'}]}]},
    '/kpi/overview' => {'employees': [
        for (var i = 0; i < 5; i++) {'employee': {'id': 'e$i', 'full_name': 'موظف اسمه طويل $i', 'position_name': 'سيلز'}, 'weightedScore': i == 0 ? null : i * 30, 'kpiCount': i == 0 ? 0 : 2, 'evaluatedWeight': 75},
      ]},
    '/evaluations' => {'evaluations': evaluations},
    '/kpi/templates' => {'installed': true, 'templates': [{'id': 't', 'role_key': 'sales_employee', 'role_name': 'سيلز', 'name': 'قالب', 'items': [{'kpiId': 'k1', 'nameAr': 'المكالمات', 'active': true}]}]},
    '/kpi/periods' => {'installed': true, 'canManage': true, 'periods': []},
    final p when p.startsWith('/kpi/employees/') => {'current': {'items': []}, 'trend': []},
    _ => {'ok': true},
  })), 200, headers: {'content-type': 'application/json'});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester t, {double width = 420, double scale = 1, Set<String> perms = const {'kpi.config', 'kpi.read_all', 'evaluation.write_all'}}) async {
  SharedPreferences.setMockInitialValues({});
  calls.clear();
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = perms;
  t.view.physicalSize = Size(width, 1700);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!), home: const KpiPage()),
  ));
  await settle(t);
}

Future<void> tap(WidgetTester t, String s) async {
  await t.tap(find.text(s).first);
  await settle(t);
}

void main() {
  for (final (w, scale) in [(320.0, 1.0), (420.0, 1.4), (1200.0, 1.0)]) {
    testWidgets('the three tabs fit at $w', (t) async {
      evaluations = [
        {'id': 'v', 'employee_name': 'موظف', 'period': '2026-12-01', 'status': 'draft', 'evaluator_kind': 'owner', 'evaluator_name': 'المالك', 'overallPercent': 72.5},
      ];
      await open(t, width: w, scale: scale);
      expect(t.takeException(), isNull);
      await tap(t, 'قفل الشهور');
      expect(find.byType(KpiMonthsView), findsOneWidget);
      expect(t.takeException(), isNull);
      await tap(t, 'الأداء'); // a section closes the months
      expect(find.byType(KpiMonthsView), findsNothing);
      expect(find.text('متوسط الفريق 75%'), findsOneWidget);
      expect(find.text('بدون مؤشرات'), findsOneWidget);
      expect(t.takeException(), isNull);
      await tap(t, 'التقييمات');
      expect(find.text('مسودة'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('opens on a position that has KPIs; editing sends its own set', (t) async {
    await open(t);
    expect(find.text('المالك'), findsNothing);
    expect(find.text('2 مؤشر · نسخة 3'), findsOneWidget);
    expect(find.text('الهدف 200'), findsOneWidget);
    expect(find.text('الهدف 100%'), findsOneWidget);
    await tap(t, 'عدّل المؤشرات');
    await t.enterText(find.widgetWithText(TextField, '95'), '90');
    await t.enterText(find.widgetWithText(TextField, '5'), '10');
    await t.pump();
    await tap(t, 'حفظ المؤشرات');
    final set = calls.singleWhere((c) => c.startsWith('POST /kpi/sets '));
    expect(set, contains('"positionKey":"sales_employee"'));
    expect(jsonDecode(set.substring('POST /kpi/sets '.length))['items'], [{'kpiId': 'k1', 'weight': 90.0, 'target': 200.0}, {'kpiId': 'k2', 'weight': 10.0, 'target': 100.0}]);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a position without KPIs says so; without the permission nothing is offered', (t) async {
    await open(t, perms: const {'kpi.read_all'});
    expect(find.text('عدّل المؤشرات'), findsNothing);
    expect(find.text('ابدأ من قالب'), findsNothing);
    await tap(t, 'المدير');
    expect(find.textContaining('لسه مفيش مؤشرات للوظيفة دي'), findsOneWidget);
    evaluations = [];
    await tap(t, 'التقييمات');
    expect(find.text('مفيش تقييمات لسه'), findsOneWidget);
    expect(find.text('تقييم جديد'), findsNothing);
  });

  testWidgets('a template is offered where there is one; a new KPI from inside the editing keeps what was typed', (t) async {
    await open(t);
    await tap(t, 'المدير');
    expect(find.text('حدد المؤشرات'), findsOneWidget);
    expect(find.text('ابدأ من قالب'), findsNothing);
    await tap(t, 'سيلز');
    await tap(t, 'عدّل المؤشرات');
    await t.enterText(find.widgetWithText(TextField, '95'), '91');
    await tap(t, 'مؤشر جديد');
    await t.enterText(find.widgetWithText(TextField, 'اسم المؤشر *'), 'مؤشر تجربة');
    await tap(t, 'حفظ');
    expect(calls.where((c) => c.startsWith('POST /kpi/definitions ')), hasLength(1));
    expect(find.widgetWithText(TextField, '91'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.tapAt(const Offset(10, 60));
    await settle(t);
    await tap(t, 'ابدأ من قالب');
    expect(find.text('قالب مؤشرات: سيلز'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('an employee: his own performance and evaluations, nothing to close, no positions', (t) async {
    await open(t, perms: const {});
    expect(KpiPage.canOpen, isFalse);
    expect(find.text('المؤشرات'), findsNothing);
    expect(find.text('قفل الشهور'), findsNothing);
    expect(find.text('الأداء'), findsOneWidget);
    expect(find.text('التقييمات'), findsOneWidget);
  });
}
