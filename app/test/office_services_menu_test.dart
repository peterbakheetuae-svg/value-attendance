import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/core/session.dart';
import 'package:jph_real_estate_hr/jph/services/jph_bridge.dart';
import 'package:jph_real_estate_hr/jph/widgets/app_menu.dart';

/// «خدمات مكتبية» (139): attendance, leave, the profile and the settings — no other menu entry.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Set<String> keys() => {for (final s in AppMenu.sections()) for (final e in s.entries) e.key};

  void signIn(String? position) {
    JphBridge.session = Session(ApiClient(baseUrl: 'http://x'))
      ..me = {'id': '1', 'code': 'OFF1', 'role_key': 'sales_employee', 'position_key': position};
  }

  test('office services: only home, report, leave, profile, settings', () {
    signIn('office_services');
    expect(keys(), {'nav0', 'nav1', 'leave', 'nav4', 'nav3'});
    expect(AppMenu.quick().map((e) => e.key), ['leave', 'nav1', 'nav4']);
  });

  test('another employee keeps his menu', () {
    signIn(null);
    expect(keys(), containsAll(['g_finance', 'wallet', 'g_projects', 'g_forms']));
    expect(AppMenu.quick().map((e) => e.key), ['leave', 'requests', 'nav1']);
  });
}
