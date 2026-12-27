import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The font of every Arabic document the app builds itself — use it in place of `pw.Font.ttf`.
///
/// The `pdf` package (3.13.1, bidi_utils.dart) gives the shape of a «ي» standing alone (U+FEF1) no glyph, so its width is
/// zero and it is printed on top of the letter before it: «تجاري», «الشهري», «سنوي» (owner, 2026-12-27). It gives that
/// glyph to a lone «ى» (U+FEEF) instead: «أخرى» is printed «أخري». Both are set right from the letters themselves.
class ArabicPdfFont extends pw.TtfFont {
  ArabicPdfFont(super.data);

  @override
  PdfFont buildFont(PdfDocument pdfDocument) {
    final f = _Font(pdfDocument, data, protect: protect);
    final glyphs = f.font.charToGlyphIndexMap;
    for (final (letter, alone) in const [(0x064A, 0xFEF1), (0x0649, 0xFEEF)]) {
      final g = glyphs[letter];
      if (g != null) glyphs[alone] = g;
    }
    return f;
  }
}

/// The package places right-to-left words by the width of their ink, not the room they take: after a letter that reaches
/// out of its room (ر، و، ل) the space between two words nearly closes («دورالأرضي»). A word is as wide as its room here.
class _Font extends PdfTtfFont {
  _Font(super.pdfDocument, super.bytes, {super.protect});

  @override
  PdfFontMetrics stringMetrics(String s, {double letterSpacing = 0}) {
    final m = super.stringMetrics(s, letterSpacing: letterSpacing);
    return m.copyWith(left: 0, right: m.advanceWidth);
  }
}
