import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/jph/widgets/pdf_font.dart';
import 'package:pdf/pdf.dart';

/// The Arabic of the app's own documents: every shape of every letter has a width — one without is printed on top of its
/// neighbour («تجاري», «الشهري»: the price offer printed from the Windows app).
void main() {
  for (final file in ['Cairo-Bold', 'Cairo-Regular']) {
    test('$file: no Arabic letter shape without a width; «ى» alone is not «ي»', () {
      final f = ArabicPdfFont(File('assets/fonts/$file.ttf').readAsBytesSync().buffer.asByteData()).buildFont(PdfDocument()) as PdfTtfFont;
      final none = [for (var c = 0xFE80; c <= 0xFEFC; c++) if (f.glyphMetrics(c).advanceWidth <= 0) c.toRadixString(16)];
      expect(none, isEmpty);
      final glyphs = f.font.charToGlyphIndexMap;
      expect(glyphs[0xFEF1], glyphs[0x064A]);
      expect(glyphs[0xFEEF], glyphs[0x0649]);
      // «دور» as it is drawn: a word is as wide as the room it takes, or the space after it closes
      final word = f.stringMetrics('\uFEAD\uFEED\uFEA9');
      expect(word.width, word.advanceWidth);
    });
  }

  test('no document goes back to the package\'s own font', () {
    final bad = Directory('lib').listSync(recursive: true).whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('pdf_font.dart') && f.readAsStringSync().contains('pw.Font.ttf(')).map((f) => f.path);
    expect(bad, isEmpty);
  });
}
