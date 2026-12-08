import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Asks iOS to keep the app running after the user switches away, while
/// photos are copying or uploading. iOS allows about 30 seconds (sometimes
/// more); after that the app is suspended and work resumes on return.
///
/// Calls nest: the native task starts on the first [begin] and ends when
/// every [begin] has had its [end]. No-op on other platforms.
class BackgroundTaskBridge {
  BackgroundTaskBridge._();

  static const _channel = MethodChannel('caption_writer/background_task');
  static int _holds = 0;

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void begin() {
    _holds++;
    if (_holds == 1 && _supported) {
      _channel.invokeMethod<void>('begin').catchError((Object _) {});
    }
  }

  static void end() {
    if (_holds == 0) return;
    _holds--;
    if (_holds == 0 && _supported) {
      _channel.invokeMethod<void>('end').catchError((Object _) {});
    }
  }
}
