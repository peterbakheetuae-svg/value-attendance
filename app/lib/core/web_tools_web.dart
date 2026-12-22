import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// window.VaTools — app/web_tools/va-tools.js (added to index.html at build time, like the document editor).
@JS('VaTools')
external _VaTools? get _tools;

extension type _VaTools._(JSObject _) implements JSObject {
  external JSPromise<JSNumber> pdf(JSObject el, JSUint8Array bytes);
  external JSPromise<JSNumber> printPdf(JSUint8Array bytes);
  external JSPromise<_Answer> upload(String url, String headers, String body, JSFunction onProgress);
}

extension type _Answer._(JSObject _) implements JSObject {
  external int get status;
  external String get body;
}

extension type _El._(JSObject _) implements JSObject {
  external _Style get style;
}

extension type _Style._(JSObject _) implements JSObject {
  external set width(String v);
  external set height(String v);
}

class WebTools {
  WebTools._();
  static bool get available => _tools != null;

  /// the document's pages, drawn as they are reached, with zoom buttons
  static Widget pdfView(Uint8List bytes, {required void Function(int pages) onPages, required void Function(Object error) onError}) =>
      HtmlElementView.fromTagName(
        tagName: 'div',
        onElementCreated: (el) {
          (el as _El).style
            ..width = '100%'
            ..height = '100%';
          _tools!.pdf(el as JSObject, bytes.toJS).toDart.then((n) => onPages(n.toDartInt), onError: (Object e) => onError(e));
        },
      );

  /// the browser's print dialog on the document's pages
  static Future<int> printPdf(Uint8List bytes) async => (await _tools!.printPdf(bytes.toJS).toDart).toDartInt;

  static Future<({int status, String body})> upload(Uri url, Map<String, String> headers, String body, void Function(int sent, int total) onProgress) async {
    final r = await _tools!.upload('$url', jsonEncode(headers), body, ((int s, int t) => onProgress(s, t)).toJS).toDart;
    return (status: r.status, body: r.body);
  }
}
