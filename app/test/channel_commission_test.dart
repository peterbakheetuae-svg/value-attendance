// «القنوات» (owner 2026-12-28): each channel writes the split — the salesperson's first deal of the month and the later ones,
// the manager's % of it; the campaigns' leads have a rule of their own. The marketing companies' points stay (141).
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
  testWidgets('the campaigns\' rule and a channel\'s: shown, worked out on 10,000, and saved', (tester) async {
    final sent = <String, Map<String, dynamic>>{};
    SharedPreferences.setMockInitialValues({});
    LeadsTr.lang = 'ar';
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/me') return _json({'employee': {'id': 'u1', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>['leads.config']});
      if (p == '/leads/config') {
        return _json({
          'channels': [{'id': 'c1', 'name': 'معارف الشركة', 'sort': 1, 'active': true, 'salesAdj': 0, 'managerAdj': 0, 'campaignAdj': 2, 'partnerAdj': 0,
              'salesFirst': 5, 'salesNext': null, 'managerOfSales': 40}],
          'campaignCommission': {'salesFirst': 20, 'salesNext': null, 'managerOfSales': 40},
          'canChannelCommission': true, 'campaigns': [], 'cancelReasons': [], 'templates': [],
        });
      }
      if (p.endsWith('/commission')) sent[p] = jsonDecode(r.body) as Map<String, dynamic>;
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

    Finder box(String label) => find.ancestor(of: find.text(label), matching: find.byType(TextField)).first;
    await settle();
    expect(find.text('السيلز 20٪ · المدير 40٪ من السيلز'), findsOneWidget);
    expect(find.text('السيلز 5٪ · المدير 40٪ من السيلز · شركة الحملة +2'), findsOneWidget);

    // the campaigns' rule: no name, no order, no companies; the second deal gets 28%
    await tester.tap(find.text('ليدز الكامبين'));
    await settle();
    expect(find.text('الاسم'), findsNothing);
    expect(find.textContaining('صاحبة الحملة'), findsNothing);
    await tester.enterText(box('السيلز: تاني ديل وما بعده'), '28');
    await settle();
    expect(find.textContaining('2,800'), findsOneWidget);
    expect(find.textContaining('1,120'), findsOneWidget);
    await tester.enterText(box('السيلز: أول ديل في الشهر'), '2o');
    await tester.tap(find.text('حفظ').last);
    await settle();
    expect(sent, isEmpty, reason: 'a number it cannot read is not saved as empty');
    await tester.enterText(box('السيلز: أول ديل في الشهر'), '20');
    await tester.enterText(box('التيم ليدر: من عمولة السيلز'), '10');
    await settle();
    expect(find.textContaining('التيم ليدر 280'), findsOneWidget);
    await tester.tap(find.text('حفظ').last);
    await settle();
    expect(sent['/leads/channels/campaign/commission'], {'salesAdj': 0, 'managerAdj': 0, 'salesFirst': 20, 'salesNext': 28, 'managerOfSales': 40, 'leaderOfSales': 10});

    // a channel: its boxes and the companies' points; emptied → the project's shares again
    await tester.tap(find.text('معارف الشركة'));
    await settle();
    await tester.enterText(box('السيلز: أول ديل في الشهر'), '');
    await tester.enterText(box('مدير المبيعات: من عمولة السيلز'), '');
    await tester.tap(find.text('حفظ').last);
    await settle();
    expect(sent['/leads/channels/c1/commission'],
        {'salesAdj': 0, 'managerAdj': 0, 'salesFirst': null, 'salesNext': null, 'managerOfSales': null, 'leaderOfSales': null, 'campaignAdj': 2, 'partnerAdj': 0});
    await tester.pump(const Duration(seconds: 5));
  });
}
