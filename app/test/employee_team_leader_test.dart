// 149 (owner 2026-12-28): «التيم ليدر» on the employee's page, «ترقية لتيم ليدر» with the career history, a direct manager who
// is a sales manager only (whoever had the owner there keeps him until another is chosen) and more than one general manager.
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
import 'package:jph_real_estate_hr/jph/pages/employees/employee_details_page.dart';

http.Response _json(Object b) => http.Response.bytes(utf8.encode(jsonEncode(b)), 200, headers: {'content-type': 'application/json'});
Map<String, dynamic> _emp(String id, String name, String role, {String? position, Map<String, dynamic> more = const {}}) => {
      'id': id, 'code': id.toUpperCase(), 'full_name': name, 'role_key': role, 'position_key': position ?? role, 'status': 'active',
      'position_name_ar': {'sales_employee': 'سيلز', 'team_leader': 'تيم ليدر'}[position ?? role] ?? role, 'legacy_fields': <String, dynamic>{}, ...more};

void main() {
  for (final promotion in [false, true]) {
  testWidgets(promotion ? 'the promotion and the history' : 'the fields and what is saved', (tester) async {
    final sent = <Map<String, dynamic>>[];
    var promoted = false;
    final e1 = _emp('e1', 'سيلز أول', 'sales_employee', more: {'sales_manager_id': 'o1', 'sales_manager_name': 'المالك الأول'});
    SharedPreferences.setMockInitialValues({});
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/me') return _json({'employee': {'id': 'o1', 'full_name': 'المالك الأول', 'role_key': 'owner'}, 'permissions': ['employee.edit', 'employee.read_all']});
      if (p == '/employees/e1/positions') {
        return _json({'items': [
          if (promoted) {'from': 'سيلز', 'to': 'تيم ليدر', 'at': '2026-12-28T10:00:00Z', 'byName': 'المالك الأول'},
          {'from': null, 'to': 'سيلز', 'at': '2025-01-05', 'byName': null},
        ]});
      }
      if (p == '/positions') return _json({'positions': [{'key': 'sales_employee', 'name_ar': 'سيلز'}, {'key': 'team_leader', 'name_ar': 'تيم ليدر'}]});
      if (r.method == 'PATCH') {
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        sent.add(b);
        if (b['position'] == 'team_leader') promoted = true;
        return _json({'id': 'e1'});
      }
      if (p == '/employees/e1') return _json({'employee': e1});
      if (p == '/employees') {
        return _json({'employees': [e1, _emp('t1', 'ليدر أول', 'sales_employee', position: 'team_leader'), _emp('m1', 'مدير مبيعات أول', 'sales_manager'),
          _emp('o1', 'المالك الأول', 'owner'), _emp('o2', 'المالك التاني', 'owner')]});
      }
      return _json({});
    }))..token = 'tok')..permissions = {'employee.edit', 'employee.read_all'};
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppController(),
      child: const MaterialApp(
        home: EmployeeDetailsPage(currentUserId: 'O1', currentUserName: 'المالك الأول', currentUserRole: 'المالك', employeeData: {
          'id': 'e1', 'uid': 'E1', 'name': 'سيلز أول', 'role': 'سيلز', 'roleKey': 'sales_employee', 'positionKey': 'sales_employee', 'position': 'سيلز', 'active': true,
          'managedBy': 'المالك الأول', 'generalManager': 'المالك التاني', 'generalManagerIds': ['o2'], 'teamLeaderId': '', 'teamLeader': '',
        }),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> choose(String label, String value) async {
      await tester.tap(find.ancestor(of: find.text(label), matching: find.byType(DropdownButtonFormField<String>)).first);
      await settle();
      await tester.tap(find.text(value).last);
      await settle();
    }

    await settle();
    expect(find.text('بداية الشغل: سيلز'), findsOneWidget);
    if (promotion) {
      await tester.tap(find.text('ترقية لتيم ليدر'));
      await settle();
      await tester.tap(find.text('ترقية'));
      await settle();
      expect(sent, [{'position': 'team_leader'}]);
      expect(find.text('كان سيلز وبقى تيم ليدر'), findsOneWidget);
      expect(find.text('ترقية لتيم ليدر'), findsNothing);
      expect(find.text('التيم ليدر'), findsNothing, reason: 'a team leader is in nobody\'s team');
      await tester.pump(const Duration(seconds: 5));
      return;
    }
    await tester.tap(find.byIcon(Icons.edit).first);
    await settle();

    // the team leader and a second general manager; the direct manager is left alone → not sent
    await choose('التيم ليدر', 'ليدر أول');
    await tester.tap(find.text('المالك التاني'));
    await settle();
    await tester.tap(find.byType(CheckboxListTile).first);
    await settle();
    await tester.tap(find.text('تمام'));
    await settle();
    await tester.tap(find.textContaining('حفظ').last);
    await settle();
    final b = sent.firstWhere((x) => x.containsKey('teamLeaderId'));
    expect([b['teamLeaderId'], b['generalManagerIds'], b.containsKey('salesManagerId')], ['t1', ['o2', 'o1'], false]);

    await tester.pump(const Duration(seconds: 5));
  });
  }
}
