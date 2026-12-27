import 'package:flutter/material.dart' hide Text;
import 'package:url_launcher/url_launcher.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «تنزيل APK» and «تنزيل EXE» side by side — for the web app only (kIsWeb): its settings and its sign-in page (owner
/// 2026-12-26). The installed apps update themselves.
class AppDownloads extends StatelessWidget {
  const AppDownloads({super.key});

  @override
  Widget build(BuildContext context) => const Row(children: [
        Expanded(
          child: _DownloadButton(
            label: 'تنزيل APK',
            icon: Icon(Icons.android_rounded, color: Colors.white, size: 24),
            color: Color(0xFF1B8A4B), // Android's green, dark enough for the white on it
            url: androidApkUrl,
          ),
        ),
        SizedBox(width: 10),
        Expanded(
          child: _DownloadButton(
            label: 'تنزيل EXE',
            icon: _WindowsLogo(size: 20, color: Colors.white),
            color: Color(0xFF0078D4),
            url: windowsSetupUrl,
          ),
        ),
      ]);
}

/// the fixed download links the site serves (app/deploy/hostinger: the latest APK, the latest Windows installer)
const androidApkUrl = 'https://jaurea.com/valunivo/android/valunivo.apk';
const windowsSetupUrl = 'https://jaurea.com/valunivo/windows/VALUNIVO-Setup.exe';

/// an icon and a label on the platform's colour
class _DownloadButton extends StatelessWidget {
  final String label, url;
  final Widget icon;
  final Color color;
  const _DownloadButton({required this.label, required this.icon, required this.color, required this.url});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: () => launchUrl(Uri.parse(url), webOnlyWindowName: '_blank'),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
            icon,
            const SizedBox(width: 8),
            Flexible(
              child: Text(label, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Colors.white)),
            ),
          ]),
        ),
      );
}

/// the Windows mark: four panes
class _WindowsLogo extends StatelessWidget {
  final double size;
  final Color color;
  const _WindowsLogo({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    final gap = size * 0.08, pane = (size - gap) / 2;
    Widget p() => Container(width: pane, height: pane, color: color);
    return SizedBox(
      width: size,
      height: size,
      child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [p(), p()]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [p(), p()]),
      ]),
    );
  }
}
