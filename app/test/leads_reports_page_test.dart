// تقارير السيلز (owner 2026-12-25): three groups — الفريق / المصادر / العملاء — every report reached without a sideways
// scroll, one design for the nine of them, nothing overflowing from a small phone to a wide screen.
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
import 'package:jph_real_estate_hr/jph/pages/leads/leads_api.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_reports_page.dart';

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _seller(String id, String name, List<int> v, int? reply) => {
      'id': id, 'name': name, 'assigned': v[0], 'actions': v[1], 'answered': v[2], 'noAnswer': v[3], 'meetings': v[4], 'cancelled': v[5],
      'reservations': v[6], 'deals': 0, 'dealsValue': 0, 'openLeads': v[7], 'overdue': v[8], 'firstResponseMin': reply,
    };
Map<String, dynamic> _channel(String? id, String name, int leads, int following, int cancelled, int booked) => {
      'id': id, 'name': name, 'leads': leads, 'reservations': booked,
      'stages': {'following': following, 'no_answer': leads - following - cancelled - booked, 'cancelled': cancelled, 'reservation': booked},
    };
List<int> _hours(Map<int, int> m) => [for (var h = 0; h < 24; h++) m[h] ?? 0];

final reports = {
  'sales': [
    _seller('u2', 'احمد خالد', [36, 37, 20, 5, 0, 8, 4, 55, 43], 739),
    _seller('u1', 'إسلام سمير', [33, 414, 68, 13, 20, 61, 1, 69, 4], 252),
    _seller('u3', 'حساب من غير شغل', [0, 0, 0, 0, 0, 0, 0, 0, 0], null),
  ],
  'channels': [_channel('c1', 'فيسبوك', 45, 10, 27, 1), _channel('c2', 'بيانات شخصية', 8, 2, 1, 5), _channel(null, 'بدون قناة', 7, 5, 0, 1)],
  'campaigns': [
    {'id': 'k1', 'name': 'كيان الطبى 12/12/2026', 'channelName': 'فيسبوك', 'cost': 0, 'leads': 37, 'reservations': 0, 'deals': 0, 'salesValue': 0, 'commission': 0, 'cpl': 0, 'cpa': null, 'roi': null},
    {'id': 'k2', 'name': 'central point', 'cost': 12000, 'leads': 120, 'reservations': 2, 'deals': 1, 'salesValue': 3000000, 'commission': 90000, 'cpl': 100, 'cpa': 12000, 'roi': 650},
  ],
  'cancelReasons': [{'name': 'مش مهتم', 'n': 139}, {'name': 'الرقم غلط', 'n': 8}, {'name': 'اشترى خلاص', 'n': 22}],
  'funnel': {'new': 7, 'following': 21, 'after_meeting': 25, 'cancelled': 52, 'reservation': 12, 'done_deal': 1},
  'delays': [
    {'salesName': 'احمد خالد', 'leadId': 'L1', 'leadName': 'عميل قديم', 'phone': '01000000000', 'stage': 'meeting', 'stageAr': 'اجتماع', 'nextAt': '2026-10-08T12:17:00Z', 'hours': 1872},
    {'salesName': 'احمد خالد', 'leadId': 'L2', 'leadName': 'عميل تاني', 'stage': 'following', 'stageAr': 'متابعة', 'nextAt': '2026-12-25T06:00:00Z', 'hours': 5},
    {'salesName': 'إسلام سمير', 'leadId': 'L3', 'leadName': 'عميل إسلام', 'stage': 'following', 'stageAr': 'متابعة', 'nextAt': '2026-12-20T06:00:00Z', 'hours': 120},
  ],
};

final asked = <Uri>[];
final client = MockClient((r) async {
  asked.add(r.url);
  final p = r.url.path;
  if (p == '/me') return _json({'employee': {'id': 'u9', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>['leads.reports', 'leads.config']});
  if (p == '/leads/meta') return _json({'stages': [], 'projects': [], 'channels': [], 'campaigns': [], 'assignees': [], 'can': {}});
  if (p == '/leads/reports') return _json(reports);
  if (p == '/leads/reports/hourly') {
    return _json({'people': [
      {'id': 'u1', 'name': 'إسلام سمير', 'hours': _hours({11: 1, 12: 28, 13: 45, 14: 66, 15: 87, 16: 48, 17: 65, 18: 32, 19: 21, 20: 19, 22: 1, 23: 1}), 'total': 414},
      {'id': 'u2', 'name': 'احمد خالد', 'hours': _hours({10: 1, 11: 1, 12: 10, 13: 3, 14: 2, 15: 3, 16: 5, 18: 6, 19: 2, 20: 3, 23: 1}), 'total': 37},
    ]});
  }
  if (p == '/leads/reports/distribution') {
    return _json({'people': [
      {'id': 'u1', 'name': 'إسلام سمير', 'total': 33, 'turn': 11, 'auto': 0, 'moved': 0, 'from': [{'name': 'فورم الحملة', 'n': 21}, {'name': 'بيتر بخيت', 'n': 12}]},
      {'id': 'u2', 'name': 'احمد خالد', 'total': 36, 'turn': 7, 'auto': 0, 'moved': 2, 'from': [{'name': 'بيتر بخيت', 'n': 29}, {'name': 'فورم الحملة', 'n': 7}]},
    ]});
  }
  if (p == '/leads/reports/yearly') {
    final e = r.url.queryParameters['employeeId'];
    return _json({'year': 2025, 'employee': {'id': e, 'name': e == 'u2' ? 'احمد خالد' : 'إسلام سمير'}, 'months': [
      for (var i = 0; i < 12; i++) {'month': '2025-${'${i + 1}'.padLeft(2, '0')}', 'leads': i * 10, 'calls': i < 8 ? 0 : i * 100, 'meetings': i, 'meetings_done': 0, 'reservations': 0, 'deals': 0},
    ]});
  }
  return _json({});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> open(WidgetTester t, {double width = 412}) async {
  t.view.physicalSize = Size(width, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(
      builder: (_, c) => Directionality(textDirection: LeadsTr.lang == 'en' ? TextDirection.ltr : TextDirection.rtl, child: c!),
      home: const LeadsReportsPage(),
    ),
  ));
  await settle(t);
}

const groups = {
  'الفريق': ['sales', 'hourly', 'dist', 'yearly'],
  'المصادر': ['channels', 'campaigns'],
  'العملاء': ['stages', 'delays', 'reasons'],
};

Future<void> go(WidgetTester t, String group, String report) async {
  await t.tap(find.byKey(ValueKey('report-group-$group')));
  await t.pump(const Duration(milliseconds: 250));
  await t.tap(find.byKey(ValueKey('report-$report')));
  await settle(t);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = {'leads.reports', 'leads.config'};
    LeadsMeta.clear();
    LeadsTr.lang = 'ar';
    asked.clear();
  });

  for (final (w, lang) in [(320.0, 'ar'), (320.0, 'en'), (412.0, 'ar'), (1280.0, 'ar')]) {
    testWidgets('every report opens in two taps and nothing overflows ($w, $lang)', (t) async {
      LeadsTr.lang = lang;
      addTearDown(() => LeadsTr.lang = 'ar');
      await open(t, width: w);
      for (final g in groups.entries) {
        for (final r in g.value) {
          await go(t, g.key, r);
          expect(t.takeException(), isNull, reason: r);
          final tab = t.getRect(find.byKey(ValueKey('report-$r')));
          expect(tab.left >= 0 && tab.right <= w, isTrue, reason: '$r is in sight');
          expect(t.widget<IconButton>(find.byKey(const ValueKey('report-export'))).onPressed, isNotNull, reason: '$r can be exported');
        }
      }
    });
  }

  testWidgets('a salesman: the busiest is open first; another is one tap; compared with those who worked only', (t) async {
    await open(t);
    expect(find.text('متوسط الباقي 37'), findsOneWidget, reason: 'the empty account is not in the average');
    expect(find.text('4 س 12 د'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('pick-u2')));
    await settle(t);
    expect(find.text('متوسط الباقي 414'), findsOneWidget);
    expect(find.text('78% من المفتوح'), findsOneWidget);
  });

  testWidgets('a channel: its parts add up, and its rates against the other channels', (t) async {
    await open(t);
    await go(t, 'المصادر', 'channels');
    expect(find.text('75% من كل الليدز'), findsOneWidget);
    expect(find.text('17'), findsOneWidget, reason: '45 − 27 − 1 still worked on');
    expect(find.text('2.2%'), findsOneWidget);
    expect(find.text('باقي القنوات \u200E40%\u200E'), findsOneWidget, reason: '6 of 15');
    await t.tap(find.byKey(const ValueKey('pick-null')));
    await settle(t);
    expect(find.text('12% من كل الليدز'), findsOneWidget, reason: '«بدون قناة» has no id and opens too');
  });

  testWidgets('a campaign with no expense says so and shows no cost of a lead; one with an expense does', (t) async {
    await open(t);
    await go(t, 'المصادر', 'campaigns');
    expect(find.text('الحملة دي مالهاش مصروف متسجل'), findsNothing, reason: 'the biggest campaign has an expense');
    expect(find.text('100 جنيه'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pick-k1')));
    await settle(t);
    expect(find.text('الحملة دي مالهاش مصروف متسجل'), findsOneWidget);
    expect(find.text('سجّل مصروف الحملة'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3), reason: 'cost per lead, per deal, the return');
  });

  testWidgets('late follow-ups: the one with the most first, his oldest client first; a tap on a name shows his', (t) async {
    await open(t);
    await go(t, 'العملاء', 'delays');
    expect(t.getTopLeft(find.text('عميل قديم')).dy, lessThan(t.getTopLeft(find.text('عميل تاني')).dy));
    expect(find.text('78'), findsOneWidget);
    expect(find.byIcon(Icons.phone_rounded), findsOneWidget, reason: 'only where there is a number');
    expect(find.text('عميل إسلام'), findsNothing);
    await t.tap(find.text('إسلام سمير'));
    await settle(t);
    expect(find.text('عميل إسلام'), findsOneWidget);
    expect(find.text('عميل قديم'), findsNothing);
  });

  testWidgets('the year: opens on the busiest salesman, another is asked for by a tap', (t) async {
    await open(t);
    await go(t, 'الفريق', 'yearly');
    expect(asked.lastWhere((u) => u.path == '/leads/reports/yearly').queryParameters['employeeId'], 'u1');
    await t.tap(find.byKey(const ValueKey('pick-u2')));
    await settle(t);
    expect(asked.last.queryParameters['employeeId'], 'u2');
    expect(find.textContaining('احمد خالد 2025'), findsOneWidget);
  });

  test('a rate: one decimal under 10%, none above, a dash with nothing to divide by', () {
    expect([reportPct(1, 45), reportPct(27, 45), reportPct(0, 5), reportPct(1, 0)], ['2.2%', '60%', '0%', '—']);
  });
}
