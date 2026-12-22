import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jph_real_estate_hr/core/api.dart';
import 'package:jph_real_estate_hr/jph/pages/exclusive/unit_files.dart';

/// 2026-12-22: a signed form uploaded on a slow line was saved two and three times — a write that got no answer in time
/// was sent again. A write goes once; only a read, or a write the server recognises by its id, is repeated.
void main() {
  test('an upload is one request, with its progress up to the whole size', () async {
    var n = 0;
    final seen = <(int, int)>[];
    final api = ApiClient(baseUrl: 'http://x', client: MockClient.streaming((req, body) async {
      n++;
      final got = await body.toBytes();
      expect(req.contentLength, got.length);
      expect((jsonDecode(utf8.decode(got)) as Map)['kind'], 'contract');
      return http.StreamedResponse(Stream.value(utf8.encode('{"file":{"id":"1"}}')), 201);
    }));
    final r = await api.upload('/exclusive/units/1/files', {'kind': 'contract', 'data': 'A' * 200000}, onProgress: (s, t) => seen.add((s, t)));
    expect((r['file'] as Map)['id'], '1');
    expect(n, 1);
    expect(seen.length, greaterThan(3), reason: 'it moves, not one jump');
    expect(seen.last.$1, seen.last.$2);
  });

  test('an upload that fails is not sent again', () async {
    var n = 0;
    final api = ApiClient(baseUrl: 'http://x', client: MockClient.streaming((req, body) async {
      n++;
      throw http.ClientException('reset');
    }));
    await expectLater(api.upload('/f', {'a': 1}, onProgress: (_, _) {}), throwsA(isA<ApiException>().having((e) => e.isNetwork, 'network', true)));
    expect(n, 1);
  });

  testWidgets('a write with no answer in time is not repeated', (tester) async {
    var n = 0;
    final api = ApiClient(baseUrl: 'http://x', client: MockClient((_) { n++; return Completer<http.Response>().future; }));
    Object? error;
    unawaited(api.post('/cash/expenses', {'amount': 5}).then((_) {}, onError: (Object e) { error = e; }));
    await tester.pump(const Duration(minutes: 3));
    expect(error, isA<ApiException>());
    expect(n, 1);
  });

  testWidgets('the window counts: file, percent and size; then «being saved»', (tester) async {
    final step = ValueNotifier<UploadStep>((file: 2, files: 3, name: 'استمارة.pdf', sent: 1000000, total: 2000000));
    await tester.pumpWidget(MaterialApp(home: UploadWindow(step)));
    expect(find.textContaining('50%'), findsOneWidget);
    expect(find.textContaining('1.0 ميجا من 2.0 ميجا'), findsOneWidget);
    expect(find.textContaining('2 من 3'), findsOneWidget);
    step.value = (file: 2, files: 3, name: 'استمارة.pdf', sent: 2000000, total: 2000000);
    await tester.pump();
    expect(find.textContaining('بيتحفظ'), findsOneWidget);
  });
}
