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

/// A photo's Vision feature print: what the verb model looks at.
class PhotoFeaturePrint {
  const PhotoFeaturePrint({required this.revision, required this.values});

  /// VNGenerateImageFeaturePrintRequest revision; prints of different
  /// revisions can't be mixed in training.
  final int revision;
  final Float32List values;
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

  /// Vision's image feature print of [path] (this macOS's revision), or
  /// null when it can't be made. Only numbers: the photo stays on the Mac.
  static Future<PhotoFeaturePrint?> featurePrint(String path) async {
    if (!supported || path.isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'featurePrint',
        {'path': path},
      );
      if (raw == null || raw['ok'] != true) return null;
      final data = raw['data'];
      final revision = raw['revision'];
      if (data is! Float32List || revision is! int || data.isEmpty) {
        return null;
      }
      return PhotoFeaturePrint(revision: revision, values: data);
    } catch (e) {
      debugPrint('VerbClassifierChannel.featurePrint failed: $e');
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
