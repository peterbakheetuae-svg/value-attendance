import 'dart:typed_data';

import 'package:pdf/pdf.dart';
// ignore_for_file: implementation_imports
import 'package:pdf/src/pdf/format/array.dart';
import 'package:pdf/src/pdf/format/base.dart';
import 'package:pdf/src/pdf/format/dict.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/format/string.dart';
import 'package:pdf/widgets.dart' as pw;

/// A form's background page (a PNG with a palette, 300 dpi) put into the PDF as it is.
///
/// The pdf package would decode the picture to 25 MB of colours and compress them again, in Dart, on the app's only
/// thread: four pages froze the whole app for seconds. A PDF reads a PNG's own compressed data (FlateDecode with the PNG
/// predictor and an indexed colour space), so nothing is decoded: at once, no quality lost, and a smaller file.
/// Any other kind of PNG goes the package's way.
pw.Widget pngPage(PdfDocument doc, Uint8List b, double width, double height) {
  final im = paletteImage(doc, b);
  if (im == null) return pw.Image(pw.MemoryImage(b), width: width, height: height, fit: pw.BoxFit.fill);
  return pw.CustomPaint(size: PdfPoint(width, height), painter: (canvas, size) => canvas.drawImage(im, 0, 0, width, height));
}

/// the picture as a PDF object holding the PNG's own data; null when it is not an 8-bit palette PNG without transparency
PdfImage? paletteImage(PdfDocument doc, Uint8List b) {
  final d = ByteData.sublistView(b);
  if (b.length < 33 || d.getUint32(0) != 0x89504E47) return null;
  final w = d.getUint32(16), h = d.getUint32(20);
  if (b[24] != 8 || b[25] != 3 || b[28] != 0) return null; // 8 bits, palette, not interlaced
  Uint8List? palette;
  final data = BytesBuilder(copy: false);
  for (var i = 8; i + 12 <= b.length;) {
    final n = d.getUint32(i), type = String.fromCharCodes(b, i + 4, i + 8);
    if (i + 12 + n > b.length || type == 'tRNS') return null;
    final body = Uint8List.sublistView(b, i + 8, i + 8 + n);
    if (type == 'PLTE') palette = body;
    if (type == 'IDAT') data.add(body);
    i += 12 + n;
  }
  if (palette == null || data.isEmpty) return null;
  // an empty picture of the package's own, then its real description and data
  final im = PdfImage(doc, image: Uint8List(0), width: 1, height: 0, alpha: false);
  im.params['/Width'] = PdfNum(w);
  im.params['/Height'] = PdfNum(h);
  im.params['/ColorSpace'] = PdfArray([const PdfName('/Indexed'), const PdfName('/DeviceRGB'), PdfNum(palette.length ~/ 3 - 1),
    PdfString(palette, format: PdfStringFormat.binary)]);
  im.params['/Filter'] = const PdfName('/FlateDecode');
  im.params['/DecodeParms'] = PdfDict<PdfDataType>.values({
    '/Predictor': const PdfNum(15), '/Colors': const PdfNum(1), '/BitsPerComponent': const PdfNum(8), '/Columns': PdfNum(w)});
  im.buf.putBytes(data.takeBytes());
  return im;
}
