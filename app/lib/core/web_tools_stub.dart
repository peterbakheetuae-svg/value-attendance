import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// Not the web app: the phone and Windows show and print a PDF, and count an upload, with their own means.
class WebTools {
  WebTools._();
  static bool get available => false;
  static Widget pdfView(Uint8List bytes, {required void Function(int pages) onPages, required void Function(Object error) onError}) =>
      const SizedBox.shrink();
  static Future<int> printPdf(Uint8List bytes) async => throw UnsupportedError('web only');
  static Future<({int status, String body})> upload(Uri url, Map<String, String> headers, String body, void Function(int sent, int total) onProgress) async =>
      throw UnsupportedError('web only');
}
