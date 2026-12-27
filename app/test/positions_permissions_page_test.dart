// «الوظايف والصلاحيات» (owner 2026-12-27): the positions and their permissions on one page — changes wait for «احفظ», a
// sensitive one is confirmed, one's own position is locked, and whoever manages positions only still gets the positions.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/pages/settings/permissions_page.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';

final calls = <String>[];
bool grant = true;
http.Response _json(Object b, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(b)), s, headers: {'content-type': 'application/json'});

Map<String, dynamic> _role(String key, String name, List<String> perms, {String? base, int n = 0, bool builtin = true}) =>
    {'key': key, 'name_ar': name, 'name_en': name, 'base_key': base, 'base_name_ar': base == null ? null : 'المحاسب', 'builtin': builtin, 'active': true, 'description': '', 'permissions': perms, 'employee_count': n};
final roles = [
  _role('owner', 'المالك', ['a.read', 'a.edit', 'b.pay']),
  _role('admin_officer', 'مسؤول إداري', ['a.read', 'a.edit'], base: 'accountant', n: 1, builtin: false),
  _role('sales_employee', 'سيلز', ['a.read'], n: 2),
];

final client = MockClient((r) async {
  if (r.method != 'GET') {
    calls.add('${r.method} ${r.url.path} ${r.body}');
    return _json({'ok': true, 'role': {}});
  }
  if (r.url.path.startsWith('/permissions') && !grant) return _json({'error': {'code': 'forbidden', 'message': 'لأ'}}, 403);
  return _json(switch (r.url.path) {
    '/roles' => {'roles': roles, 'permissions': [], 'canEditPermissions': grant, 'canManagePositions': true},
    '/permissions/registry' => {
        'modules': [{'key': 'employees', 'nameAr': 'الموظفين'}, {'key': 'finance', 'nameAr': 'المالية والرواتب'}],
        'permissions': [
          {'key': 'a.read', 'module': 'employees', 'nameAr': 'عرض الموظفين', 'descAr': 'يفتح الملف', 'available': true, 'delegable': true},
          {'key': 'a.edit', 'module': 'employees', 'nameAr': 'تعديل الموظفين', 'available': true, 'delegable': false},
          {'key': 'b.pay', 'module': 'finance', 'nameAr': 'صرف المرتبات', 'sensitive': true, 'available': true, 'delegable': true},
          {'key': 'c.new', 'module': 'finance', 'nameAr': 'لسه مانزلتش', 'available': false, 'delegable': true},
        ],
      },
    '/permissions/roles' => {
        'roles': [
          for (final x in roles)
            {'key': x['key'], 'nameAr': x['name_ar'], 'perms': x['permissions'], 'editable': x['key'] == 'sales_employee',
              'lockedReason': x['key'] == 'owner' ? 'owner' : x['key'] == 'admin_officer' ? 'own_profile' : null},
        ],
      },
    '/permissions/employees' => {'employees': [
        {'id': '1', 'name': 'موظف أول', 'roleKey': 'sales_employee', 'roleName': 'سيلز', 'granted': 1, 'denied': 0},
        {'id': '2', 'name': 'موظف تاني', 'roleKey': 'sales_employee', 'roleName': 'سيلز', 'granted': 0, 'denied': 0},
      ]},
    '/permissions/audit' => {'entries': []},
    _ => {},
  });
});

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> open(WidgetTester t, {double width = 420, double scale = 1, bool canGrant = true}) async {
  SharedPreferences.setMockInitialValues({});
  calls.clear();
  grant = canGrant;
  JphBridge.session = Session(ApiClient(baseUrl: 'http://x', client: client)..token = 'tok')..permissions = {'positions.manage', if (canGrant) 'roles.manage'};
  t.view.physicalSize = Size(width, 1700);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppController(),
    child: MaterialApp(
      builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: Directionality(textDirection: TextDirection.rtl, child: x!)),
      home: const PermissionsPage(),
    ),
  ));
  await settle(t);
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await settle(t);
}

void main() {
  for (final (w, scale) in [(320.0, 1.0), (420.0, 1.4), (1200.0, 1.0)]) {
    testWidgets('fits at $w', (t) async {
      await open(t, width: w, scale: scale);
      await tap(t, find.text('سيلز').first);
      await tap(t, find.text('الموظفين').last);
      expect(find.byType(Switch), findsNWidgets(2));
      await tap(t, find.byType(Switch).first);
      expect(find.text('احفظ (1)'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a position: who is in it, its sections; nothing is sent before «احفظ», a sensitive change is confirmed', (t) async {
    await open(t);
    await tap(t, find.text('سيلز').first);
    expect(find.text('موظف أول'), findsOneWidget);
    expect(find.text('1 من 3 صلاحية'), findsOneWidget);
    expect(find.text('0 من 1'), findsOneWidget); // a key this database has not got yet is not counted
    await tap(t, find.text('المالية والرواتب'));
    await tap(t, find.byType(Switch));
    expect(calls, isEmpty);
    await tap(t, find.text('احفظ (1)'));
    expect(calls, isEmpty);
    expect(find.text('تأكيد تغيير صلاحيات حساسة'), findsOneWidget);
    await tap(t, find.text('تأكيد'));
    expect(calls, ['PUT /permissions/roles/sales_employee {"grant":["b.pay"],"revoke":[],"confirm":true}']);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  });

  testWidgets('what I do not hold is not mine to give; «تراجع» puts everything back', (t) async {
    await open(t);
    await tap(t, find.text('سيلز').first);
    await tap(t, find.text('الموظفين').last);
    expect(t.widget<Switch>(find.byType(Switch).at(1)).onChanged, isNull);
    await tap(t, find.byType(Switch).first);
    expect(t.widget<Switch>(find.byType(Switch).first).value, isFalse);
    await tap(t, find.text('تراجع'));
    expect(t.widget<Switch>(find.byType(Switch).first).value, isTrue);
    expect(find.textContaining('احفظ ('), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('another position with unsaved changes: asked first', (t) async {
    await open(t);
    await tap(t, find.text('سيلز').first);
    await tap(t, find.text('الموظفين').last);
    await tap(t, find.byType(Switch).first);
    await tap(t, find.text('المالك').first);
    await tap(t, find.text('ارجع'));
    expect(find.text('احفظ (1)'), findsOneWidget);
    await tap(t, find.text('المالك').first);
    await tap(t, find.text('الغيها'));
    expect(find.text('المالك عنده كل الصلاحيات دايمًا.'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('my own position is locked, its name is not', (t) async {
    await open(t);
    await tap(t, find.text('مسؤول إداري').first);
    expect(find.text('دي وظيفتك: مش ممكن تعدّل صلاحياتك بنفسك.'), findsOneWidget);
    await tap(t, find.text('الموظفين').last);
    expect(t.widgetList<Switch>(find.byType(Switch)).every((s) => s.onChanged == null), isTrue);
    await tap(t, find.byIcon(Icons.edit_rounded));
    expect(find.text('الوظيفة شغالة'), findsOneWidget);
    await tap(t, find.text('حفظ'));
    expect(calls.single, startsWith('PATCH /roles/admin_officer '));
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  });

  testWidgets('employees, comparing and the history are one tap away', (t) async {
    await open(t);
    await tap(t, find.text('الموظفين').first);
    expect(find.text('موظف تاني'), findsOneWidget);
    await tap(t, find.byIcon(Icons.history_rounded));
    expect(find.text('مفيش تغييرات لسه'), findsOneWidget);
    await tap(t, find.byType(BackButton));
    await tap(t, find.byIcon(Icons.compare_arrows_rounded));
    expect(find.text('الوظيفة الأولى'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('positions only (no «إدارة الصلاحيات»): the positions and a new one, no permission', (t) async {
    await open(t, canGrant: false);
    expect(find.text('سيلز'), findsOneWidget);
    expect(find.byIcon(Icons.history_rounded), findsNothing);
    expect(find.byType(Switch), findsNothing);
    await tap(t, find.text('سيلز').first);
    expect(find.byIcon(Icons.edit_rounded), findsNothing); // a system role is the permission manager's to rename
    await tap(t, find.text('وظيفة جديدة'));
    expect(find.text('اسم الوظيفة *'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
