import 'dart:io';

import 'package:flutter/services.dart';

import 'preferences_service.dart';

/// Marimba chime when landing on a multi-frame burst.
class BurstDetectionSound {
  static const assetPath = 'assets/sounds/flofile_chime_marimba.wav';

  static Future<void>? _playing;
  static String? _cachedPath;

  /// Plays the burst chime when sounds are enabled.
  ///
  /// Pass [preview] to hear it from Preferences even if the toggle is off.
  static Future<void> play({bool preview = false}) {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return Future<void>.value();
    }
    final current = _playing;
    if (current != null) return current;
    final next = _play(preview: preview);
    _playing = next;
    return next.whenComplete(() {
      if (identical(_playing, next)) _playing = null;
    });
  }

  static Future<void> _play({required bool preview}) async {
    try {
      if (!preview) {
        final prefs = await PreferencesService.getInstance();
        if (!await prefs.getSoundsEnabled()) return;
        if (!await prefs.getBurstDetectionSoundEnabled()) return;
      }
      final path = await _ensureTempFile();
      await _playFile(path);
    } catch (e) {
      print('Burst detection sound failed: $e');
    }
  }

  /// Copy the bundled asset to a temp file once so afplay / SoundPlayer can
  /// open a real path (asset bundle entries are not filesystem files).
  static Future<String> _ensureTempFile() async {
    final cached = _cachedPath;
    if (cached != null && File(cached).existsSync()) return cached;

    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'quickcap_burst_detection.wav',
    );
    await file.writeAsBytes(bytes, flush: true);
    _cachedPath = file.path;
    return file.path;
  }

  static Future<void> _playFile(String path) async {
    if (Platform.isMacOS) {
      await Process.run('afplay', [path]);
    } else if (Platform.isWindows) {
      final escaped = path.replaceAll("'", "''");
      await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "(New-Object System.Media.SoundPlayer '$escaped').PlaySync()",
      ]);
    } else if (Platform.isLinux) {
      final pulse = await Process.run('paplay', [path]);
      if (pulse.exitCode != 0) {
        await Process.run('aplay', [path]);
      }
    }
  }
}
