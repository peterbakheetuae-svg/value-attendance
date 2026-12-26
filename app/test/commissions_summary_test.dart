// «العمولات» (owner 2026-12-26): five squares; المحتملة, المستحقة and المستلمة open their lists; a failed read shows «—», never 0.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/commissions/commissions_page.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

bool summaryDown = false;

http.Response _json(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});

final client = MockClient((r) async {
  if (r.url.path == '/commissions/summary') {
    if (summaryDown) return _json({'error': {'code': 'internal', 'message': 'x'}}, 500);
    return _json({
      'scope': 'all',
      'potential': {'total': 18000, 'items': [
        {'id': 'a', 'projectName': 'سنترال بوينت', 'unitNo': 'G-F-16', 'employeeName': 'سيلز أول', 'role': 'sales', 'amount': 6000, 'expectedOn': '2027-01-15'},
        {'id': 'b', 'projectName': 'سنترال بوينت', 'unitNo': 'G-F-1', 'employeeName': 'سيلز تاني', 'role': 'sales', 'amount': 12000, 'expectedOn': null},
      ]},
      'due': {'total': 7500, 'items': [
        {'id': 'c', 'projectName': 'كيان', 'unitNo': 'A-1', 'employeeName': 'مدير المبيعات', 'role': 'manager', 'amount': 7500, 'period': '2026-12'},
      ]},
      'received': {'total': 4200, 'items': [
        {'id': 'd', 'projectName': 'كيان', 'unitNo': 'A-2', 'employeeName': 'سيلز أول', 'role': 'sales', 'amount': 4200, 'period': '2026-11', 'receivedAt': '2026-12-01T10:00:00Z'},
      ]},
    });
  }
  return _json({'requests': [], 'entitlements': [], 'employee': {'id': 'u1', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>[]});
});

Future<void> open(WidgetTester t, double width) async {
  t.view.physicalSize = Size(width, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(
      theme: ThemeData(fontFamily: 'Cairo'),
      home: const Directionality(textDirection: TextDirection.rtl, child: CommissionsPage(requestsOnly: true)),
    ),
  ));
  await settle(t);
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    summaryDown = false;
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
  });

  for (final w in [320.0, 400.0, 1280.0]) {
    testWidgets('five squares at $w: two a row on the phone (the last one full width), three on the computer; nothing overflows', (t) async {
      await open(t, w);
      final tops = [for (final s in ['عمولاتي المعتمدة', 'طلبات مستنية', 'العمولات المحتملة', 'العمولات المستحقة']) t.getRect(find.text(s)).top];
      expect(tops[1], closeTo(tops[0], 1));
      expect((tops[3] - tops[2]).abs() < 1, w < 700);
      expect(tops[2] > tops[0] + 1, w < 700);
      expect(t.getRect(find.text('العمولات المستلمة')).top, greaterThan(tops[0] + 1));
      if (w < 700) expect(t.getCenter(find.text('العمولات المستلمة')).dx, closeTo(w / 2, 1));
      expect(find.textContaining('4,200'), findsOneWidget);
      expect(find.textContaining('18,000'), findsOneWidget);
      expect(find.textContaining('7,500'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('each square opens who and which unit', (t) async {
    await open(t, 400);
    await t.tap(find.text('العمولات المحتملة'));
    await settle(t);
    expect(find.text('سيلز أول'), findsOneWidget);
    expect(find.text('سيلز تاني'), findsOneWidget);
    await t.tapAt(const Offset(200, 20));
    await settle(t);
    await t.tap(find.text('العمولات المستحقة'));
    await settle(t);
    expect(find.text('عمولة مدير مبيعات'), findsOneWidget);
    await t.tapAt(const Offset(200, 20));
    await settle(t);
    await t.tap(find.text('العمولات المستلمة'));
    await settle(t);
    expect(find.textContaining('اتسلمت:'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed read shows «—» and says so, never a zero', (t) async {
    summaryDown = true;
    await open(t, 400);
    expect(find.text('—'), findsNWidgets(3));
    expect(find.textContaining('مش قادر أحمّل المحتملة'), findsOneWidget);
  });
}
