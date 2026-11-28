import 'dart:io';

import 'package:flutter/foundation.dart';

/// Opens [url] in the system browser / default handler.
Future<bool> openExternalUrl(String url) async {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  try {
    if (Platform.isMacOS) {
      final r = await Process.run('open', [trimmed]);
      return r.exitCode == 0;
    }
    if (Platform.isWindows) {
      final r = await Process.run('cmd', ['/c', 'start', '', trimmed]);
      return r.exitCode == 0;
    }
    if (Platform.isLinux) {
      final r = await Process.run('xdg-open', [trimmed]);
      return r.exitCode == 0;
    }
    // Mobile / other: best-effort via dart:io is unavailable; callers use plugins.
    debugPrint('[openExternalUrl] unsupported platform for $trimmed');
    return false;
  } catch (e) {
    debugPrint('[openExternalUrl] failed: $e');
    return false;
  }
}
