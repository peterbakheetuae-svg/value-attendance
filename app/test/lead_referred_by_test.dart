// «ترشيح من عميل» in the lead's form: «بواسطة» shows with that channel only, and its name is sent.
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

final meta = <String, dynamic>{
  'projects': [{'id': 'p1', 'name': 'اكسيس'}], 'campaigns': [], 'assignees': [], 'can': <String, dynamic>{},
  'channels': [{'id': 'c1', 'name': 'فيسبوك'}, {'id': 'c2', 'name': 'ترشيح من عميل'}],
};
Map<String, dynamic>? sent;
const label = 'بواسطة (اسم العميل المرشّح)';

Future<void> settle(WidgetTester t) async { for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 150)); } }

Future<void> open(WidgetTester t, {Map<String, dynamic>? lead}) async {
  SharedPreferences.setMockInitialValues({});
  sent = null;
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
    if (r.method != 'GET') sent = jsonDecode(r.body) as Map<String, dynamic>;
    return http.Response('{}', 200, headers: {'content-type': 'application/json'});
  }))..token = 'tok');
  t.view.physicalSize = const Size(500, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: MaterialApp(home: Scaffold(body: Builder(builder: (c) =>
      TextButton(onPressed: () => editLead(c, true, meta, lead: lead, can: {'editSource': true, 'editPhone': true}), child: const Text('go')))))));
  await t.tap(find.text('go'));
  await settle(t);
}

void main() {
  testWidgets('a new lead: the field comes with «ترشيح من عميل» and its name is sent', (t) async {
    await open(t);
    expect(find.text(label), findsNothing);
    await t.tap(find.text('القناة'));
    await settle(t);
    await t.tap(find.text('ترشيح من عميل').last);
    await settle(t);
    Finder field(String l) => find.ancestor(of: find.text(l), matching: find.byType(TextField)).first;
    await t.enterText(field(label), ' محمد البيه ');
    await t.enterText(field('اسم العميل'), 'سمير');
    await t.enterText(field('الموبايل'), '01055555555');
    await t.tap(find.text('إضافة'));
    await settle(t);
    expect(sent?['channelId'], 'c2');
    expect(sent?['referredBy'], 'محمد البيه');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('editing: the saved name shows; another channel hides it and takes it away', (t) async {
    await open(t, lead: {'id': 'L', 'fullName': 'سمير', 'phone': '01055555555', 'project': {'id': 'p1'}, 'channel': {'id': 'c2'}, 'referredBy': 'محمد البيه'});
    expect(find.text('محمد البيه'), findsOneWidget);
    await t.tap(find.text('ترشيح من عميل'));
    await settle(t);
    await t.tap(find.text('فيسبوك').last);
    await settle(t);
    expect(find.text(label), findsNothing);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(sent?['referredBy'], '');
    await t.pump(const Duration(seconds: 5));
  });
}
