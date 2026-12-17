import 'dart:io';

import 'package:flutter/services.dart';

/// Best-effort Android MediaStore notification. Restored public files are
/// indexed so Gallery and other apps can see them; removed public paths drop
/// out of the public index. No-op on desktop or when the channel is absent.
class MediaScanner {
  MediaScanner._();

  static const MethodChannel _channel =
      MethodChannel('com.hexadigitall.makaw/system');

  static Future<void> scan(Iterable<String> paths) async {
    if (!Platform.isAndroid) return;
    final cleaned = paths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    if (cleaned.isEmpty) return;
    try {
      await _channel.invokeMethod('scanMediaFiles', {'paths': cleaned});
    } catch (_) {}
  }
}
