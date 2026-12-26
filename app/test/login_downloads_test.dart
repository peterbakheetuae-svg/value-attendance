// The sign-in page of the web app offers the Android and the Windows apps (owner 2026-12-26); the installed apps do not.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:jph_real_estate_hr/jph/pages/login/login_page.dart';
import 'package:jph_real_estate_hr/jph/services/app_controller.dart';

class _Launcher extends UrlLauncherPlatform {
  final opened = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

Future<void> open(WidgetTester t, Widget page, double width, [double height = 1100]) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider(create: (_) => AppController(), child: MaterialApp(home: page)));
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('an installed app: no download buttons', (t) async {
    await open(t, const LoginPage(), 400);
    expect(find.text('تنزيل APK'), findsNothing);
    expect(find.text('تنزيل EXE'), findsNothing);
  });

  testWidgets('a laptop: both are in sight without a scroll', (t) async {
    for (final s in [const Size(1280, 600), const Size(1366, 640), const Size(1920, 940)]) {
      await open(t, const LoginPage(downloads: true), s.width, s.height);
      expect(t.getRect(find.text('تنزيل APK')).bottom, lessThan(s.height), reason: '$s');
      await t.pumpWidget(const SizedBox());
    }
  });

  for (final w in [320.0, 400.0, 1280.0]) {
    testWidgets('the web app: both, side by side, each its own file ($w)', (t) async {
      final launcher = _Launcher();
      UrlLauncherPlatform.instance = launcher;
      await open(t, const LoginPage(downloads: true), w);
      expect(t.takeException(), isNull);
      final apk = find.text('تنزيل APK'), exe = find.text('تنزيل EXE');
      expect(t.getCenter(apk).dy, closeTo(t.getCenter(exe).dy, 2));
      for (final b in [apk, exe]) {
        await t.ensureVisible(b);
        await t.tap(b);
        await t.pump();
      }
      expect(launcher.opened, ['https://jaurea.com/valunivo/android/valunivo.apk', 'https://jaurea.com/valunivo/windows/VALUNIVO-Setup.exe']);
    });
  }
}
