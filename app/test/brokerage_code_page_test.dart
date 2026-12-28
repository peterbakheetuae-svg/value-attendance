// «إعادة بيع»: the listings taken off have their own page; a deal's code button; the seller enters the code on the OTP page.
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
import 'package:jph_real_estate_hr/jph/pages/login/otp_page.dart';

Map<String, dynamic> listing(String id, String title, String status) => {
      'id': id, 'kind': 'resale', 'status': status, 'title': title, 'address': 'برج العرب', 'area': 120, 'price': 900000, 'finishing': 'full',
      'photos': [], 'listedBy': {'id': 'e1', 'name': 'سمر جمال'}, 'can': {'restore': status == 'withdrawn'},
    };
bool seller = false, handed = false;
Map<String, dynamic> deal() => {
      'id': 'D1', 'kind': 'resale', 'status': 'proposed', 'property': 'شقة العاشر', 'price': 540, 'listingId': 'L3',
      'owner': {'name': 'عادل'}, 'client': {'name': 'سمر جمال محمد'}, 'closer': {'id': 'e1', 'name': 'سمر'}, 'contributor': {'id': 'e1', 'name': 'سمر'},
      'canEdit': !(seller && handed), 'notes': '', 'commissionBasis': 'amount', 'commission': {'total': 25, 'collected': 0, 'receivable': 25}, 'shares': [],
      'handover': {'to': {'id': 'g', 'name': 'جورج عيسى'}, 'at': handed ? '2026-12-28T10:00:00Z' : null, 'waiting': !handed,
        'canShowCode': !seller && !handed, 'canEnterCode': seller && !handed},
    };
final sent = <(String, Map<String, dynamic>)>[];
final client = MockClient((r) async {
  http.Response j(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});
  if (r.method != 'GET') {
    final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    sent.add((r.url.path, body));
    if (r.url.path.endsWith('/handover/verify')) {
      if (body['code'] != '4821') return j({'error': {'code': 'validation_failed', 'message': 'الكود غلط أو خلص وقته'}}, 400);
      handed = true;
    }
    return j({'ok': true});
  }
  return j(switch (r.url.path) {
    '/brokerage/status' => {'installed': true, 'listings': true, 'handover': true, 'can': {}},
    '/brokerage/deals' => {'deals': [deal()]},
    '/brokerage/listings' => {'listings': [listing('L1', 'شقة معروضة', 'available'), listing('L2', 'شقة متشالة', 'withdrawn')]},
    '/brokerage/recipients' => {'installed': true, 'recipients': [{'id': 'g', 'name': 'جورج عيسى'}, {'id': 'x', 'name': 'محاسب'}]},
    '/exclusive/projects' => {'projects': [], 'canSetup': false},
    _ => {},
  });
});

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> open(WidgetTester t, {double width = 420}) async {
  SharedPreferences.setMockInitialValues({});
  sent.clear();
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = {'exclusive.reserve'};
  t.view.physicalSize = Size(width, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: const MaterialApp(home: ProjectsPage())));
  await settle(t);
  await t.tap(find.text('إعادة بيع'));
  await settle(t);
}

void main() {
  setUp(() => seller = handed = false);

  for (final width in [320.0, 420.0, 1200.0]) {
    testWidgets('«اتشال من العرض» is a page of its own, opened from the top left ($width)', (t) async {
      await open(t, width: width);
      final btn = find.text('اتشال من العرض');
      expect(btn, findsOneWidget, reason: 'the button only — no tab');
      expect(t.getCenter(btn).dx, lessThan(width / 2));
      expect(find.text('شقة متشالة'), findsNothing);
      await t.tap(btn);
      await settle(t);
      expect(find.text('شقة متشالة'), findsOneWidget);
      expect(find.text('شقة معروضة'), findsNothing);
      expect(find.text('الصفقات'), findsNothing, reason: 'no tabs in it');
      expect(t.takeException(), isNull);
    });

    testWidgets('a deal: «تعديل» at the left, facing «اعرض الكود» ($width)', (t) async {
      await open(t, width: width);
      await t.tap(find.text('الصفقات'));
      await settle(t);
      final state = find.text('اعرض الكود'), btn = find.text('تعديل');
      expect(t.getCenter(btn).dx, lessThan(t.getCenter(state).dx));
      expect((t.getCenter(btn).dy - t.getCenter(state).dy).abs(), lessThan(4));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the seller enters the code on the OTP page: a wrong one stays, the right one closes it and the button goes', (t) async {
    seller = true;
    await open(t);
    await t.tap(find.text('الصفقات'));
    await settle(t);
    expect(find.text('اعرض الكود'), findsNothing);
    expect(find.text('تعديل'), findsOneWidget);
    await t.tap(find.text('اكتب كود المستلم'));
    await settle(t);
    expect(find.byType(OtpPage), findsOneWidget);
    expect(find.textContaining('جورج عيسى'), findsWidgets);
    await t.enterText(find.byType(TextField).first, '1111');
    await settle(t, 30);
    expect(find.byType(OtpPage), findsOneWidget);
    expect(find.text('الكود غلط أو خلص وقته'), findsOneWidget);
    await settle(t, 12);
    await t.enterText(find.byType(TextField).first, '4821');
    await settle(t, 50);
    expect(find.byType(OtpPage), findsNothing);
    expect(sent.where((x) => x.$1 == '/brokerage/deals/D1/handover/verify').map((x) => x.$2['code']), ['1111', '4821']);
    expect(find.text('اكتب كود المستلم'), findsNothing);
    expect(find.text('تعديل'), findsNothing, reason: 'the seller no longer edits it');
  });

  testWidgets('«تعديل» sends the corrected sale; after the code the commission is shown, not changed', (t) async {
    await open(t);
    await t.tap(find.text('الصفقات'));
    await settle(t);
    await t.tap(find.text('تعديل'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, '540'), '600');
    await t.enterText(find.widgetWithText(TextField, '25'), '30');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(sent.single.$1, '/brokerage/deals/D1/sale');
    expect(sent.single.$2, {'finalPrice': 600, 'notes': '', 'commissionBasis': 'amount', 'commission': 30, 'recipientId': 'g'});
    handed = true;
    await t.pumpWidget(const SizedBox()); // a fresh screen
    await open(t);
    await t.tap(find.text('الصفقات'));
    await settle(t);
    await t.tap(find.text('تعديل'));
    await settle(t);
    expect(find.text('مبلغ العمولة *'), findsNothing);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(sent.single.$2, {'finalPrice': 540, 'notes': ''});
  });
}
