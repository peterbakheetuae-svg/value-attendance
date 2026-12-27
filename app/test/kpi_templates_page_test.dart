// KPI templates by position (2026-12-21): the person chooses the KPIs and gives every weight and target; an inactive KPI
// cannot be chosen; the send button waits for weights totalling 100; what is sent is exactly what was typed.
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
import 'package:jph_real_estate_hr/jph/pages/multi_company/kpi_templates_page.dart';

http.Response _json(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});

final templates = {
  'installed': true,
  'templates': [
    {'id': 't1', 'role_key': 'sales', 'role_name': 'مبيعات', 'name': 'قالب المبيعات', 'note': null, 'applied_at': null, 'items': [
      {'kpiId': 'k1', 'key': 'calls', 'nameAr': 'المكالمات', 'active': true},
      {'kpiId': 'k2', 'key': 'meetings', 'nameAr': 'المقابلات', 'active': true},
      {'kpiId': 'k3', 'key': 'rentals', 'nameAr': 'الإيجارات', 'active': false},
    ]},
    {'id': 't2', 'role_key': 'manager', 'role_name': 'المدير', 'name': 'قالب المدير', 'note': null, 'applied_at': '2026-12-01', 'items': [
      {'kpiId': 'k1', 'key': 'calls', 'nameAr': 'المكالمات', 'active': true},
    ]},
  ],
};

void main() {
  final requests = <http.Request>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests.clear();
    final client = MockClient((r) async {
      requests.add(r);
      return r.method == 'GET' ? _json(templates) : _json({'set': {'id': 's1'}}, 201);
    });
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = {'kpi.config'};
  });

  test('ready only with active KPIs, positive weight and target, weights totalling 100', () {
    final a = KpiTemplateLine('a', 'A', active: true)..use = true..weight = '60'..target = '10';
    final b = KpiTemplateLine('b', 'B', active: true)..use = true..weight = '40'..target = '5';
    final off = KpiTemplateLine('c', 'C', active: false);
    expect(kpiTemplateTotal([a, b, off]), 100);
    expect(kpiTemplateReady([a, b, off]), isTrue);
    b.weight = '39.5';
    expect(kpiTemplateReady([a, b]), isFalse, reason: '99.5%');
    b.weight = '40';
    b.target = '0';
    expect(kpiTemplateReady([a, b]), isFalse, reason: 'a target above zero');
    b.target = '5';
    off..use = true..weight = '0'..target = '1';
    expect(kpiTemplateReady([a, b, off]), isFalse, reason: 'an inactive KPI is never sent');
    expect(kpiTemplateReady([]), isFalse);
  });

  testWidgets('apply: choose, type weights and targets, send exactly that', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppController(),
      child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KpiTemplatePage(roleKey: 'sales', roleName: 'مبيعات', current: 11))),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('قالب مؤشرات: مبيعات'), findsOneWidget);
    expect(find.text('قالب المدير'), findsNothing, reason: 'only the templates of this position');
    expect(find.byKey(const ValueKey('kpi-template-use-k3')), findsNothing, reason: 'an inactive KPI cannot be chosen');
    await tester.tap(find.text('مؤشرات لسه مش مفعّلة: 1'));
    await tester.pumpAndSettle();
    expect(find.text('• الإيجارات'), findsOneWidget);
    for (final k in ['k1', 'k2']) {
      await tester.tap(find.byKey(ValueKey('kpi-template-use-$k')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const ValueKey('kpi-template-weight-k1')), '70');
    await tester.enterText(find.byKey(const ValueKey('kpi-template-target-k1')), '300');
    await tester.enterText(find.byKey(const ValueKey('kpi-template-weight-k2')), '20');
    await tester.enterText(find.byKey(const ValueKey('kpi-template-target-k2')), '12');
    await tester.pumpAndSettle();
    expect(find.text('فاضل 10%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kpi-template-send')));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST'), isEmpty, reason: '90%');
    await tester.enterText(find.byKey(const ValueKey('kpi-template-weight-k2')), '30');
    await tester.pumpAndSettle();
    // the position has KPIs already: replacing them is asked first
    await tester.tap(find.byKey(const ValueKey('kpi-template-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('عليها 11 مؤشر شغال'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('kpi-template-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بدّلها'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final post = requests.singleWhere((r) => r.method == 'POST');
    expect(post.url.path, '/kpi/templates/t1/apply');
    expect(jsonDecode(post.body), {
      'items': [
        {'kpiId': 'k1', 'weight': 70.0, 'target': 300.0},
        {'kpiId': 'k2', 'weight': 30.0, 'target': 12.0},
      ],
    });
  });

  for (final (width, scale) in [(320.0, 1.0), (420.0, 1.4), (1200.0, 1.0)]) {
    testWidgets('fits at $width', (tester) async {
      tester.view.physicalSize = Size(width, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => AppController(),
        child: MaterialApp(
          builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!),
          home: const Directionality(textDirection: TextDirection.rtl, child: KpiTemplatePage(roleKey: 'sales', roleName: 'مبيعات', current: 11)),
        ),
      ));
      await tester.pumpAndSettle();
      for (final (k, v) in [('k1', '110'), ('k2', '0.5')]) {
        await tester.tap(find.byKey(ValueKey('kpi-template-use-$k')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(ValueKey('kpi-template-weight-$k')), v);
        await tester.pumpAndSettle();
      }
      expect(find.text('زيادة 10.5%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
