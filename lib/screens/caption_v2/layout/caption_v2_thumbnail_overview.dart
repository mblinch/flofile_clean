import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';
import 'photo_column.dart';

/// Big thumbnails popup: the same grid as the side panel (Grid / Story,
/// sort, filter, search, size, game-timing groups), with larger tiles.
Future<void> showCaptionV2ThumbnailOverview(
  BuildContext context,
  CaptionV2Controller controller,
) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => _CaptionV2ThumbnailOverview(controller: controller),
  );
}

class _CaptionV2ThumbnailOverview extends StatelessWidget {
  const _CaptionV2ThumbnailOverview({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: Colors.transparent,
      child: Container(
        width: size.width * 0.92,
        height: size.height * 0.86,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
          border: Border.all(color: tokens.divider),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 24,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: tokens.badgeFill,
                border: Border(bottom: BorderSide(color: tokens.divider)),
              ),
              child: Row(
                children: [
                  PhosphorIcon(PhosphorIconsRegular.images,
                      size: 17, color: tokens.accent),
                  const SizedBox(width: 8),
                  Text(
                    'THUMBNAILS · ${controller.imagePaths.length}',
                    style: tokens.labelStyle,
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Close',
                    icon: const PhosphorIcon(PhosphorIconsRegular.x),
                    color: tokens.textSecondary,
                    iconSize: 18,
                  ),
                ],
              ),
            ),
            Expanded(
              child: PhotoThumbnailGrid(
                controller: controller,
                maxColumns: 8,
                minColumns: 2,
                cellScale: 2.2,
                splitBars: true,
                focused: true,
                showOverviewButton: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
