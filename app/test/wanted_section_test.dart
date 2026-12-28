// «مطلوب» of the projects page: the clients' requests, who may see the client, the form (an existing client / a new one).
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
import 'package:jph_real_estate_hr/jph/pages/exclusive/exclusive_projects_page.dart';

final requests = [
  {'id': 'R1', 'leadId': 'L1', 'purpose': 'buy', 'unitType': 'شقة', 'place': 'الحي التاني', 'maxPrice': 3000000, 'minArea': 200, 'payment': 'any', 'source': 'lead', 'closed': false, 'closedByStage': false,
    'salesName': 'دنيا بدر', 'createdAt': DateTime.now().toUtc().toIso8601String(), 'sees': true, 'canWork': true, 'clientName': 'محمد البيه', 'phone': '01000000000', 'notes': 'دورين متشطب'},
  {'id': 'R2', 'leadId': 'L2', 'purpose': 'rent', 'unitType': 'محل', 'place': 'برج العرب', 'maxPrice': 7500, 'payment': 'any', 'source': 'valueaqar', 'closed': false, 'closedByStage': false,
    'salesName': 'چود هشام', 'createdAt': DateTime.now().toUtc().toIso8601String(), 'sees': false, 'canWork': false},
  {'id': 'R3', 'leadId': 'L3', 'purpose': 'buy', 'unitType': 'أرض', 'place': 'الساحل', 'payment': 'any', 'source': 'tab', 'closed': true, 'closedByStage': true,
    'salesName': 'چود هشام', 'createdAt': DateTime.now().toUtc().toIso8601String(), 'sees': true, 'canWork': true, 'clientName': 'سمير', 'phone': '011'},
];
final sent = <(String, Map<String, dynamic>)>[];
final client = MockClient((r) async {
  http.Response j(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});
  if (r.method != 'GET') {
    sent.add((r.url.path, jsonDecode(r.body) as Map<String, dynamic>));
    return j(r.url.path == '/leads' ? {'lead': {'id': 'NEW'}} : {'ok': true});
  }
  return j(switch (r.url.path) {
    '/leads/requests' => {'canAdd': true, 'canCreateLead': true, 'requests': requests},
    '/leads/meta' => {'projects': [{'id': 'p1', 'name': 'اكسيس'}], 'stages': [], 'can': {}},
    '/exclusive/projects' => {'projects': [], 'canSetup': false},
    _ => {},
  });
});

Future<void> settle(WidgetTester t) async { for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 150)); } }
Future<void> open(WidgetTester t, {double width = 420, bool wanted = false}) async {
  SharedPreferences.setMockInitialValues({});
  sent.clear();
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = {'exclusive.reserve'};
  t.view.physicalSize = Size(width, 1500); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: MaterialApp(home: ProjectsPage(wanted: wanted))));
  await settle(t);
  if (wanted) return;
  await t.tap(find.text('مطلوب'));
  await settle(t);
}

void main() {
  testWidgets('open requests, their filters; the client only where the server sent him', (t) async {
    await open(t);
    expect(find.text('شقة'), findsOneWidget);
    expect(find.textContaining('محمد البيه'), findsOneWidget);
    expect(find.text('السيلز: چود هشام'), findsOneWidget, reason: 'somebody else\'s client: his salesman only');
    expect(find.text('أرض'), findsNothing, reason: 'a closed one is under «اتقفل»');
    await t.ensureVisible(find.text('اتقفل'));
    await t.tap(find.text('اتقفل'));
    await settle(t);
    expect(find.text('أرض'), findsOneWidget);
    expect(find.text('شقة'), findsNothing);
  });

  testWidgets('a new client with his request: the lead once, then the request', (t) async {
    await open(t);
    await t.tap(find.text('إضافة طلب'));
    await settle(t);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(sent, isEmpty, reason: 'no client yet');
    await t.pump(const Duration(seconds: 5));
    await t.tap(find.text('عميل جديد'));
    await settle(t);
    Finder field(String l) => find.ancestor(of: find.text(l), matching: find.byType(TextField)).first;
    await t.enterText(field('اسم العميل'), 'سمير فؤاد');
    await t.enterText(field('الموبايل'), '01055555555');
    await t.tap(find.text('إيجار').last);
    await settle(t);
    expect(find.text('أقصى إيجار في الشهر'), findsOneWidget);
    await t.enterText(field('المكان (المدينة / الحي)'), 'برج العرب');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(sent.map((x) => x.$1), ['/leads', '/leads/NEW/request']);
    expect(sent.last.$2, containsPair('purpose', 'rent'));
    expect(sent.last.$2, containsPair('place', 'برج العرب'));
    expect(sent.last.$2, containsPair('fromTab', true));
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('closing one from its menu', (t) async {
    await open(t);
    await t.tap(find.byIcon(Icons.more_vert_rounded));
    await settle(t);
    await t.tap(find.text('اقفل الطلب'));
    await settle(t);
    expect(sent.single.$1, '/leads/L1/request/status');
    expect(sent.single.$2['open'], false);
    expect(sent.single.$2['id'], 'R1', reason: 'this one, not another of the same client');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('its notification opens the page on «مطلوب»', (t) async {
    await open(t, wanted: true);
    expect(find.text('إضافة طلب'), findsOneWidget);
    expect(find.text('شقة'), findsOneWidget);
  });

  for (final w in [320.0, 1200.0]) {
    testWidgets('fits at $w', (t) async => open(t, width: w));
  }
}
