import 'package:flutter/foundation.dart';

/// Development diagnostics only. In a release build nothing is written: API responses, request bodies and ids used to
/// reach the device log (logcat / console) through print() in every build.
void devLog(Object? message) {
  if (kDebugMode) debugPrint('$message');
}
