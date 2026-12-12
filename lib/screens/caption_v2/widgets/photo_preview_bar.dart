import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../photo_edit/photo_edit_panel.dart';
import '../../../photo_edit/photo_edit_session.dart';
import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';
import 'frame_status_dot.dart';
import '../../../services/ai_features.dart';
import 'ai_caption_review.dart';

/// Capture time and exposure. Sits on the top of the photo.
class PhotoPreviewInfoBar extends StatelessWidget {
  const PhotoPreviewInfoBar({
    super.key,
    required this.controller,
    this.showExposure = true,
    this.bare = false,
    this.large = false,
    this.showTaken = true,
  });

  /// Include the date/time (off when the footer shows it on its own).
  final bool showTaken;

  /// Bigger, plain line for the Firebar photo footer.
  final bool large;

  final CaptionV2Controller controller;
  final bool showExposure;

  /// Inline meta for the Edit Photo chrome (no panel background).
  final bool bare;

  String _meta(List<String> keys) {
    for (final key in keys) {
      final value = controller.currentIptcMeta[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final iso = _meta(const ['ISO']);
    final shutter = _formatShutter(_meta(const ['ShutterSpeed']));
    final fNumber = double.tryParse(_meta(const ['FNumber']));
    final focalRaw =
        _meta(const ['FocalLength']).replaceAll(RegExp(r'm+$'), '').trim();
    final focal = double.tryParse(focalRaw);
    final exposure = [
      if (iso.isNotEmpty) 'ISO $iso',
      if (shutter.isNotEmpty) shutter,
      if (fNumber != null) 'f/${fNumber.toStringAsFixed(1)}',
      if (focalRaw.isNotEmpty)
        focal == null ? '${focalRaw}mm' : '${focal.toInt()}mm',
    ].join(' · ');
    final taken = _formatTaken(
      _meta(const ['DateTimeOriginal', 'CreateDate']),
    );
    // Header above the photo: the file name leads and the date moves to
    // the footer under the photo.
    final header = !bare;
    final info = [
      if (showTaken && !header && taken.isNotEmpty) taken,
      if (showExposure && exposure.isNotEmpty) exposure,
    ].join('  ·  ');
    if (info.isEmpty && !header) return const SizedBox.shrink();
    final style = tokens.metaStyle.copyWith(
      fontSize: large ? 13.5 : 12,
      height: 1.2,
      color: large
          ? ffAdapt(const Color(0xFFA9B1B9))
          : (bare ? FfTokens.nocturneT3 : tokens.textTertiary),
      fontWeight: FontWeight.w500,
      fontFeatures: large ? const [FontFeature.tabularFigures()] : null,
    );
    if (large && bare) {
      return Text(
        info,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    final text = header
        ? Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: controller.currentFileName,
                  style: style.copyWith(
                    fontSize: large ? 14 : 12.5,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.nocturneTx,
                  ),
                ),
                if (info.isNotEmpty) TextSpan(text: '    $info'),
              ],
            ),
            maxLines: 1,
            softWrap: false,
            style: style,
          )
        : Text(
            info,
            maxLines: 1,
            softWrap: false,
            style: style,
          );
    // Scale down rather than ellipsize when the meta line is long.
    final fitted = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: text,
    );
    if (bare) return fitted;
    return Container(
      width: double.infinity,
      padding: large
          ? const EdgeInsets.fromLTRB(18, 12, 16, 12)
          : const EdgeInsets.fromLTRB(14, 8, 12, 8),
      decoration: BoxDecoration(
        // Same glass bar as the caption panel's header.
        color: FfTokens.glassBar,
        border: Border(
          bottom: BorderSide(color: FfTokens.glassLine),
        ),
      ),
      child: fitted,
    );
  }
}

/// "Dec 3, 2026 · 8:33:13 PM" for the current photo.
String _takenLabel(CaptionV2Controller controller) {
  for (final key in const ['DateTimeOriginal', 'CreateDate']) {
    final value = controller.currentIptcMeta[key]?.trim();
    if (value != null && value.isNotEmpty) return _formatTaken(value);
  }
  return '';
}

/// "ISO 500 · 1/1000 · f/5.6 · 121mm" for the current photo.
String _exposureLabel(CaptionV2Controller controller) {
  String meta(List<String> keys) {
    for (final key in keys) {
      final value = controller.currentIptcMeta[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  final iso = meta(const ['ISO']);
  final shutter = _formatShutter(meta(const ['ShutterSpeed']));
  final fNumber = double.tryParse(meta(const ['FNumber']));
  final focalRaw =
      meta(const ['FocalLength']).replaceAll(RegExp(r'm+$'), '').trim();
  final focal = double.tryParse(focalRaw);
  return [
    if (iso.isNotEmpty) 'ISO $iso',
    if (shutter.isNotEmpty) shutter,
    if (fNumber != null) 'f/${fNumber.toStringAsFixed(1)}',
    if (focalRaw.isNotEmpty)
      focal == null ? '${focalRaw}mm' : '${focal.toInt()}mm',
  ].join(' · ');
}

String _formatTaken(String raw) {
  final parts = raw.trim().split(RegExp(r'\s+'));
  if (parts.length < 2) return raw.trim();
  final dateParts = parts[0].split(':');
  final timeParts = parts[1].split(':');
  if (dateParts.length != 3 || timeParts.length < 2) return raw.trim();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final year = dateParts[0];
  final monthIdx = int.tryParse(dateParts[1]) ?? 0;
  final day = int.tryParse(dateParts[2]) ?? 0;
  if (monthIdx < 1 || monthIdx > 12 || day <= 0) return raw.trim();
  final hour24 = int.tryParse(timeParts[0]) ?? 0;
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final period = hour24 < 12 ? 'AM' : 'PM';
  final minute = timeParts[1].padLeft(2, '0');
  final second = timeParts.length > 2 ? timeParts[2].padLeft(2, '0') : '00';
  return '${months[monthIdx - 1]} $day, $year · $hour12:$minute:$second $period';
}

String _formatShutter(String raw) {
  if (raw.isEmpty || raw.contains('/')) return raw;
  final value = double.tryParse(raw);
  if (value == null || value <= 0) return raw;
  return value < 1
      ? '1/${(1 / value).round()}s'
      : '${value.toStringAsFixed(1)}s';
}

/// Filename, saved/uploaded marks, and edit.
/// Sits on the bottom of the photo panel, the same 30px as the meta bar on top.
class PhotoPreviewActionBar extends StatelessWidget {
  const PhotoPreviewActionBar({
    super.key,
    required this.controller,
    required this.editSession,
    required this.path,
    this.withInfo = false,
    this.onIptc,
  });

  /// Opens the IPTC editor (shown with [withInfo]).
  final VoidCallback? onIptc;

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final String path;

  /// Firebar layout: date, time and exposure ride in this bar too (there's
  /// no info bar above the photo there).
  final bool withInfo;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return SizedBox(
      height: withInfo ? 50 : 30,
      width: double.infinity,
      child: Padding(
        padding: withInfo
            ? const EdgeInsets.fromLTRB(18, 0, 12, 0)
            : const EdgeInsets.fromLTRB(14, 0, 10, 0),
        child: Row(
          children: [
            // Firebar footer: date · time | buttons (the file name and
            // exposure sit in the header above the photo).
            if (withInfo) ...[
              // File name, then when it was taken and the exposure, quieter.
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: controller.currentFileName,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: FfTokens.nocturneTx,
                          ),
                        ),
                        if (_takenLabel(controller).isNotEmpty)
                          TextSpan(text: '    ${_takenLabel(controller)}'),
                        if (_exposureLabel(controller).isNotEmpty)
                          TextSpan(
                            text: '    ${_exposureLabel(controller)}',
                            style: TextStyle(
                              color: ffAdapt(const Color(0xFF8A929A)),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                      color: ffAdapt(const Color(0xFFA9B1B9)),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              ..._trailing(tokens),
            ] else ...[
              Expanded(
                child: Text(
                  _takenLabel(controller),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: FfTokens.nocturneTx,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ..._trailing(tokens),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _trailing(FfTokens tokens) => [
        if (kClaudeConnectorAvailable &&
            !editSession.editing &&
            controller.captionNeedsReview(path)) ...[
          AiCaptionReviewPill(controller: controller, path: path),
          const SizedBox(width: 10),
        ],
        if (!editSession.editing) ...[
          PhotoPreviewStatusIcons(
            state: controller.frameStateFor(path),
            tokens: tokens,
          ),
          const SizedBox(width: 10),
          Container(
            width: 1,
            height: 14,
            color: FfTokens.nocturneLn,
          ),
          const SizedBox(width: 8),
        ],
        if (withInfo && onIptc != null && !editSession.editing) ...[
          PhotoBarButton(
            icon: PhosphorIconsRegular.tag,
            label: 'IPTC',
            onTap: onIptc,
          ),
          const SizedBox(width: 8),
        ],
        PhotoEditModeButton(
          session: editSession,
          controller: controller,
          compact: true,
          dense: !withInfo,
        ),
      ];
}

class PhotoPreviewStatusIcons extends StatelessWidget {
  const PhotoPreviewStatusIcons({
    super.key,
    required this.state,
    required this.tokens,
    this.bare = true,
  });

  final FrameState state;
  final FfTokens tokens;
  final bool bare;

  static Color get _okGreen => ffAdapt(const Color(0xFF7FD6A0));

  @override
  Widget build(BuildContext context) {
    final saved = state != FrameState.todo;
    final sent = state == FrameState.sent;
    final icons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: saved ? 'Saved' : 'Not saved',
          child: PhosphorIcon(
            PhosphorIconsRegular.floppyDisk,
            size: 15,
            color: FfTokens.nocturneT3,
          ),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: sent ? "FTP'd" : 'Not uploaded',
          child: PhosphorIcon(
            PhosphorIconsRegular.cloudCheck,
            size: 15,
            color: sent ? _okGreen : FfTokens.nocturneT3,
          ),
        ),
      ],
    );
    if (bare) return icons;
    return Material(
      color: FfTokens.viewerChrome,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: tokens.divider),
        ),
        child: icons,
      ),
    );
  }
}
