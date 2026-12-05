import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../photo_edit/graded_memory_image.dart';
import '../photo_edit/photo_adjustments.dart';
import '../photo_edit/photo_crop.dart';
import '../theme/ff_tokens.dart';
import '../utils/oriented_image_bytes.dart';

/// File preview that respects JPEG EXIF orientation (thumbnails, grids).
class OrientedFilePreview extends StatefulWidget {
  const OrientedFilePreview({
    super.key,
    required this.path,
    this.fit = BoxFit.contain,
    this.cacheWidth,
    this.version = 0,
    this.filterQuality = FilterQuality.high,
    this.onLoaded,
    this.adjustments,
    this.viewCrop,
    this.compareOriginal = false,
    this.debugMask = false,
    this.quarterTurns = 0,
  });

  final String path;
  final BoxFit fit;
  final int? cacheWidth;

  /// Bumped when the file at [path] is replaced so the preview reloads.
  final int version;
  final FilterQuality filterQuality;
  final VoidCallback? onLoaded;

  /// Live grade. Null or neutral draws the file unchanged.
  final PhotoAdjustments? adjustments;

  /// Region of the oriented frame to show. Null is the full photo.
  final PhotoCrop? viewCrop;

  /// Hold-to-compare: show the ungraded original.
  final bool compareOriginal;

  /// Debug: show the local-tone luminance mask.
  final bool debugMask;

  /// Extra CW quarter-turns after crop (edit draft).
  final int quarterTurns;

  @override
  State<OrientedFilePreview> createState() => _OrientedFilePreviewState();
}

class _OrientedFilePreviewState extends State<OrientedFilePreview> {
  Uint8List? _bytes;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load(notify: false);
  }

  @override
  void didUpdateWidget(covariant OrientedFilePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.version != widget.version ||
        _cacheWidthChanged(oldWidget.cacheWidth, widget.cacheWidth)) {
      _load(notify: true);
    }
  }

  bool _cacheWidthChanged(int? previous, int? next) {
    if (previous == next) return false;
    if (previous == null || next == null || previous <= 0 || next <= 0) {
      return true;
    }
    return (next - previous).abs() / previous > 0.2;
  }

  /// Exact size first; otherwise any warm preview/thumb so Edit / Save & Next
  /// never flash an empty black frame while the target size finishes decoding.
  Uint8List? _peekPaintBytes() {
    return OrientedImageBytes.peekBestCached(
      widget.path,
      preferredMaxWidth: widget.cacheWidth,
    );
  }

  void _load({required bool notify}) {
    final t = ++_token;
    // Paint immediately when already warmed — avoids spinner flash on scroll.
    final cached = _peekPaintBytes();
    if (notify) {
      setState(() => _bytes = cached);
    } else {
      _bytes = cached;
    }
    OrientedImageBytes.load(
      widget.path,
      maxWidth: widget.cacheWidth,
      priority: true,
    ).then((bytes) {
      if (!mounted || t != _token) return;
      if (identical(_bytes, bytes)) {
        if (bytes != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onLoaded?.call();
          });
        }
        return;
      }
      setState(() => _bytes = bytes);
      if (bytes != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onLoaded?.call();
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes == null) {
      return const ColoredBox(
        color: FfTokens.nocturneStage,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: FfTokens.nocturneT3,
            ),
          ),
        ),
      );
    }
    final grade = widget.adjustments;
    final crop = widget.viewCrop ?? PhotoCrop.full;
    final Widget child;
    if ((grade != null && !grade.isNeutral) ||
        !crop.isFull ||
        widget.debugMask) {
      child = GradedMemoryImage(
        bytes: _bytes!,
        adjustments: grade ?? PhotoAdjustments.neutral,
        crop: crop,
        fit: widget.fit,
        filterQuality: widget.filterQuality,
        compareOriginal: widget.compareOriginal,
        debugMask: widget.debugMask,
        displayLongEdge: widget.cacheWidth,
      );
    } else {
      child = Image.memory(
        _bytes!,
        fit: widget.fit,
        filterQuality: widget.filterQuality,
        gaplessPlayback: true,
      );
    }
    final turns = widget.quarterTurns % 4;
    if (turns == 0) return child;
    return RotatedBox(quarterTurns: turns, child: child);
  }
}
