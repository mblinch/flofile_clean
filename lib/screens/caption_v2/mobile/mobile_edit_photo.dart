import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../photo_edit/photo_adjust_config.dart';
import '../../../photo_edit/photo_adjustments.dart';
import '../../../photo_edit/photo_crop.dart';
import '../../../photo_edit/photo_crop_overlay.dart';
import '../../../photo_edit/photo_edit_session.dart';
import '../../../utils/oriented_image_bytes.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_design.dart';
import '../../../widgets/top_toast.dart';

/// Phone photo editor — layout from `design/mobile/screens/EditPhoto.dc.html`.
class MobileEditPhoto extends StatelessWidget {
  const MobileEditPhoto({
    super.key,
    required this.controller,
    required this.session,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession session;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, session]),
      builder: (context, _) {
        final path = controller.currentPath;
        final grade = session.adjustmentsFor(path);
        final name = controller.currentFileName;

        Future<void> save() async {
          if (path == null) return;
          await session.apply(path);
          if (session.error != null) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showTopSnackBar(
                SnackBar(
                  content: Text(session.error!),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
            return;
          }
          if (session.editing) session.toggleEditing();
        }

        void cancel() {
          if (path != null && session.isDirty(path)) {
            session.reset(path);
          }
          if (session.editing) session.toggleEditing();
        }

        return ColoredBox(
          color: MobileDesign.bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MobileSafeHeader(
                height: 52,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: cancel,
                        style: TextButton.styleFrom(
                          foregroundColor: MobileDesign.text,
                          minimumSize: const Size(44, 44),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Expanded(
                        child: Text(
                          'Edit photo',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: MobileDesign.text,
                          ),
                        ),
                      ),
                      Material(
                        color: MobileDesign.selectedBg,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          onTap: path == null || session.saving ? null : save,
                          borderRadius: BorderRadius.circular(8),
                          child: const SizedBox(
                            height: 36,
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 14),
                              child: Center(
                                child: Text(
                                  'Save',
                                  style: TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: MobileDesign.selectedFg,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 260,
                child: ColoredBox(
                  color: Colors.black,
                  child: path == null
                      ? const SizedBox.shrink()
                      : _EditStage(
                          controller: controller,
                          session: session,
                          path: path,
                          grade: grade,
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Row(
                  children: [
                    _ToolButton(
                      icon: PhosphorIconsRegular.crop,
                      label: 'Crop',
                      selected: session.cropping,
                      onTap: path == null ? null : session.toggleCropping,
                    ),
                    const SizedBox(width: 6),
                    _ToolButton(
                      icon: PhosphorIconsRegular.arrowClockwise,
                      label: 'Rotate',
                      onTap: path == null
                          ? null
                          : () {
                              session.checkpoint(path);
                              session.rotateClockwise(path);
                            },
                    ),
                    const SizedBox(width: 6),
                    _ToolButton(
                      label: 'Before / after',
                      selected: session.comparing,
                      onTap: path == null
                          ? null
                          : () => session.setComparing(!session.comparing),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Row(
                  children: [
                    _ToolButton(
                      icon: PhosphorIconsRegular.arrowUUpLeft,
                      label: 'Undo',
                      onTap: path != null &&
                              session.canUndo(path) &&
                              !session.saving
                          ? () => session.undo(path)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    _ToolButton(
                      icon: PhosphorIconsRegular.arrowUUpRight,
                      label: 'Redo',
                      onTap: path != null &&
                              session.canRedo(path) &&
                              !session.saving
                          ? () => session.redo(path)
                          : null,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: path == null
                    ? const SizedBox.shrink()
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          for (final group in _groups) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.only(top: 12, bottom: 2),
                              child: Text(
                                group.$1,
                                style: const TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.08 * 11,
                                  color: MobileDesign.textSecondary,
                                ),
                              ),
                            ),
                            for (final item in group.$2)
                              _SliderRow(
                                label: item.$1,
                                value: item.$2(grade),
                                min: item.$3,
                                max: item.$4,
                                onChanged: (v) {
                                  session.beginGesture(path);
                                  session.update(
                                    path,
                                    item.$5(grade, v),
                                  );
                                },
                                onChangeEnd: session.endGesture,
                              ),
                          ],
                        ],
                      ),
              ),
              DecoratedBox(
                decoration: const BoxDecoration(
                  color: MobileDesign.barBg,
                  border: Border(
                    top: BorderSide(color: MobileDesign.divider),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: 12,
                              color: MobileDesign.textSecondary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed:
                              path == null ? null : () => session.reset(path),
                          style: TextButton.styleFrom(
                            foregroundColor: MobileDesign.link,
                            minimumSize: const Size(44, 36),
                          ),
                          child: const Text(
                            'Reset all',
                            style: TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

typedef _AdjRead = double Function(PhotoAdjustments a);
typedef _AdjWrite = PhotoAdjustments Function(PhotoAdjustments a, double v);

final _groups = <(String, List<(String, _AdjRead, double, double, _AdjWrite)>)>[
  (
    'WHITE BALANCE',
    [
      (
        'Temp',
        (a) => a.temperature,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(temperature: v),
      ),
      (
        'Tint',
        (a) => a.tint,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(tint: v),
      ),
    ],
  ),
  (
    'LIGHT',
    [
      (
        'Exposure',
        (a) => a.exposure,
        PhotoAdjustConfig.exposureStopsMin,
        PhotoAdjustConfig.exposureStopsMax,
        (a, v) => a.copyWith(exposure: v),
      ),
      (
        'Contrast',
        (a) => a.contrast,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(contrast: v),
      ),
      (
        'Highlights',
        (a) => a.highlights,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(highlights: v),
      ),
      (
        'Shadows',
        (a) => a.shadows,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(shadows: v),
      ),
      (
        'Whites',
        (a) => a.whites,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(whites: v),
      ),
      (
        'Blacks',
        (a) => a.blacks,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(blacks: v),
      ),
    ],
  ),
  (
    'COLOR',
    [
      (
        'Vibrance',
        (a) => a.vibrance,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(vibrance: v),
      ),
      (
        'Saturation',
        (a) => a.saturation,
        PhotoAdjustConfig.sliderUiMin,
        PhotoAdjustConfig.sliderUiMax,
        (a, v) => a.copyWith(saturation: v),
      ),
    ],
  ),
];

/// Photo + crop frame, composed like the desktop edit stage: straighten is
/// drawn on the photo, the frame gets an inset so its handles aren't clipped,
/// and 90° turns rotate photo and frame together so they line up.
class _EditStage extends StatelessWidget {
  const _EditStage({
    required this.controller,
    required this.session,
    required this.path,
    required this.grade,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession session;
  final String path;
  final PhotoAdjustments grade;

  @override
  Widget build(BuildContext context) {
    final cropping = session.cropping;
    final version = controller.imageContentStamp(path);
    final turns = session.rotationFor(path);
    final preview = StraightenPhotoLayer(
      crop: cropping ? PhotoCrop.full : session.cropFor(path),
      degrees: session.straightenFor(path),
      imageAspect: session.imageAspectFor(path) ?? 1.5,
      editingCrop: cropping,
      child: RepaintBoundary(
        child: OrientedFilePreview(
          key: ValueKey('mobile-edit-$path-$version'),
          path: path,
          version: version,
          fit: BoxFit.contain,
          // Same width as the caption-band preview so Edit
          // opens on a warm cache hit instead of a black frame.
          cacheWidth: OrientedImageBytes.mobilePreviewMaxWidth,
          adjustments: session.comparing || grade.isNeutral ? null : grade,
        ),
      ),
    );
    // Room for the rotate handles that sit just outside each crop corner.
    final inset = cropping ? 28.0 : 0.0;
    final stage = Padding(
      padding: EdgeInsets.all(inset),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          preview,
          if (cropping)
            PhotoCropOverlay(
              session: session,
              path: path,
              version: version,
              fit: BoxFit.contain,
            ),
        ],
      ),
    );
    if (turns == 0) return stage;
    return LayoutBuilder(
      builder: (context, constraints) {
        final odd = turns.isOdd;
        return Center(
          child: RotatedBox(
            quarterTurns: turns,
            child: SizedBox(
              width: odd ? constraints.maxHeight : constraints.maxWidth,
              height: odd ? constraints.maxWidth : constraints.maxHeight,
              child: stage,
            ),
          ),
        );
      },
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.label,
    this.icon,
    this.selected = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final ink = !enabled
        ? MobileDesign.textMuted
        : (selected ? MobileDesign.selectedFg : MobileDesign.text);
    return Expanded(
      child: SizedBox(
        height: 44,
        child: Material(
          color: selected ? MobileDesign.selectedBg : MobileDesign.input,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Opacity(
              opacity: enabled ? 1 : 0.45,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: ink),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ink,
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

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final shown = value.abs() < 0.05
        ? '0'
        : (max.abs() <= 5
            ? value.toStringAsFixed(1)
            : value.round().toString());
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 13,
                color: MobileDesign.textSoft,
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                activeTrackColor: MobileDesign.selectedBg,
                inactiveTrackColor: MobileDesign.input,
                thumbColor: MobileDesign.selectedBg,
                overlayColor: MobileDesign.selectedBg.withValues(alpha: 0.12),
              ),
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: onChanged,
                onChangeEnd: (_) => onChangeEnd(),
              ),
            ),
          ),
          SizedBox(
            width: 28,
            child: Text(
              shown,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 13,
                color: MobileDesign.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
