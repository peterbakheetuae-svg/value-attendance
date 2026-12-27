// «معلومات الشركة» (owner 2026-12-27): the logo lives inside it; what is missing is said; whoever may not edit only looks.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/multi_company/company_info_page.dart';
import 'package:jph_real_estate_hr/jph/pages/multi_company/office_map.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';
import 'package:jph_real_estate_hr/jph/widgets/doc_logos.dart';

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
final calls = <String>[];
bool canEdit = true, office = true, logo = true;

final client = MockClient((r) async {
  if (r.method != 'GET') calls.add('${r.method} ${r.url.path} ${r.body}');
  return http.Response.bytes(utf8.encode(jsonEncode(switch (r.url.path) {
    '/company' => {
        'company': {'nameAr': 'شركة تجربة', 'description': 'نبذة', 'address': '', 'phone': '01000000000', 'email': 'a.very.long.address@company-example.com', 'currency': 'EGP'},
        'offices': [
          if (office)
            {'id': 'o', 'name': 'المكتب الرئيسي', 'lat': 30.0, 'lng': 31.0, 'radius_m': 100, 'active': true, 'ddns_host': '', 'wifi_networks': [{'bssid': 'aa', 'ssid': 'NET'}, {'bssid': 'bb', 'ssid': 'NET'}],
              'polygon': [{'lat': 30.0, 'lng': 31.0}, {'lat': 30.001, 'lng': 31.0}, {'lat': 30.001, 'lng': 31.001}]},
        ],
        'canEdit': canEdit, 'trackingEnabled': true,
      },
    '/company/logo' => {'image': logo ? 'data:image/png;base64,$png' : null},
    _ => {'ok': true},
  })), 200, headers: {'content-type': 'application/json'});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester t, {double width = 420, double scale = 1, Set<String> perms = const {'settings.manage', 'attendance.config'}}) async {
  SharedPreferences.setMockInitialValues({});
  calls.clear();
  DocLogos.forget('company');
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = perms;
  t.view.physicalSize = Size(width, 1700);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(
      builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: Directionality(textDirection: TextDirection.rtl, child: x!)),
      home: const CompanyInfoPage(),
    ),
  ));
  await settle(t);
}

void main() {
  setUp(() {
    canEdit = office = logo = true;
    // the map looks for a folder to keep its photos in
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  });

  // the map's tiles are not fetched in a test: the outline is drawn on an empty map
  for (final (w, scale) in [(320.0, 1.0), (420.0, 1.4), (1200.0, 1.0)]) {
    testWidgets('fits at $w', (t) async {
      await open(t, width: w, scale: scale);
      expect(find.byType(OfficeMap), findsOneWidget);
      expect(find.text('ناقص — ضيفه'), findsOneWidget); // the address
      expect(t.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 40)));
  }

  testWidgets('the logo is in the page; the missing address opens the form and is saved', (t) async {
    await open(t);
    expect(find.byWidgetPredicate((w) => w is Image && w.semanticLabel == 'لوجو الشركة'), findsOneWidget);
    expect(find.text('غيّر اللوجو'), findsOneWidget);
    expect(find.text('الحدود مرسومة: 3 نقط'), findsOneWidget);
    expect(find.text('NET'), findsOneWidget); // the two bands of one router are one name
    await t.tap(find.text('ناقص — ضيفه'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'العنوان'), 'شارع جديد');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(calls.single, startsWith('PUT /company '));
    expect(calls.single, contains('"address":"شارع جديد"'));
    await t.pump(const Duration(seconds: 6));
  }, timeout: const Timeout(Duration(seconds: 40)));

  testWidgets('no logo and no office yet: said in words', (t) async {
    office = logo = false;
    await open(t);
    expect(find.textContaining('مفيش لوجو لسه'), findsOneWidget);
    expect(find.text('تحديد موقع المكتب'), findsOneWidget);
    expect(find.byType(OfficeMap), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 40)));

  testWidgets('who may open it is who may change the logo; the follow-up switch stays with the settings', (t) async {
    await open(t, perms: const {'attendance.config'});
    expect(CompanyInfoPage.canOpen, isTrue);
    expect(find.text('غيّر اللوجو'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 40)));

  testWidgets('looking only: nothing to press', (t) async {
    canEdit = false;
    await open(t, perms: const {});
    expect(CompanyInfoPage.canOpen, isFalse);
    expect(find.text('غيّر اللوجو'), findsNothing);
    expect(find.text('تعديل موقع المكتب'), findsNothing);
    await t.tap(find.text('مش متسجل'));
    await settle(t);
    expect(find.text('حفظ'), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 40)));
}
