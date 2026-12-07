import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'native_file_picker.dart';

/// A camera plugged into the phone over USB (PTP/MTP), e.g. Canon, Nikon, Sony.
class ConnectedCamera {
  const ConnectedCamera({required this.id, required this.name});

  final String id;
  final String name;
}

/// iOS ImageCaptureCore bridge (`ios/Runner/CameraIngest.swift`).
///
/// Cameras in mass-storage mode and card readers are not listed here; they
/// mount as a volume and go through the Files card flow.
class CameraIngestBridge {
  CameraIngestBridge._();

  static const MethodChannel _channel =
      MethodChannel('caption_writer/camera_ingest');

  static bool get supported => !kIsWeb && Platform.isIOS;

  /// Cameras attached right now. Waits up to [timeout] for USB enumeration.
  /// Throws [PlatformException] `denied` when camera access was refused.
  static Future<List<ConnectedCamera>> findCameras({
    Duration timeout = const Duration(milliseconds: 1800),
  }) async {
    if (!supported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'findCameras',
        {'timeoutMs': timeout.inMilliseconds},
      );
      return [
        for (final item in raw ?? const [])
          if (item is Map)
            ConnectedCamera(
              id: item['id']?.toString() ?? '',
              name: item['name']?.toString() ?? 'Camera',
            ),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Every JPEG on [camera] with its Protect flag. Opens a camera session;
  /// call [release] when done.
  static Future<List<CardJpegEntry>> listJpegs(ConnectedCamera camera) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'listJpegs',
      {'id': camera.id},
    );
    return [
      for (final item in raw ?? const [])
        if (item is Map && (item['path']?.toString() ?? '').isNotEmpty)
          CardJpegEntry(
            path: item['path'].toString(),
            locked: item['locked'] == true,
            size: (item['size'] as num?)?.toInt() ?? 0,
          ),
    ];
  }

  /// Downloads [jobs] off the camera, one at a time, into their dest paths.
  static Future<List<CardCopyOutcome>> importJpegs({
    required String destFolder,
    required List<CardCopyJob> jobs,
    void Function(CardCopyOutcome outcome)? onOutcome,
  }) async {
    if (jobs.isEmpty) return const [];
    final reported = <String>{};
    final outcomes = <CardCopyOutcome>[];
    void report(CardCopyOutcome outcome) {
      if (!reported.add(outcome.source)) return;
      outcomes.add(outcome);
      onOutcome?.call(outcome);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'importProgress') {
        final outcome = CardCopyOutcome.fromNative(call.arguments);
        if (outcome != null) report(outcome);
      }
      return null;
    });
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('importJpegs', {
        'destFolder': destFolder,
        'items': [
          for (final job in jobs) {'source': job.source, 'dest': job.dest},
        ],
      });
      for (final item in raw ?? const []) {
        final outcome = CardCopyOutcome.fromNative(item);
        if (outcome != null) report(outcome);
      }
    } on PlatformException catch (e) {
      for (final job in jobs) {
        report(CardCopyOutcome(
          source: job.source,
          ok: false,
          error: 'Camera: ${e.code} ${e.message ?? ''}'.trim(),
        ));
      }
    } finally {
      _channel.setMethodCallHandler(null);
    }
    return outcomes;
  }

  static Future<void> release() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('release');
    } catch (_) {}
  }
}
