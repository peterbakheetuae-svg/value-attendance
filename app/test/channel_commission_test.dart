// «القنوات» ← تعديل قناة (owner 2026-12-25): the channel's points on the share of everyone the sale pays —
// the salesperson, the sales manager, the campaign's marketing company and the project's partner company.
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
import 'package:jph_real_estate_hr/jph/pages/leads/leads_settings_page.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_api.dart';

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});

void main() {
  testWidgets('the four shares show with their points; saving sends them all', (tester) async {
    Map<String, dynamic>? sent;
    SharedPreferences.setMockInitialValues({});
    LeadsTr.lang = 'ar';
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/me') return _json({'employee': {'id': 'u1', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>['leads.config']});
      if (p == '/leads/config') {
        return _json({
          'channels': [{'id': 'c1', 'name': 'فيسبوك', 'sort': 1, 'active': true, 'salesAdj': 0, 'managerAdj': 0, 'campaignAdj': 2, 'partnerAdj': 0}],
          'canChannelCommission': true, 'campaigns': [], 'cancelReasons': [], 'templates': [],
        });
      }
      if (p == '/leads/channels/c1/commission') sent = jsonDecode(r.body) as Map<String, dynamic>;
      return _json({'channel': {'id': 'c1'}});
    }))..token = 'tok');
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: const MaterialApp(home: LeadsSettingsPage())));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    // the list says who the channel moves, and only them
    expect(find.text('العمولة: شركة الحملة +2 من العمولة (الفرق للمكتب)'), findsOneWidget);
    await tester.tap(find.text('فيسبوك'));
    await settle();
    Finder box(String label) => find.ancestor(of: find.textContaining(label), matching: find.byType(TextField)).first;
    for (final l in ['السيلز (', 'مدير المبيعات (', 'صاحبة الحملة (', 'الشريكة في المشروع (']) {
      expect(find.textContaining(l), findsWidgets, reason: l);
    }
    await tester.enterText(box('الشريكة في المشروع ('), '-1');
    await tester.tap(find.text('حفظ').last);
    await settle();
    expect(sent, {'salesAdj': 0, 'managerAdj': 0, 'campaignAdj': 2, 'partnerAdj': -1});
    await tester.pump(const Duration(seconds: 5));
  });
}
