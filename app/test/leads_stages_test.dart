// «المراحل» (owner 2026-12-27): the lead's path — stages in order, only the times that are set, a tap opens the edit.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_stages.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

final calls = <String>[];
Map<String, dynamic> _st(String key, String name, String kind, {int alert = 0, int delay = 0, bool active = true, bool builtin = true}) =>
    {'key': key, 'name': name, 'kind': kind, 'color': '#7FB4E8', 'alertMinutes': alert, 'delayMinutes': delay, 'active': active, 'builtin': builtin, 'sort': 1};

final client = MockClient((r) async {
  if (r.method != 'GET') calls.add('${r.method} ${r.url.path} ${r.body}');
  return http.Response.bytes(utf8.encode(jsonEncode(r.url.path == '/leads/stages'
      ? {'stages': [
          _st('new', 'جديد', 'new', delay: 10),
          _st('meeting', 'اجتماع', 'action', alert: 60, delay: 10),
          _st('interested', 'مهتم', 'action'),
          _st('x1', 'مرحلة خاصة بالشركة اسمها طويل جدا علشان نختبر العرض', 'action', active: false, builtin: false),
          _st('cancelled', 'إلغاء', 'lost'),
          _st('reservation', 'حجز', 'reserve'),
          _st('done_deal', 'صفقة مكتملة', 'won'),
        ]}
      : {'success': true})), 200, headers: {'content-type': 'application/json'});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  for (final (width, dark, scale) in [(320.0, true, 1.0), (420.0, false, 1.4), (1200.0, true, 1.0)]) {
    testWidgets('the path at $width', (t) async {
      SharedPreferences.setMockInitialValues({});
      calls.clear();
      JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
      t.view.physicalSize = Size(width, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChangeNotifierProvider(
        create: (_) => AppController(),
        child: MaterialApp(
          builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!),
          home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SingleChildScrollView(child: LeadsStagesView(isDark: dark)))),
        ),
      ));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.byType(DataTable), findsNothing);
      expect(find.text('تنبيه قبلها 1 ساعة · متأخر بعد 10 دقيقة'), findsOneWidget);
      expect(find.text('متأخر بعد 10 دقيقة'), findsOneWidget);
      expect(find.text('من غير تنبيه'), findsNWidgets(2));
      expect(find.text('موقوفة'), findsOneWidget);
      // in the order the server gives, the endings side by side after them
      expect(t.getTopLeft(find.text('جديد')).dy, lessThan(t.getTopLeft(find.text('اجتماع')).dy));
      expect(t.getTopLeft(find.text('مهتم')).dy, lessThan(t.getTopLeft(find.text('حجز')).dy));
      expect(t.getTopRight(find.text('إلغاء')).dx, greaterThan(t.getTopRight(find.text('حجز')).dx));

      // a working stage and an ending both open their edit and save to their own key
      for (final (name, key) in [('اجتماع', 'meeting'), ('حجز', 'reservation')]) {
        calls.clear();
        await t.tap(find.text(name));
        await settle(t);
        expect(find.text('المرحلة: $name'), findsOneWidget);
        await t.ensureVisible(find.text('حفظ'));
        await t.tap(find.text('حفظ'));
        await settle(t);
        expect(calls.single, startsWith('PATCH /leads/stages/$key '));
        await t.pump(const Duration(seconds: 5));
        await settle(t);
      }
      await t.tap(find.text('مرحلة جديدة'));
      await settle(t);
      expect(find.text('اسم المرحلة'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
