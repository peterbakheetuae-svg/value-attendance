import 'dart:typed_data';

import 'package:file_saver/file_saver.dart' show MimeType;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/save_file.dart';
import '../../core/web_tools.dart';

/// A [PdfPreview] that also works in the web app — use it in [PdfPreview]'s place, with the same arguments.
///
/// On the web the printing package draws its preview with pdf.js, which it checks for and loads through `eval` and
/// a script from unpkg.com, and it prints through a blob: iframe with an inline script. The site's enforced CSP
/// (app/deploy/hostinger/.htaccess: no 'unsafe-eval', scripts and frames from 'self' only) refuses all of it, the
/// package's lock is never released, and the preview spins forever. So on the web the document is built here and
/// shown by the site's own copy of pdf.js (core/web_tools.dart), with print and download; on the phone / Windows the
/// package's preview stays exactly as it was.
class AppPdfPreview extends StatelessWidget {
  final LayoutCallback _build;
  final PdfPageFormat? initialPageFormat;
  final bool allowPrinting, allowSharing, canChangePageFormat, canChangeOrientation, canDebug, dynamicLayout;
  final String? pdfFileName;
  final PdfActionBarTheme actionBarTheme;
  final void Function(BuildContext context)? onPrinted, onShared;

  // the same defaults as [PdfPreview]
  const AppPdfPreview({
    super.key,
    required LayoutCallback build,
    this.initialPageFormat,
    this.allowPrinting = true,
    this.allowSharing = true,
    this.canChangePageFormat = true,
    this.canChangeOrientation = true,
    this.canDebug = true,
    this.dynamicLayout = true,
    this.pdfFileName,
    this.actionBarTheme = const PdfActionBarTheme(),
    this.onPrinted,
    this.onShared,
  }) : _build = build;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return _WebPdfPanel(
        build: _build,
        format: initialPageFormat ?? PdfPageFormat.a4,
        fileName: pdfFileName,
        color: actionBarTheme.backgroundColor,
        onSaved: onShared,
      );
    }
    return PdfPreview(
      build: _build,
      initialPageFormat: initialPageFormat,
      allowPrinting: allowPrinting,
      allowSharing: allowSharing,
      canChangePageFormat: canChangePageFormat,
      canChangeOrientation: canChangeOrientation,
      canDebug: canDebug,
      dynamicLayout: dynamicLayout,
      pdfFileName: pdfFileName,
      actionBarTheme: actionBarTheme,
      onPrinted: onPrinted,
      onShared: onShared,
    );
  }
}

class _WebPdfPanel extends StatefulWidget {
  final LayoutCallback build;
  final PdfPageFormat format;
  final String? fileName;
  final Color? color;
  final void Function(BuildContext context)? onSaved;
  const _WebPdfPanel({required this.build, required this.format, this.fileName, this.color, this.onSaved});

  @override
  State<_WebPdfPanel> createState() => _WebPdfPanelState();
}

class _WebPdfPanelState extends State<_WebPdfPanel> {
  late final Future<Uint8List> _bytes = Future<Uint8List>.sync(() => widget.build(widget.format));
  bool _saving = false, _printing = false;
  bool _failed = false; // the viewer could not show it: the file is still offered as a download

  Widget? _view; // one element for the life of the page: a rebuild never loads the document again

  String get _name {
    final n = (widget.fileName ?? 'document.pdf').trim();
    return n.toLowerCase().endsWith('.pdf') ? n.substring(0, n.length - 4) : n;
  }

  Future<void> _print(Uint8List bytes) async {
    setState(() => _printing = true);
    try {
      await WebTools.printPdf(bytes);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ماقدرناش نطبع من هنا — نزّل الملف واطبعه')));
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Widget _action(String label, IconData icon, bool busy, Color color, VoidCallback onTap) => Expanded(
        child: SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: busy ? null : onTap,
            icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(icon),
            label: Text(label, style: const TextStyle(fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
          ),
        ),
      );

  Future<void> _download(Uint8List bytes) async {
    setState(() => _saving = true);
    try {
      await saveBytes(_name, 'pdf', bytes, mime: MimeType.pdf);
      if (mounted) widget.onSaved?.call(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('ماقدرناش نجهّز الملف: ${s.error}', textAlign: TextAlign.center),
            ),
          );
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final bytes = s.data!;
        if (WebTools.available && !_failed) {
          return Column(children: [
            Expanded(
              child: _view ??= WebTools.pdfView(bytes, onPages: (_) {}, onError: (_) {
                if (mounted) setState(() => _failed = true);
              }),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                _action('طباعة', Icons.print_rounded, _printing, color, () => _print(bytes)),
                const SizedBox(width: 10),
                _action('تنزيل الـ PDF', Icons.download_rounded, _saving, color, () => _download(bytes)),
              ]),
            ),
          ]);
        }
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.picture_as_pdf_rounded, size: 72, color: color),
              const SizedBox(height: 12),
              Text('$_name.pdf', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              const Text('الملف جاهز. نزّله وافتحه، وتقدر تطبعه من البرنامج اللي بيفتحه.', textAlign: TextAlign.center),
              const SizedBox(height: 20),
              SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : () => _download(bytes),
                  icon: _saving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.download_rounded),
                  label: const Text('تنزيل الـ PDF', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                  style: ElevatedButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// A page that shows a PDF (an uploaded file, or a report built by [build]) with print and download / share.
Future<void> openPdf(BuildContext context, {required String name, required LayoutCallback build, PdfPageFormat format = PdfPageFormat.a4}) =>
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
        body: SafeArea(
          child: AppPdfPreview(build: build, initialPageFormat: format, pdfFileName: name.toLowerCase().endsWith('.pdf') ? name : '$name.pdf',
              canChangePageFormat: false, canChangeOrientation: false, canDebug: false, dynamicLayout: false),
        ),
      ),
    ));

/// Print a document the app built: the phone opens the system's print screen as before; the web app (where the printing
/// package's dialog never opens) and Windows show the document first, with its print button.
Future<void> printPdf(BuildContext context, {required String name, required LayoutCallback build, PdfPageFormat format = PdfPageFormat.a4}) async {
  if (kIsWeb || defaultTargetPlatform == TargetPlatform.windows) return openPdf(context, name: name, build: build, format: format);
  await Printing.layoutPdf(name: name, onLayout: build);
}
