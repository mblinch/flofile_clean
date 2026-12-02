import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Apple-only bridge for AirDrop / "Open in Flo File" image URLs.
///
/// Native iOS/macOS open-URL handlers copy files into a reachable path and
/// invoke this channel. Paths are queued until a caption session can ingest
/// them. No-ops on Android and other platforms.
class IncomingFilesService {
  IncomingFilesService._();

  static const _channel = MethodChannel('caption_writer/incoming_files');

  static final List<String> _pending = <String>[];
  static final StreamController<List<String>> _controller =
      StreamController<List<String>>.broadcast();
  static bool _listening = false;

  static bool get isApplePlatform =>
      !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  /// Live deliveries (also kept in [pending] until [takePending] drains them).
  static Stream<List<String>> get stream => _controller.stream;

  /// Paths waiting for a session folder (cold start / no open game).
  static List<String> get pending => List<String>.unmodifiable(_pending);

  static bool get hasPending => _pending.isNotEmpty;

  /// Start the MethodChannel handler once. Safe to call repeatedly.
  ///
  /// Also asks native for any files that arrived before Dart was ready.
  static void ensureListening() {
    if (!isApplePlatform || _listening) return;
    _listening = true;
    _channel.setMethodCallHandler(_onMethodCall);
    unawaited(_pullNativePending());
  }

  static Future<void> _pullNativePending() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getPending');
      final paths = _coercePaths(raw);
      if (paths.isNotEmpty) _enqueue(paths);
    } on MissingPluginException {
      // Widget tests / non-native embedders.
    } on PlatformException {
      // Native not ready yet; live openFiles deliveries still work.
    }
  }

  static Future<dynamic> _onMethodCall(MethodCall call) async {
    if (call.method != 'openFiles') return null;
    final paths = _coercePaths(call.arguments);
    if (paths.isEmpty) return null;
    _enqueue(paths);
    return null;
  }

  static List<String> _coercePaths(dynamic args) {
    final paths = <String>[];
    if (args is List) {
      for (final item in args) {
        if (item is String && item.isNotEmpty) paths.add(item);
      }
    } else if (args is String && args.isNotEmpty) {
      paths.add(args);
    }
    return paths;
  }

  static void _enqueue(List<String> paths) {
    for (final path in paths) {
      if (!_pending.contains(path)) _pending.add(path);
    }
    if (!_controller.isClosed) {
      _controller.add(List<String>.from(paths));
    }
  }

  /// For tests / Dart-side injection (e.g. after a delayed copy).
  static void enqueueForTesting(List<String> paths) => _enqueue(paths);

  /// Remove and return all pending paths.
  static List<String> takePending() {
    if (_pending.isEmpty) return const [];
    final out = List<String>.from(_pending);
    _pending.clear();
    return out;
  }

  /// Put paths back at the front of the queue (session not ready yet).
  static void requeue(List<String> paths) {
    if (paths.isEmpty) return;
    _pending.insertAll(0, paths.where((p) => !_pending.contains(p)));
  }
}
