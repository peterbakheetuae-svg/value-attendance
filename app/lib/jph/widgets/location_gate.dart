import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/location_fix.dart';
import '../../core/office_wifi.dart';
import '../pages/dashboard_employers/fingerprint_config.dart' show PunchStatus;
import '../pages/settings/gps_diagnostics_page.dart';
import '../services/api_service.dart';

/// Whether the phone lets the punch go on to the server. 2026-12-22: in a browser (no Wi-Fi to read, a weak GPS
/// indoors) a doubtful or missing reading goes on too — the server decides with the office's own network (its DDNS
/// name, api/src/lib/office-ip.ts) and refuses with its own message otherwise; only a fake / frozen reading stops here.
bool gateLetsThrough(FixState s, {required bool checkOut, required bool web}) =>
    s == FixState.verified ||
    s == FixState.noOffice ||
    s == FixState.wifi ||
    (checkOut && (s == FixState.outside || s == FixState.uncertain)) ||
    (web && s != FixState.mocked && s != FixState.suspicious);

/// The location check before a punch (check-in / check-out). 2026-12-22 (owner): no pop-up — the fingerprint circle
/// shows the progress and the verdict (PunchStatus). The server still decides — under «monitor» the employee may send a
/// doubtful reading anyway (it is recorded as doubtful), under «enforce» only a retry is offered.
class LocationGate {
  LocationGate._();

  /// go = true: send the punch (no report: the company does not use the location). go = false: the phone stopped it,
  /// [failure] says why.
  static Future<({bool go, FixReport? report})> run() async {
    var policy = const FixPolicy();
    var checkOut = false;
    try {
      final r = await ApiService.post({'action': 'location_policy'});
      policy = FixPolicy.from(r['policy']);
      checkOut = r['checkedIn'] == true;
    } catch (_) {/* the default rules */}
    if (!policy.gpsRequired) return (go: true, report: null);
    final r = await LocationFix.acquire(policy);
    final go = gateLetsThrough(r.state, checkOut: checkOut, web: kIsWeb);
    if (!go) _report(r, checkOut);
    return (go: go, report: r);
  }

  /// the phone stopped this try: tell the server, so the evidence list shows it with its reading (2026-12-02;
  /// recording only — best effort, never blocks or shows an error)
  static void _report(FixReport r, bool checkOut) {
    final f = r.fix;
    ApiService.post({
      'action': 'attendance_attempt',
      'step': checkOut ? 'check_out' : 'check_in',
      'state': r.state.name,
      if (f != null) ...{'lat': f.lat, 'lng': f.lng, 'accuracyM': double.parse(f.accuracyM.toStringAsFixed(1))},
      if (f?.mocked == true) 'mocked': true,
      if (r.distanceM != null) 'distanceM': r.distanceM!.round(),
      'wifiConnected': OfficeWifi.onOffice(r.wifiBssid, r.policy.offices),
      'wifiHeard': r.wifiSeen.isNotEmpty,
      // 2026-12-05: what happened to the scan, and whether a GPS-provider fix was there (numbers / words only)
      if (r.wifiScan != null) 'wifiScan': r.wifiScan,
      if (r.wifiSeen.isNotEmpty) 'wifiBestRssi': r.wifiSeen.map((s) => s.rssi).reduce((a, b) => a > b ? a : b),
      'gnss': r.gnss != null,
    }).catchError((_) => <String, dynamic>{});
  }

  /// why the punch stopped, for the fingerprint circle, with the one step that helps (pressing again = a retry)
  static PunchStatus failure(BuildContext context, FixReport r, {required VoidCallback sendAnyway}) {
    final s = r.state;
    final title = s == FixState.outside && r.distanceM != null
        ? 'إنت بره المكتب — بعيد ${r.distanceM!.round()} متر'
        : s.message;
    final (String, VoidCallback) action;
    if (s == FixState.gpsOff) {
      action = ('افتح إعدادات الموقع', () => Geolocator.openLocationSettings());
    } else if (s == FixState.denied || s == FixState.approximate) {
      action = ('افتح إعدادات التطبيق', () => Geolocator.openAppSettings());
    } else if (r.policy.mode == 'monitor' && r.fix != null && !s.blocking && s != FixState.mocked && s != FixState.suspicious) {
      // monitor: a doubtful reading may still be sent (the server records it as doubtful); never a fake one
      action = ('سجّل برضه', sendAnyway);
    } else {
      action = ('تفاصيل', () => Navigator.push(context, MaterialPageRoute(builder: (_) => GpsDiagnosticsPage(report: r))));
    }
    return PunchStatus.error(title, actionLabel: action.$1, onAction: action.$2);
  }
}
