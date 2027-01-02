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
import 'package:jph_real_estate_hr/jph/pages/leads/leads_aqar_chat.dart';

/// Owner 2027-01-02: the Value Aqar conversation on a lead, light on the server.
void main() {
  testWidgets('reads, answers, asks only for what is newer, and goes quiet by itself', (t) async {
    SharedPreferences.setMockInitialValues({});
    LeadsTr.lang = 'ar';
    final gets = <String>[], posts = <Map>[];
    var late = false;
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      Map b;
      if (r.method == 'POST') {
        posts.add(jsonDecode(r.body) as Map);
        b = {'ok': true, 'masked': false};
      } else {
        gets.add(r.url.query);
        final after = r.url.queryParameters['after'];
        b = {'available': true, 'closed': false, 'masking': true, 'canWrite': true, 'messages': [
          if (after == null) {'id': '1', 'side': 'customer', 'by': 'عميل', 'body': 'السعر كام؟', 'at': '2027-01-02T08:00:00Z'}
          else if (posts.isNotEmpty && gets.length == 2) {'id': '2', 'side': 'company', 'by': 'فاليو سكوير', 'body': 'مليون ونص', 'at': '2027-01-02T08:01:00Z'}
          else if (late) {'id': '3', 'side': 'customer', 'by': 'عميل', 'body': 'تمام', 'at': '2027-01-02T08:02:00Z'},
        ]};
      }
      return http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
    }))..token = 't');
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: LeadAqarChat(isDark: true, leadId: 'l1')))));
    Future<void> settle() async { for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 100)); } }
    await settle();
    expect(find.text('السعر كام؟'), findsOneWidget);
    expect(gets, ['']);
    await t.enterText(find.byType(TextField), 'مليون ونص');
    await t.tap(find.byIcon(Icons.send_rounded));
    await settle();
    expect(posts.single['body'], 'مليون ونص');
    expect('${posts.single['id']}'.length, 36);
    expect(find.text('مليون ونص'), findsOneWidget);   // the answer as it came back; the box is empty again
    expect(gets.last, contains('08%3A00%3A00'));
    // half a minute each while it is looked at, none at all after the quiet minutes
    final n = gets.length;
    await t.pump(const Duration(seconds: 31));
    await settle();
    expect(gets.length, n + 1);
    // the very same question again (nothing new before): his message of this minute shows now, not from the app's memory
    late = true;
    await t.pump(const Duration(seconds: 30));
    await settle();
    expect(find.text('تمام'), findsOneWidget);
    // five quiet minutes: it rests by itself, and says so
    await t.pump(const Duration(minutes: 6));
    await settle();
    final rest = gets.length;
    expect(find.textContaining('التحديث التلقائي وقف'), findsOneWidget);
    await t.pump(const Duration(minutes: 30));
    expect(gets.length, rest);
    // «تحديث» wakes it
    await t.tap(find.byIcon(Icons.refresh_rounded));
    await settle();
    expect(gets.length, rest + 1);
    // the screen is closed: nothing more
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
    expect(gets.length, rest + 1);
    await t.pump(const Duration(seconds: 5));
  });
}
