// «لوحة التسويق» (owner 2026-12-26): it showed «bad path» — the app itself refused its request. It reaches the server; what
// needs a person comes first, each with the button that settles it; and every address a page reads or writes through
// lget / lpost is on the app's list.
import 'dart:convert';
import 'dart:io';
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
import 'package:jph_real_estate_hr/jph/pages/leads/marketing_overview_page.dart';

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _campaign(String id, String name, String? company, int leads, int lost, {num? expenses}) =>
    {'id': id, 'name': name, 'companyId': company, 'company': company, 'officeDirect': company == null, 'leads': leads, 'qualified': 0, 'reservations': 0, 'won': 0, 'lost': lost, 'expenses': expenses, 'spend': null, 'costPerLead': null};

final _today = DateTime.now().toIso8601String().substring(0, 10);
final busy = {
  'integration': {'connected': true, 'active': true, 'pages': 3, 'subscribedPages': 3, 'insightsAvailable': true, 'lastError': 'Insights 777 (x): Meta has no campaign with this ID'},
  'totals': {'leads': 118, 'open': 51, 'won': 13, 'lost': 54, 'byQuality': {'unreviewed': 118}, 'bySource': {'unknown': 118}},
  'noCampaign': {'leads': 71, 'won': 13, 'lost': 24},
  'wrongMetaId': [{'id': 'k1', 'name': 'كيان الطبى'}],
  'campaigns': [_campaign('k1', 'كيان الطبى', 'اصول', 37, 25), _campaign('k2', 'Alamein Spot', 'MBI', 10, 5, expenses: 900)],
  'employees': [{'id': 'e1', 'name': 'احمد خالد', 'leads': 70}, {'id': 'e2', 'name': 'دنيا بدر', 'leads': 48}], 'kpi': {},
  'byDay': [{'day': _today, 'leads': 118}],
};

late Map<String, dynamic> answer;
final asked = <Uri>[];

Future<void> open(WidgetTester t, {double width = 400, Set<String> can = const {'leads.config', 'leads.read_all'}}) async {
  SharedPreferences.setMockInitialValues({});
  asked.clear();
  LeadsMeta.clear();
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
    asked.add(r.url);
    if (r.url.path == '/marketing/overview') return _json(answer);
    if (r.url.path == '/leads') return _json({'leads': [], 'total': 0, 'tabs': {}, 'stages': {}});
    return _json({'stages': [], 'projects': [], 'channels': [], 'campaigns': [], 'assignees': [], 'can': {}});
  }))..token = 'tok')..permissions = can;
  t.view.physicalSize = Size(width, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: const MaterialApp(home: MarketingOverviewPage())));
  await settle(t);
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => answer = busy);

  testWidgets('it asks the server; what needs a person is first, the numbers under it', (t) async {
    await open(t);
    expect(asked.map((u) => u.path), contains('/marketing/overview'));
    expect(find.textContaining('bad path'), findsNothing);
    final todo = ['رقم حملة ميتا غلط', 'ليد لسه ما اتصنفش', 'حملات من غير مصروف متسجل'];
    for (final s in todo) {
      expect(find.text(s), findsOneWidget, reason: s);
      expect(t.getTopLeft(find.text(s)).dy, lessThan(t.getTopLeft(find.text('ليدز الفترة')).dy));
    }
    expect(find.text('كيان الطبى'), findsOneWidget, reason: 'the campaign without an expense; the one with 900 is not asked about');
    expect(find.text('43%'), findsOneWidget, reason: '51 of 118');
    expect(find.textContaining('Meta has no campaign'), findsNothing, reason: 'said above in Arabic, not repeated in English');
  });

  testWidgets('«صنّف» opens the leads behind the number, of the same days', (t) async {
    await open(t);
    await t.tap(find.text('صنّف'));
    await settle(t);
    final q = asked.lastWhere((u) => u.path == '/leads').queryParameters;
    final board = asked.firstWhere((u) => u.path == '/marketing/overview').queryParameters;
    expect([q['activity'], q['from'], q['to']], ['unreviewed', board['from'], board['to']]);
  });

  testWidgets('who may not settle a thing sees it without a button', (t) async {
    await open(t, can: {'leads.read_all'});
    expect(find.text('رقم حملة ميتا غلط'), findsOneWidget);
    expect(find.text('صلّح'), findsNothing);
    expect(find.text('سجّل'), findsNothing);
    expect(find.text('صنّف'), findsOneWidget);
  });

  testWidgets('nothing to settle: no empty box; nothing in the period: said', (t) async {
    answer = {...busy, 'wrongMetaId': [], 'campaigns': [], 'noCampaign': {'leads': 0}, 'totals': {'leads': 0, 'byQuality': {}, 'bySource': {}}};
    await open(t);
    expect(find.text('محتاج منك'), findsNothing);
    expect(find.text('مفيش حاجة مطلوبة منك 👌'), findsOneWidget);
    for (final i in [1, 2]) {
      await t.tap(find.byKey(ValueKey('tab-$i')));
      await settle(t);
      expect(find.text('مفيش ليدز في الفترة دي'), findsOneWidget);
    }
  });

  testWidgets('«نظرة عامة»: the days, every campaign with its parts, who received them', (t) async {
    await open(t);
    await t.tap(find.text('نظرة عامة'));
    await settle(t);
    expect(find.text('الليدز يوم بيوم'), findsOneWidget);
    expect(find.text('47'), findsOneWidget, reason: '118 less the 71 of no campaign');
    expect(find.text('من غير حملة'), findsOneWidget);
    expect(find.text('71'), findsOneWidget);
    for (final s in ['كيان الطبى', 'Alamein Spot', 'احمد خالد', 'دنيا بدر']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('«شركات التسويق»: a company before the office, its cost only when known, compared with the others', (t) async {
    await open(t);
    await t.tap(find.text('شركات التسويق'));
    await settle(t);
    expect(find.text('31% من كل الليدز'), findsOneWidget, reason: '37 of 118: the biggest company is open first, not the office with 71');
    expect(find.text('—'), findsNWidgets(3), reason: 'no expense recorded: no cost is made up');
    expect(find.text('68%'), findsOneWidget, reason: 'cancelled, in the comparison');
    expect(find.text('18%'), findsOneWidget, reason: "the office's 13 of 71");
    await t.tap(find.byKey(const ValueKey('company-MBI')));
    await settle(t);
    expect(find.text('900 جنيه'), findsOneWidget);
    expect(find.text('90 جنيه'), findsOneWidget, reason: '900 for 10 leads');
    expect(find.text('—'), findsOneWidget, reason: 'no booking: no cost of one');
    await t.tap(find.byKey(const ValueKey('company-')));
    await settle(t);
    expect(find.text('60% من كل الليدز'), findsOneWidget);
    expect(find.text('بكام؟'), findsNothing, reason: 'the office has no campaign here');
  });

  for (final w in [320.0, 1280.0]) {
    testWidgets('nothing overflows at $w', (t) async {
      await open(t, width: w);
      for (final i in [0, 1, 2]) {
        if (i > 0) await t.tap(find.byKey(ValueKey('tab-$i')));
        await settle(t);
        expect(t.takeException(), isNull, reason: 'view $i');
      }
    });
  }

  test('no page asks for an address the app refuses', () {
    final api = File('lib/jph/services/api_service.dart').readAsStringSync();
    final lists = RegExp(r"if \(!const \[([^\]]*)\]\.any\(c[gp]\.startsWith\)").allMatches(api).map((m) => RegExp("'(/[^']*)'").allMatches(m[1]!).map((x) => x[1]!).toList()).toList();
    expect(lists.length, 2, reason: 'the reads, then the writes');
    final refused = <String>[];
    for (final f in Directory('lib/jph').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final (i, fn) in ['lget', 'lpost'].indexed) {
        for (final m in RegExp(fn + r"\(\s*'(/[^'?$]*)").allMatches(f.readAsStringSync())) {
          if (!lists[i].any(m[1]!.startsWith)) refused.add('$fn ${m[1]} (${f.path})');
        }
      }
    }
    expect(refused, isEmpty);
  });
}
