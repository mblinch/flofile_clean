import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One verb guess from the on-device photo model.
class PhotoVerbGuess {
  const PhotoVerbGuess(this.label, this.confidence);

  /// Class label from the model: the training folder name (a verb label).
  final String label;

  /// 0–1.
  final double confidence;
}

/// Result of classifying one photo.
class PhotoVerbResult {
  const PhotoVerbResult({required this.available, this.guesses = const []});

  /// False when no model is installed for the sport.
  final bool available;

  /// Best first.
  final List<PhotoVerbGuess> guesses;

  static const unavailable = PhotoVerbResult(available: false);
}

/// macOS Create ML verb classifier (VerbClassifierPlugin). No-op elsewhere.
///
/// Models are dropped into [modelFolder] as `<Sport>Verbs.mlmodel`.
class VerbClassifierChannel {
  VerbClassifierChannel._();

  static const MethodChannel _channel =
      MethodChannel('caption_writer/verb_classifier');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Where `<Sport>Verbs.mlmodel` files go. Created on first call.
  static Future<String?> modelFolder() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('modelFolder');
    } catch (e) {
      debugPrint('VerbClassifierChannel.modelFolder failed: $e');
      return null;
    }
  }

  static Future<PhotoVerbResult> classify({
    required String path,
    required String sport,
    int top = 5,
  }) async {
    if (!supported || path.isEmpty || sport.trim().isEmpty) {
      return PhotoVerbResult.unavailable;
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'classify',
        {'path': path, 'sport': sport.trim().toLowerCase(), 'top': top},
      );
      if (raw == null || raw['available'] != true) {
        return PhotoVerbResult.unavailable;
      }
      final list = raw['labels'];
      return PhotoVerbResult(
        available: true,
        guesses: [
          if (list is List)
            for (final item in list)
              if (item is Map && item['label'] is String)
                PhotoVerbGuess(
                  item['label'] as String,
                  (item['confidence'] as num?)?.toDouble() ?? 0,
                ),
        ],
      );
    } catch (e) {
      debugPrint('VerbClassifierChannel.classify failed: $e');
      return PhotoVerbResult.unavailable;
    }
  }
}
