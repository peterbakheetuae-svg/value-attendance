// «مراجعة الليد المكرر»: the old and the new salesman side by side, what each did, and the decision.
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
import 'package:jph_real_estate_hr/jph/pages/leads/duplicate_review_page.dart';

String ago(int days) => DateTime.now().toUtc().subtract(Duration(days: days)).toIso8601String();
Map<String, dynamic> lead(String id, String who, String stage, String stageAr, int days) => {
      'id': id, 'fullName': 'عميل تجربة', 'phone': '01000000000', 'stage': stage, 'stageAr': stageAr, 'createdAt': ago(days),
      'assignedTo': {'id': who, 'name': who}, 'createdByName': who,
    };
Map<String, dynamic> act(String who, int days, String comment, {bool missed = false}) =>
    {'id': '$who$days', 'stage': 'following', 'stageAr': 'متابعة', 'missed': missed, 'comment': comment, 'byId': who, 'byName': who, 'at': ago(days)};

final posted = <Object?>[];
int fail = 0;
final client = MockClient((r) async {
  http.Response j(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});
  if (r.url.path == '/leads/R/duplicate-review') {
    return j({
      'old': {'lead': lead('O', 'چود هشام', 'following', 'متابعة', 116), 'others': ['بيتر بخيت'], 'missed': 3, 'units': 0,
        'actions': [act('چود هشام', 1, 'مردّش', missed: true), act('چود هشام', 4, 'No Answer', missed: true), act('چود هشام', 5, 'مردّش بس بعتله واتساب', missed: true), act('بيتر بخيت', 90, 'بدورله على بيت')]},
      'new': {'lead': lead('R', 'دنيا بدر', 'interested', 'مهتم', 0), 'others': [], 'missed': 0, 'units': 0, 'actions': [act('دنيا بدر', 0, 'كلمته وهيرد خلال أسبوع')]},
    });
  }
  if (r.url.path == '/leads/R/duplicate-resolve') {
    posted.add(jsonDecode(r.body)['decision']);
    return fail > 0 ? j({'error': {'message': 'لا'}}, fail) : j({'ok': true, 'leadId': 'O'});
  }
  return j({});
});

Object? result;
Future<void> open(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  posted.clear(); fail = 0; result = null;
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok');
  t.view.physicalSize = const Size(400, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: MaterialApp(
    builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
    home: Builder(builder: (c) => TextButton(onPressed: () async => result = await Navigator.push(c, MaterialPageRoute(builder: (_) => const DuplicateReviewPage(leadId: 'R'))), child: const Text('go'))))));
  await t.tap(find.text('go'));
  await settle(t);
}
Future<void> settle(WidgetTester t) async { for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 150)); } }

void main() {
  testWidgets('both sides, and each one\'s work', (t) async {
    await open(t);
    expect(find.text('چود هشام'), findsOneWidget);
    expect(find.text('دنيا بدر'), findsOneWidget);
    expect(find.text('وصل لـ متابعة'), findsOneWidget);
    expect(find.text('وصل لـ مهتم'), findsOneWidget);
    expect(find.text('بيتر بخيت'), findsOneWidget, reason: 'who else worked on it');
    // the old one's work first: the bare «مردّش» are one line, one with something written stays on its own, another person is named
    expect(find.text('مردّش × 2'), findsOneWidget);
    expect(find.text('مردّش بس بعتله واتساب'), findsOneWidget);
    expect(find.text('متابعة — بيتر بخيت'), findsOneWidget);
    expect(find.textContaining('اتضاف أول مرة'), findsOneWidget);
    expect(find.text('كلمته وهيرد خلال أسبوع'), findsNothing);
    await t.tap(find.text('شغل الجديد · 1'));
    await settle(t);
    expect(find.text('كلمته وهيرد خلال أسبوع'), findsOneWidget);
    expect(find.textContaining('اتضاف تاني'), findsOneWidget);
    expect(posted, isEmpty);
  });

  for (final d in ['keep_old', 'move_with_history']) {
    testWidgets('$d: sent, and the page closes with the answer', (t) async {
      await open(t);
      await t.tap(find.byKey(ValueKey('dup-$d')));
      await settle(t);
      expect(posted, [d]);
      expect((result as Map)['leadId'], 'O');
    });
  }

  testWidgets('move_fresh asks first; «رجوع» sends nothing', (t) async {
    await open(t);
    await t.tap(find.byKey(const ValueKey('dup-move_fresh')));
    await settle(t);
    await t.tap(find.text('رجوع'));
    await settle(t);
    expect(posted, isEmpty);
    await t.tap(find.byKey(const ValueKey('dup-move_fresh')));
    await settle(t);
    await t.tap(find.text('شيل السجل القديم'));
    await settle(t);
    expect(posted, ['move_fresh']);
  });

  testWidgets('a refusal keeps the page open', (t) async {
    await open(t);
    fail = 403;
    await t.tap(find.byKey(const ValueKey('dup-keep_old')));
    await settle(t);
    expect(result, isNull);
    expect(find.text('العميل يروح لمين؟'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });
}
