import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/jph/pages/dashboard_employers/fingerprint_config.dart';

void main() {
  testWidgets('the punch shows in the circle: the checks in turn, then the error or the green check', (t) async {
    final status = ValueNotifier<PunchStatus?>(null);
    addTearDown(status.dispose);
    var punches = 0, actions = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AnimatedFingerprintAction(
          config: const FingerUiConfig(title: 'CHECK IN', subtitle: 'sub', color: Colors.orange, iconBg: Colors.orange),
          onSuccess: () async => punches++,
          status: status,
        ),
      ),
    ));
    Future<void> hold() async {
      final g = await t.startGesture(t.getCenter(find.descendant(of: find.byType(AnimatedFingerprintAction), matching: find.byType(GestureDetector)).first));
      await t.pump(const Duration(milliseconds: 150));
      await t.pump(const Duration(milliseconds: 600));
      await t.pump();
      await g.up();
      await t.pump();
    }

    expect(find.byIcon(Icons.fingerprint), findsOneWidget);
    await hold();
    expect(punches, 1);

    status.value = const PunchStatus.scanning('SCANNING');
    await t.pump();
    expect(find.text('SCANNING'), findsOneWidget);
    expect(find.byIcon(Icons.fingerprint), findsNothing);
    for (final w in ['Scan', 'DDNS', 'WiFi', 'GPS']) {
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text(w), findsOneWidget);
      await t.pump(const Duration(milliseconds: 300));
    }
    await hold();
    expect(punches, 1, reason: 'no second punch while one is being made');

    status.value = PunchStatus.error('OUTSIDE', actionLabel: 'DETAILS', onAction: () => actions++);
    await t.pump();
    expect(find.text('OUTSIDE'), findsOneWidget);
    expect(find.text('CHECK IN'), findsNothing);
    await t.tap(find.text('DETAILS'));
    expect(actions, 1);
    await hold();
    expect(punches, 2, reason: 'pressing again retries');

    status.value = const PunchStatus.success('DONE', subtitle: '09:05');
    await t.pump();
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('DONE'), findsOneWidget);
    expect(find.text('09:05'), findsOneWidget);
    await hold();
    expect(punches, 2, reason: 'a press on the success is not a check-out');
  });
}
