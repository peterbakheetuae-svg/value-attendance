import 'dart:io' show File, Platform;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Saves bytes where the user can find them: on web a browser download; on Android / iOS / Windows the system
/// «حفظ باسم» dialog (the old silent save put the file in the app's private folder on Android, and in Downloads with
/// no word on Windows, so it looked like nothing was downloaded). false when the user cancels.
Future<bool> saveBytes(String baseName, String ext, Uint8List bytes, {MimeType mime = MimeType.other}) async {
  if (kIsWeb) {
    await FileSaver.instance.saveFile(name: baseName, bytes: bytes, ext: ext, mimeType: mime);
    return true;
  }
  final mobile = Platform.isAndroid || Platform.isIOS;
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'حفظ الملف',
    fileName: '$baseName.$ext',
    bytes: bytes, // Android / iOS write it themselves
    type: mobile ? FileType.any : FileType.custom,
    allowedExtensions: mobile ? null : [ext],
  );
  if (path == null) return false;
  if (!mobile) {
    final p = path.toLowerCase().endsWith('.${ext.toLowerCase()}') ? path : '$path.$ext';
    await File(p).writeAsBytes(bytes, flush: true);
  }
  return true;
}

Future<bool> saveXlsx(String baseName, Uint8List bytes) =>
    saveBytes(baseName, 'xlsx', bytes, mime: MimeType.microsoftExcel);
