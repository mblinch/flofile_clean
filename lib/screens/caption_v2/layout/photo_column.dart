import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../photo_edit/graded_memory_image.dart';
import '../../../photo_edit/photo_crop.dart';
import '../../../photo_edit/photo_crop_overlay.dart';
import '../../../photo_edit/photo_edit_panel.dart';
import '../../../photo_edit/photo_edit_session.dart';
import '../../../services/jersey_ocr_channel.dart';
import '../../../theme/ff_glow.dart';
import '../../../theme/ff_icons.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/ff_menu.dart';
import '../../../utils/oriented_image_bytes.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import '../widgets/frame_status_dot.dart';
import '../widgets/photo_preview_bar.dart';
import '../widgets/transmit_progress_overlay.dart';
import 'caption_v2_photo_actions.dart';
import 'caption_v2_story_view.dart';
import 'caption_v2_thumbnail_overview.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

/// Chip label: "#14 Oliver Kapanen" — number and name, nothing else.
String _ocrMatchLabel(JerseyOcrSuggestion match) {
  final jersey = match.jersey.trim();
  final name = match.player.fullName.trim();
  return jersey.isEmpty ? name : '#$jersey $name';
}

/// Target detail under the box on the photo: jersey tone + what Vision read.
/// e.g. "Dark Jersey · read “34”".
String _ocrTargetDetail(JerseyOcrSuggestion match) {
  final parts = <String>[];
  switch (match.jerseyTone) {
    case 'dark':
      parts.add('Dark Jersey');
    case 'light':
      parts.add('Light Jersey');
  }
  final ocr = match.matchedText.trim();
  if (ocr.isNotEmpty) parts.add('read “$ocr”');
  return parts.join(' · ');
}

/// OCR target colours — the steel-blue accent line from the column chrome
/// (#537690), brighter when hovered. Box, label, and chip hover share it.
const _ocrTargetTeal = Color(0xFF537690);
const _ocrTargetTealHot = Color(0xFF7FA6C2);

/// Inset around the thumbnail grid (also used for marquee hit-testing).
const _kThumbGridPad = 4.0;

enum _BrowseScope { all, toCaption, captioned, toFtp, ftp }

enum _BrowseSort {
  captureAscending,
  captureDescending,
  filenameAscending,
  filenameDescending
}

/// Desktop photo preview + thumbnail grid with burst linking.
class PhotoColumn extends StatefulWidget {
  const PhotoColumn({
    super.key,
    required this.controller,
    required this.focused,
    required this.onSavePrevious,
    required this.onSaveNext,
    required this.editSession,
    this.onEditMissing,
    this.fitAspect,
    this.minimal = false,
  });

  /// Firebar layout: just the photo — no thumbnails, timeline, info or
  /// action bars.
  final bool minimal;

  /// When set (Firebar layout), the preview is sized to show a photo of this
  /// width / height ratio edge to edge, and the thumbnails take the rest.
  final double? fitAspect;
  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final bool focused;
  final VoidCallback onSavePrevious;
  final VoidCallback onSaveNext;
  final VoidCallback? onEditMissing;

  @override
  State<PhotoColumn> createState() => _PhotoColumnState();
}

String _twelveHourTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final second = value.second.toString().padLeft(2, '0');
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute:$second $suffix';
}

String _formatShutter(String raw) {
  if (raw.isEmpty || raw.contains('/')) return raw;
  final value = double.tryParse(raw);
  if (value == null || value <= 0) return raw;
  return value < 1
      ? '1/${(1 / value).round()}s'
      : '${value.toStringAsFixed(1)}s';
}

class _PhotoColumnState extends State<PhotoColumn> {
  final ValueNotifier<JerseyOcrSuggestion?> _ocrHover =
      ValueNotifier<JerseyOcrSuggestion?>(null);

  static const double _handleHeight = 7;

  /// Keep a usable large preview — never collapse it away.
  static const double _minPreviewFraction = 0.28;
  static const double _maxPreviewFraction = 0.85;
  static const double _minPreviewPixels = 180;
  double _previewFraction = 0.6;

  /// User dragged the split — stop auto-fitting to the photo.
  bool? _dragged;

  /// Info bar + action bar + timeline around the photo itself.
  static const double _cardChrome = 108;

  @override
  void initState() {
    super.initState();
    widget.controller.ensureLiveFolderRefresh();
  }

  @override
  void dispose() {
    _ocrHover.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PhotoColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.controller.ensureLiveFolderRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final path = widget.controller.currentPath;

    if (widget.minimal) {
      return _PhotoCard(
        controller: widget.controller,
        path: path,
        tokens: t,
        ocrHover: _ocrHover,
        onSavePrevious: widget.onSavePrevious,
        onSaveNext: widget.onSaveNext,
        editSession: widget.editSession,
        onEditMissing: widget.onEditMissing,
        minimal: true,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableHeight =
            (constraints.maxHeight - _handleHeight).clamp(0.0, double.infinity);
        final minFraction = availableHeight <= 0
            ? _minPreviewFraction
            : (_minPreviewPixels / availableHeight)
                .clamp(_minPreviewFraction, _maxPreviewFraction);
        final fit = widget.fitAspect;
        final double fraction;
        if (fit != null && fit > 0 && _dragged != true && availableHeight > 0) {
          final wanted = _cardChrome + constraints.maxWidth / fit;
          fraction = (wanted / availableHeight)
              .clamp(minFraction, _maxPreviewFraction);
        } else {
          fraction = _previewFraction.clamp(minFraction, _maxPreviewFraction);
        }
        final previewHeight = availableHeight * fraction;
        final windowSize = MediaQuery.sizeOf(context);
        final windowMaxColumns =
            windowSize.width >= 1600 && windowSize.height >= 1000 ? 8 : 6;
        final maxThumbnailColumns =
            constraints.maxWidth < 440 ? 4 : windowMaxColumns;
        return Column(
          children: [
            SizedBox(
              height: previewHeight,
              child: _PhotoCard(
                controller: widget.controller,
                path: path,
                tokens: t,
                ocrHover: _ocrHover,
                onSavePrevious: widget.onSavePrevious,
                onSaveNext: widget.onSaveNext,
                editSession: widget.editSession,
                onEditMissing: widget.onEditMissing,
              ),
            ),
            _PhotoThumbnailResizeHandle(
              onDrag: (delta) {
                if (availableHeight <= 0) return;
                final dragMin = (_minPreviewPixels / availableHeight)
                    .clamp(_minPreviewFraction, _maxPreviewFraction);
                setState(() {
                  if (_dragged != true && widget.fitAspect != null) {
                    _previewFraction = fraction;
                  }
                  _dragged = true;
                  _previewFraction =
                      (_previewFraction + delta / availableHeight)
                          .clamp(dragMin, _maxPreviewFraction);
                });
              },
              onReset: () => setState(() {
                _dragged = null;
                _previewFraction = 0.6;
              }),
            ),
            Expanded(
              child: PhotoEditCover(
                session: widget.editSession,
                controller: widget.controller,
                child: _ThumbnailGrid(
                  controller: widget.controller,
                  tokens: t,
                  maxColumns: maxThumbnailColumns,
                  focused: widget.focused,
                  splitBars: true,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PhotoThumbnailResizeHandle extends StatelessWidget {
  const _PhotoThumbnailResizeHandle({
    required this.onDrag,
    required this.onReset,
  });

  final ValueChanged<double> onDrag;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) => onDrag(details.delta.dy),
        onDoubleTap: onReset,
        child: Tooltip(
          message: 'Drag to resize the preview. Double-click to reset.',
          waitDuration: const Duration(milliseconds: 400),
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 2),
            child: Center(
              child: SizedBox(
                width: 56,
                height: 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: FfTokens.sessionLn2,
                    borderRadius: BorderRadius.all(Radius.circular(2)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoInfoHeader extends StatelessWidget {
  const _PhotoInfoHeader({
    required this.controller,
    required this.tokens,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;

  String _meta(List<String> keys) {
    for (final key in keys) {
      final value = controller.currentIptcMeta[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final path = controller.currentPath;
    final total = controller.imagePaths.length;
    if (path == null || total == 0) {
      return const SizedBox.shrink();
    }

    final make = _meta(const ['Make']);
    final model = _meta(const ['Model']);
    final lens = _meta(const ['LensModel', 'Lens', 'LensID']);
    final shutter = _formatShutter(_meta(const ['ShutterSpeed']));
    final fNumber = double.tryParse(_meta(const ['FNumber']));
    final focalRaw =
        _meta(const ['FocalLength']).replaceAll(RegExp(r'm+$'), '').trim();
    final focal = double.tryParse(focalRaw);
    final iso = _meta(const ['ISO']);

    final exposureLine = [
      if (iso.isNotEmpty) 'ISO $iso',
      if (shutter.isNotEmpty) shutter,
      if (fNumber != null) 'f/${fNumber.toStringAsFixed(1)}',
      if (focalRaw.isNotEmpty)
        focal == null ? '${focalRaw}mm' : '${focal.toInt()}mm',
    ].join(' · ');
    final camera = '$make $model'.trim();
    final cameraLine = [
      if (camera.isNotEmpty) camera,
      if (lens.isNotEmpty) lens,
    ].join(' · ');

    final micro = tokens.metaStyle.copyWith(
      fontSize: tokens.textSizeMicro,
      height: 1.2,
      color: tokens.textSecondary,
    );

    final oneLineParts = <String>[
      if (exposureLine.isNotEmpty) exposureLine,
      if (cameraLine.isNotEmpty) cameraLine,
    ];
    final oneLineText = oneLineParts.join('  ·  ');

    if (oneLineText.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      height: _PhotoCard.metaBarHeight,
      padding: _PhotoCard.metaBarPadding,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: FfTokens.photoHeader,
        border: Border(bottom: BorderSide(color: tokens.divider)),
      ),
      child: Text(
        oneLineText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: micro,
      ),
    );
  }
}

class _LowResolutionWarning extends StatelessWidget {
  const _LowResolutionWarning({
    required this.threshold,
    required this.tokens,
  });

  final int threshold;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: FfTokens.dangerBg,
        border: Border(
          bottom: BorderSide(color: FfTokens.dangerBorder),
        ),
      ),
      child: Row(
        children: [
          const PhosphorIcon(
            PhosphorIconsRegular.warning,
            color: FfTokens.danger,
            size: 14,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Low resolution — longest side is below ${threshold}px',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.metaStyle.copyWith(
                fontSize: tokens.textSizeMicro,
                height: 1.2,
                color: FfTokens.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoCard extends StatelessWidget {
  const _PhotoCard({
    required this.controller,
    required this.path,
    required this.tokens,
    required this.ocrHover,
    required this.onSavePrevious,
    required this.onSaveNext,
    required this.editSession,
    this.onEditMissing,
    this.minimal = false,
  });

  final bool minimal;
  static const double metaBarHeight = 30;
  static const EdgeInsets metaBarPadding = EdgeInsets.fromLTRB(8, 0, 8, 0);

  final CaptionV2Controller controller;
  final String? path;
  final FfTokens tokens;
  final ValueNotifier<JerseyOcrSuggestion?> ocrHover;
  final VoidCallback onSavePrevious;
  final VoidCallback onSaveNext;
  final PhotoEditSession editSession;
  final VoidCallback? onEditMissing;

  String _meta(List<String> keys) {
    for (final key in keys) {
      final value = controller.currentIptcMeta[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  bool _isLowResolution(String width, String height) {
    final threshold = controller.resolutionWarningThreshold;
    if (threshold <= 0) return false;
    final w = _largestPixel(width);
    final h = _largestPixel(height);
    if (w == null || h == null) return false;
    final longest = w > h ? w : h;
    return longest < threshold;
  }

  Widget _previewFor(BuildContext context, String path) {
    final selected = controller.orderedSelectedImagePaths;
    if (selected.length > 1) {
      return _MultiPhotoPreview(
        paths: selected.take(4).toList(growable: false),
        extra: selected.length - 4,
        tokens: tokens,
        onSecondaryTapDown: (details) => showCaptionV2PhotoMenu(
          context: context,
          controller: controller,
          imagePath: path,
          position: details.globalPosition,
          pasteTargets: selected,
        ),
      );
    }
    return PhotoLoupePreview(
      key: ValueKey(path),
      path: path,
      version: controller.imageContentStamp(path),
      tokens: tokens,
      controller: controller,
      editSession: editSession,
      ocrHover: ocrHover,
      onOpenZoom: () => showCaptionV2Zoom(context, path),
      onSecondaryTapDown: (details) => showCaptionV2PhotoMenu(
        context: context,
        controller: controller,
        imagePath: path,
        position: details.globalPosition,
        pasteTargets: selected.length > 1 ? selected : null,
      ),
    );
  }

  int? _largestPixel(String raw) {
    int? best;
    for (final match in RegExp(r'\d+').allMatches(raw)) {
      final n = int.tryParse(match.group(0)!);
      if (n == null || n <= 0) continue;
      if (best == null || n > best) best = n;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final width = _meta(const ['ImageWidth', 'ExifImageWidth']);
    final height = _meta(const ['ImageHeight', 'ExifImageHeight']);
    final shown = path;
    final shownIndex = shown == null
        ? controller.currentIndex
        : controller.imagePaths.indexOf(shown);

    // Near-black stage — same ground as Big Picture behind the preview.
    return FfPanel(
      color: FfTokens.nocturneStage,
      radius: FfTokens.radiusCard,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FfTokens.radiusCard),
        child: Column(
          children: [
            if (path != null && _isLowResolution(width, height))
              _LowResolutionWarning(
                threshold: controller.resolutionWarningThreshold,
                tokens: tokens,
              ),
            if (path != null)
              PhotoPreviewInfoBar(
                controller: controller,
                showExposure: MediaQuery.sizeOf(context).width >= 1100,
                large: minimal,
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Clear: the panel's frosted glass shows through, and the
                  // photo's own glow sits on top of it.
                  if (shown != null &&
                      controller.orderedSelectedImagePaths.length <= 1)
                    AmbientPhotoGlow(
                      path: shown,
                      version: controller.imageContentStamp(shown),
                    ),
                  ColoredBox(
                    color: Colors.transparent,
                    child: shown == null
                        ? Center(
                            child: TextButton(
                              onPressed: controller.pickImageFolder,
                              child: Text(
                                'Open photo folder',
                                style: tokens.labelStyle.copyWith(
                                  color: tokens.accent,
                                ),
                              ),
                            ),
                          )
                        : _previewFor(
                            context,
                            shown,
                          ),
                  ),
                  if (shown != null) ...[
                    // Explicit width so the centered hit target stays on the
                    // 40px arrow — not the full preview (blocks loupe hover).
                    Positioned(
                      left: 12,
                      top: 0,
                      bottom: 0,
                      width: 40,
                      child: Center(
                        child: PhotoSaveArrow(
                          direction: AxisDirection.left,
                          onPressed: onSavePrevious,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      top: 0,
                      bottom: 0,
                      width: 40,
                      child: Center(
                        child: PhotoSaveArrow(
                          direction: AxisDirection.right,
                          onPressed: onSaveNext,
                        ),
                      ),
                    ),
                    // Above save arrows so the missing-fields chip stays
                    // clickable in the top-right corner.
                    Positioned(
                      top: 10,
                      right: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Wait for the frame's IPTC: while it loads
                              // every field reads empty.
                              if (controller.frameIptcLoaded &&
                                  controller
                                      .missingCaptionIptcLabels.isNotEmpty &&
                                  onEditMissing != null) ...[
                                _PhotoMissingFieldsChip(
                                  onTap: onEditMissing!,
                                ),
                                const SizedBox(width: 6),
                              ],
                              _PhotoFrameCounter(
                                index: (shownIndex < 0
                                        ? controller.currentIndex
                                        : shownIndex) +
                                    1,
                                total: controller.imagePaths.length,
                                tokens: tokens,
                              ),
                            ],
                          ),
                          if (controller.jerseyOcrEnabled) ...[
                            const SizedBox(height: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _PhotoOcrScanButton(
                                  controller: controller,
                                  tokens: tokens,
                                ),
                              ],
                            ),
                            if (controller.jerseySuggestions.isNotEmpty ||
                                controller.jerseyOcrBusy) ...[
                              const SizedBox(height: 8),
                              _PhotoOcrSuggestionChips(
                                controller: controller,
                                tokens: tokens,
                                ocrHover: ocrHover,
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (path != null)
              // Grey footer under the photo. The Firebar layout has no info
              // bar on top, so date, time and exposure join this one.
              DecoratedBox(
                decoration: const BoxDecoration(
                  color: FfTokens.glassBar,
                  border: Border(top: BorderSide(color: FfTokens.glassLine)),
                ),
                child: PhotoPreviewActionBar(
                  controller: controller,
                  editSession: editSession,
                  path: path!,
                  withInfo: minimal,
                  onIptc: onEditMissing,
                ),
              ),
            // Game timeline scrubber: steers the photo above it. The
            // Firebar layout shows the photo alone.
            if (path != null && !editSession.editing && !minimal)
              ColoredBox(
                // Same grey as the bar above: one footer under the photo.
                color: minimal ? FfTokens.nocturneStage : FfTokens.glassBar,
                child: captionThumbTimeline(
                  controller: controller,
                  tokens: tokens,
                  onPick: (picked) {
                    final i = controller.imagePaths.indexOf(picked);
                    if (i < 0 || picked == controller.currentPath) return;
                    controller.clearSelectedImagePaths();
                    controller.goToIndex(i);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The current photo, heavily blurred, glowing in the stage around the
/// preview (the letterbox above and below). Shifts colour per frame, so the
/// stage takes on the mood of the shot instead of sitting on dead black.
class AmbientPhotoGlow extends StatelessWidget {
  const AmbientPhotoGlow({required this.path, required this.version});

  final String path;
  final int version;

  @override
  Widget build(BuildContext context) {
    // Clip: an unclipped blur paints well past its box and would tint the
    // info and action bars above and below the stage.
    return IgnorePointer(
      child: ClipRect(
        child: RepaintBoundary(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            // Flipping A→B→A inside the fade leaves the outgoing A in
            // `previous` with the same key as the incoming A; drop it so the
            // Stack never sees duplicate keys.
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [
                ...previous.where((w) => w.key != current?.key),
                if (current != null) current,
              ],
            ),
            child: KeyedSubtree(
              key: ValueKey('$path#$version'),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: 0.5,
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: 48,
                        sigmaY: 48,
                        tileMode: TileMode.mirror,
                      ),
                      child: OrientedFilePreview(
                        path: path,
                        version: version,
                        fit: BoxFit.cover,
                        cacheWidth: 96,
                        filterQuality: FilterQuality.low,
                      ),
                    ),
                  ),
                  // Keep the edges of the stage dark so the glow reads as light
                  // spilling from the photo, not a coloured panel.
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        radius: 0.95,
                        colors: [Color(0x00000000), Color(0x66000000)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MultiPhotoPreview extends StatelessWidget {
  const _MultiPhotoPreview({
    required this.paths,
    required this.extra,
    required this.tokens,
    required this.onSecondaryTapDown,
  });

  final List<String> paths;
  final int extra;
  final FfTokens tokens;
  final GestureTapDownCallback onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final columns = paths.length <= 1 ? 1 : 2;
    final top = paths.length <= columns ? paths : paths.sublist(0, columns);
    final bottom =
        paths.length <= columns ? const <String>[] : paths.sublist(columns);
    return GestureDetector(
      onSecondaryTapDown: onSecondaryTapDown,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Expanded(child: _previewRow(top, columns: columns)),
                if (bottom.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Expanded(child: _previewRow(bottom, columns: columns)),
                ],
              ],
            ),
          ),
          if (extra > 0)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.bg.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: tokens.divider),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      'plus $extra more',
                      style: TextStyle(
                        fontFamily: FfTokens.labelFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: tokens.text,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _previewRow(List<String> row, {required int columns}) {
    return Row(
      children: [
        for (var i = 0; i < columns; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: i >= row.length
                ? const SizedBox.shrink()
                : ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: ColoredBox(
                      color: tokens.sunken,
                      child: OrientedFilePreview(
                        path: row[i],
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}

/// Hover / hold loupe for the current frame preview (captioning + Big Picture).
class PhotoLoupePreview extends StatefulWidget {
  const PhotoLoupePreview({
    super.key,
    required this.path,
    required this.version,
    required this.tokens,
    required this.controller,
    required this.editSession,
    required this.ocrHover,
    required this.onOpenZoom,
    required this.onSecondaryTapDown,
  });

  final String path;
  final int version;
  final FfTokens tokens;
  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final ValueNotifier<JerseyOcrSuggestion?> ocrHover;
  final VoidCallback onOpenZoom;
  final GestureTapDownCallback onSecondaryTapDown;

  @override
  State<PhotoLoupePreview> createState() => _PhotoLoupePreviewState();
}

class _PhotoLoupePreviewState extends State<PhotoLoupePreview>
    with SingleTickerProviderStateMixin {
  static const double _loupeSize = 148;
  static const double _holdLoupeSize = 196;
  static const double _magnification = 3.0;

  Offset? _cursor;
  Size _viewport = Size.zero;
  Uint8List? _bytes;
  Size? _imageSize;
  Uint8List? _fullBytes;
  Size? _fullSize;
  int _loadToken = 0;
  Timer? _holdTimer;
  Timer? _loupeOcrTimer;
  bool _pointerDown = false;
  Offset? _lastLoupeOcrAt;
  late final AnimationController _holdAnim;

  @override
  void initState() {
    super.initState();
    _holdAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 80),
    );
    _holdAnim.addListener(() {
      if (mounted) setState(() {});
    });
    // Global route: ignores Stack overlays / ClickHandCursor stealing
    // MouseRegion hover. Loupe follows the pointer whenever it's over us.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
    _loadBytes();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    _holdTimer?.cancel();
    _loupeOcrTimer?.cancel();
    _holdAnim.dispose();
    super.dispose();
  }

  JerseyOcrSuggestion? _verbAnchor;

  void _onGlobalPointer(PointerEvent event) {
    if (!mounted) return;
    if (widget.editSession.cropping) return;

    if (event is PointerHoverEvent) {
      _hoverFromGlobal(event.position);
      return;
    }
    if (event is PointerMoveEvent && _pointerDown) {
      _hoverFromGlobal(event.position);
      if (_holdAnim.value > 0) _scheduleLoupeOcr();
      return;
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_pointerDown) _cancelHold();
    }
  }

  void _hoverFromGlobal(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final local = box.globalToLocal(global);
    if ((Offset.zero & box.size).contains(local)) {
      _setCursor(local);
    } else if (!_pointerDown) {
      _cancelHold();
      _setCursor(null);
    }
  }

  @override
  void didUpdateWidget(covariant PhotoLoupePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.version != widget.version) {
      widget.ocrHover.value = null;
      _verbAnchor = null;
      _cancelHold();
      _loadBytes();
    }
  }

  void _openVerbsFor(JerseyOcrSuggestion match) {
    _cancelHold();
    widget.controller.selectPlayerFromTextRecognition(match);
    setState(() {
      if (_verbAnchor != null && _sameOcrMark(_verbAnchor!, match)) {
        _verbAnchor = null;
      } else {
        _verbAnchor = match;
      }
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    if (widget.editSession.cropping ||
        !widget.editSession.cropFor(widget.path).isFull) {
      return;
    }
    if (event.buttons != kPrimaryButton) return;
    _pointerDown = true;
    _setCursor(event.localPosition);
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 90), () {
      if (!mounted || !_pointerDown) return;
      _holdAnim.value = 1.0;
      _scheduleLoupeOcr();
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (widget.editSession.cropping ||
        !widget.editSession.cropFor(widget.path).isFull) {
      return;
    }
    _setCursor(event.localPosition);
    if (_pointerDown && _holdAnim.value > 0) {
      _scheduleLoupeOcr();
    }
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _loupeOcrTimer?.cancel();
    _loupeOcrTimer = null;
    _lastLoupeOcrAt = null;
    _pointerDown = false;
    if (_holdAnim.value != 0) {
      _holdAnim.value = 0;
    }
  }

  /// Vision ROI under the loupe (normalized, origin bottom-left).
  ///
  /// Tight on purpose so the native crop upscales the number hard.
  JerseyOcrRegion? _loupeRegion(Offset sampleAt, Rect imageRect) {
    if (imageRect.width <= 0 || imageRect.height <= 0) return null;
    final nx =
        ((sampleAt.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0);
    final nyTop =
        ((sampleAt.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0);
    // ~18% of the frame — number + a little jersey fabric, not the boards.
    const halfW = 0.09;
    const halfH = 0.11;
    final left = (nx - halfW).clamp(0.0, 1.0);
    final top = (nyTop - halfH).clamp(0.0, 1.0);
    final right = (nx + halfW).clamp(0.0, 1.0);
    final bottom = (nyTop + halfH).clamp(0.0, 1.0);
    final width = (right - left).clamp(0.05, 1.0);
    final height = (bottom - top).clamp(0.05, 1.0);
    // Convert top-left normalized → Vision bottom-left origin.
    final visionY = (1.0 - top - height).clamp(0.0, 1.0);
    return JerseyOcrRegion(
      x: left,
      y: visionY,
      width: width,
      height: height,
    );
  }

  void _scheduleLoupeOcr() {
    if (!widget.controller.jerseyOcrEnabled) return;
    _loupeOcrTimer?.cancel();
    // Settle briefly so tiny pointer jitter doesn't cancel the native scan.
    _loupeOcrTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted || !_pointerDown || _holdAnim.value <= 0) return;
      if (!widget.controller.jerseyOcrEnabled) return;
      final cursor = _cursor;
      final bytes = _bytes;
      final imageSize = _imageSize;
      if (cursor == null || bytes == null || imageSize == null) return;
      final imageRect = _containRect(_viewport, imageSize);
      if (imageRect.isEmpty) return;
      final sampleAt = _clampToRect(cursor, imageRect);
      final last = _lastLoupeOcrAt;
      // Skip re-scan when the cursor barely moved (keeps in-flight OCR alive).
      if (last != null && (sampleAt - last).distance < 10) return;
      final region = _loupeRegion(sampleAt, imageRect);
      if (region == null) return;
      _lastLoupeOcrAt = sampleAt;
      unawaited(widget.controller.runOcrLoupeScan(region));
    });
  }

  Offset _clampToRect(Offset point, Rect rect) {
    return Offset(
      point.dx.clamp(rect.left, rect.right),
      point.dy.clamp(rect.top, rect.bottom),
    );
  }

  Future<void> _loadBytes() async {
    final token = ++_loadToken;
    setState(() {
      _bytes = null;
      _imageSize = null;
      _fullBytes = null;
      _fullSize = null;
      _cursor = null;
    });
    // Preview first for snappy hover, then full pixels for true 100% hold.
    final bytes = await OrientedImageBytes.load(
      widget.path,
      maxWidth: OrientedImageBytes.previewMaxWidth,
    );
    if (!mounted || token != _loadToken || bytes == null) return;
    final size = await _decodeImageSize(bytes);
    if (!mounted || token != _loadToken) return;
    setState(() {
      _bytes = bytes;
      _imageSize = size;
    });
    unawaited(_loadFullBytes(token));
  }

  Future<void> _loadFullBytes(int token) async {
    final bytes = await OrientedImageBytes.load(
      widget.path,
      maxWidth: OrientedImageBytes.loupeMaxWidth,
    );
    if (!mounted || token != _loadToken || bytes == null) return;
    final size = await _decodeImageSize(bytes);
    if (!mounted || token != _loadToken || size == null) return;
    setState(() {
      _fullBytes = bytes;
      _fullSize = size;
    });
  }

  Future<Size?> _decodeImageSize(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  Rect _containRect(Size viewport, Size image) {
    if (viewport.isEmpty || image.isEmpty) return Rect.zero;
    final fitted = applyBoxFit(BoxFit.contain, image, viewport).destination;
    return Alignment.center.inscribe(fitted, Offset.zero & viewport);
  }

  void _setCursor(Offset? next) {
    if (_cursor == next) return;
    setState(() => _cursor = next);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final imageSize = _imageSize;
    final cursor = _cursor;

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final imageRect = bytes != null && imageSize != null
            ? _containRect(_viewport, imageSize)
            : Rect.zero;
        final overImage = cursor != null &&
            imageRect.isEmpty == false &&
            imageRect.contains(cursor);
        final showLoupe = cursor != null &&
            imageRect.isEmpty == false &&
            (overImage || _pointerDown);
        final sampleAt = showLoupe ? _clampToRect(cursor, imageRect) : null;

        // Hover position comes from the global pointer route (see initState).
        // MouseRegion here is only for the zoom cursor chrome.
        return MouseRegion(
          cursor: SystemMouseCursors.zoomIn,
          child: Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: (_) => _cancelHold(),
            onPointerCancel: (_) => _cancelHold(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: widget.onOpenZoom,
              onSecondaryTapDown: widget.onSecondaryTapDown,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (bytes == null)
                    Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: widget.tokens.accent,
                        ),
                      ),
                    )
                  else
                    AnimatedBuilder(
                      animation: widget.editSession,
                      builder: (context, _) {
                        final grade =
                            widget.editSession.adjustmentsFor(widget.path);
                        final crop = widget.editSession.cropping
                            ? PhotoCrop.full
                            : widget.editSession.cropFor(widget.path);
                        final comparing = widget.editSession.comparing;
                        if (grade.isNeutral && crop.isFull) {
                          return Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                            gaplessPlayback: true,
                          );
                        }
                        return GradedMemoryImage(
                          bytes: bytes,
                          adjustments: grade,
                          crop: crop,
                          fit: BoxFit.contain,
                          compareOriginal: comparing,
                        );
                      },
                    ),
                  AnimatedBuilder(
                    animation: widget.editSession,
                    builder: (context, _) {
                      if (!widget.editSession.cropping) {
                        return const SizedBox.shrink();
                      }
                      return PhotoCropOverlay(
                        session: widget.editSession,
                        path: widget.path,
                        version: widget.version,
                        fit: BoxFit.contain,
                      );
                    },
                  ),
                  if (!imageRect.isEmpty)
                    _OcrNumberMarks(
                      imageRect: imageRect,
                      matches: widget.controller.jerseySuggestions,
                      hover: widget.ocrHover,
                      enabled: widget.controller.jerseyOcrEnabled,
                      controller: widget.controller,
                      verbAnchor: _verbAnchor,
                      onNameTap: _openVerbsFor,
                      onVerbPicked: () => setState(() => _verbAnchor = null),
                    ),
                  if (showLoupe && sampleAt != null) ...[
                    _buildLoupe(
                      cursor: cursor,
                      sampleAt: sampleAt,
                      imageRect: imageRect,
                    ),
                    // Fixed chrome tip — don't glue copy to the loupe.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: IgnorePointer(
                        child: Center(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Color(0xA6000000),
                              borderRadius:
                                  BorderRadius.all(Radius.circular(6)),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Text(
                                widget.controller.jerseyOcrEnabled
                                    ? 'Hold for 100% + OCR  ·  Double-click to open'
                                    : 'Hold for 100%  ·  Double-click to open',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLoupe({
    required Offset cursor,
    required Offset sampleAt,
    required Rect imageRect,
  }) {
    final viewport = _viewport;
    final bytes = _bytes;
    if (bytes == null || viewport.isEmpty) return const SizedBox.shrink();

    final t = _holdAnim.value;
    // Prefer full-res once ready so hold can be true 100% (1:1 pixels).
    final paintBytes = (t > 0 && _fullBytes != null) ? _fullBytes! : bytes;
    final paintSize = (t > 0 && _fullSize != null) ? _fullSize! : _imageSize;
    // 100% = one image pixel per logical screen pixel.
    final oneToOne = (paintSize != null && imageRect.width > 0)
        ? paintSize.width / imageRect.width
        : _magnification;
    final holdMagnification =
        oneToOne > _magnification ? oneToOne : _magnification;
    final magnification =
        _magnification + (holdMagnification - _magnification) * t;
    final loupeSize = _loupeSize + (_holdLoupeSize - _loupeSize) * t;

    final maxLeft =
        (viewport.width - loupeSize - 4).clamp(4.0, double.infinity);
    final maxTop =
        (viewport.height - loupeSize - 4).clamp(4.0, double.infinity);
    final left = (cursor.dx - loupeSize / 2).clamp(4.0, maxLeft);
    final top = (cursor.dy - loupeSize / 2).clamp(4.0, maxTop);

    final localX = sampleAt.dx - imageRect.left;
    final localY = sampleAt.dy - imageRect.top;
    final magnifiedW = imageRect.width * magnification;
    final magnifiedH = imageRect.height * magnification;

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: loupeSize,
          height: loupeSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.92),
              width: 2.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: ClipOval(
            child: ColoredBox(
              color: widget.tokens.sunken,
              // Positioned (not Transform+SizedBox): Stack would otherwise
              // clamp the magnified image to 148×148, then translate it away.
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: loupeSize / 2 - localX * magnification,
                    top: loupeSize / 2 - localY * magnification,
                    width: magnifiedW,
                    height: magnifiedH,
                    child: AnimatedBuilder(
                      animation: widget.editSession,
                      builder: (context, _) {
                        final grade =
                            widget.editSession.adjustmentsFor(widget.path);
                        final comparing = widget.editSession.comparing;
                        if (grade.isNeutral || comparing) {
                          return Image.memory(
                            paintBytes,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.high,
                            gaplessPlayback: true,
                          );
                        }
                        return GradedMemoryImage(
                          bytes: paintBytes,
                          adjustments: grade,
                          fit: BoxFit.fill,
                        );
                      },
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.black.withValues(alpha: 0.18),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.75),
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

bool _sameOcrMark(JerseyOcrSuggestion a, JerseyOcrSuggestion b) {
  return a.isHome == b.isHome &&
      a.player == b.player &&
      a.matchedText == b.matchedText;
}

class _OcrNumberMarks extends StatelessWidget {
  const _OcrNumberMarks({
    required this.imageRect,
    required this.matches,
    required this.hover,
    required this.enabled,
    required this.controller,
    required this.verbAnchor,
    required this.onNameTap,
    required this.onVerbPicked,
  });

  final Rect imageRect;
  final List<JerseyOcrSuggestion> matches;
  final ValueNotifier<JerseyOcrSuggestion?> hover;
  final bool enabled;
  final CaptionV2Controller controller;
  final JerseyOcrSuggestion? verbAnchor;
  final ValueChanged<JerseyOcrSuggestion> onNameTap;
  final VoidCallback onVerbPicked;

  @override
  Widget build(BuildContext context) {
    final marks = _playerMarks(matches);
    if (!enabled || imageRect.isEmpty || marks.isEmpty) {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<JerseyOcrSuggestion?>(
      valueListenable: hover,
      builder: (context, hovered, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final match in marks) ..._mark(match, hovered),
          ],
        );
      },
    );
  }

  /// One box per player match. Same spot keeps the stronger match.
  /// One mark per box. [matches] is already ranked (confirmed name+number
  /// first), so the first player seen at a spot is the one we label.
  List<JerseyOcrSuggestion> _playerMarks(List<JerseyOcrSuggestion> matches) {
    final best = <String, JerseyOcrSuggestion>{};
    for (final match in matches) {
      final box = match.box;
      if (box == null || box.width <= 0.004 || box.height <= 0.004) continue;
      final key = '${(box.x * 40).round()}|${(box.y * 40).round()}|'
          '${(box.width * 40).round()}|${(box.height * 40).round()}';
      best.putIfAbsent(key, () => match);
    }
    return best.values.toList();
  }

  bool _isHovered(JerseyOcrSuggestion match, JerseyOcrSuggestion? hovered) {
    if (hovered == null) return false;
    return identical(match, hovered) ||
        (match.player == hovered.player &&
            match.isHome == hovered.isHome &&
            match.matchedText == hovered.matchedText);
  }

  List<Widget> _mark(JerseyOcrSuggestion match, JerseyOcrSuggestion? hovered) {
    final box = match.box;
    if (box == null) return const [];
    final rect = _photoRect(box);
    if (rect.width < 2 || rect.height < 2) return const [];
    final emphasized = _isHovered(match, hovered);
    final color = emphasized ? _ocrTargetTealHot : _ocrTargetTeal;
    final label = _ocrMatchLabel(match);
    final detail = _ocrTargetDetail(match);
    const labelStyle = TextStyle(
      color: Colors.white,
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1.1,
    );
    final landscape = imageRect.width >= imageRect.height;
    // Landscape photos: name centered above the box.
    // Portrait photos: name centered on the right of the box.
    final namePosition = landscape
        ? (
            left: rect.center.dx,
            top: (rect.top - 16).clamp(imageRect.top, imageRect.bottom),
            translation: const Offset(-0.5, -1),
          )
        : (
            left: (rect.right + 4).clamp(imageRect.left, imageRect.right),
            top: rect.center.dy,
            translation: const Offset(0, -0.5),
          );
    final nameChip = DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.all(Radius.circular(3)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Text(label, style: labelStyle),
      ),
    );
    final showVerbs = verbAnchor != null && _sameOcrMark(verbAnchor!, match);
    final menuTop = landscape ? namePosition.top + 4 : namePosition.top + 12;
    final menuLeft = landscape
        ? (rect.center.dx - 100).clamp(imageRect.left, imageRect.right - 8)
        : namePosition.left;
    return [
      Positioned(
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color.withValues(alpha: emphasized ? 0.28 : 0.16),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: color, width: emphasized ? 2.5 : 2),
            ),
          ),
        ),
      ),
      Positioned(
        left: namePosition.left,
        top: namePosition.top,
        child: FractionalTranslation(
          translation: namePosition.translation,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => hover.value = match,
            onExit: (_) {
              if (identical(hover.value, match)) hover.value = null;
            },
            child: Tooltip(
              message: detail.isEmpty ? label : detail,
              waitDuration: const Duration(milliseconds: 250),
              child: GestureDetector(
                onTap: () => onNameTap(match),
                child: nameChip,
              ),
            ),
          ),
        ),
      ),
      if (showVerbs)
        Positioned(
          left: menuLeft,
          top: menuTop.clamp(imageRect.top, imageRect.bottom - 40),
          child: _PhotoVerbCascade(
            controller: controller,
            maxHeight: (imageRect.bottom - menuTop - 8).clamp(120.0, 340.0),
            onPicked: onVerbPicked,
          ),
        ),
    ];
  }

  /// Vision box (origin bottom-left) → photo pixels (origin top-left).
  Rect _photoRect(JerseyOcrRegion box) {
    final raw = Rect.fromLTWH(
      imageRect.left + box.x * imageRect.width,
      imageRect.top + (1 - box.y - box.height) * imageRect.height,
      box.width * imageRect.width,
      box.height * imageRect.height,
    );
    final padded = raw.inflate(4);
    return Rect.fromLTRB(
      padded.left.clamp(imageRect.left, imageRect.right),
      padded.top.clamp(imageRect.top, imageRect.bottom),
      padded.right.clamp(imageRect.left, imageRect.right),
      padded.bottom.clamp(imageRect.top, imageRect.bottom),
    );
  }
}

/// Category cascade that floats on the photo after a scanned name is tapped.
class _PhotoVerbCascade extends StatefulWidget {
  const _PhotoVerbCascade({
    required this.controller,
    required this.maxHeight,
    required this.onPicked,
  });

  final CaptionV2Controller controller;
  final double maxHeight;
  final VoidCallback onPicked;

  @override
  State<_PhotoVerbCascade> createState() => _PhotoVerbCascadeState();
}

class _PhotoVerbCascadeState extends State<_PhotoVerbCascade> {
  String _open = '';

  @override
  void initState() {
    super.initState();
    final cats = widget.controller.verbCategories;
    final current = widget.controller.verbCategory;
    if (current != null && cats.contains(current)) {
      _open = current;
    } else if (cats.contains('Offense')) {
      _open = 'Offense';
    } else if (cats.isNotEmpty) {
      _open = cats.first;
    }
  }

  String _display(String category) {
    if (category == 'Non Game-Action') return 'Non-game';
    return category;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final categories = widget.controller.verbCategories;
    final verbsByCat = widget.controller.verbDefinitionsByCategory;
    return Material(
      elevation: 10,
      color: t.surface,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 200,
          maxHeight: widget.maxHeight,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: t.divider),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              for (final category in categories) ...[
                InkWell(
                  onTap: () => setState(() {
                    _open = _open == category ? '' : category;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 5, 6, 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _display(category),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _open == category ? t.accent : t.text,
                            ),
                          ),
                        ),
                        Icon(
                          _open == category
                              ? Icons.expand_more
                              : Icons.chevron_right,
                          size: 16,
                          color: t.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_open == category)
                  for (final verb in verbsByCat[category] ?? const [])
                    InkWell(
                      onTap: () {
                        widget.controller.selectVerb(verb.key);
                        widget.onPicked();
                      },
                      child: Container(
                        color: widget.controller.selectedVerb == verb.key
                            ? t.accent.withValues(alpha: 0.16)
                            : null,
                        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                        child: Text(
                          verb.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: widget.controller.selectedVerb == verb.key
                                ? t.accent
                                : t.text,
                          ),
                        ),
                      ),
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoOcrSuggestionChips extends StatelessWidget {
  const _PhotoOcrSuggestionChips({
    required this.controller,
    required this.tokens,
    required this.ocrHover,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final ValueNotifier<JerseyOcrSuggestion?> ocrHover;

  @override
  Widget build(BuildContext context) {
    final matches = controller.jerseySuggestions;
    if (controller.jerseyOcrBusy && matches.isEmpty) {
      return Material(
        color: FfTokens.viewerChrome,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: tokens.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Scanning…',
                style: tokens.metaStyle.copyWith(
                  fontSize: 11,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (matches.isEmpty) {
      return controller.jerseyOcrPrescanActive
          ? _PrescanBadge(controller: controller, tokens: tokens)
          : const SizedBox.shrink();
    }

    return ValueListenableBuilder<JerseyOcrSuggestion?>(
      valueListenable: ocrHover,
      builder: (context, hovered, _) {
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final match in matches.take(6))
                _OcrMatchChip(
                  match: match,
                  tokens: tokens,
                  selected: controller.isPlayerSelected(
                    match.player,
                    isHome: match.isHome,
                  ),
                  hovered: identical(hovered, match),
                  onHover: (value) => ocrHover.value = value,
                  onTap: () =>
                      controller.selectPlayerFromTextRecognition(match),
                ),
              if (controller.jerseyOcrPrescanActive)
                _PrescanBadge(controller: controller, tokens: tokens),
            ],
          ),
        );
      },
    );
  }
}

/// "Pre-scan 12/80" — background OCR warming the rest of the folder.
class _PrescanBadge extends StatelessWidget {
  const _PrescanBadge({required this.controller, required this.tokens});

  final CaptionV2Controller controller;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      waitDuration: const Duration(milliseconds: 350),
      message: 'Text recognition is scanning the rest of the folder in the '
          'background so each frame is ready when you get to it.',
      child: Material(
        color: FfTokens.viewerChrome,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: tokens.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: tokens.textTertiary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Pre-scan ${controller.jerseyOcrPrescanDone}/'
                '${controller.jerseyOcrPrescanTotal}',
                style: tokens.metaStyle.copyWith(
                  fontSize: 11,
                  color: tokens.textTertiary,
                ),
              ),
              const SizedBox(width: 4),
              TextButton(
                onPressed: controller.stopJerseyOcrPrescan,
                style: TextButton.styleFrom(
                  foregroundColor: tokens.text,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  'Stop',
                  style: tokens.metaStyle.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OcrMatchChip extends StatelessWidget {
  const _OcrMatchChip({
    required this.match,
    required this.tokens,
    required this.selected,
    required this.hovered,
    required this.onHover,
    required this.onTap,
  });

  final JerseyOcrSuggestion match;
  final FfTokens tokens;
  final bool selected;
  final bool hovered;
  final ValueChanged<JerseyOcrSuggestion?> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = _ocrMatchLabel(match);
    return MouseRegion(
      onEnter: (_) => onHover(match),
      onExit: (_) => onHover(null),
      child: Tooltip(
        message:
            '${match.isHome ? 'Home' : 'Away'} · matched “${match.matchedText}” '
            '(${match.matchKind == JerseyOcrMatchKind.jersey ? 'jersey' : 'name'})',
        child: Material(
          // Opaque fills: these chips sit over the photo, so any alpha lets the
          // image bleed through the text.
          color: hovered
              ? Color.alphaBlend(
                  _ocrTargetTeal.withValues(alpha: 0.32),
                  FfTokens.viewerChrome,
                )
              : selected
                  ? Color.alphaBlend(
                      tokens.accent.withValues(alpha: 0.45),
                      FfTokens.viewerChrome,
                    )
                  : FfTokens.viewerChrome,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(7),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: hovered
                      ? _ocrTargetTealHot
                      : selected
                          ? tokens.accent.withValues(alpha: 0.55)
                          : tokens.divider,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.metaStyle.copyWith(
                        fontSize: 11,
                        color: tokens.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoOcrScanButton extends StatefulWidget {
  const _PhotoOcrScanButton({
    required this.controller,
    required this.tokens,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;

  @override
  State<_PhotoOcrScanButton> createState() => _PhotoOcrScanButtonState();
}

class _PhotoOcrScanButtonState extends State<_PhotoOcrScanButton> {
  bool _busy = false;

  Future<void> _runScan() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.controller.runOcrTestScan(force: true);
      if (!mounted) return;
      await _showOcrScanDialog(
        context: context,
        controller: widget.controller,
        tokens: widget.tokens,
        result: result,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final supported = JerseyOcrChannel.supported;
    return Tooltip(
      message: supported
          ? 'Re-scan full frame (hold loupe to scan a spot)'
          : 'OCR scan is macOS-only',
      child: Material(
        color: FfTokens.viewerChrome,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          onTap: supported && !_busy ? _runScan : null,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: tokens.divider),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy || widget.controller.jerseyOcrBusy)
                  SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: tokens.accent,
                    ),
                  )
                else
                  PhosphorIcon(
                    PhosphorIconsRegular.scan,
                    size: 14,
                    color: supported
                        ? tokens.text
                        : tokens.text.withValues(alpha: 0.35),
                  ),
                const SizedBox(width: 6),
                Text(
                  'Scan',
                  style: tokens.labelStyle.copyWith(
                    fontSize: 11,
                    height: 1.1,
                    color: supported
                        ? tokens.text
                        : tokens.text.withValues(alpha: 0.35),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showOcrScanDialog({
  required BuildContext context,
  required CaptionV2Controller controller,
  required FfTokens tokens,
  required OcrScanResult result,
}) {
  final hits = result.hits;
  final matches = result.matches;
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: tokens.elevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FfTokens.radiusCard),
          side: BorderSide(color: tokens.divider),
        ),
        title: Text(
          'OCR test scan',
          style: tokens.labelStyle.copyWith(fontSize: 15),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!result.supported)
                Text(
                  'On-device OCR is only available on macOS.',
                  style: tokens.metaStyle.copyWith(color: tokens.textSecondary),
                )
              else ...[
                Text(
                  hits.isEmpty
                      ? 'No text found in this frame.'
                      : 'Found ${hits.length} text region${hits.length == 1 ? '' : 's'}.',
                  style: tokens.metaStyle.copyWith(color: tokens.textSecondary),
                ),
                if (hits.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final hit in hits.take(24))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.sunken,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: tokens.divider),
                          ),
                          child: Text(
                            hit.text,
                            style: tokens.metaStyle.copyWith(
                              fontSize: 11,
                              color: tokens.text,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  matches.isEmpty
                      ? 'No roster matches.'
                      : 'Roster matches (${matches.length})',
                  style: tokens.labelStyle.copyWith(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                ),
                if (matches.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: matches.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: tokens.divider,
                      ),
                      itemBuilder: (context, index) {
                        final match = matches[index];
                        final side = match.isHome ? 'Home' : 'Away';
                        final kind =
                            match.matchKind == JerseyOcrMatchKind.jersey
                                ? 'jersey'
                                : 'name';
                        final label = _ocrMatchLabel(match);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            label,
                            style: tokens.metaStyle.copyWith(
                              fontSize: 12,
                              color: tokens.text,
                            ),
                          ),
                          subtitle: Text(
                            '$side · matched “${match.matchedText}” ($kind) · '
                            '${(match.confidence * 100).round()}%',
                            style: tokens.metaStyle.copyWith(
                              fontSize: 10,
                              color: tokens.textSecondary,
                            ),
                          ),
                          trailing: Text(
                            'Select',
                            style: tokens.labelStyle.copyWith(
                              fontSize: 11,
                              color: tokens.accent,
                            ),
                          ),
                          onTap: () {
                            controller.selectPlayerFromTextRecognition(match);
                            Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Close',
              style: tokens.labelStyle.copyWith(color: tokens.accent),
            ),
          ),
        ],
      );
    },
  );
}

class PhotoSaveArrow extends StatelessWidget {
  const PhotoSaveArrow({
    super.key,
    required this.direction,
    required this.onPressed,
  });

  final AxisDirection direction;
  final VoidCallback onPressed;

  static const Color _fill = Color(0xB8101418); // rgba(16,20,24,.72)
  static const Color _hover = Color(0xEB101418); // rgba(16,20,24,.92)

  @override
  Widget build(BuildContext context) {
    final previous = direction == AxisDirection.left;
    return Semantics(
      button: true,
      label: previous ? 'Previous photo' : 'Next photo',
      child: Tooltip(
        message: previous ? 'Save & previous' : 'Save & next (⌘S)',
        child: Material(
          color: _fill,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: onPressed,
            customBorder: const CircleBorder(),
            hoverColor: _hover,
            child: SizedBox.square(
              dimension: 40,
              child: Icon(
                previous
                    ? PhosphorIconsRegular.caretLeft
                    : PhosphorIconsRegular.caretRight,
                size: 18,
                color: FfTokens.nocturneTx,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Info layout's thumbnail grid (toolbar, labels, status), for other
/// layouts to reuse — the Firebar layout's side panel.
class PhotoThumbnailGrid extends StatelessWidget {
  const PhotoThumbnailGrid({
    super.key,
    required this.controller,
    this.editSession,
    this.maxColumns = 2,
    this.focused = false,
    this.splitBars = false,
    this.minColumns = 2,
    this.cellScale = 1,
    this.showOverviewButton = true,
  });

  /// Fewest columns −/+ can reach (1 = one big thumb a row).
  final int minColumns;

  /// Multiplies the smallest tile width (the big thumbnails popup uses
  /// larger tiles than the side panel).
  final double cellScale;

  /// The expand button (off inside the big thumbnails popup itself).
  final bool showOverviewButton;

  final CaptionV2Controller controller;

  /// Covers the grid while a photo is being edited (none in the popup).
  final PhotoEditSession? editSession;
  final int maxColumns;
  final bool focused;

  /// Header (Grid/Story, sort, filter) above the thumbs and a footer
  /// (grouping, search, size, overview) below, matching the photo's bars.
  final bool splitBars;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final grid = _ThumbnailGrid(
      controller: controller,
      tokens: t,
      maxColumns: maxColumns,
      focused: focused,
      splitBars: splitBars,
      minColumns: minColumns,
      cellScale: cellScale,
      showOverviewButton: showOverviewButton,
    );
    final session = editSession;
    if (session == null) return grid;
    return PhotoEditCover(
      session: session,
      controller: controller,
      child: grid,
    );
  }
}

class _ThumbnailGrid extends StatefulWidget {
  const _ThumbnailGrid({
    required this.controller,
    required this.tokens,
    required this.maxColumns,
    required this.focused,
    this.splitBars = false,
    this.minColumns = 2,
    this.cellScale = 1,
    this.showOverviewButton = true,
  });

  final int minColumns;
  final double cellScale;
  final bool showOverviewButton;
  final CaptionV2Controller controller;
  final FfTokens tokens;
  final int maxColumns;
  final bool focused;
  final bool splitBars;

  @override
  State<_ThumbnailGrid> createState() => _ThumbnailGridState();
}

class _ThumbnailGridState extends State<_ThumbnailGrid> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'Thumbnail grid');
  Set<String> _marqueeBase = {};
  Offset? _marqueeStart;
  Offset? _marqueeCurrent;
  bool _marqueeDragging = false;
  int _columnCount = 3;
  double _thumbAspect = 1;
  _BrowseScope _scope = _BrowseScope.all;
  _BrowseSort _sort = _BrowseSort.captureAscending;

  /// Thumbs split under game-timing headers: automatic when sorted by
  /// capture time and the captions carry game timing.
  bool get _grouped =>
      !_story &&
      (_sort == _BrowseSort.captureAscending ||
          _sort == _BrowseSort.captureDescending) &&
      captionHasGameTiming(controller, controller.imagePaths);

  /// Story view: one row per photo in shooting order (Grid | Story switch).
  bool _story = false;

  /// Caption search (⌘F). Lazy so a live state survives hot reload.
  TextEditingController? _queryStore;
  TextEditingController get _query => _queryStore ??= TextEditingController();
  FocusNode? _queryFocusStore;
  FocusNode get _queryFocus =>
      _queryFocusStore ??= FocusNode(debugLabel: 'Caption search');
  bool _findHandlerOn = false;

  /// True while the pointer is on the timeline scrubber; the grid blurs so
  /// the hover preview reads. Lazy so a live state survives hot reload.
  ValueNotifier<bool>? _scrubHoverStore;
  ValueNotifier<bool> get _scrubHover =>
      _scrubHoverStore ??= ValueNotifier(false);
  int _lastSessionGeneration = -1;
  bool _repairScheduled = false;
  String? _visibilitySignature;
  int _lastWarmFirst = -1;

  /// Image that no longer matches the filter, kept visible after stepping back.
  String? _filterHoldPath;
  int? _trackedIndex;

  CaptionV2Controller get controller => widget.controller;
  FfTokens get tokens => widget.tokens;
  Set<String> get _selectedPaths => controller.selectedImagePaths;

  @override
  void initState() {
    super.initState();
    // Narrow Firebar panel: start two across (−/+ go 1…4).
    if (widget.minColumns < 2) _columnCount = 2;
    _scrollController.addListener(_warmAheadOfScroll);
    controller.selectAllVisibleThumbnails = _selectAllVisible;
  }

  @override
  void didUpdateWidget(covariant _ThumbnailGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller.selectAllVisibleThumbnails ==
          _selectAllVisible) {
        oldWidget.controller.selectAllVisibleThumbnails = null;
      }
      controller.selectAllVisibleThumbnails = _selectAllVisible;
    }
  }

  @override
  void dispose() {
    if (controller.selectAllVisibleThumbnails == _selectAllVisible) {
      controller.selectAllVisibleThumbnails = null;
    }
    _scrollController.removeListener(_warmAheadOfScroll);
    _focusNode.dispose();
    _scrollController.dispose();
    _scrubHoverStore?.dispose();
    if (_findHandlerOn) HardwareKeyboard.instance.removeHandler(_handleFind);
    _queryStore?.dispose();
    _queryFocusStore?.dispose();
    super.dispose();
  }

  /// ⌘F / Ctrl+F opens caption search in the Story view. Registered from
  /// build so it also wires up after hot reload.
  void _ensureFindHandler() {
    if (_findHandlerOn) return;
    _findHandlerOn = true;
    HardwareKeyboard.instance.addHandler(_handleFind);
  }

  bool _handleFind(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyF) return false;
    final keys = HardwareKeyboard.instance;
    if (!(keys.isMetaPressed || keys.isControlPressed) ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    if (controller.imagePaths.isEmpty) return false;
    _openSearch();
    return true;
  }

  void _openSearch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _queryFocus.requestFocus();
      _query.selection =
          TextSelection(baseOffset: 0, extentOffset: _query.text.length);
    });
  }

  /// Photos the search finds, in shooting order.
  List<String> _searchMatches() {
    final q = _query.text;
    return [
      for (final path in storyOrder(controller, controller.imagePaths))
        if (storyMatchesQuery(controller, path, q)) path,
    ];
  }

  /// Enter / ↑ / ↓ in the search field: open the next matching photo.
  void _stepSearch(int delta, {bool fromStart = false}) {
    final matches = _query.text.trim().isEmpty
        ? storyOrder(controller, controller.imagePaths)
        : _searchMatches();
    if (matches.isEmpty) return;
    final at = matches.indexOf(controller.currentPath ?? '');
    final next = fromStart || at < 0
        ? (delta < 0 ? matches.length - 1 : 0)
        : (at + delta).clamp(0, matches.length - 1);
    final i = controller.imagePaths.indexOf(matches[next]);
    if (i >= 0 && i != controller.currentIndex) controller.goToIndex(i);
  }

  /// Keep the ⌘A handler wired after hot reload (initState does not re-run).
  void _ensureSelectAllHandler() {
    controller.selectAllVisibleThumbnails = _selectAllVisible;
  }

  void _selectAllVisible() {
    final paths = _visiblePaths;
    if (paths.isEmpty) return;
    _focusNode.requestFocus();
    controller.setColumnFocus(3);
    setState(() {
      _selectedPaths
        ..clear()
        ..addAll(paths);
    });
    _publishSelection();
  }

  void _warmAheadOfScroll() {
    if (!_scrollController.hasClients) return;
    final paths = _visiblePaths;
    if (paths.isEmpty) return;
    final columns = _columnCount.clamp(widget.minColumns, widget.maxColumns);
    final position = _scrollController.position;
    final viewport = position.viewportDimension;
    if (viewport <= 0) return;
    // Match GridView childAspectRatio 0.88 + 8px padding/spacing roughly.
    final cellH = (position.maxScrollExtent > 0 || paths.length > columns)
        ? (viewport / 3.2)
        : viewport;
    final rowH = cellH + 8;
    final firstRow = (position.pixels / rowH).floor().clamp(0, 1 << 20);
    final first = (firstRow * columns).clamp(0, paths.length);
    if (first == _lastWarmFirst) return;
    _lastWarmFirst = first;
    // Warm a deep window ahead of the scroll so flinging to the bottom
    // still hits decoded thumbs (folder preload continues in parallel).
    final end = (first + columns * 48).clamp(0, paths.length);
    if (first >= end) return;
    controller.warmThumbnailPaths(paths.sublist(first, end));
  }

  bool _matchesScope(String path) {
    switch (_scope) {
      case _BrowseScope.all:
        return true;
      case _BrowseScope.toCaption:
        return !controller.isFloCaptioned(path);
      case _BrowseScope.captioned:
        return controller.isFloCaptioned(path);
      case _BrowseScope.toFtp:
        return !controller.sentImages.contains(path);
      case _BrowseScope.ftp:
        return controller.sentImages.contains(path);
    }
  }

  /// Stepping backward onto a saved or sent frame keeps it visible until
  /// the selection moves on, then the active filter hides it again.
  void _updateFilterHold() {
    final index = controller.currentIndex;
    final current = controller.currentPath;
    final previousIndex = _trackedIndex;
    _trackedIndex = index;
    if (current == null || _scope == _BrowseScope.all) {
      _filterHoldPath = null;
      return;
    }
    if (_filterHoldPath != null && _filterHoldPath != current) {
      _filterHoldPath = null;
    }
    final wentBack = previousIndex != null && index < previousIndex;
    if (wentBack && !_matchesScope(current)) {
      _filterHoldPath = current;
    } else if (_matchesScope(current)) {
      _filterHoldPath = null;
    }
  }

  List<String> get _visiblePaths {
    _updateFilterHold();
    final query = _query.text;
    final searching = query.trim().isNotEmpty;
    final paths = controller.imagePaths.where((path) {
      if (path == _filterHoldPath) return true;
      if (searching && !storyMatchesQuery(controller, path, query)) {
        return false;
      }
      return _matchesScope(path);
    }).toList();
    paths.sort(_comparePaths);
    return paths;
  }

  int _comparePaths(String a, String b) {
    final filenameComparison =
        p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase());
    switch (_sort) {
      case _BrowseSort.filenameAscending:
        return filenameComparison;
      case _BrowseSort.filenameDescending:
        return -filenameComparison;
      case _BrowseSort.captureAscending:
      case _BrowseSort.captureDescending:
        final aCapture = controller.captureByPath[a];
        final bCapture = controller.captureByPath[b];
        if (aCapture == null && bCapture == null) return filenameComparison;
        if (aCapture == null) return 1;
        if (bCapture == null) return -1;
        final comparison = aCapture.compareTo(bCapture);
        if (comparison == 0) return filenameComparison;
        return _sort == _BrowseSort.captureAscending ? comparison : -comparison;
    }
  }

  void _setScope(_BrowseScope scope) {
    if (_scope == scope) return;
    controller.rebuildCaptionedFromClasses();
    setState(() {
      _scope = scope;
      _selectedPaths.clear();
      _filterHoldPath = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
    _repairSelectionIfHidden();
  }

  void _setSort(_BrowseSort sort) {
    if (_sort == sort) return;
    setState(() => _sort = sort);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  void _adjustColumns(int delta, int maxColumns) {
    final lo = widget.minColumns;
    final current = _columnCount.clamp(lo, maxColumns);
    setState(() => _columnCount = (current + delta).clamp(lo, maxColumns));
  }

  void _publishSelection() {
    controller.noteImageSelectionChanged();
  }

  void _selectThumbnail(List<String> paths, int index) {
    _focusNode.requestFocus();
    controller.setColumnFocus(3);
    final path = paths[index];
    final keyboard = HardwareKeyboard.instance;
    final additive = keyboard.isMetaPressed || keyboard.isControlPressed;

    if (keyboard.isShiftPressed) {
      final anchor = paths.indexOf(controller.currentPath ?? '');
      setState(() {
        if (_selectedPaths.isEmpty && controller.currentPath != null) {
          _selectedPaths.add(controller.currentPath!);
        }
        if (anchor < 0) {
          _selectedPaths.add(path);
        } else {
          final start = anchor < index ? anchor : index;
          final end = anchor > index ? anchor : index;
          _selectedPaths.addAll(paths.sublist(start, end + 1));
        }
      });
      _publishSelection();
      return;
    }

    if (additive) {
      setState(() {
        if (_selectedPaths.isEmpty && controller.currentPath != null) {
          _selectedPaths.add(controller.currentPath!);
        }
        if (!_selectedPaths.remove(path)) _selectedPaths.add(path);
      });
      _publishSelection();
      return;
    }

    if (_selectedPaths.isNotEmpty) {
      setState(_selectedPaths.clear);
      _publishSelection();
    }
    controller.goToIndex(controller.imagePaths.indexOf(path));
  }

  void _startMarquee(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons & kPrimaryMouseButton == 0) {
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    final additive = keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isShiftPressed;
    _marqueeStart = event.localPosition;
    _marqueeCurrent = event.localPosition;
    _marqueeDragging = false;
    _marqueeBase = additive ? Set<String>.from(_selectedPaths) : {};
    if (additive && _marqueeBase.isEmpty && controller.currentPath != null) {
      _marqueeBase.add(controller.currentPath!);
    }
  }

  void _updateMarquee(
    PointerMoveEvent event, {
    required List<String> paths,
    required int columns,
    required double spacing,
    required double itemWidth,
  }) {
    final start = _marqueeStart;
    if (start == null || event.buttons & kPrimaryMouseButton == 0) return;
    if (!_marqueeDragging && (event.localPosition - start).distance < 4) return;

    _marqueeDragging = true;
    _focusNode.requestFocus();
    if (controller.columnFocus != 3) controller.setColumnFocus(3);
    final current = event.localPosition;
    final marquee = Rect.fromPoints(start, current);
    final itemHeight = itemWidth / _thumbAspect;
    final scrollOffset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    final hits = <String>{};
    for (var i = 0; i < paths.length; i++) {
      final column = i % columns;
      final row = i ~/ columns;
      final itemRect = Rect.fromLTWH(
        _kThumbGridPad + column * (itemWidth + spacing),
        _kThumbGridPad + row * (itemHeight + spacing) - scrollOffset,
        itemWidth,
        itemHeight,
      );
      if (marquee.overlaps(itemRect)) hits.add(paths[i]);
    }

    setState(() {
      _marqueeCurrent = current;
      _selectedPaths
        ..clear()
        ..addAll(_marqueeBase)
        ..addAll(hits);
    });
  }

  void _endMarquee(PointerEvent event) {
    if (_marqueeStart == null) return;
    final dragged = _marqueeDragging;
    setState(() {
      _marqueeStart = null;
      _marqueeCurrent = null;
      _marqueeDragging = false;
      _marqueeBase = {};
    });
    if (dragged) _publishSelection();
  }

  Future<void> _showThumbnailMenu(
    BuildContext context,
    String path,
    Offset position,
  ) async {
    _focusNode.requestFocus();
    controller.setColumnFocus(3);
    final useSelection = _selectedPaths.contains(path);
    final targets = useSelection ? _selectedPaths.toList() : <String>[path];
    if (!useSelection && _selectedPaths.isNotEmpty) {
      setState(_selectedPaths.clear);
      _publishSelection();
    }
    await showCaptionV2PhotoMenu(
      context: context,
      controller: controller,
      imagePath: path,
      position: position,
      pasteTargets: targets,
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // The caption search field keeps its own keys (arrows, ⌘A).
    if (_queryFocusStore?.hasFocus ?? false) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (_story) {
      final back = key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowLeft;
      final fwd = key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowRight;
      if (!back && !fwd) return KeyEventResult.ignored;
      _stepSearch(back ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA &&
        (keys.isMetaPressed || keys.isControlPressed) &&
        !keys.isAltPressed &&
        !keys.isShiftPressed) {
      _selectAllVisible();
      return KeyEventResult.handled;
    }
    final columns = _columnCount.clamp(widget.minColumns, widget.maxColumns);
    var delta = 0;
    if (key == LogicalKeyboardKey.arrowLeft) {
      delta = -1;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      delta = 1;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      delta = -columns;
    } else if (key == LogicalKeyboardKey.arrowDown) {
      delta = columns;
    }
    if (delta == 0) return KeyEventResult.ignored;

    final paths = _visiblePaths;
    if (paths.isEmpty) return KeyEventResult.handled;
    final current = paths.indexOf(controller.currentPath ?? '');
    final start = current < 0 ? 0 : current;
    final next = (start + delta).clamp(0, paths.length - 1);
    if (HardwareKeyboard.instance.isShiftPressed) {
      setState(() {
        if (current >= 0) _selectedPaths.add(paths[current]);
        _selectedPaths.add(paths[next]);
      });
      _publishSelection();
    } else if (_selectedPaths.isNotEmpty) {
      setState(_selectedPaths.clear);
      _publishSelection();
    }
    controller.goToIndex(controller.imagePaths.indexOf(paths[next]));
    return KeyEventResult.handled;
  }

  void _repairSelectionIfHidden() {
    final current = controller.currentPath;
    final visible = _visiblePaths;
    if (current == null || visible.isEmpty || visible.contains(current)) return;
    final oldIndex = controller.currentIndex;
    // Prefer the next folder-order frame that is still visible — never scan
    // the whole filter set for a "closest" hit (that jumped to the last
    // uncaptioned frame of a burst when middles were already marked saved).
    for (var i = oldIndex + 1; i < controller.imagePaths.length; i++) {
      final path = controller.imagePaths[i];
      if (!visible.contains(path)) continue;
      controller.goToIndex(i);
      return;
    }
    for (var i = oldIndex - 1; i >= 0; i--) {
      final path = controller.imagePaths[i];
      if (!visible.contains(path)) continue;
      controller.goToIndex(i);
      return;
    }
  }

  void _scheduleRepairIfNeeded(List<String> visible) {
    final current = controller.currentPath;
    if (_repairScheduled ||
        current == null ||
        visible.isEmpty ||
        visible.contains(current)) {
      return;
    }
    final epoch = controller.selectionRepairEpoch;
    _repairScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _repairScheduled = false;
      if (!mounted) return;
      // Save & next already stepped the frame — ignore this stale repair.
      if (controller.selectionRepairEpoch != epoch) return;
      _repairSelectionIfHidden();
    });
  }

  void _keepCurrentThumbnailVisible({
    required List<String> paths,
    required int columns,
    required double spacing,
    required double itemWidth,
  }) {
    final current = controller.currentPath;
    final selectedIndex = current == null ? -1 : paths.indexOf(current);
    if (selectedIndex < 0) return;

    final signature = [
      current,
      selectedIndex,
      paths.length,
      columns,
    ].join(':');
    if (_visibilitySignature == signature) return;
    _visibilitySignature = signature;

    final itemHeight = itemWidth / _thumbAspect;
    final row = selectedIndex ~/ columns;
    final itemTop = _kThumbGridPad + row * (itemHeight + spacing);
    final itemBottom = itemTop + itemHeight;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _visibilitySignature != signature ||
          !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      final itemCenter = (itemTop + itemBottom) / 2;
      final target = (itemCenter - (position.viewportDimension / 2))
          .clamp(0, position.maxScrollExtent)
          .toDouble();
      if ((target - position.pixels).abs() < 1) return;
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  /// Shared with [OrientedImageBytes] warmup so scroll hits the same cache keys.
  int get _thumbCacheWidth =>
      widget.cellScale > 1 ? 900 : OrientedImageBytes.thumbMaxWidth;

  String _captureTime(String path) {
    final value = controller.captureByPath[path];
    if (value == null) return '';
    return _twelveHourTime(value);
  }

  @override
  Widget build(BuildContext context) {
    _ensureSelectAllHandler();
    _ensureFindHandler();
    if (_lastSessionGeneration != controller.sessionGeneration) {
      _lastSessionGeneration = controller.sessionGeneration;
      _scope = _BrowseScope.all;
      _selectedPaths.clear();
      _filterHoldPath = null;
      _trackedIndex = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      });
    }
    final allPaths = controller.imagePaths;
    if (allPaths.isEmpty) {
      return Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(FfTokens.radiusCard),
        ),
        child: FfGlow(
          glowW: 260,
          glowH: 160,
          child: Text('No images', style: tokens.metaStyle),
        ),
      );
    }

    final paths = _visiblePaths;
    final captionedCount = allPaths.where(controller.isFloCaptioned).length;
    final sentCount =
        allPaths.where((path) => controller.sentImages.contains(path)).length;
    final maxColumns = widget.maxColumns;
    final columnCount = _columnCount.clamp(widget.minColumns, maxColumns);
    _scheduleRepairIfNeeded(paths);
    Widget bar(int split) => _ThumbnailToolbar(
          split: split,
          tokens: tokens,
          story: _story,
          onStoryChanged: (v) => setState(() {
            _story = v;
            _scrubHover.value = false;
            _visibilitySignature = null;
            if (!v) _queryFocus.unfocus();
          }),
          onSearch: _openSearch,
          search: StorySearchField(
            controller: _query,
            focusNode: _queryFocus,
            tokens: tokens,
            matchCount:
                _query.text.trim().isEmpty ? null : _searchMatches().length,
            onChanged: (_) => setState(() => _visibilitySignature = null),
            onSubmit: () => _stepSearch(1, fromStart: true),
            onStep: _stepSearch,
          ),
          sort: _sort,
          scope: _scope,
          visibleCount: paths.length,
          totalCount: allPaths.length,
          captionedCount: captionedCount,
          sentCount: sentCount,
          columnCount: columnCount,
          maxColumns: maxColumns,
          refreshing: controller.refreshingFolder,
          onSortChanged: _setSort,
          onScopeChanged: _setScope,
          onRefresh: controller.refreshOpenFolder,
          onOpenOverview: () => _story
              ? showCaptionV2StoryPopup(context, controller, query: _query)
                  .then((_) {
                  if (mounted) setState(() {});
                })
              : showCaptionV2ThumbnailOverview(context, controller),
          showOverviewButton: widget.showOverviewButton,
          onSmaller: columnCount >= maxColumns
              ? null
              : () => _adjustColumns(1, maxColumns),
          onLarger: columnCount <= widget.minColumns
              ? null
              : () => _adjustColumns(-1, maxColumns),
        );
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: FfPanel(
        color: tokens.surface,
        radius: FfTokens.radiusCard,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(FfTokens.radiusCard),
          child: Column(
            children: [
              bar(widget.splitBars ? 1 : 0),
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _scrubHover,
                  builder: (context, scrubbing, grid) =>
                      TweenAnimationBuilder<double>(
                    tween: Tween(end: scrubbing && !_grouped ? 1 : 0),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: grid,
                    builder: (context, t, grid) {
                      // Same tree at every t: swapping widgets would remount
                      // the grid and reset its scroll to the top.
                      final on = t > 0.001;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          ImageFiltered(
                            enabled: on,
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: on ? 7 * t : 0.0001,
                              sigmaY: on ? 7 * t : 0.0001,
                            ),
                            child: grid,
                          ),
                          IgnorePointer(
                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: 0.3 * t),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  child: _story
                      ? CaptionV2StoryList(
                          controller: controller,
                          tokens: tokens,
                          paths: [
                            for (final path in allPaths)
                              if (_matchesScope(path)) path,
                          ],
                          query: _query.text,
                        )
                      : _grouped && paths.isNotEmpty
                          ? _groupedGrid(paths, columnCount, maxColumns)
                          : paths.isEmpty
                              ? Center(
                                  child: FfGlow(
                                    glowW: 320,
                                    glowH: 180,
                                    child: Text(
                                      'No images match current filters',
                                      style: tokens.metaStyle,
                                    ),
                                  ),
                                )
                              : LayoutBuilder(
                                  builder: (context, constraints) {
                                    const spacing = 6.0;
                                    final contentWidth = (constraints.maxWidth -
                                            _kThumbGridPad * 2)
                                        .clamp(1.0, double.infinity);
                                    final minCell =
                                        (110 - (columnCount - 3) * 28)
                                                .clamp(72.0, 180.0) *
                                            widget.cellScale;
                                    final rawColumns =
                                        ((contentWidth + spacing) /
                                                (minCell + spacing))
                                            .floor();
                                    final columns = rawColumns < 1
                                        ? 1
                                        : (rawColumns > maxColumns
                                            ? maxColumns
                                            : rawColumns);
                                    final itemWidth = ((contentWidth -
                                                spacing * (columns - 1)) /
                                            columns)
                                        .clamp(1.0, contentWidth);
                                    final aspect =
                                        itemWidth / (itemWidth * 0.75 + 34);
                                    _thumbAspect = aspect;
                                    _keepCurrentThumbnailVisible(
                                      paths: paths,
                                      columns: columns,
                                      spacing: spacing,
                                      itemWidth: itemWidth,
                                    );
                                    return Listener(
                                      behavior: HitTestBehavior.translucent,
                                      onPointerDown: _startMarquee,
                                      onPointerMove: (event) => _updateMarquee(
                                        event,
                                        paths: paths,
                                        columns: columns,
                                        spacing: spacing,
                                        itemWidth: itemWidth,
                                      ),
                                      onPointerUp: _endMarquee,
                                      onPointerCancel: _endMarquee,
                                      child: Stack(
                                        children: [
                                          GridView.builder(
                                            controller: _scrollController,
                                            padding: const EdgeInsets.all(
                                                _kThumbGridPad),
                                            cacheExtent: 2200,
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: columns,
                                              mainAxisSpacing: spacing,
                                              crossAxisSpacing: spacing,
                                              childAspectRatio: aspect,
                                            ),
                                            itemCount: paths.length,
                                            itemBuilder: (context, i) {
                                              return _thumbTile(paths, i);
                                            },
                                          ),
                                          if (_marqueeStart != null &&
                                              _marqueeCurrent != null &&
                                              _marqueeDragging)
                                            Positioned.fromRect(
                                              rect: Rect.fromPoints(
                                                _marqueeStart!,
                                                _marqueeCurrent!,
                                              ),
                                              child: IgnorePointer(
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: tokens.accent
                                                        .withValues(
                                                            alpha: 0.12),
                                                    border: Border.all(
                                                      color: tokens.accent,
                                                      width: 1,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                ),
              ),
              if (widget.splitBars) bar(2),
            ],
          ),
        ),
      ),
    );
  }

  static const double _groupHeaderHeight = kThumbGroupHeaderHeight;

  bool get _groupsByTiming => captionGroupsByTiming(controller);

  List<ThumbGroup> _groups(List<String> paths) => captionThumbGroups(
        controller,
        paths,
        descending: _sort == _BrowseSort.captureDescending,
      );

  Widget _groupHeader(ThumbGroup g, {required bool byTiming}) =>
      captionThumbGroupHeader(g, byTiming: byTiming, tokens: tokens);

  Widget _groupedGrid(List<String> paths, int columnCount, int maxColumns) {
    final groups = _groups(paths);
    final byTiming = groups.isNotEmpty &&
        _groupsByTiming &&
        groups.any((g) => g.captions > 0);
    final ordered = [for (final g in groups) ...g.paths];
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 6.0;
        final contentWidth = (constraints.maxWidth - _kThumbGridPad * 2)
            .clamp(1.0, double.infinity);
        final minCell = (110 - (columnCount - 3) * 28).clamp(72.0, 180.0) *
            widget.cellScale;
        final rawColumns =
            ((contentWidth + spacing) / (minCell + spacing)).floor();
        final columns = rawColumns < 1
            ? 1
            : (rawColumns > maxColumns ? maxColumns : rawColumns);
        final itemWidth = ((contentWidth - spacing * (columns - 1)) / columns)
            .clamp(1.0, contentWidth);
        final itemHeight = itemWidth * 0.75 + 34;
        final aspect = itemWidth / itemHeight;
        _keepCurrentGroupedVisible(
          groups: groups,
          columns: columns,
          spacing: spacing,
          itemHeight: itemHeight,
        );
        final slivers = <Widget>[];
        var offset = 0;
        for (final g in groups) {
          final base = offset;
          slivers.add(
            SliverToBoxAdapter(child: _groupHeader(g, byTiming: byTiming)),
          );
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                _kThumbGridPad,
                0,
                _kThumbGridPad,
                6,
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  childAspectRatio: aspect,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _thumbTile(ordered, base + i),
                  childCount: g.paths.length,
                ),
              ),
            ),
          );
          offset += g.paths.length;
        }
        slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 6)));
        return CustomScrollView(
          controller: _scrollController,
          cacheExtent: 2200,
          slivers: slivers,
        );
      },
    );
  }

  void _keepCurrentGroupedVisible({
    required List<ThumbGroup> groups,
    required int columns,
    required double spacing,
    required double itemHeight,
  }) {
    final current = controller.currentPath;
    if (current == null) return;
    final signature = ['g', current, groups.length, columns].join(':');
    if (_visibilitySignature == signature) return;
    _visibilitySignature = signature;
    var top = 0.0;
    double? itemTop;
    for (final g in groups) {
      top += _groupHeaderHeight;
      final i = g.paths.indexOf(current);
      if (i >= 0) {
        itemTop = top + (i ~/ columns) * (itemHeight + spacing);
        break;
      }
      final rows = (g.paths.length + columns - 1) ~/ columns;
      top += rows * (itemHeight + spacing) - spacing + 6;
    }
    final found = itemTop;
    if (found == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _visibilitySignature != signature ||
          !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      final center = found + itemHeight / 2;
      final target = (center - position.viewportDimension / 2)
          .clamp(0, position.maxScrollExtent)
          .toDouble();
      if ((target - position.pixels).abs() < 1) return;
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _thumbTile(List<String> paths, int i) {
    final path = paths[i];
    final originalIndex = controller.imagePaths.indexOf(path);
    final selected = _selectedPaths.isEmpty
        ? originalIndex == controller.currentIndex
        : _selectedPaths.contains(path);
    final captioned = controller.captionedImages.contains(path);
    final ftp = controller.sentImages.contains(path);
    final borderColor = tokens.accent;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Photo thumbnail ${i + 1}',
      child: GestureDetector(
        key: ValueKey(path),
        onTap: () => _selectThumbnail(paths, i),
        onSecondaryTapDown: (details) => _showThumbnailMenu(
          context,
          path,
          details.globalPosition,
        ),
        child: Tooltip(
          message: p.basename(path),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              // Glass card: a pale translucent sheen over the panel's
              // frosted surface, lit a little brighter at the top.
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: selected ? 0.10 : 0.07),
                  Colors.white.withValues(alpha: selected ? 0.05 : 0.025),
                ],
              ),
              borderRadius: BorderRadius.circular(8),
              // Always 2px so selecting
              // doesn't shift the thumb.
              border: Border.all(
                color: selected
                    ? borderColor
                    : Colors.white.withValues(alpha: 0.08),
                width: 2,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: borderColor.withValues(alpha: 0.45),
                        blurRadius: 16,
                        spreadRadius: -4,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          OrientedFilePreview(
                            path: path,
                            version: controller.imageContentStamp(path),
                            fit: BoxFit.contain,
                            cacheWidth: _thumbCacheWidth,
                          ),
                          if (controller.ftpUploadingPath(path))
                            Positioned.fill(
                              child: TransmitProgressOverlay(
                                progress:
                                    controller.ftpActiveProgress[path] ?? 0,
                                status: controller.transmitStatus,
                                compact: true,
                              ),
                            ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: ftp
                                ? const _SentBadge()
                                : captioned
                                    ? const PhosphorIcon(
                                        PhosphorIconsRegular.checkCircle,
                                        size: 14,
                                        color: FfTokens.statusSaved,
                                      )
                                    : Container(
                                        width: 8,
                                        height: 8,
                                        decoration: const BoxDecoration(
                                          color: FfTokens.gold,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  // Full filename; scales down
                  // to fit narrow tiles.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      p.basename(path),
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.center,
                      style: tokens.monoMetaStyle.copyWith(
                        color: tokens.textSecondary,
                        fontSize: 10.5,
                        fontWeight: FfTokens.weightRegular,
                      ),
                    ),
                  ),
                  _captureTimeLabel(path),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _captureTimeLabel(String path) {
    final value = _captureTime(path);
    if (value.isEmpty) return const SizedBox.shrink();
    return Text(
      value,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 10.5,
        fontWeight: FfTokens.weightRegular,
        letterSpacing: 0,
        color: tokens.textTertiary,
        height: 1.2,
      ),
    );
  }
}

/// Sent to the wire: a solid green disc with a dark check, louder than the
/// outline "captioned" check so the two states read apart at a glance.
class _SentBadge extends StatelessWidget {
  const _SentBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: const BoxDecoration(
        color: Color(0xFF7FD6A0),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
              color: Color(0x80000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child:
          const Icon(Icons.check_rounded, size: 11, color: Color(0xFF062A14)),
    );
  }
}

typedef _TimelineTick = ({
  String path,
  DateTime at,
  double x,
  FrameState state,

  /// The caption's game timing can't be right where the photo was shot.
  bool conflict,
});

/// Game timeline scrubber: one small square per photo on capture time, on a
/// strict grid inside a track per game period (labelled above when captions
/// carry timing), and a white block on the current frame. Hover snaps to
/// the nearest photo and previews it; click or drag to jump.
class _GameTimeline extends StatelessWidget {
  const _GameTimeline({
    required this.tokens,
    required this.start,
    required this.end,
    required this.ticks,
    required this.sections,
    required this.playhead,
    required this.onPick,
    this.onHoverChanged,
    this.currentIndex,
  });

  final int? currentIndex;
  final ValueChanged<bool>? onHoverChanged;
  final FfTokens tokens;
  final DateTime start;
  final DateTime end;
  final List<_TimelineTick> ticks;
  final List<({double from, double to, String label})> sections;
  final double? playhead;
  final ValueChanged<String> onPick;

  static String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m${t.hour < 12 ? 'a' : 'p'}';
  }

  @override
  Widget build(BuildContext context) {
    final labelStyle = tokens.monoMetaStyle.copyWith(
      fontSize: 9,
      letterSpacing: -0.2,
      color: tokens.textTertiary,
      fontWeight: FfTokens.weightRegular,
    );
    final height = sections.isNotEmpty ? 46.0 : 36.0;
    return Container(
      height: height,
      padding: const EdgeInsets.fromLTRB(7, 0, 5, 2),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.05)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            height: 30,
            child: Center(child: Text(_clock(start), style: labelStyle)),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: _GameTimelineTrack(
              tokens: tokens,
              height: height - 2,
              ticks: ticks,
              sections: sections,
              playhead: playhead,
              currentIndex: currentIndex,
              onPick: onPick,
              onHoverChanged: onHoverChanged,
            ),
          ),
          const SizedBox(width: 5),
          SizedBox(
            height: 30,
            child: Center(child: Text(_clock(end), style: labelStyle)),
          ),
          const SizedBox(width: 3),
          SizedBox(
            height: 30,
            child: Center(child: _TimelinePopupButton(timeline: this)),
          ),
        ],
      ),
    );
  }
}

/// Little arrow at the end of the scrubber: opens the whole timeline,
/// bigger, in a pop-up window above it. Click outside or Esc to close.
class _TimelinePopupButton extends StatefulWidget {
  const _TimelinePopupButton({required this.timeline});

  final _GameTimeline timeline;

  @override
  State<_TimelinePopupButton> createState() => _TimelinePopupButtonState();
}

class _TimelinePopupButtonState extends State<_TimelinePopupButton> {
  final _portal = OverlayPortalController();
  final Object _tapGroup = Object();
  bool _hover = false;

  bool get _open => _portal.isShowing;

  void _show() {
    _portal.show();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _close() {
    if (!_portal.isShowing) return;
    _portal.hide();
    HardwareKeyboard.instance.removeHandler(_onKey);
  }

  void _toggle() => setState(() => _open ? _close() : _show());

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      setState(_close);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  Widget _popup(BuildContext overlayContext) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return const SizedBox.shrink();
    final window = MediaQuery.sizeOf(overlayContext);
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    // Drop down from just under the scrubber, over the thumbnails, so the
    // photo stays in view; flip above it when there's no room below.
    const panelHeight = 150.0;
    final below = centre.dy + 17 + 6;
    final fitsBelow = below + panelHeight <= window.height - 8;
    return Positioned(
      left: 16,
      right: 16,
      top: fitsBelow ? below : null,
      bottom: fitsBelow ? null : window.height - (centre.dy - 29) + 8,
      child: TapRegion(
        groupId: _tapGroup,
        onTapOutside: (_) => setState(_close),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, -8 * (1 - t)),
              child: child,
            ),
          ),
          child: _TimelinePanel(
            timeline: widget.timeline,
            onClose: () => setState(_close),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.timeline.tokens;
    final open = _open;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _popup,
      child: TapRegion(
        groupId: _tapGroup,
        child: Tooltip(
          message: open ? 'Close timeline' : 'Open the whole timeline bigger',
          waitDuration: const Duration(milliseconds: 400),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              onTap: _toggle,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _hover || open
                      ? const Color(0xFF262A30)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: PhosphorIcon(
                    PhosphorIconsBold.caretUp,
                    size: 11,
                    color: _hover || open ? t.text : t.textTertiary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The pop-up: the whole game timeline across the window, big.
class _TimelinePanel extends StatelessWidget {
  const _TimelinePanel({required this.timeline, required this.onClose});

  final _GameTimeline timeline;
  final VoidCallback onClose;

  static String _clockLong(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final t = timeline.tokens;
    final clockStyle = t.monoMetaStyle.copyWith(
      fontSize: 11,
      color: t.textSecondary,
      fontWeight: FfTokens.weightRegular,
    );
    const trackHeight = 96.0;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(
              color: Color(0xB3000000),
              blurRadius: 40,
              offset: Offset(0, 16),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: _panelBody(t, clockStyle, trackHeight),
          ),
        ),
      ),
    );
  }

  Widget _panelBody(FfTokens t, TextStyle clockStyle, double trackHeight) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
      decoration: BoxDecoration(
        color: const Color(0xE6121519),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Timeline',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: t.text,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${timeline.ticks.length} photos  ·  '
                  '${_clockLong(timeline.start)} – '
                  '${_clockLong(timeline.end)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11.5,
                    color: t.textTertiary,
                  ),
                ),
              ),
              _TimelineCloseButton(tokens: t, onTap: onClose),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                height: 60,
                child: Center(
                  child: Text(
                    _GameTimeline._clock(timeline.start),
                    style: clockStyle,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: trackHeight,
                  child: _GameTimelineTrack(
                    tokens: t,
                    zoom: 1,
                    height: trackHeight,
                    ticks: timeline.ticks,
                    sections: timeline.sections,
                    playhead: timeline.playhead,
                    currentIndex: timeline.currentIndex,
                    onPick: timeline.onPick,
                    onHoverChanged: timeline.onHoverChanged,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 60,
                child: Center(
                  child: Text(
                    _GameTimeline._clock(timeline.end),
                    style: clockStyle,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// × in the top-right corner of the pop-up timeline.
class _TimelineCloseButton extends StatefulWidget {
  const _TimelineCloseButton({required this.tokens, required this.onTap});

  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  State<_TimelineCloseButton> createState() => _TimelineCloseButtonState();
}

class _TimelineCloseButtonState extends State<_TimelineCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    return Tooltip(
      message: 'Close (Esc)',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? const Color(0xFF2A2F36) : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: PhosphorIcon(
              PhosphorIconsBold.x,
              size: 13,
              color: _hover ? t.text : t.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

class _GameTimelineTrack extends StatefulWidget {
  const _GameTimelineTrack({
    required this.tokens,
    required this.height,
    required this.ticks,
    required this.sections,
    required this.playhead,
    required this.onPick,
    this.onHoverChanged,
    this.zoom = 0,
    this.currentIndex,
  });

  final ValueChanged<bool>? onHoverChanged;
  final FfTokens tokens;
  final double height;

  /// Tick of the photo on screen (draws the playhead in the magnifier).
  final int? currentIndex;

  /// 0 small, 1 big (taller ticks, ticks on hover).
  final double zoom;
  final List<_TimelineTick> ticks;
  final List<({double from, double to, String label})> sections;
  final double? playhead;
  final ValueChanged<String> onPick;

  @override
  State<_GameTimelineTrack> createState() => _GameTimelineTrackState();
}

class _GameTimelineTrackState extends State<_GameTimelineTrack> {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  int? _hover;
  double _hoverX = 0;
  double _width = 1;

  /// Zoom into a burst: when the pointer reaches a tight cluster of photos,
  /// the whole bar re-maps so the burst fills most of it (the rest squeezes
  /// to the sides). Scrub past either end of the burst and it zooms back out.
  ({int from, int to, double left, double spacing})? _lens;

  /// Last zoom, kept so zooming out can animate.
  ({int from, int to, double left, double spacing})? _lastLens;

  /// Burst just zoomed out of; not re-zoomed until the pointer leaves it.
  ({int from, int to})? _suppress;

  static const double _lensPad = 10;

  /// Square grid the photos sit on; rebuilt with the width.
  _TimelineGrid _grid = _TimelineGrid.empty;

  double _lensWidth(({int from, int to, double left, double spacing}) l) =>
      (l.to - l.from) * l.spacing + _lensPad * 2;

  double _baseX(int i) => _grid.centerOf(i);

  /// Tick [i]'s position while zoomed into [l].
  double _zoomX(int i, ({int from, int to, double left, double spacing}) l) {
    if (i >= l.from && i <= l.to) {
      return l.left + _lensPad + (i - l.from) * l.spacing;
    }
    return _zoomBase(_baseX(i), l);
  }

  /// A base position (px) mapped through the zoom; outside the burst the
  /// bar squeezes into the room either side.
  double _zoomBase(
    double bx,
    ({int from, int to, double left, double spacing}) l,
  ) {
    final bFrom = _baseX(l.from);
    final bTo = _baseX(l.to);
    final first = l.left + _lensPad;
    final last = first + (l.to - l.from) * l.spacing;
    if (bx < bFrom) {
      final room = l.left - 3 < 0 ? 0.0 : l.left - 3;
      return bFrom <= 0 ? 0 : bx / bFrom * room;
    }
    if (bx > bTo) {
      final right = l.left + _lensWidth(l) + 3;
      final span = _width - bTo;
      final room = _width - right < 0 ? 0.0 : _width - right;
      return span <= 0 ? _width : right + (bx - bTo) / span * room;
    }
    if (bTo - bFrom <= 0) return first;
    return first + (bx - bFrom) / (bTo - bFrom) * (last - first);
  }

  /// Where tick [i] is (zoomed when a burst is open).
  double _xOf(int i) {
    final l = _lens;
    return l == null ? _baseX(i) : _zoomX(i, l);
  }

  ({int from, int to, double left, double spacing})? _lensAround(
    int i,
    double dx,
  ) {
    final ticks = widget.ticks;
    final big = widget.zoom > 0.5;
    final tight = big ? 9.0 : 6.0;
    var a = i;
    var b = i;
    while (a > 0 && (ticks[a].x - ticks[a - 1].x) * _width < tight) {
      a--;
    }
    while (b < ticks.length - 1 &&
        (ticks[b + 1].x - ticks[b].x) * _width < tight) {
      b++;
    }
    if (b == a) return null;
    final n = b - a;
    final fit = (_width * 0.78 - _lensPad * 2) / n;
    final want = big ? 46.0 : 24.0;
    final spacing = want < fit ? want : fit;
    final natural = (ticks[b].x - ticks[a].x) * _width / n;
    if (spacing <= natural * 1.6) return null;
    final w = n * spacing + _lensPad * 2;
    // Keep the photo under the pointer under the pointer as it zooms.
    final maxLeft = _width - w < 0 ? 0.0 : _width - w;
    final left = (dx - _lensPad - (i - a) * spacing).clamp(0.0, maxLeft);
    return (from: a, to: b, left: left, spacing: spacing);
  }

  /// Tick under [dx], reading the zoom when one is open.
  int _indexAt(double dx) {
    final l = _lens;
    if (l == null) return _nearest(dx);
    final first = l.left + _lensPad;
    final k = ((dx - first) / l.spacing).round();
    if (k >= 0 && k <= l.to - l.from) return l.from + k;
    // Outside the burst: nearest squeezed tick.
    var best = 0;
    var bestD = double.infinity;
    for (var j = 0; j < widget.ticks.length; j++) {
      final d = (_zoomX(j, l) - dx).abs();
      if (d < bestD) {
        bestD = d;
        best = j;
      }
    }
    return best;
  }

  @override
  void dispose() {
    // Gone mid-hover: lift the grid blur the preview put on.
    if (_portal.isShowing) widget.onHoverChanged?.call(false);
    super.dispose();
  }

  /// Photo nearest [dx] on the square grid. Photos sharing a square are
  /// told apart by where the pointer sits inside their run.
  int _nearest(double dx) {
    final ticks = widget.ticks;
    var best = 0;
    var bestD = double.infinity;
    var bestTie = double.infinity;
    for (var i = 0; i < ticks.length; i++) {
      final d = (_baseX(i) - dx).abs();
      if (d > bestD + 0.01) continue;
      final tie = (_grid.trueX(i) - dx).abs();
      if (d < bestD - 0.01 || tie < bestTie) {
        best = i;
        bestD = d;
        bestTie = tie;
      }
    }
    return best;
  }

  void _hoverAt(Offset local) {
    if (widget.ticks.isEmpty) return;
    final dx = local.dx;
    // Only the big pop-up timeline zooms into bursts; the small bar stays
    // on its grid.
    final lensAllowed = widget.zoom >= 0.5;
    final open = _lens;
    if (open != null) {
      final first = open.left + _lensPad;
      final last = first + (open.to - open.from) * open.spacing;
      // Past either end of the burst: zoom back out.
      if (dx < first - open.spacing * 0.6 || dx > last + open.spacing * 0.6) {
        setState(() {
          _suppress = (from: open.from, to: open.to);
          _lastLens = open;
          _lens = null;
        });
      }
    }
    if (_lens == null && lensAllowed) {
      final near = _nearest(dx);
      final sup = _suppress;
      if (sup != null && (near < sup.from || near > sup.to)) _suppress = null;
      if (_suppress == null) {
        final next = _lensAround(near, dx);
        if (next != null) {
          setState(() {
            _lens = next;
            _lastLens = next;
          });
        }
      }
    }
    final i = _indexAt(dx);
    if (i == _hover && (_hoverX - local.dx).abs() < 0.5) return;
    setState(() {
      _hover = i;
      _hoverX = local.dx;
    });
    if (!_portal.isShowing) {
      _portal.show();
      widget.onHoverChanged?.call(true);
    }
  }

  void _leave() {
    if (_portal.isShowing) widget.onHoverChanged?.call(false);
    if (_portal.isShowing) _portal.hide();
    if (_hover != null || _lens != null) {
      setState(() {
        _hover = null;
        _lens = null;
        _suppress = null;
      });
    }
  }

  /// Labelled period whose label sits under [local], when the pointer is
  /// in the label band above the tracks.
  _TimelineSegment? _segmentLabelAt(Offset local) {
    final g = _grid;
    final labelBottom =
        _GameTimelinePainter.midYFor(widget.height, widget.zoom) -
            g.trackHeight / 2 -
            1;
    if (local.dy > labelBottom) return null;
    for (final s in g.segments) {
      if (s.label == null) continue;
      if (local.dx >= g.segmentLeft(s) - 6 &&
          local.dx <= g.segmentRight(s) + 6) {
        return s;
      }
    }
    return null;
  }

  void _pickAt(Offset local) {
    if (widget.ticks.isEmpty) return;
    final segment = _segmentLabelAt(local);
    if (segment != null) {
      widget.onPick(widget.ticks[segment.firstTick].path);
      return;
    }
    widget.onPick(widget.ticks[_indexAt(local.dx)].path);
  }

  String? _labelFor(double x) {
    for (final s in widget.sections) {
      if (x >= s.from - 1e-9 && x <= s.to + 1e-9) return s.label;
    }
    return null;
  }

  Widget _preview(BuildContext context) {
    final i = _hover;
    if (i == null || i >= widget.ticks.length) return const SizedBox.shrink();
    final tick = widget.ticks[i];
    final t = widget.tokens;
    final h = tick.at.hour % 12 == 0 ? 12 : tick.at.hour % 12;
    final clock = '$h:${tick.at.minute.toString().padLeft(2, '0')}:'
        '${tick.at.second.toString().padLeft(2, '0')} '
        '${tick.at.hour < 12 ? 'AM' : 'PM'}';
    final label = _labelFor(tick.x);
    // The big pop-up timeline gets a much bigger preview.
    final big = widget.zoom >= 0.5;
    final cardW = big ? 440.0 : 148.0;
    final left = (_xOf(i) - cardW / 2).clamp(-40.0, _width - cardW + 40.0);
    // Positioned keeps the follower card-sized; unpositioned, the overlay
    // stretches it to the window and bottom-anchoring lands it up top.
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: Offset(left, -6),
        child: IgnorePointer(
          child: Container(
            width: cardW,
            padding: EdgeInsets.all(big ? 7 : 5),
            decoration: BoxDecoration(
              color: const Color(0xF0181B20),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0xAA000000),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: AspectRatio(
                    aspectRatio: 3 / 2,
                    child: ColoredBox(
                      color: Colors.black,
                      child: OrientedFilePreview(
                        key: ValueKey(tick.path),
                        path: tick.path,
                        fit: BoxFit.cover,
                        // Sharper source for the big card; the thumb shows
                        // while it loads.
                        cacheWidth:
                            big ? 780 : OrientedImageBytes.thumbMaxWidth,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: big ? 7 : 5),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        clock,
                        style: t.monoMetaStyle.copyWith(
                          fontSize: big ? 12.5 : 10.5,
                          color: t.text,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (label != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A2F36),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: big ? 10.5 : 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: t.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth <= 0 ? 1 : constraints.maxWidth;
        _grid = _TimelineGrid.build(
          ticks: widget.ticks,
          sections: widget.sections,
          width: _width,
          zoom: widget.zoom,
        );
        return CompositedTransformTarget(
          link: _link,
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: _preview,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onHover: (e) => _hoverAt(e.localPosition),
              onExit: (_) => _leave(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Trackpad swipes scroll the big timeline; mouse drags scrub.
                supportedDevices: const {
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.invertedStylus,
                },
                onTapDown: (d) => _pickAt(d.localPosition),
                // Clear the preview and blur so the grid shows the photo
                // selected; moving the mouse brings the preview back.
                onTapUp: (_) => _leave(),
                onHorizontalDragStart: (d) => _hoverAt(d.localPosition),
                onHorizontalDragUpdate: (d) {
                  _hoverAt(d.localPosition);
                  final i = _hover;
                  if (i != null) widget.onPick(widget.ticks[i].path);
                },
                onHorizontalDragEnd: (_) => _leave(),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: _lens != null ? 1.0 : 0.0),
                  // Zoom in springs open with a little overshoot; zoom out
                  // eases back down.
                  duration: Duration(milliseconds: _lens != null ? 420 : 300),
                  curve: _lens != null
                      ? Curves.easeOutBack
                      : Curves.easeInOutCubic,
                  builder: (context, t, _) {
                    final l = _lens ?? _lastLens;
                    final on = l != null && t > 0.001;
                    double lerp(double a, double b) => a + (b - a) * t;
                    return CustomPaint(
                      size: Size(_width, widget.height),
                      painter: _GameTimelinePainter(
                        grid: _grid,
                        hover: _hover,
                        zoom: widget.zoom,
                        xs: [
                          for (var i = 0; i < widget.ticks.length; i++)
                            on ? lerp(_baseX(i), _zoomX(i, l)) : _baseX(i),
                        ],
                        mapX: on ? (x) => lerp(x, _zoomBase(x, l)) : null,
                        current: widget.currentIndex,
                        conflicts: [
                          for (var i = 0; i < widget.ticks.length; i++)
                            if (widget.ticks[i].conflict) i,
                        ],
                        labelColor: widget.tokens.textTertiary,
                        activeLabelColor: widget.tokens.text,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One run of photos on the timeline: a game period when captions carry
/// timing, otherwise a stretch of shooting between long breaks.
typedef _TimelineSegment = ({
  int firstCell,
  int lastCell,
  int firstTick,
  int lastTick,
  String? label,
});

/// Where every photo sits on the timeline: a strict grid of equal squares,
/// each on a whole pixel, inside period tracks a whole number of cells
/// wide. Photos close enough to share a square share it.
class _TimelineGrid {
  const _TimelineGrid({
    required this.left,
    required this.pitch,
    required this.square,
    required this.cells,
    required this.truth,
    required this.segments,
    this.wave = false,
  });

  static const empty = _TimelineGrid(
    left: 0,
    pitch: 6,
    square: 4,
    cells: [],
    truth: [],
    segments: [],
  );

  /// Gap between periods, in cells.
  static const int _gapCells = 4;

  final double left;
  final double pitch;
  final double square;

  /// Grid cell of each photo.
  final List<int> cells;

  /// Each photo's unsnapped position (px), to tell apart photos that share
  /// a square.
  final List<double> truth;
  final List<_TimelineSegment> segments;

  /// The small bar draws a waveform of where photos are, on a fine grid of
  /// thin bars; the opened timeline draws a square per photo.
  final bool wave;

  double get trackHeight => wave ? (pitch >= 4 ? 36 : 18) : square + 8;
  double get _pad => wave ? 3 : 4;

  double cellLeft(int cell) => left + cell * pitch;
  double centerOf(int i) => cellLeft(cells[i]) + square / 2;
  double trueX(int i) => truth[i];
  double segmentLeft(_TimelineSegment s) => cellLeft(s.firstCell) - _pad;
  double segmentRight(_TimelineSegment s) =>
      cellLeft(s.lastCell) + square + _pad;

  static _TimelineGrid build({
    required List<_TimelineTick> ticks,
    required List<({double from, double to, String label})> sections,
    required double width,
    required double zoom,
  }) {
    // Both bars draw the waveform; the opened timeline's is bigger.
    const wave = true;
    final big = zoom >= 0.5;
    final pitch = big ? 4.0 : 3.0;
    final square = big ? 3.0 : 2.0;
    if (ticks.isEmpty) {
      return _TimelineGrid(
        left: 0,
        pitch: pitch,
        square: square,
        cells: const [],
        truth: const [],
        segments: const [],
        wave: wave,
      );
    }

    // Split the photos into runs: by the game timing in captions when
    // there is any, otherwise at long breaks in shooting.
    final runs = <({int from, int to, String? label})>[];
    if (sections.isNotEmpty) {
      String? labelAt(double x) {
        for (final s in sections) {
          if (x >= s.from - 1e-9 && x <= s.to + 1e-9) return s.label;
        }
        return null;
      }

      var from = 0;
      String? current = labelAt(ticks.first.x);
      for (var i = 1; i < ticks.length; i++) {
        // Photos outside every section stay with the run before them.
        final l = labelAt(ticks[i].x) ?? current;
        if (l != current) {
          runs.add((from: from, to: i - 1, label: current));
          from = i;
          current = l;
        }
      }
      runs.add((from: from, to: ticks.length - 1, label: current));
    } else {
      var from = 0;
      for (var i = 1; i < ticks.length; i++) {
        if (ticks[i].at.difference(ticks[i - 1].at) > _kThumbChunkGap) {
          runs.add((from: from, to: i - 1, label: null));
          from = i;
        }
      }
      runs.add((from: from, to: ticks.length - 1, label: null));
    }

    // Cells that fit across, centred on whole pixels.
    final total = width < square ? 1 : ((width - square) / pitch).floor() + 1;
    final left = ((width - ((total - 1) * pitch + square)) / 2)
        .floorToDouble()
        .clamp(0.0, double.infinity);
    final gap = runs.length * (_gapCells + 2) <= total ? _gapCells : 0;
    final usable = total - gap * (runs.length - 1);

    // Each run gets cells in proportion to the time it covers, but never
    // less than its period name needs, so a short period (two photos in
    // the 2nd) still shows its label and the one after it.
    final labelPx = zoom >= 0.5 ? 8.5 : 7.0;
    final mins = [
      for (final r in runs)
        r.label == null || r.label!.isEmpty
            ? 1
            : ((r.label!.length * labelPx + 8) / pitch).ceil(),
    ];
    if (mins.fold<int>(0, (a, b) => a + b) > usable) {
      for (var j = 0; j < mins.length; j++) {
        mins[j] = 1;
      }
    }
    // Photos are spaced by clock time (minutes) inside each period, so a
    // burst bunches up into a swell and a lull runs flat.
    final start = ticks.first.at;
    double pos(int i) => ticks[i].at.difference(start).inMilliseconds / 60000;
    final weights = [
      for (final r in runs) (pos(r.to) - pos(r.from)) + 0.5,
    ];
    final sum = weights.fold<double>(0, (a, b) => a + b);
    final widths = [
      for (var j = 0; j < runs.length; j++)
        math.max(mins[j], (usable * weights[j] / sum).floor()),
    ];
    var spare = usable - widths.fold<int>(0, (a, b) => a + b);
    // Hand leftover cells out (or take extras back) from the widest runs.
    while (spare != 0) {
      var widest = -1;
      for (var j = 0; j < widths.length; j++) {
        if (spare < 0 && widths[j] <= mins[j]) continue;
        if (widest < 0 || widths[j] > widths[widest]) widest = j;
      }
      if (widest < 0) break;
      widths[widest] += spare > 0 ? 1 : -1;
      spare += spare > 0 ? -1 : 1;
    }

    final cells = List<int>.filled(ticks.length, 0);
    final truth = List<double>.filled(ticks.length, 0);
    final segments = <_TimelineSegment>[];
    var c0 = 0;
    for (var j = 0; j < runs.length; j++) {
      final r = runs[j];
      final n = widths[j];
      final xa = pos(r.from);
      final xb = pos(r.to);
      for (var i = r.from; i <= r.to; i++) {
        final f = xb - xa <= 0 ? 0.5 : (pos(i) - xa) / (xb - xa);
        cells[i] = c0 + ((n - 1) * f).round();
        truth[i] = left + (c0 + (n - 1) * f) * pitch + square / 2;
      }
      segments.add((
        firstCell: c0,
        lastCell: c0 + n - 1,
        firstTick: r.from,
        lastTick: r.to,
        label: r.label == '' ? null : r.label,
      ));
      c0 += n + gap;
    }
    return _TimelineGrid(
      left: left,
      pitch: pitch,
      square: square,
      cells: cells,
      truth: truth,
      segments: segments,
      wave: wave,
    );
  }
}

/// Paints the timeline: a dark track per period, one equal square per
/// photo on a strict grid, a white block on the photo you're on, and an
/// outline on the one under the pointer.
class _GameTimelinePainter extends CustomPainter {
  _GameTimelinePainter({
    required this.grid,
    required this.hover,
    required this.labelColor,
    required this.activeLabelColor,
    this.zoom = 0,
    this.xs,
    this.mapX,
    this.current,
    this.conflicts = const [],
  });

  final _TimelineGrid grid;

  /// Photos whose caption timing is out of game order, drawn in amber.
  final List<int> conflicts;
  static const conflictColor = Color(0xFFFFB020);
  final double zoom;

  /// Photo centres (px), moved while the big timeline zooms into a burst.
  final List<double>? xs;

  /// Maps a grid position through that zoom.
  final double Function(double x)? mapX;
  final int? current;
  final int? hover;
  final Color labelColor;
  final Color activeLabelColor;

  static const _track = Color(0xFF22262C);
  static const _square = Color(0xFFA3A8B0);

  /// Track centre line; labels use the room above it.
  static double midYFor(double height, double zoom) =>
      (height - 17 - 15 * zoom).roundToDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final g = grid;
    if (g.cells.isEmpty) return;
    final midY = midYFor(size.height, zoom);
    final sq = g.square;
    final top = midY - sq / 2;
    double map(double x) => mapX?.call(x) ?? x;
    double xOf(int i) => xs?[i] ?? g.centerOf(i);

    final cur = current;
    var labelRight = double.negativeInfinity;
    for (final s in g.segments) {
      final x0 = map(g.segmentLeft(s));
      final x1 = map(g.segmentRight(s));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
              x0, midY - g.trackHeight / 2, x1, midY + g.trackHeight / 2),
          Radius.circular(3 + zoom),
        ),
        Paint()..color = _track,
      );
      final label = s.label;
      if (label == null) continue;
      final active = cur != null && cur >= s.firstTick && cur <= s.lastTick;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 9.5 + 1.5 * zoom,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: 0.6,
            color: active ? activeLabelColor : labelColor,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final lx = x0.clamp(0.0, size.width - tp.width);
      // Skip labels that would run into the one before.
      if (lx >= labelRight + 6) {
        tp.paint(
          canvas,
          Offset(lx, midY - g.trackHeight / 2 - 3 - tp.height),
        );
        labelRight = lx + tp.width;
      }
    }

    if (g.wave) {
      _paintWave(canvas, g, midY, cur, map, xOf);
      return;
    }

    // One square per occupied cell; photos sharing a cell share a square.
    final fill = Paint()..color = _square;
    final drawn = <int>{};
    for (var i = 0; i < g.cells.length; i++) {
      final x = xOf(i);
      final key = (x * 2).round();
      if (!drawn.add(key)) continue;
      canvas.drawRect(
        Rect.fromLTWH((x - sq / 2).roundToDouble(), top, sq, sq),
        fill,
      );
    }

    // Out-of-order timing: amber, a little taller, over its cell mates.
    final warn = Paint()..color = conflictColor;
    for (final i in conflicts) {
      if (i >= g.cells.length) continue;
      final x = xOf(i);
      canvas.drawRect(
        Rect.fromLTWH((x - sq / 2).roundToDouble(), top - 2, sq, sq + 4),
        warn,
      );
    }

    final hv = hover;
    if (hv != null &&
        hv < g.cells.length &&
        (cur == null || (xOf(hv) - xOf(cur)).abs() > 0.5)) {
      final x = (xOf(hv) - sq / 2).roundToDouble();
      canvas.drawRect(
        Rect.fromLTWH(x - 1.5, top - 1.5, sq + 3, sq + 3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white,
      );
    }

    if (cur != null && cur < g.cells.length) {
      final x = (xOf(cur) - sq / 2).roundToDouble();
      final block = Rect.fromLTWH(x - 3, midY - sq / 2 - 5, sq + 6, sq + 10);
      // A dark rim lifts the block off its neighbours.
      canvas.drawRRect(
        RRect.fromRectAndRadius(block.inflate(2), const Radius.circular(4)),
        Paint()..color = const Color(0xFF14161A),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(block, const Radius.circular(2.5)),
        Paint()..color = Colors.white,
      );
    }
  }

  /// The small bar: a waveform along each period's track, taller where
  /// more photos were shot, flat where none were.
  void _paintWave(
    Canvas canvas,
    _TimelineGrid g,
    double midY,
    int? cur,
    double Function(double x) map,
    double Function(int i) xOf,
  ) {
    final amp = g.trackHeight / 2 - 3;
    final conflictCells = <int>{
      for (final i in conflicts)
        if (i < g.cells.length) g.cells[i],
    };
    // Photos per bar, softened so a lone frame reads as a small swell.
    final counts = <int, int>{};
    for (final c in g.cells) {
      counts[c] = (counts[c] ?? 0) + 1;
    }
    const radius = 5;
    const sigma = 1.8;
    final kernel = [
      for (var d = -radius; d <= radius; d++)
        math.exp(-(d * d) / (2 * sigma * sigma)),
    ];
    final level = <int, double>{};
    var peak = 0.0;
    for (final s in g.segments) {
      for (var c = s.firstCell; c <= s.lastCell; c++) {
        var v = 0.0;
        for (var d = -radius; d <= radius; d++) {
          final n = c + d;
          if (n < s.firstCell || n > s.lastCell) continue;
          v += (counts[n] ?? 0) * kernel[d + radius];
        }
        level[c] = v;
        if (v > peak) peak = v;
      }
    }
    if (peak <= 0) peak = 1;

    final bar = Paint()..color = _square;
    final quiet = Paint()..color = const Color(0xFF4A505A);
    final warn = Paint()..color = conflictColor;
    final hoverCell =
        hover != null && hover! < g.cells.length ? g.cells[hover!] : null;
    final hoverPaint = Paint()..color = Colors.white;
    for (final s in g.segments) {
      for (var c = s.firstCell; c <= s.lastCell; c++) {
        final v = level[c] ?? 0;
        // Square root keeps small bursts visible next to big ones.
        final h = v < 0.12
            ? 1.0
            : (1 + (amp - 1) * math.pow(v / peak, 0.8)).roundToDouble();
        final x =
            (map(g.cellLeft(c) + g.square / 2) - g.square / 2).roundToDouble();
        final paint = c == hoverCell
            ? hoverPaint
            : conflictCells.contains(c)
                ? warn
                : v < 0.12
                    ? quiet
                    : bar;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(x, midY - h, x + g.square, midY + h),
            Radius.circular(g.square / 2),
          ),
          paint,
        );
      }
    }

    if (cur != null && cur < g.cells.length) {
      final w = g.square + 2;
      final x = (xOf(cur) - w / 2).roundToDouble();
      final block =
          Rect.fromLTWH(x, midY - g.trackHeight / 2 - 2, w, g.trackHeight + 4);
      canvas.drawRRect(
        RRect.fromRectAndRadius(block.inflate(1.5), const Radius.circular(3)),
        Paint()..color = const Color(0xFF14161A),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(block, const Radius.circular(2)),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(_GameTimelinePainter old) => true;
}

const double kThumbGroupHeaderHeight = 30;
const Duration _kThumbChunkGap = Duration(minutes: 8);

/// A break in shooting long enough to be an intermission, used to start
/// the next period on the timeline before its photos are captioned.
const Duration _kIntermissionGap = Duration(minutes: 15);

/// True when the caption style writes game timing (period, inning, half),
/// so groups can follow the timing in your captions.
bool captionGroupsByTiming(CaptionV2Controller controller) =>
    controller.includeTimingPhrase;

/// True when the thumbs should be split under game-timing headers: timing
/// is on and at least one captioned photo states a period. With no game
/// timing the grid stays flat (no headers).
bool captionHasGameTiming(
  CaptionV2Controller controller,
  List<String> paths,
) =>
    captionGroupsByTiming(controller) &&
    paths.any(
      (path) =>
          controller.captureByPath[path] != null &&
          controller.photoTimingTag(path) != null,
    );

String _thumbOrdinal(int n) {
  final mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return '${n}th';
  switch (n % 10) {
    case 1:
      return '${n}st';
    case 2:
      return '${n}nd';
    case 3:
      return '${n}rd';
    default:
      return '${n}th';
  }
}

/// The game timing that follows [tag] (2ND → 3RD, Q2 → Q3, 1H → 2H; a
/// hockey 3RD → OT), or '' when it can't be told.
String _nextTimingTag(CaptionV2Controller controller, String tag) {
  if (tag == '1H') return '2H';
  if (tag.startsWith('Q')) {
    final n = int.tryParse(tag.substring(1));
    return n == null || n >= 4 ? (n == 4 ? 'OT' : '') : 'Q${n + 1}';
  }
  final m = RegExp(r'^(\d+)(ST|ND|RD|TH)$').firstMatch(tag);
  if (m == null) return '';
  final n = int.parse(m.group(1)!);
  if (controller.timingUnitTitle == 'Period' && n >= 3) {
    return n == 3 ? 'OT' : '';
  }
  return _thumbOrdinal(n + 1).toUpperCase();
}

String _thumbTimingTitle(CaptionV2Controller controller, String tag) {
  switch (tag) {
    case 'PRE':
      return 'Pre-game';
    case 'POST':
      return 'Post-game';
    case 'OT':
      return 'Overtime';
    case 'ET':
      return 'Extra time';
    case '1H':
      return '1st half';
    case '2H':
      return '2nd half';
  }
  if (tag.startsWith('Q')) {
    final n = int.tryParse(tag.substring(1));
    if (n != null) return '${_thumbOrdinal(n)} quarter';
  }
  final unit = controller.timingUnitTitle.toLowerCase();
  return '${tag.toLowerCase()} ${unit == 'qtr' ? 'quarter' : unit}';
}

/// Thumbs split into sections. With game timing in the caption style,
/// sections follow the timing in your saved captions (photos without one
/// join the captioned photo shot before them). Otherwise, or before any
/// caption carries timing, photos shot close together form a section.
List<ThumbGroup> captionThumbGroups(
  CaptionV2Controller controller,
  List<String> paths, {
  bool descending = false,
}) {
  final timed = <String>[];
  final untimed = <String>[];
  for (final path in paths) {
    (controller.captureByPath[path] == null ? untimed : timed).add(path);
  }
  timed.sort(
    (a, b) =>
        controller.captureByPath[a]!.compareTo(controller.captureByPath[b]!),
  );
  untimed.sort((a, b) => p.basename(a).compareTo(p.basename(b)));

  final groups = <ThumbGroup>[];
  var byTiming = false;
  if (captionGroupsByTiming(controller) && timed.isNotEmpty) {
    final tags = CaptionV2Controller.monotoneTimingTags([
      for (final path in timed) controller.photoTimingTag(path),
    ]);
    final firstKnown = tags.firstWhere((t) => t != null, orElse: () => null);
    if (firstKnown != null) {
      byTiming = true;
      var carry = firstKnown;
      ThumbGroup? run;
      for (var i = 0; i < timed.length; i++) {
        final own = tags[i];
        if (own != null) carry = own;
        if (run == null || run.key != carry) {
          run = ThumbGroup(
              key: carry, title: _thumbTimingTitle(controller, carry));
          groups.add(run);
        }
        run.paths.add(timed[i]);
        if (own != null) run.captions++;
      }
    }
  }
  if (!byTiming) {
    ThumbGroup? run;
    DateTime? prev;
    for (final path in timed) {
      final at = controller.captureByPath[path]!;
      if (run == null || at.difference(prev!) > _kThumbChunkGap) {
        run = ThumbGroup(key: 'chunk-${groups.length}', title: '');
        groups.add(run);
      }
      run.paths.add(path);
      prev = at;
    }
    for (final g in groups) {
      final from = controller.captureByPath[g.paths.first]!;
      final to = controller.captureByPath[g.paths.last]!;
      String clock(DateTime t, {bool meridiem = true}) {
        final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
        final m = t.minute.toString().padLeft(2, '0');
        return meridiem ? '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}' : '$h:$m';
      }

      final a = clock(from);
      final b = clock(to);
      final sameHalf = (from.hour < 12) == (to.hour < 12);
      g.title =
          a == b ? a : '${sameHalf ? clock(from, meridiem: false) : a} – $b';
    }
  }
  if (untimed.isNotEmpty) {
    groups.add(
      ThumbGroup(key: 'untimed', title: 'No capture time')
        ..paths.addAll(untimed),
    );
  }
  if (descending) {
    for (final g in groups) {
      final reversed = g.paths.reversed.toList();
      g.paths
        ..clear()
        ..addAll(reversed);
    }
    return groups.reversed.toList();
  }
  return groups;
}

Widget captionThumbGroupHeader(
  ThumbGroup g, {
  required bool byTiming,
  required FfTokens tokens,
  double inset = _kThumbGridPad + 2,
  double scale = 1,
}) {
  // Bigger views scale the header up and give it more weight.
  final big = scale > 1;
  final count = g.paths.length;
  final detail = [
    '$count photo${count == 1 ? '' : 's'}',
    if (byTiming)
      g.captions == 0
          ? 'no timed captions'
          : 'from ${g.captions} caption${g.captions == 1 ? '' : 's'}',
  ].join(' · ');
  return SizedBox(
    height: kThumbGroupHeaderHeight * scale,
    child: Padding(
      padding: EdgeInsets.fromLTRB(inset, 8 * scale, 6, 4 * scale),
      child: Row(
        children: [
          Text(
            byTiming ? g.title.toUpperCase() : g.title,
            style: byTiming
                ? TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10.5 * scale,
                    fontWeight: big ? FontWeight.w800 : FontWeight.w700,
                    letterSpacing: 1.1 * scale,
                    color: big ? tokens.text : tokens.textSecondary,
                  )
                : tokens.monoMetaStyle.copyWith(
                    fontSize: 10.5 * scale,
                    fontWeight: big ? FontWeight.w700 : FontWeight.w600,
                    color: big ? tokens.text : tokens.textSecondary,
                  ),
          ),
          SizedBox(width: 8 * scale),
          Expanded(
            child: Container(
              height: big ? 1.5 : 1,
              color: Colors.white.withValues(alpha: big ? 0.16 : 0.07),
            ),
          ),
          SizedBox(width: 8 * scale),
          Tooltip(
            message: byTiming
                ? 'Grouped by the timing in your captions. Photos without a '
                    'caption join the captioned photo shot before them.'
                : 'Photos shot within 8 minutes of each other.',
            waitDuration: const Duration(milliseconds: 500),
            child: Text(
              detail,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10.5 * (big ? 1.25 : 1),
                fontWeight: big ? FontWeight.w500 : FontWeight.w400,
                color: big ? tokens.textSecondary : tokens.textTertiary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Scrubber under the grid: every photo on capture time, labelled with
/// the game timing your captions state when the caption style uses it.
Widget captionThumbTimeline({
  required CaptionV2Controller controller,
  required FfTokens tokens,
  required ValueChanged<String> onPick,
  ValueChanged<bool>? onHoverChanged,
}) {
  final shots = <({String path, DateTime at})>[];
  for (final path in controller.imagePaths) {
    final at = controller.captureByPath[path];
    if (at != null) shots.add((path: path, at: at));
  }
  if (shots.length < 2) return const SizedBox.shrink();
  shots.sort((a, b) => a.at.compareTo(b.at));
  final start = shots.first.at;
  final span = shots.last.at.difference(start).inMilliseconds;
  if (span <= 0) return const SizedBox.shrink();
  // Long stretches with no shots (intermissions, warm-up lulls) shrink to a
  // short slot so the bar spends its width where photos are.
  const fullGapMs = 60000;
  final pos = <double>[0];
  for (var i = 1; i < shots.length; i++) {
    final gap = shots[i].at.difference(shots[i - 1].at).inMilliseconds;
    final scaled = gap <= fullGapMs
        ? gap.toDouble()
        : fullGapMs + (gap - fullGapMs) * 0.02;
    pos.add(pos.last + scaled);
  }
  final total = pos.last <= 0 ? 1.0 : pos.last;
  double frac(DateTime at) {
    var lo = 0;
    var hi = shots.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (shots[mid].at.isBefore(at)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return pos[lo] / total;
  }

  final conflicts = controller.timingOrderConflicts();
  final ticks = [
    for (final s in shots)
      (
        path: s.path,
        at: s.at,
        x: frac(s.at),
        conflict: conflicts.containsKey(s.path),
        state: controller.sentImages.contains(s.path)
            ? FrameState.sent
            : controller.isFloCaptioned(s.path)
                ? FrameState.saved
                : FrameState.todo,
      ),
  ];

  final sections = <({double from, double to, String label})>[];
  if (captionGroupsByTiming(controller)) {
    final groups = captionThumbGroups(controller, controller.imagePaths);
    if (groups.any((g) => g.captions > 0)) {
      for (final g in groups) {
        if (g.key == 'untimed' || g.key.startsWith('chunk-')) continue;
        // Photos not captioned yet carry the period before them. Past the
        // last captioned photo, a long break (an intermission) starts the
        // next period, so the bar shows the whole game, not just the
        // periods captioned so far.
        var lastOwn = 0;
        for (var i = 0; i < g.paths.length; i++) {
          if (controller.photoTimingTag(g.paths[i]) != null) lastOwn = i;
        }
        var label = g.key;
        var from = 0;
        for (var i = 1; i <= g.paths.length; i++) {
          final end = i == g.paths.length;
          if (!end && i <= lastOwn) continue;
          final prevAt = controller.captureByPath[g.paths[i - 1]];
          final at = end ? null : controller.captureByPath[g.paths[i]];
          if (!end &&
              (prevAt == null ||
                  at == null ||
                  at.difference(prevAt) <= _kIntermissionGap)) {
            continue;
          }
          final a = controller.captureByPath[g.paths[from]];
          if (a != null && prevAt != null) {
            sections.add((from: frac(a), to: frac(prevAt), label: label));
          }
          from = i;
          label = _nextTimingTag(controller, label);
        }
      }
    }
  }

  final current = controller.currentPath;
  final currentAt = current == null ? null : controller.captureByPath[current];

  return _GameTimeline(
    tokens: tokens,
    start: start,
    end: shots.last.at,
    ticks: ticks,
    sections: sections,
    playhead: currentAt == null ? null : frac(currentAt).clamp(0.0, 1.0),
    currentIndex: current == null
        ? null
        : (() {
            final i = ticks.indexWhere((t) => t.path == current);
            return i < 0 ? null : i;
          })(),
    onHoverChanged: onHoverChanged,
    onPick: onPick,
  );
}

class ThumbGroup {
  ThumbGroup({required this.key, required this.title});
  final String key;
  String title;
  final List<String> paths = [];

  /// Captions in this group that carried timing (game-timing groups).
  int captions = 0;
}

/// All / Grouped switch in the thumbnail toolbar.
class _ThumbnailToolbar extends StatelessWidget {
  const _ThumbnailToolbar({
    this.split = 0,
    required this.tokens,
    required this.story,
    required this.onStoryChanged,
    required this.onSearch,
    required this.search,
    required this.sort,
    required this.scope,
    required this.visibleCount,
    required this.totalCount,
    required this.captionedCount,
    required this.sentCount,
    required this.columnCount,
    required this.maxColumns,
    required this.refreshing,
    required this.onSortChanged,
    required this.onScopeChanged,
    required this.onRefresh,
    required this.onOpenOverview,
    this.showOverviewButton = true,
    required this.onSmaller,
    required this.onLarger,
  });

  final FfTokens tokens;

  /// 0 = one toolbar row; 1 = header (switch, sort, filter);
  /// 2 = footer (grouping, search, size, overview).
  final int split;

  /// Grid | Story switch; Story swaps the sort / filter / size controls for
  /// the caption search field.
  final bool story;
  final ValueChanged<bool> onStoryChanged;
  final VoidCallback onSearch;
  final Widget search;
  final _BrowseSort sort;
  final _BrowseScope scope;
  final int visibleCount;
  final int totalCount;
  final int captionedCount;
  final int sentCount;
  final int columnCount;
  final int maxColumns;
  final bool refreshing;
  final ValueChanged<_BrowseSort> onSortChanged;
  final ValueChanged<_BrowseScope> onScopeChanged;
  final VoidCallback onRefresh;
  final VoidCallback onOpenOverview;
  final bool showOverviewButton;
  final VoidCallback? onSmaller;
  final VoidCallback? onLarger;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => _build(context, constraints.maxWidth),
    );
  }

  Widget _build(BuildContext context, double width) {
    if (split != 0) return _buildSplit(context, width);
    // Narrow panel (e.g. beside the photo in the Firebar layout): sort and
    // filter go to icons, and below ~360px the −/+ size buttons give way.
    final iconOnly = MediaQuery.sizeOf(context).width < 1100 || width < 420;
    final tight = width < 360;
    // Narrow panel: the Grid / Story switch goes to icons and the search
    // button gives way (⌘F still opens search).
    final compact = width < 470;
    final storySwitch = GridStorySwitch(
      story: story,
      tokens: tokens,
      onChanged: onStoryChanged,
      compact: compact && !story,
    );
    if (story) {
      return Container(
        padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
        child: Row(
          children: [
            storySwitch,
            const SizedBox(width: 8),
            Expanded(child: search),
            const SizedBox(width: 6),
            _ToolbarWell(
              children: [
                _ThumbnailSizeButton(
                  icon: PhosphorIconsRegular.arrowsOutSimple,
                  tooltip: 'Open Story larger',
                  tokens: tokens,
                  onTap: onOpenOverview,
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
      child: Row(
        children: [
          storySwitch,
          const SizedBox(width: 6),
          _ToolbarWell(
            children: [
              _ThumbnailSortDropdown(
                tokens: tokens,
                sort: sort,
                iconOnly: iconOnly,
                onChanged: onSortChanged,
              ),
              const _WellDivider(),
              _ThumbnailScopeDropdown(
                tokens: tokens,
                scope: scope,
                totalCount: totalCount,
                captionedCount: captionedCount,
                sentCount: sentCount,
                iconOnly: iconOnly,
                onChanged: onScopeChanged,
              ),
            ],
          ),
          const Spacer(),
          _ToolbarWell(
            children: [
              if (!compact)
                _ThumbnailSizeButton(
                  icon: kStorySearchIcon,
                  tooltip: 'Search captions (⌘F)',
                  tokens: tokens,
                  onTap: onSearch,
                ),
              if (!tight) ...[
                _ThumbnailSizeButton(
                  icon: PhosphorIconsRegular.minus,
                  tooltip: 'Smaller',
                  tokens: tokens,
                  onTap: onSmaller,
                ),
                _ThumbnailSizeButton(
                  icon: PhosphorIconsRegular.plus,
                  tooltip: 'Larger',
                  tokens: tokens,
                  onTap: onLarger,
                ),
              ],
              _ThumbnailSizeButton(
                icon: PhosphorIconsRegular.arrowsOutSimple,
                tooltip: 'Open larger thumbnails',
                tokens: tokens,
                onTap: onOpenOverview,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

extension on _ThumbnailToolbar {
  /// Header / footer bars sized like the photo's (≈44 / 50px), so the two
  /// panels line up side by side in the Firebar layout.
  Widget _buildSplit(BuildContext context, double width) {
    final header = split == 1;
    final iconOnly = width < 300;
    final storySwitch = GridStorySwitch(
      story: story,
      tokens: tokens,
      onChanged: onStoryChanged,
      compact: width < 340 && !story,
    );
    Widget scopeDropdown() => _ThumbnailScopeDropdown(
          tokens: tokens,
          scope: scope,
          totalCount: totalCount,
          captionedCount: captionedCount,
          sentCount: sentCount,
          iconOnly: iconOnly,
          onChanged: onScopeChanged,
        );
    Widget overview() => _ThumbnailSizeButton(
          icon: PhosphorIconsRegular.arrowsOutSimple,
          tooltip: 'Open larger thumbnails',
          tokens: tokens,
          onTap: onOpenOverview,
        );
    final List<Widget> children;
    if (header) {
      // Story keeps shooting order (its time headings follow it), so only
      // the filter applies there.
      children = story
          ? [
              storySwitch,
              const Spacer(),
              _ToolbarWell(children: [scopeDropdown()]),
            ]
          : [
              storySwitch,
              const Spacer(),
              _ToolbarWell(
                children: [
                  _ThumbnailSortDropdown(
                    tokens: tokens,
                    sort: sort,
                    iconOnly: iconOnly,
                    onChanged: onSortChanged,
                  ),
                  const _WellDivider(),
                  scopeDropdown(),
                ],
              ),
            ];
    } else {
      children = story
          ? [
              Expanded(child: search),
              if (showOverviewButton) ...[
                const SizedBox(width: 8),
                _ToolbarWell(children: [overview()]),
              ],
            ]
          : [
              Expanded(child: search),
              const SizedBox(width: 8),
              _ToolbarWell(
                children: [
                  _ThumbnailSizeButton(
                    icon: PhosphorIconsRegular.minus,
                    tooltip: 'Smaller',
                    tokens: tokens,
                    onTap: onSmaller,
                  ),
                  _ThumbnailSizeButton(
                    icon: PhosphorIconsRegular.plus,
                    tooltip: 'Larger',
                    tokens: tokens,
                    onTap: onLarger,
                  ),
                  if (showOverviewButton) ...[
                    const _WellDivider(),
                    overview(),
                  ],
                ],
              ),
            ];
    }
    const side = BorderSide(color: FfTokens.glassLine);
    return Container(
      height: header ? 44 : 50,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: FfTokens.glassBar,
        border: header ? Border(bottom: side) : Border(top: side),
      ),
      child: Row(children: children),
    );
  }
}

/// Dark recessed well grouping small icon buttons (matches the
/// All / Grouped switch).
class _ToolbarWell extends StatelessWidget {
  const _ToolbarWell({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF0C0E11),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// Hairline between button groups inside a [_ToolbarWell].
class _WellDivider extends StatelessWidget {
  const _WellDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        color: Colors.white.withValues(alpha: 0.09),
      );
}

/// Dropdown segment that sits in a [_ToolbarWell] (sort, filter): ghost
/// until hovered, accent-tinted when [active] (a filter narrowing the grid).
class _WellDropSegment extends StatefulWidget {
  const _WellDropSegment({
    required this.tokens,
    required this.icon,
    required this.onTap,
    this.label,
    this.count,
    this.active = false,
  });

  final FfTokens tokens;
  final IconData icon;
  final VoidCallback onTap;
  final String? label;
  final String? count;
  final bool active;

  @override
  State<_WellDropSegment> createState() => _WellDropSegmentState();
}

class _WellDropSegmentState extends State<_WellDropSegment> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final active = widget.active;
    final fg = active || _hover ? t.text : t.textSecondary;
    final accentish = active ? t.accent : null;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 20,
          padding: const EdgeInsets.fromLTRB(7, 0, 6, 0),
          decoration: BoxDecoration(
            color: active
                ? t.accent.withValues(alpha: _hover ? 0.24 : 0.16)
                : (_hover ? const Color(0xFF262A30) : Colors.transparent),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(widget.icon, size: 13, color: accentish ?? fg),
              if (widget.label != null) ...[
                const SizedBox(width: 6),
                Text(
                  widget.label!,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    color: fg,
                  ),
                ),
              ],
              if (widget.count != null) ...[
                const SizedBox(width: 5),
                Text(
                  widget.count!,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    height: 1.1,
                    color: accentish ?? t.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const SizedBox(width: 5),
              PhosphorIcon(
                PhosphorIconsBold.caretDown,
                size: 8,
                color: accentish ?? t.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Recessed well for browse controls, shared with other layouts.
class BrowseWell extends StatelessWidget {
  const BrowseWell({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => _ToolbarWell(children: children);
}

/// Hairline between controls in a [BrowseWell].
class BrowseWellDivider extends StatelessWidget {
  const BrowseWellDivider({super.key});

  @override
  Widget build(BuildContext context) => const _WellDivider();
}

/// Sort / filter dropdown in the thumbnail-panel style, for any layout:
/// icon, short label, optional count, caret; opens a menu of [options].
class BrowseDropdown<T> extends StatelessWidget {
  const BrowseDropdown({
    super.key,
    required this.value,
    required this.options,
    required this.icon,
    required this.label,
    required this.onChanged,
    this.menuLabel,
    this.count,
    this.active = false,
    this.menuWidth = 210,
  });

  final T value;
  final List<T> options;
  final IconData icon;

  /// Short label shown on the control.
  final String Function(T) label;

  /// Longer label in the menu (defaults to [label]).
  final String Function(T)? menuLabel;

  /// Count beside the label and beside each menu row.
  final int Function(T)? count;
  final bool active;
  final double menuWidth;
  final ValueChanged<T> onChanged;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final named = menuLabel ?? label;
    final counted = count;
    final picked = await showFfMenu<T>(
      context: context,
      anchorGlobal: origin & box.size,
      width: menuWidth,
      choices: [
        for (final option in options)
          FfMenuChoice<T>(
            value: option,
            selected: option == value,
            child: Text(named(option)),
            trailingBuilder: counted == null
                ? null
                : (context, close) => Text(
                      '${counted(option)}',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: option == value
                            ? FfTokens.sessionTx
                            : FfTokens.sessionT3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
          ),
      ],
    );
    final picked0 = picked?.value;
    if (picked0 == null) return;
    onChanged(picked0 as T);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return _WellDropSegment(
      tokens: t,
      icon: icon,
      label: label(value),
      count: count == null ? null : '${count!(value)}',
      active: active,
      onTap: () => _open(context),
    );
  }
}

class _ThumbnailSortDropdown extends StatelessWidget {
  const _ThumbnailSortDropdown({
    required this.tokens,
    required this.sort,
    required this.onChanged,
    this.iconOnly = false,
  });

  final FfTokens tokens;
  final _BrowseSort sort;
  final ValueChanged<_BrowseSort> onChanged;
  final bool iconOnly;

  String _label(_BrowseSort value) {
    switch (value) {
      case _BrowseSort.captureAscending:
        return 'Earliest';
      case _BrowseSort.captureDescending:
        return 'Latest';
      case _BrowseSort.filenameAscending:
        return 'A–Z';
      case _BrowseSort.filenameDescending:
        return 'Z–A';
    }
  }

  String _menuLabel(_BrowseSort value) {
    switch (value) {
      case _BrowseSort.captureAscending:
        return 'Earliest first';
      case _BrowseSort.captureDescending:
        return 'Latest first';
      case _BrowseSort.filenameAscending:
        return 'Filename · A–Z';
      case _BrowseSort.filenameDescending:
        return 'Filename · Z–A';
    }
  }

  Future<void> _openMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final picked = await showFfMenu<_BrowseSort>(
      context: context,
      anchorGlobal: origin & box.size,
      width: 200,
      choices: [
        for (final value in _BrowseSort.values)
          FfMenuChoice<_BrowseSort>(
            value: value,
            selected: value == sort,
            child: Text(_menuLabel(value)),
          ),
      ],
    );
    final value = picked?.value;
    if (value == null) return;
    onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    return _WellDropSegment(
      tokens: tokens,
      label: iconOnly ? null : _label(sort),
      icon: switch (sort) {
        _BrowseSort.captureAscending => PhosphorIconsRegular.sortAscending,
        _BrowseSort.captureDescending => PhosphorIconsRegular.sortDescending,
        _ => PhosphorIconsRegular.textAa,
      },
      onTap: () => _openMenu(context),
    );
  }
}

class _ThumbnailScopeDropdown extends StatefulWidget {
  const _ThumbnailScopeDropdown({
    required this.tokens,
    required this.scope,
    required this.totalCount,
    required this.captionedCount,
    required this.sentCount,
    required this.onChanged,
    this.iconOnly = false,
  });

  final FfTokens tokens;
  final _BrowseScope scope;
  final int totalCount;
  final int captionedCount;
  final int sentCount;
  final ValueChanged<_BrowseScope> onChanged;
  final bool iconOnly;

  @override
  State<_ThumbnailScopeDropdown> createState() =>
      _ThumbnailScopeDropdownState();
}

class _ThumbnailScopeDropdownState extends State<_ThumbnailScopeDropdown> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'Thumbnail scope');

  String _label(_BrowseScope scope) {
    switch (scope) {
      case _BrowseScope.all:
        return 'All';
      case _BrowseScope.toCaption:
        return 'Needs caption';
      case _BrowseScope.captioned:
        return 'Captioned';
      case _BrowseScope.toFtp:
        return 'Needs FTP';
      case _BrowseScope.ftp:
        return "FTP'd";
    }
  }

  int _count(_BrowseScope scope) {
    switch (scope) {
      case _BrowseScope.all:
        return widget.totalCount;
      case _BrowseScope.toCaption:
        return widget.totalCount - widget.captionedCount;
      case _BrowseScope.captioned:
        return widget.captionedCount;
      case _BrowseScope.toFtp:
        return widget.totalCount - widget.sentCount;
      case _BrowseScope.ftp:
        return widget.sentCount;
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    const scopes = _BrowseScope.values;
    final current = scopes.indexOf(widget.scope);
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      widget.onChanged(scopes[(current - 1 + scopes.length) % scopes.length]);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      widget.onChanged(scopes[(current + 1) % scopes.length]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _openMenu() async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final picked = await showFfMenu<_BrowseScope>(
      context: context,
      anchorGlobal: origin & box.size,
      width: 220,
      choices: [
        for (final scope in _BrowseScope.values)
          FfMenuChoice<_BrowseScope>(
            value: scope,
            selected: scope == widget.scope,
            child: Text(_label(scope)),
            trailingBuilder: (context, close) => Text(
              '${_count(scope)}',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: scope == widget.scope
                    ? FfTokens.sessionTx
                    : FfTokens.sessionT3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
    final value = picked?.value;
    if (value == null) return;
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKey,
      child: _WellDropSegment(
        tokens: tokens,
        icon: PhosphorIconsRegular.funnelSimple,
        count: '${_count(widget.scope)}',
        active: widget.scope != _BrowseScope.all,
        label: widget.iconOnly ? null : _label(widget.scope),
        onTap: () {
          _focusNode.requestFocus();
          _openMenu();
        },
      ),
    );
  }
}

class _ThumbnailScopeControl extends StatefulWidget {
  const _ThumbnailScopeControl({
    required this.tokens,
    required this.scope,
    required this.totalCount,
    required this.captionedCount,
    required this.sentCount,
    required this.onChanged,
  });

  final FfTokens tokens;
  final _BrowseScope scope;
  final int totalCount;
  final int captionedCount;
  final int sentCount;
  final ValueChanged<_BrowseScope> onChanged;

  @override
  State<_ThumbnailScopeControl> createState() => _ThumbnailScopeControlState();
}

class _ThumbnailScopeControlState extends State<_ThumbnailScopeControl> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'Thumbnail scope');
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    const scopes = _BrowseScope.values;
    final current = scopes.indexOf(widget.scope);
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      widget.onChanged(scopes[(current - 1 + scopes.length) % scopes.length]);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      widget.onChanged(scopes[(current + 1) % scopes.length]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => _retiredScopeChrome(context);

  Widget _retiredScopeChrome(BuildContext context) {
    final tokens = widget.tokens;
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKey,
      onFocusChange: (value) => setState(() => _focused = value),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color:
                _focused ? tokens.accent : tokens.accent.withValues(alpha: 0),
            width: 2,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Container(
            padding: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              color: tokens.bg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ThumbnailScopeOption(
                  label: 'All',
                  count: '${widget.totalCount}',
                  selected: widget.scope == _BrowseScope.all,
                  tokens: tokens,
                  onTap: () {
                    _focusNode.requestFocus();
                    widget.onChanged(_BrowseScope.all);
                  },
                ),
                const SizedBox(width: 2),
                _ThumbnailScopeOption(
                  label: 'Captioned',
                  count: '${widget.captionedCount}/${widget.totalCount}',
                  selected: widget.scope == _BrowseScope.captioned,
                  tokens: tokens,
                  onTap: () {
                    _focusNode.requestFocus();
                    widget.onChanged(_BrowseScope.captioned);
                  },
                ),
                const SizedBox(width: 2),
                _ThumbnailScopeOption(
                  label: "FTP'd",
                  count: '${widget.sentCount}/${widget.totalCount}',
                  selected: widget.scope == _BrowseScope.ftp,
                  tokens: tokens,
                  onTap: () {
                    _focusNode.requestFocus();
                    widget.onChanged(_BrowseScope.ftp);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThumbnailScopeOption extends StatefulWidget {
  const _ThumbnailScopeOption({
    required this.label,
    required this.count,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final String count;
  final bool selected;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  State<_ThumbnailScopeOption> createState() => _ThumbnailScopeOptionState();
}

class _ThumbnailScopeOptionState extends State<_ThumbnailScopeOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: selected
                ? tokens.accent.withValues(alpha: 0.16)
                : tokens.text.withValues(alpha: _hovered ? 0.06 : 0),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color:
                  selected ? tokens.accent : tokens.accent.withValues(alpha: 0),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.label,
                softWrap: false,
                style: TextStyle(
                  color: selected ? tokens.accent : tokens.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                widget.count,
                softWrap: false,
                style: TextStyle(
                  color: (selected ? tokens.accent : tokens.text).withValues(
                    alpha: selected ? 0.75 : 0.5,
                  ),
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailRefreshButton extends StatelessWidget {
  const _ThumbnailRefreshButton({
    required this.tokens,
    required this.refreshing,
    required this.onTap,
  });

  final FfTokens tokens;
  final bool refreshing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Refresh photos from folder',
      child: Material(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: refreshing ? null : onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 26,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: tokens.divider),
            ),
            child: refreshing
                ? SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                    ),
                  )
                : PhosphorIcon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 15,
                    color: tokens.accent,
                  ),
          ),
        ),
      ),
    );
  }
}

class _ThumbnailOverviewButton extends StatelessWidget {
  const _ThumbnailOverviewButton({
    required this.tokens,
    required this.onTap,
  });

  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: tokens.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.magnifyingGlass,
                size: FfIcons.toolbarSize,
              ),
              const SizedBox(width: 5),
              Text(
                'Open larger thumbnails',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailZoomStepper extends StatelessWidget {
  const _ThumbnailZoomStepper({
    required this.tokens,
    required this.sizeProgress,
    required this.onSmaller,
    required this.onLarger,
  });

  final FfTokens tokens;
  final double sizeProgress;
  final VoidCallback? onSmaller;
  final VoidCallback? onLarger;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ThumbnailSizeButton(
          icon: PhosphorIconsRegular.minus,
          tooltip: 'Smaller thumbnails',
          tokens: tokens,
          onTap: onSmaller,
        ),
        SizedBox(
          width: 40,
          child: Tooltip(
            message: 'Thumbnail size',
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Container(
                  height: 3,
                  color: tokens.text.withValues(alpha: 0.14),
                  alignment: Alignment.centerLeft,
                  child: AnimatedFractionallySizedBox(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOut,
                    widthFactor: sizeProgress,
                    heightFactor: 1,
                    child: ColoredBox(color: tokens.accent),
                  ),
                ),
              ),
            ),
          ),
        ),
        _ThumbnailSizeButton(
          icon: PhosphorIconsRegular.plus,
          tooltip: 'Larger thumbnails',
          tokens: tokens,
          onTap: onLarger,
        ),
      ],
    );
  }
}

class _ThumbnailScopeFooter extends StatelessWidget {
  const _ThumbnailScopeFooter({
    required this.tokens,
    required this.scope,
    required this.visibleCount,
    required this.totalCount,
    required this.captionedCount,
    required this.sentCount,
    required this.onScopeChanged,
  });

  final FfTokens tokens;
  final _BrowseScope scope;
  final int visibleCount;
  final int totalCount;
  final int captionedCount;
  final int sentCount;
  final ValueChanged<_BrowseScope> onScopeChanged;

  @override
  Widget build(BuildContext context) {
    final hidden = totalCount - visibleCount;
    late final String text;
    switch (scope) {
      case _BrowseScope.all:
        text = 'Showing all $totalCount';
        break;
      case _BrowseScope.toCaption:
        text = 'Showing $visibleCount needing captions · $hidden hidden';
        break;
      case _BrowseScope.captioned:
        text = 'Showing $visibleCount captioned · $hidden hidden';
        break;
      case _BrowseScope.toFtp:
        text = 'Showing $visibleCount needing FTP · $hidden hidden';
        break;
      case _BrowseScope.ftp:
        text = "Showing $visibleCount FTP'd · $hidden hidden";
        break;
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      decoration: BoxDecoration(
        color: FfTokens.photoHeader,
        border: Border(top: BorderSide(color: tokens.divider)),
      ),
      child: Row(
        children: [
          Text(
            'FILTER',
            softWrap: false,
            style: FfTokens.panelLabel(color: tokens.textSecondary),
          ),
          const SizedBox(width: 4),
          _ThumbnailScopeDropdown(
            tokens: tokens,
            scope: scope,
            totalCount: totalCount,
            captionedCount: captionedCount,
            sentCount: sentCount,
            onChanged: onScopeChanged,
          ),
          const Spacer(),
          Text(
            text,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: tokens.metaStyle.copyWith(color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ThumbnailSizeButton extends StatelessWidget {
  const _ThumbnailSizeButton({
    required this.icon,
    required this.tooltip,
    required this.tokens,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _ToolbarIconButton(
        icon: icon,
        tooltip: tooltip,
        tokens: tokens,
        onTap: onTap,
      );
}

class _ToolbarIconButton extends StatefulWidget {
  const _ToolbarIconButton({
    required this.icon,
    required this.tooltip,
    required this.tokens,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  State<_ToolbarIconButton> createState() => _ToolbarIconButtonState();
}

class _ToolbarIconButtonState extends State<_ToolbarIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final enabled = widget.onTap != null;
    final hot = _hover && enabled;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 24,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: hot ? const Color(0xFF262A30) : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: PhosphorIcon(
              widget.icon,
              size: 13,
              color: !enabled
                  ? t.textTertiary.withValues(alpha: 0.4)
                  : hot
                      ? t.text
                      : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoFrameCounter extends StatelessWidget {
  const _PhotoFrameCounter({
    super.key,
    required this.index,
    required this.total,
    required this.tokens,
  });

  final int index;
  final int total;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: FfTokens.viewerChrome,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.divider),
        ),
        child: Text(
          '$index / $total',
          softWrap: false,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: tokens.textSizeMicro,
            fontWeight: FfTokens.weightMedium,
            color: tokens.text,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// IPTC gap warning parked beside the frame counter on the photo.
class _PhotoMissingFieldsChip extends StatelessWidget {
  const _PhotoMissingFieldsChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Open IPTC to fill missing caption fields',
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: FfTokens.dangerBg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: FfTokens.dangerBorder),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  PhosphorIconsRegular.warning,
                  size: 12,
                  color: FfTokens.danger,
                ),
                SizedBox(width: 5),
                Text(
                  'Missing fields',
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.danger,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact header thumbnail used on mobile to open full-screen review.
class MobileFrameThumb extends StatelessWidget {
  const MobileFrameThumb({
    super.key,
    required this.controller,
    required this.onOpen,
  });

  final CaptionV2Controller controller;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final path = controller.currentPath;
    return GestureDetector(
      onTap: onOpen,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: t.sunken,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: path == null
                ? PhosphorIcon(PhosphorIconsRegular.image,
                    color: t.textSecondary, size: 20)
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      OrientedFilePreview(
                        path: path,
                        version: controller.imageContentStamp(path),
                        fit: BoxFit.cover,
                        cacheWidth: 88,
                      ),
                      if (controller.ftpUploadingPath(path))
                        TransmitProgressOverlay(
                          progress: controller.ftpActiveProgress[path] ?? 0,
                          status: controller.transmitStatus,
                          compact: true,
                        ),
                    ],
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.currentFileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.monoMetaStyle.copyWith(color: t.text),
                ),
                Text(
                  path == null
                      ? 'Tap to open folder'
                      : '${_mobileFrameStateLabel(controller.currentFrameState)} · ${controller.currentIndex + 1}/${controller.imagePaths.length}',
                  style: t.metaStyle,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Large top photo for the mobile stack (tap opens full-screen review).
class MobileFrameBanner extends StatelessWidget {
  const MobileFrameBanner({
    super.key,
    required this.controller,
    required this.editSession,
    required this.onOpen,
    this.aspectRatio = 16 / 9,
    this.showMeta = true,
    this.height = 212,
    this.onSwipePrevious,
    this.onSwipeNext,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final VoidCallback onOpen;

  /// Wider than 16/10 keeps the banner short so caption + swipe fit.
  final double aspectRatio;
  final bool showMeta;

  /// Fixed height matching the mobile mock (null → aspect ratio).
  final double? height;
  final VoidCallback? onSwipePrevious;
  final VoidCallback? onSwipeNext;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, editSession]),
      builder: (context, _) {
        final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
        final paths = controller.imagePaths;
        final path = paths.isEmpty
            ? null
            : paths[controller.currentIndex.clamp(0, paths.length - 1)];
        final grade = editSession.adjustmentsFor(path);
        final cropping = editSession.cropping;
        final viewCrop =
            path == null || cropping ? null : editSession.cropFor(path);
        final count = paths.isEmpty
            ? ''
            : '${controller.currentIndex + 1} / ${paths.length}';
        final statusLabel = path == null ? '' : '${controller.currentFileName}';
        final frame = DecoratedBox(
          decoration: BoxDecoration(
            color: t.sunken,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: t.divider),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onTap: cropping ? null : onOpen,
                  onHorizontalDragEnd: cropping
                      ? null
                      : (details) {
                          final v = details.primaryVelocity ?? 0;
                          if (v < -200) {
                            onSwipeNext?.call();
                          } else if (v > 200) {
                            onSwipePrevious?.call();
                          }
                        },
                  child: path == null
                      ? Center(
                          child: PhosphorIcon(
                            PhosphorIconsRegular.image,
                            color: t.textSecondary,
                            size: 36,
                          ),
                        )
                      : OrientedFilePreview(
                          key: ValueKey(
                            'mobile-banner-$path-${controller.imageContentStamp(path)}',
                          ),
                          path: path,
                          version: controller.imageContentStamp(path),
                          fit: cropping ? BoxFit.contain : BoxFit.cover,
                          cacheWidth: 780,
                          adjustments: grade.isNeutral ? null : grade,
                          viewCrop: viewCrop != null && !viewCrop.isFull
                              ? viewCrop
                              : null,
                        ),
                ),
                if (cropping && path != null)
                  PhotoCropOverlay(
                    session: editSession,
                    path: path,
                    version: controller.imageContentStamp(path),
                    fit: BoxFit.contain,
                  ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: PhotoEditModeButton(
                    session: editSession,
                    controller: controller,
                  ),
                ),
                if (!showMeta && statusLabel.isNotEmpty)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: _MobilePhotoChip(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PhosphorIcon(
                            PhosphorIconsBold.check,
                            size: 12,
                            color: const Color(0xFF7FD1A3),
                          ),
                          const SizedBox(width: 5),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              statusLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!showMeta && count.isNotEmpty)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: _MobilePhotoChip(
                      child: Text(
                        count,
                        style: const TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
        if (!showMeta) {
          // Parent supplies a fixed height (mobile stack).
          return SizedBox(height: height, child: frame);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(aspectRatio: aspectRatio, child: frame),
            const SizedBox(height: 4),
            Text(
              path == null
                  ? (controller.sessionReady
                      ? 'No images in folder'
                      : 'Tap to open folder')
                  : '${controller.currentFileName} · ${_mobileFrameStateLabel(controller.currentFrameState)} · ${controller.currentIndex + 1}/${paths.length}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.metaStyle,
            ),
          ],
        );
      },
    );
  }
}

class _MobilePhotoChip extends StatelessWidget {
  const _MobilePhotoChip({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xBF0C1016),
        borderRadius: BorderRadius.circular(7),
      ),
      child: child,
    );
  }
}

String _mobileFrameStateLabel(FrameState s) {
  switch (s) {
    case FrameState.todo:
      return 'To do';
    case FrameState.saved:
      return 'Saved · not sent';
    case FrameState.sent:
      return 'Sent';
  }
}
