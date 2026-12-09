import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/jph/services/alert_center.dart';

/// 2026-12-09 (owner: «لوحة التحكم بتعلق عند المالك والمدير العام»): the unread history never rings / pops up again.
void main() {
  final now = DateTime.utc(2026, 12, 9, 12);
  Map<String, dynamic> n(String id, Duration ago, [String type = 'unauthorized_exit']) =>
      {'id': id, 'type': type, 'created_at': now.subtract(ago).toIso8601String()};

  // newest first, as the server sends them
  final history = [
    n('new', const Duration(minutes: 3)),
    n('h1', const Duration(hours: 2)),
    n('h2', const Duration(days: 1), 'tracking_stopped'),
    n('h3', const Duration(days: 2)),
  ];

  test('first look after start: only the last 10 minutes, oldest first', () {
    final f = AlertCenter.freshOf(history, {}, first: true, now: now);
    expect(f.map((x) => x['id']), ['new']);
  });

  test('the next looks: the old unread ringing alerts are NOT alerted (they were, one dialog each)', () {
    final floor = AlertCenter.newestOf(history);
    // the first look alerted «new» (remembered); 20 s later the same list comes back
    final f = AlertCenter.freshOf(history, {'new'}, first: false, floor: floor, now: now.add(const Duration(seconds: 20)));
    expect(f, isEmpty);
  });

  test('an older unread one entering the 100-row window later is still history', () {
    final floor = AlertCenter.newestOf(history);
    final later = [...history.skip(1), n('older', const Duration(days: 5))];
    expect(AlertCenter.freshOf(later, {'new'}, first: false, floor: floor, now: now), isEmpty);
  });

  test('what arrives after the start is alerted, oldest first — whatever the phone clock says', () {
    final floor = AlertCenter.newestOf(history);
    final arrived = [
      {'id': 'a2', 'type': 'unauthorized_exit', 'created_at': now.add(const Duration(minutes: 5)).toIso8601String()},
      {'id': 'a1', 'type': 'back_in_office', 'created_at': now.add(const Duration(minutes: 1)).toIso8601String()},
      ...history,
    ];
    // a phone clock a day ahead / a day behind changes nothing after the first look
    for (final clock in [now.add(const Duration(days: 1)), now.subtract(const Duration(days: 1))]) {
      final f = AlertCenter.freshOf(arrived, {'new'}, first: false, floor: floor, now: clock);
      expect(f.map((x) => x['id']), ['a1', 'a2']);
    }
  });

  test('no unread at the start: everything after it is new', () {
    expect(AlertCenter.newestOf(const []), isNull);
    final f = AlertCenter.freshOf([n('x', const Duration(seconds: 5))], {}, first: false, floor: null, now: now);
    expect(f.map((x) => x['id']), ['x']);
  });
}
