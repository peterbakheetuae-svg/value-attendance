import 'package:flutter/foundation.dart';
import 'package:jph_real_estate_hr/core/dev_log.dart';

/// Development diagnostics only. In a release build nothing is written: API responses, request bodies and ids used to
/// reach the device log (logcat / console) through devLog() in every build.
void devLog(Object? message) {
  if (kDebugMode) debugPrint('$message');
}
