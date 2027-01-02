import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_api.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_integrations.dart';

/// Owner 2027-01-02: a company links its own Value Aqar account by a code, then each salesman with his account there.
void main() {
  testWidgets('the company links by a code, then a member of its team with one press', (t) async {
    SharedPreferences.setMockInitialValues({});
    LeadsTr.lang = 'ar';
    var linked = false, decided = false, wrong = false;
    final calls = <String>[];
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (r.method != 'GET') calls.add('${r.method} $p ${r.body}');
      if (p.endsWith('/connect/confirm')) {
        if (wrong) {
          return http.Response.bytes(utf8.encode(jsonEncode({'error': {'code': 'validation_failed', 'message': 'الكود غلط أو وقته خلص'}})), 400, headers: {'content-type': 'application/json'});
        }
        linked = true;
      }
      if (p.endsWith('/approvals/7')) decided = true;
      final b = switch (p) {
        '/integrations' => {
            'valueaqar': {'active': true, 'hasKey': true, 'company': linked ? 'فاليو سكوير' : null}, 'meta': {}, 'vaImport': true,
            'people': [{'id': 'e1', 'name': 'دنيا بدر'}, {'id': 'e2', 'name': 'سيلز تاني'}], 'projects': [], 'listings': [], 'agents': [], 'routes': [],
          },
        '/integrations/valueaqar/team' => {'company': null, 'people': [if (linked) {'externalId': 'm1', 'name': 'دنيا', 'kind': 'member', 'properties': 3, 'employee': null, 'suggest': {'id': 'e1', 'name': 'دنيا بدر'}}]},
        '/integrations/valueaqar/approvals' => {'admin': linked, 'items': [if (linked && !decided)
            {'id': 7, 'label': 'VA-134 شقة', 'kind': 'listing', 'state': 'reserved', 'data': {'price': 900}, 'before': {'state': 'available', 'price': 1000}, 'status': 'waiting', 'company': 'شركة تانية', 'created_at': '2027-01-02T09:00:00Z'}]},
        '/integrations/valueaqar/connect' => {'company': 'فاليو سكوير'},
        _ => {'ok': true},
      };
      return http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
    }))..token = 't');
    t.view.physicalSize = const Size(420, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: LeadsIntegrationsView(isDark: true)))));
    Future<void> settle() async { for (var i = 0; i < 12; i++) { await t.pump(const Duration(milliseconds: 100)); } }
    await settle();
    await t.tap(find.text('فاليو عقار'));
    await settle();
    await t.tap(find.text('ربط حساب الشركة').first);
    await settle();
    await t.enterText(find.byType(TextField).last, '01000000001');
    await t.tap(find.text('ابعت الكود'));
    await settle();
    expect(find.textContaining('فاليو سكوير'), findsOneWidget);   // whose notifications to look in
    // five digits are not enough; the Arabic ones are read too; a wrong code clears the boxes and asks again
    await t.enterText(find.byType(TextField).last, '12345');
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('تأكيد الربط'));
    await settle();
    expect(calls.length, 1);
    wrong = true;
    await t.enterText(find.byType(TextField).last, '٦٥٤٣٢١');
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('تأكيد الربط'));
    await settle();
    expect(find.text('الكود غلط أو وقته خلص'), findsOneWidget);
    await settle();
    wrong = false;
    await t.enterText(find.byType(TextField).last, '123456');
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('تأكيد الربط'));
    await settle();
    expect(find.text('الكود صح'), findsOneWidget);
    await t.tap(find.text('كمّل'));
    await settle();
    expect(find.text('فاليو سكوير'), findsOneWidget);
    expect(find.text('فريق السيلز: 0 مربوط من 1'), findsOneWidget);
    await t.tap(find.text('فريق السيلز: 0 مربوط من 1'));
    await settle();
    await t.tap(find.text('نفس الرقم — اربطه بـ دنيا بدر'));
    await settle();
    // a change of another company: what it is → what it would be, then the decision
    await t.tap(find.text('تعديلات مستنية موافقتك: 1'));
    await settle();
    expect(find.text('السعر: من 1,000 إلى 900'), findsOneWidget);
    expect(find.text('الحالة: من متاحة إلى محجوزة'), findsOneWidget);
    await t.tap(find.text('رفض'));
    await settle();
    expect(find.text('الموافقات'), findsOneWidget);
    expect(calls, [
      'POST /integrations/valueaqar/connect {"phone":"01000000001"}',
      'POST /integrations/valueaqar/connect/confirm {"phone":"01000000001","code":"654321"}',
      'POST /integrations/valueaqar/connect/confirm {"phone":"01000000001","code":"123456"}',
      'PUT /integrations/valueaqar/agents {"externalId":"m1","employeeId":"e1"}',
      'POST /integrations/valueaqar/approvals/7 {"ok":false}',
    ]);
    await t.pump(const Duration(seconds: 5));
  });
}
