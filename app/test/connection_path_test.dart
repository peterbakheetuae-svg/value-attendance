// «الربط» (owner 2026-12-27): «خط سير الليد» for Facebook, Value Aqar and WhatsApp — each on its own, a fault once and in
// words beside its fix, and every action of the old page still there.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_integrations.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

bool broken = true, partner = false;
Map<String, dynamic> oauth = {};
final calls = <String>[];

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
final client = MockClient((r) async {
  if (r.method != 'GET') calls.add('${r.method} ${r.url.path} ${r.body}');
  return _json(switch (r.url.path) {
    '/integrations' => {
        if (partner) 'partner': true,
        'valueaqar': partner ? null : {'active': true, 'hasKey': true, 'keyHint': 'ab…', 'lastAt': '2026-12-26T16:58:00'},
        'meta': {'active': true, 'hasToken': true, 'verifyToken': 'vt'},
        'metaPages': [{'id': '1', 'name': 'صفحة أولى', 'subscribed': true}, {'id': '2', 'name': 'صفحة تانية', 'subscribed': true}],
        'people': [{'id': 'p1', 'name': 'سيلز أول'}, {'id': 'p2', 'name': 'سيلز تاني'}],
        'campaigns': [{'id': 'c', 'name': 'حملة أولى', 'metaCampaignIds': ['999'], 'mode': 'turn', 'assignees': ['p1', 'p2']}],
        'projects': [{'id': 'x', 'name': 'مشروع', 'status': 'adopted', 'units': 3}],
        'routes': [{'id': 'r', 'target': 'default', 'mode': 'online', 'assignees': ['p1']}],
        'vaImport': true,
        'listings': [{'externalId': 'e1', 'code': 'VA-1', 'imported': null, 'draft': {'title': 'أرض'}}, {'externalId': 'e2', 'code': 'VA-2', 'imported': {'status': 'ok'}}],
        'agents': [{'externalId': 'a1', 'name': 'حساب مربوط', 'employee': {'name': 'سيلز أول'}, 'properties': 3}, {'externalId': 'a2', 'name': 'حساب سايب', 'employee': null, 'properties': 1}],
      },
    '/integrations/meta/oauth/status' => oauth,
    '/integrations/meta/campaigns/health' => {'campaigns': [broken ? {'id': '999', 'ok': false, 'error': '(#10)'} : {'id': '999', 'ok': true, 'leads': 7}]},
    '/integrations/whatsapp' => {
        'webhookPath': '/public/whatsapp/webhook', 'ready': {'secret': true, 'verifyToken': true}, 'queue': {'pending': 0, 'dead': broken ? 2 : 0, 'unknownNumber': 0},
        'numbers': [{'id': 'n1', 'companyName': 'شركة أولى', 'displayPhone': '+20 10', 'phoneNumberId': '55', 'active': true, 'hasToken': true, 'mode': 'turn', 'assignees': ['p1'], 'sentThisMonth': 5, 'welcomeOn': true}],
      },
    _ => {'campaigns': [], 'added': 0, 'employee': {'id': 'u1', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>[]},
  });
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> open(WidgetTester t, [double width = 420]) async {
  t.view.physicalSize = Size(width, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
        child: Scaffold(body: SingleChildScrollView(child: LeadsIntegrationsView(isDark: true))))),
  ));
  await settle(t);
}

Future<void> tap(WidgetTester t, String s) async {
  await t.tap(find.text(s).first);
  await settle(t);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    broken = true; partner = false; calls.clear();
    oauth = {'configured': true, 'connected': true, 'state': 'sync_succeeded', 'lastError': 'Insights 999 (x): Meta has no campaign'};
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
  });

  for (final w in [320.0, 420.0, 1200.0]) {
    testWidgets('the three connections at $w: nothing overflows, each on its own', (t) async {
      await open(t, w);
      expect(find.text('حساب فيسبوك'), findsOneWidget);
      expect(find.text('حساب الشركة على فاليو عقار'), findsNothing);
      await tap(t, 'متقدم');
      expect(find.text('Meta للشركات'), findsOneWidget);
      await tap(t, 'فاليو عقار');
      expect(find.text('حساب الشركة على فاليو عقار'), findsOneWidget);
      expect(find.text('Meta للشركات'), findsNothing, reason: 'متقدم closes with the section');
      await tap(t, 'متقدم');
      await tap(t, 'واتساب');
      expect(find.text('استقبال رسايل واتساب'), findsOneWidget);
      await tap(t, 'متقدم');
      await tap(t, 'شركة أولى');
      expect(find.text('حذف'), findsOneWidget);
    });
  }

  testWidgets('a refused campaign: said once, in Arabic, with its fix; Meta\'s English is not repeated', (t) async {
    await open(t);
    expect(find.textContaining('مش قادرين نقرا الحملة دي من Meta'), findsOneWidget);
    expect(find.textContaining('Meta has no campaign'), findsNothing);
    await tap(t, 'صحّح الرقم');
    expect(find.textContaining('رقم حملة Meta'), findsWidgets);
  });

  testWidgets('a healthy one: its leads, no fault; another connection error still shows', (t) async {
    broken = false;
    oauth['lastError'] = 'rate limit';
    oauth['missingRequired'] = ['leads_retrieval'];
    await open(t);
    expect(find.text('جابت 7 ليد'), findsOneWidget);
    expect(find.text('صحّح الرقم'), findsNothing);
    expect(find.text('rate limit'), findsOneWidget);
    expect(find.textContaining('leads_retrieval'), findsOneWidget);
    expect(find.text('إعادة الربط بفيسبوك'), findsOneWidget);
  });

  testWidgets('Facebook: the main button syncs; the pages open with their unlink; stop is under متقدم', (t) async {
    await open(t);
    await tap(t, 'اسحب الليدز دلوقتي');
    expect(calls.single, startsWith('POST /integrations/meta/sync'));
    // each page in its own square; one is taken off only from its own sheet
    expect(find.text('صفحة أولى'), findsOneWidget);
    await tap(t, 'صفحة تانية');
    expect(calls.length, 1, reason: 'opening a page changes nothing');
    await tap(t, 'شيل الصفحة');
    expect(calls.last, startsWith('POST /integrations/meta/pages/2/remove'));
    await tap(t, 'متقدم');
    await tap(t, 'إيقاف');
    expect(calls.last, 'PATCH /integrations/meta {"active":false}');
  });

  testWidgets('Value Aqar: what waits is named; each step opens its own list; sync', (t) async {
    await open(t);
    await tap(t, 'فاليو عقار');
    expect(find.text('عقارات جديدة مستنية الاستيراد: 1'), findsOneWidget);
    expect(find.textContaining('حساب سايب'), findsOneWidget);
    expect(find.text('استيراد'), findsNothing);
    await tap(t, 'عقارات جديدة مستنية الاستيراد: 1');
    expect(find.text('استيراد'), findsOneWidget);
    await tap(t, 'فريق السيلز: 1 مربوط من 2');
    expect(find.text('استيراد'), findsNothing, reason: 'one list at a time');
    expect(find.text('حساب مربوط'), findsOneWidget);
    await tap(t, 'توزيع الليدز');
    expect(find.text('قاعدة لمشروع / عقار'), findsOneWidget);
    await tap(t, 'مزامنة دلوقتي');
    expect(calls.single, startsWith('POST /integrations/valueaqar/resync'));
  });

  testWidgets('WhatsApp: failed messages can be retried; the number opens its own actions', (t) async {
    await open(t);
    await tap(t, 'واتساب');
    await tap(t, 'عيد اللي فشل');
    expect(calls.single, startsWith('POST /integrations/whatsapp/retry'));
    expect(find.text('5 / 1000'), findsOneWidget);
    await tap(t, 'شركة أولى');
    await tap(t, 'فحص وتفعيل');
    expect(calls.last, startsWith('POST /integrations/whatsapp/numbers/n1/connect'));
  });

  testWidgets('a marketing company keeps its own view', (t) async {
    partner = true;
    await open(t);
    expect(find.text('حملة جديدة'), findsOneWidget);
    expect(find.text('واتساب'), findsNothing);
    expect(find.text('متقدم'), findsNothing);
  });
}
