import 'dart:async';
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

  static final StreamController<ConnectedCamera> _attached =
      StreamController<ConnectedCamera>.broadcast();
  static void Function(Object? args)? _onImportProgress;
  static var _listening = false;

  /// Cameras plugged in while the app runs (once access was granted).
  static Stream<ConnectedCamera> get attached {
    _ensureHandler();
    return _attached.stream;
  }

  /// One handler for everything native sends: plug-in events and import
  /// progress (only while [importJpegs] runs).
  /// The camera plugged in right now (USB, access granted), or null.
  static final ValueNotifier<ConnectedCamera?> connected =
      ValueNotifier<ConnectedCamera?>(null);

  static void _setAttached(ConnectedCamera camera) {
    connected.value = camera;
    _attached.add(camera);
  }

  static void _ensureHandler() {
    if (!supported || _listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'cameraAttached':
          final args = call.arguments;
          if (args is Map) {
            _setAttached(ConnectedCamera(
              id: args['id']?.toString() ?? '',
              name: args['name']?.toString() ?? 'Camera',
            ));
          }
        case 'cameraDetached':
          final args = call.arguments;
          final id = args is Map ? args['id']?.toString() : null;
          if (id == null || connected.value?.id == id) connected.value = null;
        case 'importProgress':
          _onImportProgress?.call(call.arguments);
      }
      return null;
    });
    // A camera plugged in before the app was listening: its event was lost.
    unawaited(() async {
      try {
        final raw =
            await _channel.invokeMethod<List<dynamic>>('connectedCameras');
        for (final item in raw ?? const []) {
          if (item is! Map || connected.value != null) continue;
          _setAttached(ConnectedCamera(
            id: item['id']?.toString() ?? '',
            name: item['name']?.toString() ?? 'Camera',
          ));
        }
      } catch (_) {}
    }());
  }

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

    _ensureHandler();
    _onImportProgress = (args) {
      final outcome = CardCopyOutcome.fromNative(args);
      if (outcome != null) report(outcome);
    };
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
      _onImportProgress = null;
    }
    return outcomes;
  }

  /// Small JPEG preview of a photo from the last [listJpegs].
  static Future<Uint8List?> thumbnail(String path) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {'path': path});
    } catch (_) {
      return null;
    }
  }

  static Future<void> release() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('release');
    } catch (_) {}
  }
}
