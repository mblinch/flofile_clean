import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One face Vision found, with its face code.
class FaceEmbedding {
  const FaceEmbedding({
    required this.vector,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.quality,
    this.yaw,
    this.thumb,
  });

  /// Vision feature print of the straightened greyscale face crop.
  final Float32List vector;

  /// Vision-normalized face box (origin bottom-left, 0–1).
  final double x;
  final double y;
  final double width;
  final double height;

  /// Vision face capture quality, 0–1 (higher is sharper and more frontal).
  final double? quality;

  /// Head turn in radians, when Vision reports it.
  final double? yaw;

  /// Small JPEG of the crop that was coded, for showing what was compared.
  final Uint8List? thumb;

  static Float32List _floats(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final out = Float32List(bytes.lengthInBytes ~/ 4);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  static FaceEmbedding? fromMap(Map<dynamic, dynamic> map) {
    // The native side sends Float32 typed data, which arrives as Float32List.
    final raw = map['vector'];
    final Float32List vector;
    if (raw is Float32List) {
      vector = raw;
    } else if (raw is Uint8List) {
      vector = _floats(raw);
    } else {
      return null;
    }
    if (vector.isEmpty) return null;
    final box = map['boundingBox'];
    final b = box is Map ? box : const <dynamic, dynamic>{};
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    final thumb = map['thumb'];
    return FaceEmbedding(
      vector: vector,
      x: n(b['x']),
      y: n(b['y']),
      width: n(b['width']),
      height: n(b['height']),
      quality: (map['quality'] as num?)?.toDouble(),
      yaw: (map['yaw'] as num?)?.toDouble(),
      thumb: thumb is Uint8List ? thumb : null,
    );
  }

  /// Cosine similarity, -1–1 (higher is more alike).
  double similarity(FaceEmbedding other) {
    final a = vector;
    final b = other.vector;
    final len = math.min(a.length, b.length);
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < len; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (math.sqrt(na) * math.sqrt(nb));
  }
}

/// On-device face finding and coding (macOS Vision). Admin test only.
class FaceIdChannel {
  FaceIdChannel._();

  static const MethodChannel _channel = MethodChannel(
    'caption_writer/jersey_ocr',
  );

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Faces in a photo file ([path]) or in image bytes held in memory
  /// ([bytes]), largest first.
  static Future<List<FaceEmbedding>> embed({
    String? path,
    Uint8List? bytes,
    int maxPixelDimension = 2400,
    int maxFaces = 12,
  }) async {
    if (!supported) return const [];
    if ((path == null || path.isEmpty) && (bytes == null || bytes.isEmpty)) {
      return const [];
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('faceEmbed', {
        if (bytes != null) 'bytes': bytes else 'path': path,
        'maxPixelDimension': maxPixelDimension,
        'maxFaces': maxFaces,
      });
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map) FaceEmbedding.fromMap(item),
      ].whereType<FaceEmbedding>().toList();
    } catch (e, st) {
      debugPrint('FaceIdChannel.embed failed: $e\n$st');
      return const [];
    }
  }
}
