// «صلاحيات الأدوار» (owner 2026-12-27): one role or one employee at a time; a switch saves that role's permission only, a
// refused save goes back, and an employee's exception is told apart from what the role gives.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_permissions.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

final calls = <String>[];
bool refuse = false;

http.Response _json(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});
final client = MockClient((r) async {
  if (r.method != 'GET') {
    calls.add('${r.method} ${r.url.path} ${r.body}');
    return refuse ? _json({'error': {'code': 'forbidden', 'message': 'مرفوض'}}, 403) : _json({'ok': true});
  }
  return _json(r.url.path == '/leads/permissions'
      ? {
          'perms': [
            {'key': 'leads.own', 'ar': 'يشتغل على ليدز (سيلز)', 'group': 'العملاء'},
            {'key': 'leads.config', 'ar': 'إعدادات الليدز (القنوات، الحملات، أسباب الإلغاء، القوالب)', 'group': 'الإعدادات'},
            {'key': 'deals.view', 'ar': 'عرض صفحة الصفقات', 'group': 'الصفقات'},
          ],
          'roles': [
            {'key': 'manager', 'name': 'المدير', 'perms': ['leads.own', 'leads.config', 'deals.view']},
            {'key': 'x1', 'name': 'وظيفة اسمها طويل جدا', 'base': 'accountant', 'perms': []},
            for (var i = 0; i < 5; i++) {'key': 'r$i', 'name': 'دور $i', 'perms': []},
            {'key': 'sales_employee', 'name': 'سيلز', 'perms': ['leads.own', 'deals.view']},
          ],
          'employees': [
            {'id': 'e1', 'name': 'موظف أول', 'role': 'سيلز', 'roleKey': 'sales_employee', 'overrides': {'leads.config': true, 'deals.view': false}},
            {'id': 'e2', 'name': 'موظف تاني', 'role': 'سيلز', 'roleKey': 'sales_employee', 'overrides': {}},
          ],
        }
      : {});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> open(WidgetTester t, double width, {bool dark = true, double scale = 1}) async {
  SharedPreferences.setMockInitialValues({});
  calls.clear();
  refuse = false;
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
  t.view.physicalSize = Size(width, 2200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(
      builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SingleChildScrollView(child: LeadsPermissionsView(isDark: dark)))),
    ),
  ));
  await settle(t);
}

bool sw(WidgetTester t, int i) => t.widget<Switch>(find.byType(Switch).at(i)).value;

void main() {
  for (final (w, dark, scale) in [(320.0, true, 1.0), (420.0, false, 1.4), (1200.0, true, 1.0)]) {
    testWidgets('both views fit at $w', (t) async {
      await open(t, w, dark: dark, scale: scale);
      expect(find.text('3 من 3'), findsOneWidget);
      expect(find.text('2 من 3'), findsOneWidget);
      await t.tap(find.text('موظف بعينه'));
      await settle(t);
      await t.tap(find.text('موظف أول'));
      await settle(t);
      expect(find.text('استثناء: مسموح'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a role: the switches are its own; one tap saves one permission', (t) async {
    await open(t, 420);
    await t.tap(find.text('سيلز'));
    await settle(t);
    expect([for (var i = 0; i < 3; i++) sw(t, i)], [true, false, true]);
    await t.tap(find.byType(Switch).at(1));
    await settle(t);
    expect(calls, ['PUT /leads/permissions/role {"role":"sales_employee","perm":"leads.config","on":true}']);
    expect(sw(t, 1), isTrue);
    expect(find.text('3 من 3'), findsNWidgets(2));
  });

  testWidgets('a refused change goes back to what the server has', (t) async {
    await open(t, 420);
    refuse = true;
    await t.tap(find.byType(Switch).first);
    await settle(t);
    expect(calls, hasLength(1));
    expect(sw(t, 0), isTrue);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  });

  testWidgets('an employee: the role, his exceptions, and back to the role', (t) async {
    await open(t, 420);
    await t.tap(find.text('موظف بعينه'));
    await settle(t);
    expect(find.text('استثناءات: 2'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    await t.tap(find.text('موظف أول'));
    await settle(t);
    expect(find.text('مسموح'), findsOneWidget);
    expect(find.text('استثناء: مسموح'), findsOneWidget);
    await t.tap(find.text('استثناء: ممنوع'));
    await settle(t);
    await t.tap(find.text('زي دوره (مسموح)'));
    await settle(t);
    expect(calls, ['PUT /leads/permissions/employee {"employeeId":"e1","perm":"deals.view","value":"inherit"}']);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  });
}
