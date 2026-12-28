// «دمج» on the lead's page (owner 2026-12-28): beside «استمارة تعارف», the management only; the other lead is one of the same
// salesman's; the main phone, the channel and the project are asked only where the two differ.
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
import 'package:jph_real_estate_hr/jph/pages/leads/lead_page.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_api.dart';

Map<String, dynamic> lead(String id, int no, String name, String phone, String channel, String project) => {
      'id': id, 'refNo': no, 'fullName': name, 'phone': phone, 'stage': 'following', 'kind': 'fresh', 'createdAt': '2026-12-01T10:00:00Z',
      'assignedTo': {'id': 'u1', 'name': 'اميره محمد'}, 'channel': {'id': channel, 'name': channel}, 'project': {'id': project, 'name': project},
    };
bool mayMerge = true;
String stage = 'following';
final asked = <Uri>[], sent = <(String, Map<String, dynamic>)>[];
final client = MockClient((r) async {
  http.Response j(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
  if (r.method != 'GET') {
    sent.add((r.url.path, r.body.isEmpty ? {} : jsonDecode(r.body) as Map<String, dynamic>));
    return j({'ok': true, 'leadId': 'L1'});
  }
  if (r.url.path == '/leads') asked.add(r.url);
  return j(switch (r.url.path) {
    '/leads/L1' => {'lead': {...lead('L1', 2987, 'سمر جمال', '01122997755', 'فيسبوك', 'اكسيس'), 'stage': stage}, 'can': {'act': true, 'merge': mayMerge}, 'actions': [], 'units': [], 'logs': [], 'referrals': []},
    '/leads' => {'leads': [lead('L1', 2987, 'سمر جمال', '01122997755', 'فيسبوك', 'اكسيس'), lead('L2', 2990, 'سمر محمد', '01000000002', 'فاليو عقار', 'اكسيس'),
        lead('L3', 2991, 'سمر تالت', '+201122997755', 'فيسبوك', 'اكسيس')]},
    '/leads/meta' => {'stages': [], 'projects': [], 'channels': [], 'campaigns': [], 'assignees': [], 'can': {}},
    _ => {},
  });
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 120));
  }
}

Future<void> open(WidgetTester t, {double width = 400}) async {
  SharedPreferences.setMockInitialValues({});
  asked.clear();
  sent.clear();
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
  LeadsMeta.clear();
  t.view.physicalSize = Size(width, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: const MaterialApp(home: Scaffold(body: LeadPage(leadId: 'L1', sheet: true)))));
  await settle(t);
}

void main() {
  setUp(() {
    mayMerge = true;
    stage = 'following';
  });

  for (final width in [320.0, 400.0, 1200.0]) {
    testWidgets('«دمج» is beside «استمارة تعارف» ($width)', (t) async {
      for (final s in ['following', 'met']) {
        stage = s;
        await t.pumpWidget(const SizedBox());
        await open(t, width: width);
        expect(t.getCenter(find.text('دمج')).dy, closeTo(t.getCenter(find.text('استمارة تعارف')).dy, 1), reason: s);
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a salesman does not have it', (t) async {
    mayMerge = false;
    await open(t);
    expect(find.text('استمارة تعارف'), findsOneWidget);
    expect(find.text('دمج'), findsNothing);
  });

  testWidgets('the same salesman\'s leads only; what differs is asked, then sent', (t) async {
    await open(t);
    await t.tap(find.text('دمج'));
    await settle(t);
    expect(asked.last.queryParameters['assignedTo'], 'u1');
    expect(find.text('سمر محمد'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'سمر جمال'), findsNothing, reason: 'not itself');
    await t.tap(find.text('سمر محمد'));
    await settle(t);
    expect(find.text('الرقم الرئيسي'), findsOneWidget);
    expect(find.text('القناة'), findsWidgets);
    expect(find.byKey(const ValueKey('merge-project-this')), findsNothing, reason: 'the same project');
    await t.tap(find.text('ادمج'));
    await settle(t);
    expect(sent, isEmpty, reason: 'not before the choices');
    await t.tap(find.byKey(const ValueKey('merge-phone-other')));
    await t.tap(find.byKey(const ValueKey('merge-channel-this')));
    await t.pump();
    await t.tap(find.text('ادمج'));
    await settle(t);
    expect(sent.single.$1, '/leads/L1/merge');
    expect(sent.single.$2, {'otherId': 'L2', 'phone': 'other', 'channel': 'this'});
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('the same number written another way is not asked about', (t) async {
    await open(t);
    await t.tap(find.text('دمج'));
    await settle(t);
    await t.tap(find.text('سمر تالت'));
    await settle(t);
    expect(find.text('الرقم الرئيسي'), findsNothing);
    await t.tap(find.text('ادمج'));
    await settle(t);
    expect(sent.single.$2, {'otherId': 'L3'});
    await t.pump(const Duration(seconds: 5));
  });
}
