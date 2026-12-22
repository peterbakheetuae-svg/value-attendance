import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/core/location_fix.dart';
import 'package:jph_real_estate_hr/jph/widgets/location_gate.dart';

void main() {
  test('the installed app keeps the GPS gate', () {
    expect(gateLetsThrough(FixState.verified, checkOut: false, web: false), isTrue);
    expect(gateLetsThrough(FixState.weak, checkOut: false, web: false), isFalse);
    expect(gateLetsThrough(FixState.outside, checkOut: false, web: false), isFalse);
    expect(gateLetsThrough(FixState.outside, checkOut: true, web: false), isTrue);
  });

  test('the web app leaves a doubtful or missing reading to the server (office DDNS)', () {
    for (final s in [FixState.weak, FixState.uncertain, FixState.outside, FixState.approximate, FixState.noFix, FixState.denied, FixState.gpsOff]) {
      expect(gateLetsThrough(s, checkOut: false, web: true), isTrue, reason: s.name);
    }
    expect(gateLetsThrough(FixState.mocked, checkOut: false, web: true), isFalse);
    expect(gateLetsThrough(FixState.suspicious, checkOut: false, web: true), isFalse);
  });
}
