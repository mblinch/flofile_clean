import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// FTP progress in the iPhone Dynamic Island and on the Lock Screen
/// (an iOS Live Activity, iOS 16.2+). No-op elsewhere.
class LiveActivityBridge {
  LiveActivityBridge._();

  static const _channel = MethodChannel('caption_writer/live_activity');

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Why iOS would not show the activity (null when it is showing).
  static final ValueNotifier<String?> problem = ValueNotifier<String?>(null);

  static DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  static String _lastKey = '';

  /// Starts the activity on the first call of a batch, then updates it.
  /// Progress-only changes are sent at most about once a second.
  static void update({
    required String profile,
    required int sent,
    required int total,
    required int failed,
    required int active,
    required double? progress,
    required String name,
  }) {
    if (!_supported) return;
    final key = '$sent|$total|$failed|$active|$name';
    final now = DateTime.now();
    if (key == _lastKey &&
        now.difference(_lastSent) < const Duration(milliseconds: 900)) {
      return;
    }
    _lastKey = key;
    _lastSent = now;
    _channel.invokeMethod<String>('update', {
      'profile': profile,
      'sent': sent,
      'total': total,
      'failed': failed,
      'active': active,
      'progress': progress ?? -1.0,
      'name': name,
    }).then((value) {
      problem.value = value;
    }, onError: (Object e) {
      problem.value = 'Live Activity unavailable: $e';
    });
  }

  static void end({
    required int sent,
    required int total,
    required int failed,
  }) {
    if (!_supported) return;
    _lastKey = '';
    _channel.invokeMethod<void>('end', {
      'sent': sent,
      'total': total,
      'failed': failed,
    }).catchError((Object _) {});
  }
}
