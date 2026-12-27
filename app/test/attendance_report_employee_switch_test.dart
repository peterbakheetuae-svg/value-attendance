// تقرير الحضور (owner 2026-12-26): the monthly boxes are always the chosen employee's, and the absent days show their
// money in «خصم الغياب» while the net stays the same.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/attendance/attendance_monthly_section.dart';
import 'package:jph_real_estate_hr/jph/pages/attendance/attendance_report_page.dart';
import 'package:jph_real_estate_hr/jph/pages/attendance/attendance_widgets.dart';
import 'package:jph_real_estate_hr/jph/services/api_service.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

const a = '11111111-1111-4111-8111-111111111111', b = '22222222-2222-4222-8222-222222222222';
Duration slowA = Duration.zero;

http.Response _json(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json'});

final client = MockClient((r) async {
  final path = r.url.path;
  final isB = r.url.toString().contains(b);
  if (path == '/employees') {
    return _json({'employees': [
      {'id': a, 'code': a, 'full_name': 'الأول', 'role_key': 'employee', 'status': 'active'},
      {'id': b, 'code': b, 'full_name': 'التاني', 'role_key': 'accountant', 'position_key': 'admin_officer', 'position_name_ar': 'مسؤول إداري', 'status': 'active'},
    ]});
  }
  if (path.startsWith('/payroll/employee/')) {
    if (!isB && slowA > Duration.zero) await Future<void>.delayed(slowA);
    return _json({'payroll': isB
        ? {'attendanceSalary': 4400, 'net': 3975, 'late': {'amount': 425}, 'absence': {'days': 2, 'amount': 0, 'unpaidAmount': 366.67}}
        : {'attendanceSalary': 4166.67, 'net': 4116.67, 'late': {'amount': 50}, 'absence': {'days': 1, 'amount': 0, 'unpaidAmount': 166.67}}});
  }
  if (path == '/attendance') {
    return _json({'days': [], 'attendance': [], 'rows': [], 'summary': {'attendedDays': isB ? 19 : 20, 'unapprovedAbsenceDays': isB ? 2 : 1}});
  }
  return _json({'employee': {'id': 'u1', 'full_name': 'x', 'role_key': 'owner'}, 'permissions': <String>[]});
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> open(WidgetTester t) async {
  t.view.physicalSize = const Size(800, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
        child: AttendanceReportPage(uid: 'u1', name: 'x', role: 'owner'))),
  ));
}

void pick(WidgetTester t, String uid) => t.widget<EmployeeDropdown>(find.byType(EmployeeDropdown)).onChanged(uid, 'التاني');
Map<String, dynamic> shown(WidgetTester t) => t.widget<MonthlySection>(find.byType(MonthlySection)).monthly;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    slowA = Duration.zero;
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')
      ..permissions = {'attendance.read_all', 'employee.read_all', 'report.read_all'};
  });

  testWidgets('another employee chosen on the daily tab: the monthly tab is his', (t) async {
    await open(t);
    await settle(t);
    expect(shown(t)['absent'], 1);
    t.widget<Tabs>(find.byType(Tabs)).onTabChange(false);
    await settle(t);
    pick(t, b);
    await settle(t);
    t.widget<Tabs>(find.byType(Tabs)).onTabChange(true);
    await settle(t);
    final m = shown(t);
    expect(m['absent'], 2);
    expect(m['absentDeduction'], closeTo(366.67, .001));
    expect(m['attendSalary'], closeTo(4766.67, .001));
    expect((m['attendSalary'] as num) - (m['lateAmount'] as num) - (m['absentDeduction'] as num), closeTo(m['dueSalary'] as num, .001));
  });

  testWidgets('a late answer for the previous employee does not replace the chosen one', (t) async {
    slowA = const Duration(seconds: 1);
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 100));
    pick(t, b);
    await settle(t);
    expect(shown(t)['absent'], 2);
  });

  testWidgets('the list names each person by his position, not by the role it is built on', (t) async {
    await open(t);
    await settle(t);
    await t.tap(find.byIcon(Icons.badge_rounded).first);
    await settle(t);
    expect(find.text('التاني — مسؤول إداري'), findsOneWidget);
    expect(find.textContaining('محاسب'), findsNothing);
  });
}
