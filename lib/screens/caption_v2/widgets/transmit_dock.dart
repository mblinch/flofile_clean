import 'dart:math' as math;
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/ff_menu.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/burst_groups.dart';
import '../data/caption_history.dart';
import '../layout/caption_v2_photo_actions.dart';
import 'frame_status_dot.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

/// Primary Save & next fill (Nocturne action bar — Action Bar.html).
final LinearGradient _kActionTealGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    ffAdapt(const Color(0xFF243848)),
    ffAdapt(const Color(0xFF15242E)),
    ffAdapt(const Color(0xFF0E181F)),
  ],
  stops: [0.0, 0.55, 1.0],
);

final LinearGradient _kActionTealGradientHover = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    ffAdapt(const Color(0xFF2E4658)),
    ffAdapt(const Color(0xFF1A2E3A)),
    ffAdapt(const Color(0xFF121F28)),
  ],
  stops: [0.0, 0.55, 1.0],
);

final LinearGradient _kActionTealGradientPressed = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    ffAdapt(const Color(0xFF1A2A36)),
    ffAdapt(const Color(0xFF0C141A)),
    ffAdapt(const Color(0xFF080E12)),
  ],
  stops: [0.0, 0.55, 1.0],
);

const double _kActionRowHeight = 36;
const double _kActionChipHeight = 28;
const double _kToolIconSize = 34;

/// Icon-only tool cluster width (4×28 + pad) — Refresh lives in the FTP menu.
const double _kToolsIconsWidth = 134; // icon + small word under each

/// Icon+label tool cluster (Copy/Paste/Paste last/History).
const double _kToolsLabeledWidth = 268;

/// Approx widths used when deciding whether labels fit with Burst reserved.
const double _kApproxSavePrevWidth = 84; // « + "Save"
const double _kApproxSaveNextWidth = 96; // "Save" + »
const double _kApproxBurstWidth = 148; // lightning + Burst + ⌘B keycap + count
const double _kApproxFtpWidth = 185;
// FTP button while sending (progress + stop), full and compact.
const double _kApproxFtpSendingWidth = 256;
const double _kApproxFtpSendingCompactWidth = 161;
// Below this bar width the sending button uses its short label.
const double _kFtpSendingCompactBelow = 1000;
const double _kApproxFtpHistoryWidth = 40;
const double _kApproxFtpInfoWidth = 170; // two-line FTP info box
const double _kApproxThumbsWidth = 48;
const double _kActionBarPad = 10;
const double _kActionGap = 8;
const double _kMinActionSpacer = 16;

// Dock look shared with the Firebar layout: a dark tray, solid quiet
// buttons for Save / FTP, borderless tools that light up on hover.
Color get _kDockTrayBg => _onPhoneDark
    ? const Color(0xFF1E2630)
    : ffAdapt(const Color(0xFF0F1215));
Color get _kDockBtnBg => _onPhoneDark
    ? const Color(0xFF1A212B)
    : ffAdapt(const Color(0xFF171E27));
Color get _kDockBtnBgHover => _onPhoneDark
    ? const Color(0xFF242D39)
    : ffAdapt(const Color(0xFF1E2429));
// The phone's caption screen thins its glass ([FfPanel.tintScale]) over
// blue, where these greys are hard to read: light ink there.
bool get _onPhoneBlue => FfPanel.tintScale < 1;
// Charcoal fills for the phone's dock; light mode keeps its own greys.
bool get _onPhoneDark => _onPhoneBlue && !ffLightMode.value;
Color get _kDockBtnInk =>
    ffAdapt(_onPhoneBlue ? const Color(0xFFE3ECF5) : const Color(0xFFA9B1B9));
Color get _kDockBtnInkHover => ffAdapt(const Color(0xFFE8EEF4));
Color get _kDockToolInk =>
    ffAdapt(_onPhoneBlue ? const Color(0xFFC3D2E2) : const Color(0xFF858D95));
Color get _kActionSecondaryBg => ffAdapt(const Color(0xFF161C25));
Color get _kActionHairline =>
    ffAdapt(const Color(0x12FFFFFF)); // rgba(255,255,255,.07)
Color get _kSavePrevInk => ffAdapt(const Color(0xFFBFD3DF));
Color get _kFtpOk => ffAdapt(const Color(0xFF7FD6A0));
Color get _kBurstFill =>
    ffAdapt(const Color(0x0FE8C547)); // rgba(232,197,71,.06)
Color get _kBurstFillHover =>
    ffAdapt(const Color(0x1EE8C547)); // rgba(232,197,71,.12)
Color get _kBurstInset =>
    ffAdapt(const Color(0x73E8C547)); // rgba(232,197,71,.45)
Color get _kVerbAccent => ffAdapt(const Color(0xFF9FC3D6));
Color get _kHistoryRest => ffAdapt(const Color(0xFFD8DEE4));

String get _modKey =>
    defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Ctrl';

String get _saveNextShortcut => '$_modKey S';
String get _saveToBurstShortcut => '$_modKey B';
String get _pasteLastShortcut => '$_modKey ⇧ V';
String get _ftpShortcut => '$_modKey E';

/// True when the tool cluster can show text labels without colliding once
/// Burst pops in (burst width is always reserved when orange actions are
/// visible, so labels do not flicker on/off as you enter a burst).
bool _canShowToolLabels({
  required double width,
  required bool reserveBurst,
  required bool showTransmit,
  required bool hasThumbs,
  required bool hideOrangeActions,
  bool hasFtpInfo = false,
  bool sending = false,
}) {
  // Layout: [thumbs?] prev · tools · [next?] [burst?] · spacer · [ftp?] [hist?]
  // Compare leftover with icon tools against the extra labeled tools need.
  var fixed = _kActionBarPad + _kApproxSavePrevWidth + _kActionGap;
  // tools slot measured separately
  fixed += _kActionGap;
  if (!hideOrangeActions) {
    fixed += _kApproxSaveNextWidth;
    if (reserveBurst) fixed += _kActionGap + _kApproxBurstWidth;
  }
  if (hasThumbs) fixed += _kApproxThumbsWidth + _kActionGap;
  if (showTransmit && !hideOrangeActions) {
    fixed +=
        _kActionGap + _kApproxFtpWidth + _kActionGap + _kApproxFtpHistoryWidth;
    // Only count the wider sending button while it is actually showing.
    if (sending) {
      final sendingWidth = width < _kFtpSendingCompactBelow
          ? _kApproxFtpSendingCompactWidth
          : _kApproxFtpSendingWidth;
      if (sendingWidth > _kApproxFtpWidth) {
        fixed += sendingWidth - _kApproxFtpWidth;
      }
    }
    // Keep the FTP info box at least at its smallest size (it grows into
    // whatever the labels leave free).
    if (hasFtpInfo) fixed += _kApproxFtpInfoWidth + _kActionGap;
  }
  final leftoverWithIcons = width - fixed - _kToolsIconsWidth;
  final extraForLabels = _kToolsLabeledWidth - _kToolsIconsWidth;
  return leftoverWithIcons >= extraForLabels + _kMinActionSpacer;
}

/// Compact caption actions shown beneath the all-at-once search field.
class CaptionV2ActionRow extends StatelessWidget {
  const CaptionV2ActionRow({
    super.key,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPastePrevious,
    required this.onSaveNext,
    required this.onTransmit,
    this.transmitLabel = 'FTP',
    this.pasteEnabled = true,
    this.saveNextEnabled = true,
    this.transmitEnabled = true,
    this.showTransmit = true,
    this.hideOrangeActions = false,
    this.burstPaths = const [],
    this.onSaveToBurst,
    this.onBurstConfirmChanged,
    this.onBurstDismissChanged,
    this.onFtpHistory,
    this.onFtpProgress,
    this.ftpProgress,
    this.ftpActive = false,
    this.ftpThumbPath,
    this.ftpQueued = 0,
    this.ftpBatchIndex = 0,
    this.ftpBatchTotal = 0,
    this.onFtpCancel,
    this.ftpStopping = false,
    this.ftpInfo,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onRefresh,
    this.singleRow = false,
    this.mobileDock = false,
    this.onThumbs,
    this.thumbsSelected = false,
  });

  final VoidCallback? onSavePrevious;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onPastePrevious;
  final VoidCallback? onSaveNext;
  final VoidCallback? onTransmit;
  final String transmitLabel;
  final bool pasteEnabled;
  final bool saveNextEnabled;
  final bool transmitEnabled;
  final bool showTransmit;

  /// Firebar is open, so Save & Next and FTP stay off this row.
  final bool hideOrangeActions;

  /// Forward burst chain from the current photo (first path = current). When
  /// length > 1 and [onSaveToBurst] is set, shows Save to burst left of Save & next.
  final List<String> burstPaths;

  /// [selected] frames to write; [chain] is the full burst shown in the popover
  /// (used to land on the first deselected frame after save).
  final void Function(List<String> selected, List<String> chain)? onSaveToBurst;

  /// Popover open → non-null confirm callback that writes only checked frames.
  final ValueChanged<VoidCallback?>? onBurstConfirmChanged;

  /// Popover open → non-null dismiss callback that closes without saving.
  final ValueChanged<VoidCallback?>? onBurstDismissChanged;
  final VoidCallback? onFtpHistory;

  /// Opens the live list of files on the wire and waiting behind them.
  final VoidCallback? onFtpProgress;

  /// 0.0–1.0 for the whole batch while an upload runs. Fills the FTP button.
  final double? ftpProgress;
  final bool ftpActive;

  /// File currently uploading. The bar keeps the last path after it finishes.
  final String? ftpThumbPath;

  /// Photos waiting behind the one currently uploading.
  final int ftpQueued;

  /// 1-based place of the file on the wire, and the batch size.
  final int ftpBatchIndex;
  final int ftpBatchTotal;
  final VoidCallback? onFtpCancel;

  /// Stop was pressed; the upload is winding down.
  final bool ftpStopping;

  /// Always-on FTP summary shown left of the FTP button.
  final FtpInfoSummary? ftpInfo;

  /// Last 5 user-built captions (newest first) for the history dropdown.
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;

  /// Reset / refresh the current caption selection.
  final VoidCallback? onRefresh;

  /// Keep save / copy / paste / next on one horizontal row (mobile).
  final bool singleRow;

  /// Mobile captioning mock: 56px Prev/Next squares + icon-over-label mid.
  final bool mobileDock;

  /// Optional filmstrip toggle (mobile).
  final VoidCallback? onThumbs;
  final bool thumbsSelected;

  @override
  Widget build(BuildContext context) {
    if (mobileDock) {
      return _MobileDockBar(
        onSavePrevious: onSavePrevious,
        onCopy: onCopy,
        onPaste: onPaste,
        onPastePrevious: onPastePrevious,
        pasteEnabled: pasteEnabled,
        onSaveNext: onSaveNext,
        saveNextEnabled: saveNextEnabled,
        onThumbs: onThumbs,
        thumbsSelected: thumbsSelected,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final showBurst = !hideOrangeActions &&
            burstPaths.length > 1 &&
            onSaveToBurst != null;
        final showShortcuts = !singleRow && width > 720;
        // The info box lives in the row's free space and hides itself when
        // it does not fit; tool labels give way to it first.
        final showFtpInfo = ftpInfo != null &&
            showTransmit &&
            !hideOrangeActions &&
            !singleRow &&
            width > 720;
        // Fill the room that is actually free; when Burst or the sending
        // button appears and space runs out, tools drop to the stacked
        // icon-over-word style (words stay visible).
        final showToolLabels = !singleRow &&
            _canShowToolLabels(
              width: width,
              reserveBurst: showBurst,
              sending: showTransmit && !hideOrangeActions && ftpActive,
              showTransmit: showTransmit,
              hasThumbs: onThumbs != null,
              hideOrangeActions: hideOrangeActions,
              hasFtpInfo: showFtpInfo,
            );
        final prev = _SavePrevButton(
          tooltip: 'Save & previous',
          onPressed: onSavePrevious,
        );
        Widget toolsFor(bool labels, {double? width}) => _ToolGroup(
              onCopy: onCopy,
              onPaste: onPaste,
              onPasteLast: onPastePrevious,
              pasteEnabled: pasteEnabled,
              pasteLastShortcut: _pasteLastShortcut,
              captionHistory: captionHistory,
              onCaptionHistorySelect: onCaptionHistorySelect,
              onRefresh: onRefresh,
              showLabels: labels,
              width: width,
            );
        final tools = toolsFor(showToolLabels);
        final next = hideOrangeActions
            ? null
            : _SaveNextButton(
                enabled: saveNextEnabled,
                tooltip: 'Save & next (${_saveNextShortcut})',
                onPressed: onSaveNext,
              );
        final burst = showBurst
            ? _SaveToBurstButton(
                paths: burstPaths,
                shortcut: showShortcuts ? _saveToBurstShortcut : null,
                onSave: (selected) => onSaveToBurst!(selected, burstPaths),
                onConfirmChanged: onBurstConfirmChanged,
                onDismissChanged: onBurstDismissChanged,
              )
            : null;
        final thumbs = onThumbs == null
            ? null
            : _ThumbsButton(
                selected: thumbsSelected,
                onPressed: onThumbs,
              );

        final openActive = ftpActive ? onFtpProgress : null;
        final progress = showTransmit
            ? _FtpProgressTrack(
                active: ftpActive,
                progress: ftpProgress,
                queued: ftpQueued,
                batchIndex: ftpBatchIndex,
                batchTotal: ftpBatchTotal,
                onTap: openActive,
              )
            : null;

        final leading = <Widget>[
          if (thumbs != null) ...[
            thumbs,
            const SizedBox(width: 8),
          ],
          prev,
          const SizedBox(width: 8),
          tools,
          if (next != null) ...[
            const SizedBox(width: 8),
            next,
          ],
          if (burst != null) ...[
            const SizedBox(width: 8),
            burst,
          ],
        ];

        // While sending, the FTP button itself becomes the progress bar and
        // carries a stop button; the separate text track and thumb go away.
        final sending = showTransmit && !hideOrangeActions && ftpActive;
        final info = showFtpInfo ? ftpInfo : null;
        final trailing = <Widget>[
          if (sending)
            _FtpSendingButton(
              progress: ftpProgress ?? 0,
              batchIndex: ftpBatchIndex,
              batchTotal: ftpBatchTotal,
              stopping: ftpStopping,
              compact: singleRow || width < _kFtpSendingCompactBelow,
              thumbPath: ftpThumbPath,
              onOpen: openActive,
              onStop: onFtpCancel,
            )
          else if (showTransmit && !hideOrangeActions) ...[
            _FtpGroup(
              narrow: false,
              label: transmitLabel,
              enabled: transmitEnabled,
              onTransmit: onTransmit,
              onHistory: ftpActive ? null : onFtpHistory,
              onRefresh: onRefresh,
              shortcut: showShortcuts ? _ftpShortcut : null,
            ),
          ],
        ];

        // Prefer one row with FTP right-aligned; wrap when narrow.
        // Do not FittedBox-scale the left cluster — that made Save/tools
        // look tiny next to full-size FTP on the right.
        final useRow = width > 720 && !singleRow;
        // Row mode measures the real free space between Save‹ and FTP, so
        // tool labels show whenever they actually fit (the info box then
        // shrinks into what is left, down to its smallest size).
        Widget infoSlot() => info == null
            ? const SizedBox.shrink()
            : Align(
                alignment: Alignment.centerRight,
                // A pill around the status so it reads as one unit.
                child: _FtpInfoFit(
                  info: info,
                  radius: _kActionRowHeight / 2,
                ),
              );
        final middle = LayoutBuilder(
          builder: (context, box) {
            final scaler = MediaQuery.textScalerOf(context);
            // Smallest the info box can be without clipping its counts.
            final infoMin =
                info == null ? 0.0 : _FtpInfoFit.minWidth(info, scaler);
            final infoNatural =
                info == null ? 0.0 : _FtpInfoFit.naturalWidth(info, scaler);
            // Save » is estimated at 1× text; scale it with system text size.
            final textScale = math.max(1.0, scaler.scale(10) / 10);
            final others = (next != null
                    ? _kActionGap + _kApproxSaveNextWidth * textScale
                    : 0) +
                (burst != null ? _kActionGap + _kApproxBurstWidth : 0) +
                _kActionGap;
            final free = box.maxWidth - others;
            // Measured: the tools never clip at these widths.
            final labeledMin = _ToolGroup.naturalWidth(true, scaler);
            final iconsMin = _ToolGroup.naturalWidth(false, scaler);
            // The info box hides when even its smallest size will not fit
            // beside icon-only tools (a narrow bar while sending).
            // (Save » is over-estimated by a few points, hence the 8.)
            final showInfo = info != null && free - iconsMin >= infoMin - 8;
            final labels =
                free >= labeledMin + (showInfo ? infoMin : _kMinActionSpacer);
            final toolsMin = labels ? labeledMin : iconsMin;
            // The info box keeps its natural width (shrinking only when the
            // tools need the room); the tools fill whatever is left, so
            // Save » sits right up against the info box with no gap.
            final infoWidth = !showInfo
                ? 0.0
                : math.max(infoMin, math.min(infoNatural, free - toolsMin));
            return Row(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, tb) => Align(
                      alignment: Alignment.centerLeft,
                      child: toolsFor(
                        labels,
                        width: math.max(toolsMin, tb.maxWidth),
                      ),
                    ),
                  ),
                ),
                if (next != null) ...[
                  const SizedBox(width: 8),
                  next,
                ],
                if (burst != null) ...[
                  const SizedBox(width: 8),
                  burst,
                ],
                if (showInfo) ...[
                  const SizedBox(width: 8),
                  SizedBox(width: infoWidth, child: infoSlot()),
                ],
              ],
            );
          },
        );
        final child = useRow
            ? Row(
                children: [
                  if (thumbs != null) ...[
                    thumbs,
                    const SizedBox(width: 8),
                  ],
                  prev,
                  const SizedBox(width: 8),
                  Expanded(child: middle),
                  if (info != null) const SizedBox(width: 8),
                  ...trailing,
                  if (ftpActive && !sending && progress != null) ...[
                    const SizedBox(width: 8),
                    Flexible(child: progress),
                  ],
                ],
              )
            : Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...leading,
                  ...trailing,
                  if (!singleRow && ftpActive && !sending && progress != null)
                    SizedBox(width: 120, child: progress),
                ],
              );

        return SizedBox(
          width: double.infinity,
          child: FfPanel(
            color: _kDockTrayBg,
            radius: _onPhoneBlue ? 14 : 16,
            child: Padding(
              padding: EdgeInsets.all(singleRow ? 4 : 5),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// The Info layout's dock — Save ‹ · Copy · Paste · Paste last · History ·
/// Save › · FTP box · FTP — for every other layout (Visual, the phone
/// remote, mobile). Same buttons, same tray; only the rows change: one row
/// when everything fits, otherwise FTP drops to a second row, and on the
/// narrowest screens the tools take a row of their own.
class CaptionDock extends StatelessWidget {
  const CaptionDock({
    super.key,
    required this.onSavePrevious,
    required this.onSaveNext,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.showTransmit = false,
    this.transmitLabel = 'FTP',
    this.onTransmit,
    this.onFtpHistory,
    this.ftpInfo,
    this.ftpActive = false,
    this.ftpProgress,
    this.ftpBatchIndex = 0,
    this.ftpBatchTotal = 0,
    this.ftpStopping = false,
    this.ftpThumbPath,
    this.onFtpCancel,
    this.onFtpProgress,
    this.leading,
    this.oneRow = false,
  });

  final VoidCallback? onSavePrevious;
  final VoidCallback? onSaveNext;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onPasteLast;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;

  final bool showTransmit;
  final String transmitLabel;
  final VoidCallback? onTransmit;
  final VoidCallback? onFtpHistory;

  /// FTP destination and counts, shown left of the FTP button.
  final FtpInfoSummary? ftpInfo;

  /// While an upload runs the FTP button becomes its progress bar.
  final bool ftpActive;
  final double? ftpProgress;
  final int ftpBatchIndex;
  final int ftpBatchTotal;
  final bool ftpStopping;
  final String? ftpThumbPath;
  final VoidCallback? onFtpCancel;
  final VoidCallback? onFtpProgress;

  /// Extra control at the start of the FTP row (e.g. the phone's
  /// Wheel / List switch).
  final Widget? leading;

  /// Phone: always one row — ‹ · tools (icons) · Save › · FTP — with the
  /// FTP status left to the screen's header.
  final bool oneRow;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth - 10; // tray padding
      final textScale = math.max(1.0, scaler.scale(10) / 10);
      final saves =
          (_kApproxSavePrevWidth + _kApproxSaveNextWidth) * textScale +
              _kActionGap * 2;
      final prev = _SavePrevButton(
        tooltip: 'Save & previous',
        onPressed: onSavePrevious,
      );
      final next = _SaveNextButton(
        tooltip: 'Save & next',
        onPressed: onSaveNext,
      );
      Widget tools(bool labels, double w) => _ToolGroup(
            onCopy: onCopy,
            onPaste: onPaste,
            onPasteLast: onPasteLast,
            pasteEnabled: true,
            pasteLastShortcut: _pasteLastShortcut,
            captionHistory: captionHistory,
            onCaptionHistorySelect: onCaptionHistorySelect,
            showLabels: labels,
            width: math.max(_ToolGroup.naturalWidth(labels, scaler), w),
          );
      Widget toolsIn(double room) {
        final labels = room >= _ToolGroup.naturalWidth(true, scaler);
        return LayoutBuilder(
          builder: (context, tb) => Align(child: tools(labels, tb.maxWidth)),
        );
      }

      final sending = showTransmit && ftpActive;
      final ftp = !showTransmit
          ? null
          : sending
              ? _FtpSendingButton(
                  progress: ftpProgress ?? 0,
                  batchIndex: ftpBatchIndex,
                  batchTotal: ftpBatchTotal,
                  stopping: ftpStopping,
                  compact: width < _kFtpSendingCompactBelow,
                  thumbPath: ftpThumbPath,
                  onOpen: onFtpProgress,
                  onStop: onFtpCancel,
                )
              : _FtpGroup(
                  narrow: false,
                  label: transmitLabel,
                  enabled: onTransmit != null,
                  onTransmit: onTransmit,
                  onHistory: onFtpHistory,
                );
      final info = showTransmit ? ftpInfo : null;
      Widget infoBox() => info == null
          ? const SizedBox.shrink()
          : Align(
              alignment: Alignment.centerRight,
              child: _FtpInfoFit(info: info, radius: _kActionRowHeight / 2),
            );
      // Stacked rows: the info box fills its row up to the FTP button.
      Widget infoFill() => info == null
          ? const SizedBox.shrink()
          : _FtpInfoFit(
              info: info,
              radius: _kActionRowHeight / 2,
              fill: true,
            );
      // Stacked rows: both Saves and FTP share one width, so FTP lines up
      // under Save ›.
      final btnW = _kApproxSaveNextWidth * textScale;
      Widget sized(Widget b) => SizedBox(width: btnW, child: b);
      final ftpSized = ftp == null
          ? null
          : sending
              ? ftp
              : sized(_FtpGroup(
                  narrow: true,
                  label: transmitLabel,
                  enabled: onTransmit != null,
                  onTransmit: onTransmit,
                  onHistory: onFtpHistory,
                ));

      final ftpW = ftp == null
          ? 0.0
          : _kActionGap +
              (sending ? _kApproxFtpSendingWidth : _kApproxFtpWidth) +
              (info == null
                  ? 0
                  : _kActionGap + _FtpInfoFit.minWidth(info, scaler));
      final labeledTools = _ToolGroup.naturalWidth(true, scaler);
      final iconTools = _ToolGroup.naturalWidth(false, scaler);

      final rows = <Widget>[];
      if (oneRow) {
        final phoneFtp = ftp == null
            ? null
            : sending
                ? ftp
                : SizedBox(
                    width: 76,
                    child: _FtpGroup(
                      narrow: true,
                      label: transmitLabel,
                      enabled: onTransmit != null,
                      onTransmit: onTransmit,
                      onHistory: onFtpHistory,
                    ),
                  );
        rows.add(Row(children: [
          // "‹ Save", as on the desktop.
          _SavePrevButton(
            tooltip: 'Save & previous',
            onPressed: onSavePrevious,
            tight: true,
          ),
          const SizedBox(width: _kActionGap),
          // Icons scale down to whatever room is left, never overflow.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: tools(false, _ToolGroup.naturalWidth(false, scaler)),
            ),
          ),
          const SizedBox(width: _kActionGap),
          _SaveNextButton(
            tooltip: 'Save & next',
            onPressed: onSaveNext,
            tight: true,
          ),
          if (phoneFtp != null) ...[
            const SizedBox(width: _kActionGap),
            phoneFtp,
          ],
        ]));
      } else if (leading == null && width >= saves + labeledTools + ftpW) {
        // Everything on one row, as in the Info layout.
        rows.add(Row(children: [
          prev,
          const SizedBox(width: _kActionGap),
          Expanded(
            child: Row(children: [
              Expanded(child: toolsIn(width - saves - ftpW)),
              const SizedBox(width: _kActionGap),
              next,
            ]),
          ),
          if (info != null) ...[
            const SizedBox(width: _kActionGap),
            Flexible(child: infoBox()),
          ],
          if (ftp != null) ...[
            const SizedBox(width: _kActionGap),
            ftp,
          ],
        ]));
      } else if (width >= btnW * 2 + _kActionGap * 2 + iconTools) {
        rows.add(Row(children: [
          sized(prev),
          const SizedBox(width: _kActionGap),
          Expanded(child: toolsIn(width - btnW * 2 - _kActionGap * 2)),
          const SizedBox(width: _kActionGap),
          sized(next),
        ]));
        if (ftpSized != null || leading != null) {
          rows.add(Row(children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: _kActionGap),
            ],
            Expanded(child: infoFill()),
            if (ftpSized != null) ...[
              const SizedBox(width: _kActionGap),
              ftpSized,
            ],
          ]));
        }
      } else {
        // Narrowest: the tools get their own row.
        rows.add(toolsIn(width));
        rows.add(Row(children: [
          sized(prev),
          if (leading != null) ...[
            const SizedBox(width: _kActionGap),
            leading!,
          ],
          const SizedBox(width: _kActionGap),
          Expanded(child: infoFill()),
          if (ftpSized != null) ...[
            const SizedBox(width: _kActionGap),
            ftpSized,
          ],
          const SizedBox(width: _kActionGap),
          sized(next),
        ]));
      }

      return SizedBox(
        width: double.infinity,
        child: FfPanel(
          color: _kDockTrayBg,
          radius: 16,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  rows[i],
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _ThumbsButton extends StatelessWidget {
  const _ThumbsButton({
    required this.onPressed,
    required this.selected,
  });

  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return _BarTap(
      tooltip: selected ? 'Hide thumbs' : 'Show thumbs',
      semanticLabel: 'Thumbnails',
      enabled: onPressed != null,
      onTap: onPressed,
      builder: (hovered, pressed) {
        final bg = selected
            ? (hovered ? FfTokens.accentHover : FfTokens.nocturneAc)
            : (hovered ? FfTokens.nocturneHv : FfTokens.nocturneSunken);
        final fg = selected ? FfTokens.nocturneBg : FfTokens.nocturneTx;
        return _BarShell(
          height: _kActionRowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          background: bg,
          pressed: pressed,
          child: Icon(
            PhosphorIconsRegular.images,
            size: 18,
            color: fg,
          ),
        );
      },
    );
  }
}

/// Mobile mock action bar — same callbacks as [CaptionV2ActionRow].
class _MobileDockBar extends StatelessWidget {
  const _MobileDockBar({
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPastePrevious,
    required this.pasteEnabled,
    required this.onSaveNext,
    required this.saveNextEnabled,
    this.onThumbs,
    this.thumbsSelected = false,
  });

  final VoidCallback? onSavePrevious;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onPastePrevious;
  final bool pasteEnabled;
  final VoidCallback? onSaveNext;
  final bool saveNextEnabled;
  final VoidCallback? onThumbs;
  final bool thumbsSelected;

  @override
  Widget build(BuildContext context) {
    Widget nav({
      required IconData icon,
      required String tip,
      required VoidCallback? onTap,
      required bool filled,
      required bool enabled,
    }) {
      return _BarTap(
        tooltip: tip,
        enabled: enabled && onTap != null,
        onTap: onTap,
        builder: (hovered, pressed) {
          // Same solid, quiet Save buttons as the desktop dock.
          final bg = hovered || pressed ? _kDockBtnBgHover : _kDockBtnBg;
          final fg = hovered || pressed ? _kDockBtnInkHover : _kDockBtnInk;
          return Container(
            width: 56,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: FfTokens.nocturneLn2),
            ),
            child: Icon(icon, size: 20, color: fg),
          );
        },
      );
    }

    Widget mid({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      required bool enabled,
    }) {
      return Expanded(
        child: _BarTap(
          tooltip: label,
          enabled: enabled && onTap != null,
          onTap: onTap,
          builder: (hovered, pressed) {
            return SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color:
                        hovered || pressed ? _kDockBtnInkHover : _kDockToolInk,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: hovered || pressed
                          ? _kDockBtnInkHover
                          : _kDockToolInk,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          if (onThumbs != null) ...[
            _ThumbsButton(onPressed: onThumbs, selected: thumbsSelected),
            const SizedBox(width: 6),
          ],
          nav(
            icon: Icons.chevron_left_rounded,
            tip: 'Save & Prev',
            onTap: onSavePrevious,
            filled: false,
            enabled: true,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: FfPanel(
              color: _kDockTrayBg,
              radius: 14,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Row(
                  children: [
                    mid(
                      icon: PhosphorIconsRegular.copy,
                      label: 'Copy',
                      onTap: onCopy,
                      enabled: true,
                    ),
                    mid(
                      icon: PhosphorIconsRegular.clipboardText,
                      label: 'Paste',
                      onTap: onPaste,
                      enabled: pasteEnabled,
                    ),
                    mid(
                      icon: PhosphorIconsRegular.clockCounterClockwise,
                      label: 'Paste last',
                      onTap: onPastePrevious,
                      enabled: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          nav(
            icon: Icons.chevron_right_rounded,
            tip: 'Save & Next',
            onTap: onSaveNext,
            filled: true,
            enabled: saveNextEnabled,
          ),
        ],
      ),
    );
  }
}

/// Save to burst — gold accent button + filmstrip popover (hover/click).
class _SaveToBurstButton extends StatefulWidget {
  const _SaveToBurstButton({
    required this.paths,
    required this.onSave,
    this.shortcut,
    this.onConfirmChanged,
    this.onDismissChanged,
  });

  /// Coherent burst with current first (Original); remaining frames are
  /// optional extras.
  final List<String> paths;
  final ValueChanged<List<String>> onSave;
  final String? shortcut;

  /// Called when the popover opens/closes so ⌘B can confirm the checked
  /// selection instead of writing the full default set.
  final ValueChanged<VoidCallback?>? onConfirmChanged;

  /// Close-without-save callback for the screen (e.g. ⌘↵ Save & next).
  final ValueChanged<VoidCallback?>? onDismissChanged;

  @override
  State<_SaveToBurstButton> createState() => _SaveToBurstButtonState();
}

class _SaveToBurstButtonState extends State<_SaveToBurstButton>
    with SingleTickerProviderStateMixin {
  static Color get _gold => ffAdapt(const Color(0xFFE8C547));
  static Color get _goldInk => ffAdapt(const Color(0xFF1A1606));
  static Color get _flashFill => ffAdapt(const Color(0x66E8C547));

  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final FocusNode _focus = FocusNode(debugLabel: 'SaveToBurst');

  late Set<String> _checked;
  late final AnimationController _flash;
  late String _burstIdentity;
  AnimationStatusListener? _flashTick;
  var _flashPulsesLeft = 0;

  @override
  void initState() {
    super.initState();
    _checked = _defaultChecked();
    _burstIdentity = _identityFor(widget.paths);
    _flash = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    HardwareKeyboard.instance.addHandler(_onKey);
    _startFlash();
  }

  @override
  void didUpdateWidget(covariant _SaveToBurstButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.paths, widget.paths)) {
      _checked = _defaultChecked();
      _close();
      final nextId = _identityFor(widget.paths);
      if (nextId != _burstIdentity) {
        _burstIdentity = nextId;
        _startFlash();
      }
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (_flashTick != null) {
      _flash.removeStatusListener(_flashTick!);
      _flashTick = null;
    }
    _flash.dispose();
    _publishConfirm(null);
    _publishDismiss(null);
    _focus.dispose();
    if (_portal.isShowing) _portal.hide();
    super.dispose();
  }

  /// Order-independent id so stepping within a burst does not re-flash.
  static String _identityFor(List<String> paths) {
    final sorted = List<String>.from(paths)..sort();
    return sorted.join('\u0001');
  }

  void _startFlash() {
    if (_flashTick != null) {
      _flash.removeStatusListener(_flashTick!);
      _flashTick = null;
    }
    _flashPulsesLeft = 3;
    _flash.stop();
    _flash.value = 0;
    void tick(AnimationStatus status) {
      if (status == AnimationStatus.completed) {
        _flash.reverse();
      } else if (status == AnimationStatus.dismissed) {
        _flashPulsesLeft--;
        if (_flashPulsesLeft > 0) {
          _flash.forward();
        } else if (_flashTick != null) {
          _flash.removeStatusListener(_flashTick!);
          _flashTick = null;
        }
      }
    }

    _flashTick = tick;
    _flash.addStatusListener(tick);
    _flash.forward();
  }

  /// Every non-Original frame (earlier and later) starts checked.
  Set<String> _defaultChecked() => defaultCheckedBurstExtras(widget.paths);

  int get _count => _checked.length;

  /// Current frame is always included; extras are optional (hold-burst parity).
  bool get _canSave => widget.paths.isNotEmpty;

  /// Total frames that will be written (current + checked extras).
  int get _saveTotal => widget.paths.isEmpty
      ? 0
      : resolveBurstSaveTargets(
          dockPaths: widget.paths,
          checkedExtras: _checked,
        ).length;

  void _publishConfirm(VoidCallback? confirm) {
    widget.onConfirmChanged?.call(confirm);
  }

  void _publishDismiss(VoidCallback? dismiss) {
    widget.onDismissChanged?.call(dismiss);
  }

  bool _committing = false;

  bool _onKey(KeyEvent event) {
    if (!_portal.isShowing) return false;
    if (event is! KeyDownEvent) return false;
    // Enter / ⌘B are owned by the screen handler via [onConfirmChanged] so
    // we never double-commit. Escape closes here.
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    _close();
    return true;
  }

  void _open() {
    if (!_portal.isShowing) {
      _portal.show();
      _focus.requestFocus();
      _publishConfirm(_commit);
      _publishDismiss(_close);
    }
    // Defer rebuild so OverlayPortal show + setState don't race layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _close() {
    if (_portal.isShowing) _portal.hide();
    _publishConfirm(null);
    _publishDismiss(null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _toggleOpen() {
    if (_portal.isShowing) {
      _close();
    } else {
      _open();
    }
  }

  void _toggle(String path) {
    setState(() {
      if (_checked.contains(path)) {
        _checked.remove(path);
      } else {
        _checked.add(path);
      }
    });
  }

  void _selectAll() {
    setState(() => _checked = _defaultChecked());
  }

  void _selectNone() {
    setState(() => _checked = <String>{});
  }

  void _commit() {
    if (_committing || !_canSave || widget.paths.isEmpty) return;
    _committing = true;
    // Only Original + currently checked extras — never deselected frames.
    final paths = resolveBurstSaveTargets(
      dockPaths: widget.paths,
      checkedExtras: Set<String>.from(_checked),
    );
    _close();
    try {
      widget.onSave(paths);
    } finally {
      _committing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomRight,
              followerAnchor: Alignment.topRight,
              offset: const Offset(0, 8),
              child: Focus(
                focusNode: _focus,
                child: _BurstFilmstripPopover(
                  paths: widget.paths,
                  checked: _checked,
                  canSave: _canSave,
                  saveCount: _saveTotal,
                  onToggle: _toggle,
                  onAll: _selectAll,
                  onNone: _selectNone,
                  onSave: _commit,
                ),
              ),
            ),
          ],
        );
      },
      child: CompositedTransformTarget(
        link: _link,
        child: AnimatedBuilder(
          animation: _flash,
          builder: (context, _) {
            return Opacity(
              opacity: _canSave ? 1 : 0.5,
              child: _BarTap(
                tooltip: _canSave
                    ? 'Choose burst frames to save'
                        '${widget.shortcut == null ? '' : '  ·  ${widget.shortcut}'}'
                    : 'Select burst frames to save',
                enabled: true,
                dimWhenDisabled: false,
                onTap: _toggleOpen,
                builder: (hovered, pressed) {
                  final base =
                      pressed || hovered ? _kBurstFillHover : _kBurstFill;
                  final t = _flash.value;
                  final bg = Color.lerp(base, _flashFill, t)!;
                  final outline = Color.lerp(_kBurstInset, _gold, t)!;
                  // No LayoutBuilder here — OverlayPortal + hover setState
                  // otherwise hits debugNeedsLayout asserts (red flashes).
                  return _BarShell(
                    height: _kActionRowHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    background: bg,
                    radius: 8,
                    outline: outline,
                    pressed: pressed,
                    nudge: false,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          PhosphorIconsFill.lightning,
                          size: 13,
                          color: Color.lerp(
                            _gold,
                            ffAdapt(Colors.white),
                            t * 0.45,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Burst',
                          style: _barLabel(FfTokens.nocturneTx, size: 13),
                        ),
                        if (widget.shortcut != null) ...[
                          const SizedBox(width: 6),
                          _ShortcutKeycap(label: widget.shortcut!),
                        ],
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          decoration: BoxDecoration(
                            color: Color.lerp(
                                _gold, ffAdapt(Colors.white), t * 0.35),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '$_count',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              height: 17 / 11,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: _goldInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BurstFilmstripPopover extends StatelessWidget {
  const _BurstFilmstripPopover({
    required this.paths,
    required this.checked,
    required this.canSave,
    required this.saveCount,
    required this.onToggle,
    required this.onAll,
    required this.onNone,
    required this.onSave,
  });

  final List<String> paths;
  final Set<String> checked;
  final bool canSave;
  final int saveCount;
  final ValueChanged<String> onToggle;
  final VoidCallback onAll;
  final VoidCallback onNone;
  final VoidCallback onSave;

  static Color get _gold => ffAdapt(const Color(0xFFE8C547));
  static Color get _goldInk => ffAdapt(const Color(0xFF1A1606));

  @override
  Widget build(BuildContext context) {
    final n = paths.length;
    // 180px cells + 4px gaps — 6 per row, up to 2 rows (12) visible;
    // longer bursts scroll vertically past that.
    const cell = 180.0;
    const gap = 4.0;
    const maxCols = 6;
    const maxVisibleRows = 2;
    const panelPad = 8.0;
    const panelBorder = 1.0; // Border.all on the panel
    final cols = n <= 0 ? 0 : (n < maxCols ? n : maxCols);
    final rows = n <= 0 ? 0 : ((n + maxCols - 1) ~/ maxCols);
    final visibleRows = rows < maxVisibleRows ? rows : maxVisibleRows;
    final gridNaturalWidth = cols <= 0 ? 0.0 : cols * cell + (cols - 1) * gap;
    final maxByScreen = MediaQuery.sizeOf(context).width - 48;
    final stripWidth =
        gridNaturalWidth <= maxByScreen ? gridNaturalWidth : maxByScreen;
    final stripHeight =
        visibleRows <= 0 ? 0.0 : visibleRows * cell + (visibleRows - 1) * gap;
    final scroll = rows > maxVisibleRows;
    // Padding + border both inset content; omit either and the strip overflows.
    final panelWidth = stripWidth + panelPad * 2 + panelBorder * 2;
    final saveLabel = saveCount <= 0
        ? 'Save'
        : 'Save · $saveCount frame${saveCount == 1 ? '' : 's'}';

    final thumbs = <Widget>[
      for (var i = 0; i < paths.length; i++)
        _BurstFrameThumb(
          path: paths[i],
          isCurrent: i == 0,
          selected: i == 0 || checked.contains(paths[i]),
          onTap: i == 0 ? null : () => onToggle(paths[i]),
        ),
    ];

    final grid = Wrap(
      spacing: gap,
      runSpacing: gap,
      children: thumbs,
    );

    return Material(
      color: Colors.transparent,
      child: Container(
        width: panelWidth,
        padding: const EdgeInsets.all(panelPad),
        decoration: BoxDecoration(
          color: _kActionSecondaryBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kActionHairline, width: panelBorder),
          boxShadow: [
            BoxShadow(
              color: ffAdapt(const Color(0x80000000)),
              blurRadius: 32,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  PhosphorIconsFill.lightning,
                  size: 12,
                  color: _gold,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Burst · $n frames',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.88,
                      height: 1,
                      color: FfTokens.nocturneT3,
                    ),
                  ),
                ),
                _GhostChip(label: 'All', onTap: onAll),
                const SizedBox(width: 2),
                _GhostChip(label: 'None', onTap: onNone),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: stripWidth,
              height: stripHeight,
              child: scroll
                  ? SingleChildScrollView(
                      child: SizedBox(
                        width: stripWidth,
                        child: grid,
                      ),
                    )
                  : grid,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Spacer(),
                // Overlay-safe: no Tooltip/_BarTap (those assert under OverlayPortal).
                _OverlaySafeTap(
                  enabled: canSave,
                  onTap: onSave,
                  builder: (hovered, pressed) {
                    final bg = !canSave
                        ? ffAdapt(const Color(0xFF3A3420))
                        : pressed
                            ? ffAdapt(const Color(0xFFC9A93A))
                            : hovered
                                ? ffAdapt(const Color(0xFFF0D15C))
                                : _gold;
                    final fg = canSave ? _goldInk : FfTokens.nocturneT3;
                    return _BarShell(
                      height: _kActionRowHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      background: bg,
                      radius: 8,
                      pressed: pressed,
                      nudge: false,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            PhosphorIconsFill.lightning,
                            size: 13,
                            color: fg,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            saveLabel,
                            style: _barLabel(fg),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Hover tap without Tooltip — safe inside [OverlayPortal] (avoids nested
/// overlay + hover setState `debugNeedsLayout` red flashes).
class _OverlaySafeTap extends StatefulWidget {
  const _OverlaySafeTap({
    required this.enabled,
    required this.onTap,
    required this.builder,
  });

  final bool enabled;
  final VoidCallback? onTap;
  final Widget Function(bool hovered, bool pressed) builder;

  @override
  State<_OverlaySafeTap> createState() => _OverlaySafeTapState();
}

class _OverlaySafeTapState extends State<_OverlaySafeTap> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled
          ? (_) {
              if (!_hovered) setState(() => _hovered = true);
            }
          : null,
      onExit: (_) {
        if (_hovered || _pressed) {
          setState(() {
            _hovered = false;
            _pressed = false;
          });
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: enabled ? widget.onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: widget.builder(enabled && _hovered, enabled && _pressed),
        ),
      ),
    );
  }
}

class _GhostChip extends StatelessWidget {
  const _GhostChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _OverlaySafeTap(
      enabled: true,
      onTap: onTap,
      builder: (hovered, pressed) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color:
                hovered || pressed ? FfTokens.nocturneHv : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              height: 1,
              color: hovered || pressed
                  ? FfTokens.nocturneTx
                  : FfTokens.nocturneT2,
            ),
          ),
        );
      },
    );
  }
}

class _BurstFrameThumb extends StatefulWidget {
  const _BurstFrameThumb({
    required this.path,
    required this.isCurrent,
    required this.selected,
    this.onTap,
  });

  final String path;
  final bool isCurrent;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_BurstFrameThumb> createState() => _BurstFrameThumbState();
}

class _BurstFrameThumbState extends State<_BurstFrameThumb> {
  static Color get _gold => ffAdapt(const Color(0xFFE8C547));
  static Color get _goldInk => ffAdapt(const Color(0xFF1A1606));
  static Color get _nowMount => ffAdapt(const Color(0xFF20313C));
  static Color get _cell => ffAdapt(const Color(0xFF222C39));
  static const _size = 180.0;
  static const _pad = 12.0;
  static const _loupeSize = 78.0;
  static const _magnification = 2.6;

  Offset? _cursor;
  bool _loupeArmed = false;

  Rect get _imageRect =>
      const Rect.fromLTWH(_pad, _pad, _size - _pad * 2, _size - _pad * 2);

  void _toggleLoupe() {
    setState(() {
      _loupeArmed = !_loupeArmed;
      if (!_loupeArmed) _cursor = null;
    });
  }

  void _setCursor(Offset? pos) {
    // Defer — setState from MouseRegion during overlay/layout rebuilds
    // trips LayoutBuilder ('debugNeedsLayout' asserts / red flashes).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (pos == null) {
        if (_cursor == null && !_loupeArmed) return;
        setState(() {
          _cursor = null;
          _loupeArmed = false;
        });
        return;
      }
      if (_cursor == pos) return;
      setState(() => _cursor = pos);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isCurrent = widget.isCurrent;
    final selected = widget.selected;
    final borderColor = isCurrent
        ? FfTokens.nocturneAc
        : selected
            ? _gold
            : ffAdapt(const Color(0x0FE8EEF4));
    final borderWidth = isCurrent || selected ? 1.5 : 1.0;
    Widget thumb = OrientedFilePreview(
      path: widget.path,
      fit: BoxFit.contain,
      cacheWidth: 400,
      filterQuality: FilterQuality.medium,
    );
    if (!isCurrent && !selected) {
      thumb = ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          // Approx grayscale(.6) — HTML unchecked state
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0, 0, 0, 1, 0,
        ]),
        child: Opacity(opacity: 0.35, child: thumb),
      );
    }

    final imageRect = _imageRect;
    final cursor = _cursor;
    final overImage =
        _loupeArmed && cursor != null && imageRect.contains(cursor);
    final sampleAt = overImage
        ? Offset(
            cursor.dx.clamp(imageRect.left, imageRect.right),
            cursor.dy.clamp(imageRect.top, imageRect.bottom),
          )
        : null;

    final cell = SizedBox(
      width: _size,
      height: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: isCurrent ? _nowMount : _cell,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: borderColor, width: borderWidth),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(_pad),
                    child: thumb,
                  ),
                  if (isCurrent)
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: FfTokens.nocturneAc,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          'Original',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.54,
                            height: 1.3,
                            color: ffAdapt(Colors.white),
                          ),
                        ),
                      ),
                    )
                  else
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Container(
                        width: 16,
                        height: 16,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected
                              ? _gold
                              : ffAdapt(const Color(0xFF161C25)),
                          borderRadius: BorderRadius.circular(4),
                          border: selected
                              ? null
                              : Border.all(
                                  color: ffAdapt(const Color(0x40E8EEF4))),
                        ),
                        child: selected
                            ? Icon(
                                PhosphorIconsBold.check,
                                size: 10,
                                color: _goldInk,
                              )
                            : null,
                      ),
                    ),
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleLoupe,
                        child: Container(
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _loupeArmed
                                ? FfTokens.nocturneAc
                                : ffAdapt(const Color(0xCC181D22)),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: _loupeArmed
                                  ? FfTokens.nocturneAc
                                  : ffAdapt(const Color(0x40E8EEF4)),
                            ),
                          ),
                          child: Icon(
                            PhosphorIconsRegular.magnifyingGlass,
                            size: 11,
                            color: _loupeArmed
                                ? ffAdapt(Colors.white)
                                : FfTokens.nocturneT2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (sampleAt != null) _buildLoupe(sampleAt, imageRect),
        ],
      ),
    );

    return MouseRegion(
      cursor: _loupeArmed
          ? SystemMouseCursors.zoomIn
          : (widget.onTap != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic),
      onHover: _loupeArmed ? (event) => _setCursor(event.localPosition) : null,
      onExit: (_) => _setCursor(null),
      child: widget.onTap == null
          ? cell
          : GestureDetector(onTap: widget.onTap, child: cell),
    );
  }

  Widget _buildLoupe(Offset sampleAt, Rect imageRect) {
    const loupe = _loupeSize;
    const mag = _magnification;
    final maxLeft = (_size - loupe - 2).clamp(2.0, double.infinity);
    final maxTop = (_size - loupe - 2).clamp(2.0, double.infinity);
    final left = (sampleAt.dx - loupe / 2).clamp(2.0, maxLeft);
    final top = (sampleAt.dy - loupe / 2).clamp(2.0, maxTop);
    final localX = sampleAt.dx - imageRect.left;
    final localY = sampleAt.dy - imageRect.top;

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: loupe,
          height: loupe,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: ffAdapt(Colors.white).withValues(alpha: 0.92),
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipOval(
            child: ColoredBox(
              color: _cell,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: loupe / 2 - localX * mag,
                    top: loupe / 2 - localY * mag,
                    width: imageRect.width * mag,
                    height: imageRect.height * mag,
                    child: OrientedFilePreview(
                      path: widget.path,
                      fit: BoxFit.fill,
                      cacheWidth: 720,
                      filterQuality: FilterQuality.high,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SavePrevButton extends StatelessWidget {
  const _SavePrevButton({
    required this.tooltip,
    required this.onPressed,
    this.iconOnly = false,
    this.tight = false,
  });

  final String tooltip;
  final VoidCallback? onPressed;

  /// Phone one-row dock: just the ‹.
  final bool iconOnly;

  /// Phone one-row dock: less padding, so the tools keep their size.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    return _BarTap(
      tooltip: tooltip,
      enabled: onPressed != null,
      onTap: onPressed,
      builder: (hovered, pressed) {
        final bg = hovered || pressed ? _kDockBtnBgHover : _kDockBtnBg;
        final ink = hovered || pressed ? _kDockBtnInkHover : _kDockBtnInk;
        return _BarShell(
          height: _kActionRowHeight,
          padding: iconOnly
              ? const EdgeInsets.symmetric(horizontal: 12)
              : tight
                  ? const EdgeInsets.fromLTRB(6, 0, 10, 0)
                  : const EdgeInsets.fromLTRB(14, 0, 16, 0),
          background: bg,
          radius: 12,
          outline: FfTokens.nocturneLn2,
          pressed: pressed,
          nudge: false,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chevron_left_rounded,
                size: iconOnly ? 20 : 16,
                color: ink,
              ),
              if (!iconOnly) ...[
                SizedBox(width: tight ? 2 : 5),
                Text(
                  'Save',
                  style: _barLabel(ink, size: 13, weight: FontWeight.w600),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SaveNextButton extends StatelessWidget {
  const _SaveNextButton({
    required this.tooltip,
    required this.onPressed,
    this.enabled = true,
    this.tight = false,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final bool enabled;

  /// Phone one-row dock: less padding, so the tools keep their size.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    return _BarTap(
      tooltip: tooltip,
      enabled: enabled && onPressed != null,
      onTap: onPressed,
      builder: (hovered, pressed) {
        final bg = hovered || pressed ? _kDockBtnBgHover : _kDockBtnBg;
        final ink = hovered || pressed ? _kDockBtnInkHover : _kDockBtnInk;
        return _BarShell(
          height: _kActionRowHeight,
          padding: tight
              ? const EdgeInsets.fromLTRB(10, 0, 6, 0)
              : const EdgeInsets.fromLTRB(16, 0, 14, 0),
          background: bg,
          radius: 12,
          outline: FfTokens.nocturneLn2,
          pressed: pressed,
          nudge: false,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Save',
                style: _barLabel(ink, size: 13, weight: FontWeight.w600),
              ),
              SizedBox(width: tight ? 2 : 5),
              Icon(Icons.chevron_right_rounded, size: 16, color: ink),
            ],
          ),
        );
      },
    );
  }
}

class _ShortcutKeycap extends StatelessWidget {
  const _ShortcutKeycap({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: ffAdapt(const Color(0x0FE8EEF4)),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ffAdapt(const Color(0x2EE8EEF4))),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: _kSavePrevInk,
          height: 1.2,
        ),
      ),
    );
  }
}

class _ToolGroup extends StatelessWidget {
  const _ToolGroup({
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.pasteEnabled,
    required this.pasteLastShortcut,
    required this.captionHistory,
    this.onCaptionHistorySelect,
    this.onRefresh,
    this.showLabels = false,
    this.width,
  });

  /// When set, the cluster is this wide and its buttons share it evenly.
  final double? width;

  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onPasteLast;
  final bool pasteEnabled;
  final String pasteLastShortcut;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;

  /// Kept for API compat — Refresh moved into the FTP target menu.
  final VoidCallback? onRefresh;
  final bool showLabels;

  static const _labels = ['Copy', 'Paste', 'Paste last', 'History'];
  static const _stackedLabels = ['Copy', 'Paste', 'Last', 'History'];

  /// Width each button needs so its label never clips.
  static List<double> buttonWidths(bool labeled, TextScaler scaler) {
    double text(String s, double size) {
      final p = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: size,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: scaler,
      )..layout();
      final w = p.width;
      p.dispose();
      return w;
    }

    return [
      for (final l in labeled ? _labels : _stackedLabels)
        labeled
            // 6 pad + 21 icon + 6 gap + text + 6 pad
            ? (39 + text(l, 14.5)).ceilToDouble() + 1
            : math.max(_kToolIconSize, (8 + text(l, 12)).ceilToDouble() + 1),
    ];
  }

  /// Narrowest cluster (4 pad each side + 1 border each side).
  static double naturalWidth(bool labeled, TextScaler scaler) =>
      buttonWidths(labeled, scaler).fold(0.0, (a, b) => a + b) + 10;

  @override
  Widget build(BuildContext context) {
    final stretch = width != null;
    final widths = buttonWidths(showLabels, MediaQuery.textScalerOf(context));
    // Spare room is shared evenly, so the longer labels keep their space.
    final extra = stretch
        ? math.max(
            0.0,
            (width! -
                    naturalWidth(
                        showLabels, MediaQuery.textScalerOf(context))) /
                widths.length)
        : 0.0;
    var i = 0;
    Widget cell(Widget child) {
      final w = widths[i++];
      return stretch ? SizedBox(width: w + extra, child: child) : child;
    }

    // Secondary tools sit quietly on the bar — no box. Each button still
    // lights up on hover.
    return Container(
      width: width,
      height: _kActionRowHeight,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.transparent),
      ),
      child: Row(
        mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final b in <Widget>[
            _ToolIconButton(
              icon: PhosphorIconsRegular.copy,
              label: 'Copy',
              stacked: !showLabels,
              tooltip: 'Copy caption',
              onPressed: onCopy,
            ),
            _ToolIconButton(
              icon: PhosphorIconsRegular.clipboardText,
              label: 'Paste',
              stacked: !showLabels,
              tooltip: 'Paste caption',
              onPressed: pasteEnabled ? onPaste : null,
            ),
            _ToolIconButton(
              icon: PhosphorIconsRegular.arrowBendDownLeft,
              label: showLabels ? 'Paste last' : 'Last',
              stacked: !showLabels,
              tooltip: 'Paste last caption ($pasteLastShortcut)',
              onPressed: onPasteLast,
            ),
            _CaptionHistoryButton(
              entries: captionHistory,
              onSelect: onCaptionHistorySelect,
              showLabel: showLabels,
            ),
          ])
            cell(b),
        ],
      ),
    );
  }
}

class _ToolIconButton extends StatelessWidget {
  const _ToolIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.label,
    this.selected = false,
    this.stacked = false,
  });

  final IconData icon;
  final String? label;

  /// Narrow docks: small word under the icon instead of beside it.
  final bool stacked;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final labeled = label != null;
    return _BarTap(
      tooltip: tooltip,
      enabled: onPressed != null,
      onTap: onPressed,
      builder: (hovered, pressed) {
        final active = selected || hovered || pressed;
        final fg = active ? _kDockBtnInkHover : _kDockToolInk;
        return Container(
          width: labeled ? null : _kToolIconSize,
          constraints: stacked && labeled
              ? const BoxConstraints(minWidth: _kToolIconSize)
              : null,
          // Fill the row (inside the group's 1px border) so the hover box
          // and hit area are as big as the bar.
          height: _kActionRowHeight - 2,
          padding: labeled
              ? EdgeInsets.symmetric(horizontal: stacked ? 4 : 6)
              : EdgeInsets.zero,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? _kDockBtnBgHover : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: labeled && stacked
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(height: 1),
                    Text(
                      label!,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: fg,
                        height: 1,
                      ),
                    ),
                  ],
                )
              : labeled
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 21, color: fg),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            label!,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: fg,
                              height: 1,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Icon(icon, size: 22, color: fg),
        );
      },
    );
  }
}

class _CaptionHistoryButton extends StatefulWidget {
  const _CaptionHistoryButton({
    required this.entries,
    this.onSelect,
    this.showLabel = false,
  });

  final List<CaptionHistoryEntry> entries;
  final ValueChanged<CaptionHistoryEntry>? onSelect;
  final bool showLabel;

  @override
  State<_CaptionHistoryButton> createState() => _CaptionHistoryButtonState();
}

class _CaptionHistoryButtonState extends State<_CaptionHistoryButton> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final FocusNode _focus = FocusNode(debugLabel: 'CaptionHistory');
  final GlobalKey _buttonKey = GlobalKey();
  int _keyboardIndex = -1;

  /// Row whose full-size preview was just closed — kept lit so the user can
  /// apply that caption next.
  int _viewedIndex = -1;
  bool _openUp = true;
  bool _openingZoom = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _focus.dispose();
    if (_portal.isShowing) _portal.hide();
    super.dispose();
  }

  bool get _open => _portal.isShowing;

  List<CaptionHistoryEntry> get _entries =>
      widget.entries.take(5).toList(growable: false);

  bool _onKey(KeyEvent event) {
    if (!_open || event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return true;
    }
    final digit = event.logicalKey.keyLabel;
    if (digit.length == 1) {
      final n = int.tryParse(digit);
      if (n != null && n >= 1 && n <= _entries.length) {
        _pick(_entries[n - 1]);
        return true;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _keyboardIndex = (_keyboardIndex + 1).clamp(0, _entries.length - 1);
      });
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _keyboardIndex = (_keyboardIndex - 1).clamp(0, _entries.length - 1);
      });
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_keyboardIndex >= 0 && _keyboardIndex < _entries.length) {
        _pick(_entries[_keyboardIndex]);
        return true;
      }
    }
    return false;
  }

  void _resolveDirection() {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      _openUp = true;
      return;
    }
    final top = box.localToGlobal(Offset.zero).dy;
    _openUp = top > 280;
  }

  void _openMenu({int? focusIndex}) {
    _keyboardIndex = focusIndex ?? -1;
    _resolveDirection();
    if (!_portal.isShowing) {
      _portal.show();
      _focus.requestFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _close({bool clearViewed = true}) {
    if (_portal.isShowing) _portal.hide();
    _keyboardIndex = -1;
    if (clearViewed) _viewedIndex = -1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _pick(CaptionHistoryEntry entry) {
    _close();
    widget.onSelect?.call(entry);
  }

  Future<void> _openZoom(String path, int entryIndex) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty || _openingZoom) return;
    _openingZoom = true;
    // Close first so this menu's ESC handler does not steal the zoom dialog.
    // Keep the viewed index so we can restore + highlight on return.
    _viewedIndex = entryIndex;
    _close(clearViewed: false);
    try {
      await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
      await showCaptionV2Zoom(context, trimmed);
    } finally {
      _openingZoom = false;
    }
    if (!mounted) return;
    _viewedIndex = entryIndex;
    _openMenu(focusIndex: entryIndex);
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor:
                  _openUp ? Alignment.topCenter : Alignment.bottomCenter,
              followerAnchor:
                  _openUp ? Alignment.bottomCenter : Alignment.topCenter,
              offset: Offset(0, _openUp ? -6 : 6),
              child: Focus(
                focusNode: _focus,
                child: _CaptionHistoryMenu(
                  entries: _entries,
                  keyboardIndex: _keyboardIndex,
                  viewedIndex: _viewedIndex,
                  onHoverIndex: (i) {
                    if (_keyboardIndex != i) {
                      setState(() => _keyboardIndex = i);
                    }
                  },
                  onSelect: _pick,
                  onClose: _close,
                  onOpenZoom: _openZoom,
                ),
              ),
            ),
          ],
        );
      },
      child: CompositedTransformTarget(
        link: _link,
        child: KeyedSubtree(
          key: _buttonKey,
          child: _ToolIconButton(
            icon: PhosphorIconsRegular.clockCounterClockwise,
            label: 'History',
            stacked: !widget.showLabel,
            tooltip: 'Caption history',
            selected: open,
            onPressed: widget.onSelect == null ? null : _toggle,
          ),
        ),
      ),
    );
  }
}

class _CaptionHistoryMenu extends StatelessWidget {
  const _CaptionHistoryMenu({
    required this.entries,
    required this.keyboardIndex,
    required this.viewedIndex,
    required this.onHoverIndex,
    required this.onSelect,
    required this.onClose,
    required this.onOpenZoom,
  });

  final List<CaptionHistoryEntry> entries;
  final int keyboardIndex;
  final int viewedIndex;
  final ValueChanged<int> onHoverIndex;
  final ValueChanged<CaptionHistoryEntry> onSelect;
  final VoidCallback onClose;
  final void Function(String path, int entryIndex) onOpenZoom;

  @override
  Widget build(BuildContext context) {
    final maxW = MediaQuery.sizeOf(context).width - 48;
    final width = maxW < 820 ? maxW.clamp(320.0, 820.0) : 820.0;
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.none,
      child: Container(
        clipBehavior: Clip.none,
        width: width,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: _kActionSecondaryBg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ffAdapt(const Color(0x24E8EEF4))),
          boxShadow: [
            BoxShadow(
              color: ffAdapt(const Color(0x8C000000)),
              blurRadius: 44,
              offset: Offset(0, 18),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 4, 4, 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'RECENT CAPTIONS',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.84,
                        color: FfTokens.nocturneT3,
                        height: 1,
                      ),
                    ),
                  ),
                  Text(
                    'Last 5',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.nocturneT3,
                      height: 1,
                    ),
                  ),
                  const SizedBox(width: 4),
                  _OverlaySafeTap(
                    enabled: true,
                    onTap: onClose,
                    builder: (hovered, pressed) {
                      return Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: hovered || pressed
                              ? FfTokens.nocturneSunken
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: PhosphorIcon(
                          PhosphorIconsRegular.x,
                          size: 14,
                          color: hovered || pressed
                              ? FfTokens.nocturneTx
                              : FfTokens.nocturneT3,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (entries.isEmpty) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(9, 8, 9, 12),
                child: Text(
                  'No saved captions yet',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    color: FfTokens.nocturneT3,
                  ),
                ),
              ),
              _captionHistoryFootnote,
            ] else
              _CaptionHistoryLiftColumn(
                liftIndex: keyboardIndex,
                children: [
                  for (var i = 0; i < entries.length; i++)
                    _CaptionHistoryRow(
                      index: i + 1,
                      entry: entries[i],
                      focused: keyboardIndex == i,
                      viewed: viewedIndex == i,
                      onHover: () => onHoverIndex(i),
                      onTap: () => onSelect(entries[i]),
                      onOpenZoom: (path) => onOpenZoom(path, i),
                    ),
                  _captionHistoryFootnote,
                ],
              ),
          ],
        ),
      ),
    );
  }
}

final _captionHistoryFootnote = Container(
  margin: const EdgeInsets.only(top: 3),
  padding: const EdgeInsets.fromLTRB(9, 6, 9, 5),
  decoration: BoxDecoration(
    border: Border(
      top: BorderSide(color: ffAdapt(const Color(0x14E8EEF4))),
    ),
  ),
  child: Text(
    'Template text (dateline, venue, credit) is added automatically',
    style: TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 11,
      color: FfTokens.nocturneT3,
      height: 1.3,
    ),
  ),
);

/// Column that paints [liftIndex] after its siblings so a scaled thumb
/// covers neighboring caption text. Layout order stays top to bottom.
class _CaptionHistoryLiftColumn extends MultiChildRenderObjectWidget {
  const _CaptionHistoryLiftColumn({
    required this.liftIndex,
    required super.children,
  });

  final int liftIndex;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderCaptionHistoryLiftColumn(liftIndex: liftIndex);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCaptionHistoryLiftColumn renderObject,
  ) {
    renderObject.liftIndex = liftIndex;
  }
}

class _CaptionHistoryLiftParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderCaptionHistoryLiftColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CaptionHistoryLiftParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox,
            _CaptionHistoryLiftParentData> {
  _RenderCaptionHistoryLiftColumn({required int liftIndex})
      : _liftIndex = liftIndex;

  int _liftIndex;
  int get liftIndex => _liftIndex;
  set liftIndex(int value) {
    if (_liftIndex == value) return;
    _liftIndex = value;
    markNeedsPaint();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CaptionHistoryLiftParentData) {
      child.parentData = _CaptionHistoryLiftParentData();
    }
  }

  @override
  void performLayout() {
    final maxWidth = constraints.maxWidth;
    final childConstraints = BoxConstraints(
      minWidth: maxWidth.isFinite ? maxWidth : 0,
      maxWidth: maxWidth,
    );
    var y = 0.0;
    var width = 0.0;
    var child = firstChild;
    while (child != null) {
      child.layout(childConstraints, parentUsesSize: true);
      final parentData = child.parentData! as _CaptionHistoryLiftParentData;
      parentData.offset = Offset(0, y);
      y += child.size.height;
      if (child.size.width > width) width = child.size.width;
      child = parentData.nextSibling;
    }
    size = constraints.constrain(
      Size(maxWidth.isFinite ? maxWidth : width, y),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    var index = 0;
    RenderBox? lifted;
    var child = firstChild;
    while (child != null) {
      final parentData = child.parentData! as _CaptionHistoryLiftParentData;
      if (index == _liftIndex) {
        lifted = child;
      } else {
        context.paintChild(child, offset + parentData.offset);
      }
      child = parentData.nextSibling;
      index++;
    }
    if (lifted != null) {
      final parentData = lifted.parentData! as _CaptionHistoryLiftParentData;
      context.paintChild(lifted, offset + parentData.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final children = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      children.add(child);
      child = (child.parentData! as _CaptionHistoryLiftParentData).nextSibling;
    }
    final order = <int>[];
    if (_liftIndex >= 0 && _liftIndex < children.length) {
      order.add(_liftIndex);
    }
    for (var i = children.length - 1; i >= 0; i--) {
      if (i != _liftIndex) order.add(i);
    }
    for (final i in order) {
      final candidate = children[i];
      final parentData = candidate.parentData! as _CaptionHistoryLiftParentData;
      final hit = result.addWithPaintOffset(
        offset: parentData.offset,
        position: position,
        hitTest: (BoxHitTestResult result, Offset transformed) {
          return candidate.hitTest(result, position: transformed);
        },
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _widest((child, width) => child.getMinIntrinsicWidth(width));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _widest((child, width) => child.getMaxIntrinsicWidth(width));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _totalHeight((child) => child.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _totalHeight((child) => child.getMaxIntrinsicHeight(width));

  double _widest(double Function(RenderBox child, double width) measure) {
    var width = 0.0;
    var child = firstChild;
    while (child != null) {
      final childWidth = measure(child, double.infinity);
      if (childWidth > width) width = childWidth;
      child = (child.parentData! as _CaptionHistoryLiftParentData).nextSibling;
    }
    return width;
  }

  double _totalHeight(double Function(RenderBox child) measure) {
    var height = 0.0;
    var child = firstChild;
    while (child != null) {
      height += measure(child);
      child = (child.parentData! as _CaptionHistoryLiftParentData).nextSibling;
    }
    return height;
  }
}

class _CaptionHistoryRow extends StatelessWidget {
  const _CaptionHistoryRow({
    required this.index,
    required this.entry,
    required this.focused,
    required this.viewed,
    required this.onHover,
    required this.onTap,
    required this.onOpenZoom,
  });

  final int index;
  final CaptionHistoryEntry entry;
  final bool focused;
  final bool viewed;
  final VoidCallback onHover;
  final VoidCallback onTap;
  final ValueChanged<String> onOpenZoom;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: _OverlaySafeTap(
        enabled: true,
        onTap: onTap,
        builder: (hovered, pressed) {
          final active = focused || viewed || hovered || pressed;
          return Container(
            clipBehavior: Clip.none,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            decoration: BoxDecoration(
              color: viewed
                  ? ffAdapt(const Color(0x244A7A96))
                  : active
                      ? FfTokens.nocturneSunken
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: viewed
                  ? Border.all(color: ffAdapt(const Color(0x664A7A96)))
                  : null,
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: viewed
                              ? FfTokens.nocturneAc
                              : ffAdapt(const Color(0x1EE8EEF4)),
                        ),
                        color: viewed ? ffAdapt(const Color(0x334A7A96)) : null,
                      ),
                      child: Text(
                        '$index',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: viewed
                              ? FfTokens.nocturneTx
                              : FfTokens.nocturneT3,
                          height: 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const SizedBox(
                      width: _CaptionHistoryThumb._w,
                      height: _CaptionHistoryThumb._h,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: _bodySpans(entry)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${formatCaptionHistoryAgo(entry.savedAt)} ago',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 11,
                        color: FfTokens.nocturneT3,
                        height: 19 / 11,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                // Paint the same thumb last so its hover scale covers the
                // caption words. Layout gap above keeps the row size.
                // left = index (18) + gap (8).
                Positioned(
                  left: 26,
                  top: 0,
                  bottom: 0,
                  width: _CaptionHistoryThumb._w,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onTap: () {},
                      behavior: HitTestBehavior.opaque,
                      child: _CaptionHistoryThumb(
                        path: entry.imagePath,
                        highlighted: viewed,
                        onOpenZoom: () {
                          final path = entry.imagePath?.trim() ?? '';
                          if (path.isEmpty) return;
                          onOpenZoom(path);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static List<InlineSpan> _bodySpans(CaptionHistoryEntry entry) {
    final base = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 15,
      height: 21 / 15,
      color: _kHistoryRest,
      fontWeight: FontWeight.w400,
    );
    final body = entry.body;
    if (body.isEmpty) return [TextSpan(text: '', style: base)];

    final players = entry.playersText.trim();
    final verb = entry.verbText.trim();
    if (players.isEmpty && verb.isEmpty) {
      return [TextSpan(text: body, style: base)];
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    void emitPlain(int end) {
      if (end <= cursor) return;
      spans.add(TextSpan(text: body.substring(cursor, end), style: base));
      cursor = end;
    }

    void emitMatch(String needle, TextStyle style) {
      if (needle.isEmpty || cursor >= body.length) return;
      final from = body.toLowerCase().indexOf(needle.toLowerCase(), cursor);
      if (from < 0) return;
      emitPlain(from);
      spans.add(
        TextSpan(
          text: body.substring(from, from + needle.length),
          style: style,
        ),
      );
      cursor = from + needle.length;
    }

    emitMatch(
      players,
      base.copyWith(color: ffAdapt(Colors.white), fontWeight: FontWeight.w500),
    );
    emitMatch(
      verb,
      base.copyWith(color: _kVerbAccent, fontWeight: FontWeight.w400),
    );
    emitPlain(body.length);
    return spans.isEmpty ? [TextSpan(text: body, style: base)] : spans;
  }
}

class _CaptionHistoryThumb extends StatefulWidget {
  const _CaptionHistoryThumb({
    this.path,
    this.highlighted = false,
    this.onOpenZoom,
  });

  final String? path;
  final bool highlighted;
  final VoidCallback? onOpenZoom;

  static const double _w = 100;
  static const double _h = 70;

  /// In-place scale of this same thumb. No second preview.
  static const double _previewScale = 2.65;

  @override
  State<_CaptionHistoryThumb> createState() => _CaptionHistoryThumbState();
}

class _CaptionHistoryThumbState extends State<_CaptionHistoryThumb> {
  bool _hover = false;
  // existsSync is a blocking stat — cache per path so hover/parent rebuilds
  // don't hit the filesystem on the UI thread every frame.
  String? _existsPath;
  bool _existsCached = false;

  @override
  Widget build(BuildContext context) {
    final filePath = widget.path?.trim() ?? '';
    if (filePath != _existsPath) {
      _existsPath = filePath;
      _existsCached = filePath.isNotEmpty && File(filePath).existsSync();
    }
    final exists = _existsCached;
    final canZoom = exists && widget.onOpenZoom != null;
    final ring = widget.highlighted
        ? FfTokens.nocturneAc
        : _hover
            ? ffAdapt(const Color(0x66E8EEF4))
            : ffAdapt(const Color(0x1EE8EEF4));

    final tile = SizedBox(
      width: _CaptionHistoryThumb._w,
      height: _CaptionHistoryThumb._h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: ring,
                  width: widget.highlighted || _hover ? 1.5 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ColoredBox(
                  color: ffAdapt(const Color(0xFF222C39)),
                  child: exists
                      ? OrientedFilePreview(
                          path: filePath,
                          fit: BoxFit.cover,
                          cacheWidth: 320,
                          filterQuality: FilterQuality.medium,
                        )
                      : filePath.isEmpty
                          ? null
                          : Center(
                              child: PhosphorIcon(
                                PhosphorIconsRegular.imageBroken,
                                size: 14,
                                color: FfTokens.nocturneT3,
                              ),
                            ),
                ),
              ),
            ),
          ),
          if (canZoom)
            Positioned(
              right: -2,
              bottom: -2,
              child: IgnorePointer(
                child: Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _hover || widget.highlighted
                        ? FfTokens.nocturneAc
                        : ffAdapt(const Color(0xE0181D22)),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: _hover || widget.highlighted
                          ? FfTokens.nocturneAc
                          : ffAdapt(const Color(0x40E8EEF4)),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: ffAdapt(const Color(0x66000000)),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: PhosphorIcon(
                    PhosphorIconsRegular.magnifyingGlass,
                    size: 11,
                    color: _hover || widget.highlighted
                        ? ffAdapt(Colors.white)
                        : FfTokens.nocturneTx,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return MouseRegion(
      cursor: canZoom ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: exists ? (_) => setState(() => _hover = true) : null,
      onExit: (_) {
        if (_hover) setState(() => _hover = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canZoom ? widget.onOpenZoom : null,
        child: Transform.scale(
          scale: _hover ? _CaptionHistoryThumb._previewScale : 1,
          alignment: Alignment.center,
          filterQuality: _hover ? FilterQuality.medium : FilterQuality.none,
          child: tile,
        ),
      ),
    );
  }
}

class _FtpGroup extends StatelessWidget {
  const _FtpGroup({
    required this.narrow,
    required this.label,
    required this.enabled,
    required this.onTransmit,
    this.onHistory,
    this.onRefresh,
    this.shortcut,
  });

  final bool narrow;
  final String label;
  final bool enabled;
  final VoidCallback? onTransmit;
  final VoidCallback? onHistory;
  final VoidCallback? onRefresh;
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final send = _FtpSendButton(
      label: label,
      enabled: enabled,
      expand: narrow,
      onPressed: onTransmit,
      onHistory: onHistory,
      onRefresh: onRefresh,
      shortcut: shortcut,
    );
    return Row(
      mainAxisSize: narrow ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (narrow) Expanded(child: send) else send,
      ],
    );
  }
}

class _FtpProgressTrack extends StatelessWidget {
  const _FtpProgressTrack({
    required this.active,
    required this.queued,
    this.progress,
    this.batchIndex = 0,
    this.batchTotal = 0,
    this.onTap,
  });

  final bool active;
  final double? progress;
  final int queued;
  final int batchIndex;
  final int batchTotal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!active) return const SizedBox(height: _kActionChipHeight);
    final value = (progress ?? 0).clamp(0.0, 1.0);
    final percent = '${(value * 100).round()}%';
    final showQueue = queued > 0 && batchTotal > 1 && batchIndex > 0;
    final sendingStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: FfTokens.nocturneT2,
      height: 1,
    );
    final percentStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: FfTokens.nocturneTx,
      height: 1,
    );
    final status = SizedBox(
      height: _kActionChipHeight,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'Sending', style: sendingStyle),
                  const TextSpan(text: '  '),
                  TextSpan(text: percent, style: percentStyle),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (showQueue) ...[
              const SizedBox(height: 3),
              Text(
                'Picture $batchIndex of $batchTotal',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: FfTokens.nocturneT3,
                  height: 1,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return status;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: status),
    );
  }
}

/// FTP button while an upload runs: fills left to right with batch progress,
/// reads "Sending 2 of 5 · 42%", and has a stop button attached on the right.
/// Numbers for the FTP info box beside the FTP button.
class FtpInfoSummary {
  const FtpInfoSummary({
    required this.profile,
    required this.sent,
    required this.toSend,
    required this.failed,
    this.onTap,
    this.justSentCount = 0,
    this.justSentAt,
    this.justSentPath,
    this.justSentElapsed,
  });

  /// Files in the batch that just finished, and when it finished. The info
  /// box briefly turns into a "Sent" notice while this is recent.
  final int justSentCount;
  final DateTime? justSentAt;
  final String? justSentPath;
  final Duration? justSentElapsed;

  /// How long the "Sent" notice stays up.
  static const justSentFor = Duration(seconds: 4);

  bool get showsJustSent {
    final at = justSentAt;
    if (at == null || justSentCount <= 0) return false;
    return DateTime.now().difference(at) < justSentFor;
  }

  /// FTP profile name, or empty when none is set up.
  final String profile;
  final int sent;

  /// Captioned but not sent yet.
  final int toSend;

  /// Failed in the last batch and not resent yet.
  final int failed;

  /// Opens the FTP history.
  final VoidCallback? onTap;
}

/// Two-line FTP summary: destination on top, counts below.
/// Shows the info box only when the space it is given can hold it.
class _FtpInfoFit extends StatelessWidget {
  const _FtpInfoFit({
    required this.info,
    this.height,
    this.radius,
    this.plain = false,
    this.fill = false,
  });

  final FtpInfoSummary info;
  final bool plain;

  /// Stretch to the width given, History button at the far end.
  final bool fill;

  /// Box height and corner radius; default to the dock's action row.
  final double? height;
  final double? radius;

  /// Box width with the full profile, counts and the full History chip.
  static double naturalWidth(FtpInfoSummary info, TextScaler scaler) {
    final text = _FtpInfoBox.textWidth(info, scaler);
    // Matches build(): 12 pad + text + 10 gap + 36 history icon + 5 pad +
    // 2 border. Over-reserving here left a gap between Save » and the pill.
    return 12 + text + 10 + 36 + 5 + 2;
  }

  /// Narrowest box that still shows the profile start and all counts.
  static double minWidth(FtpInfoSummary info, TextScaler scaler) {
    // Profile may shrink to "FTP: Pho…" (~64pt); counts never clip.
    final text = _FtpInfoBox.textWidth(info, scaler, maxProfile: 64);
    return math.max(_kApproxFtpInfoWidth, 12 + text + 12 + 2);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < minWidth(info, MediaQuery.textScalerOf(context))) {
          return const SizedBox.shrink();
        }
        // History button: a boxed icon, dropped last when tight (the whole
        // panel still opens history). Measured, so the counts are never
        // squeezed to make room for it.
        // 12 left pad + text + 10 gap + chip + 5 right pad (+2 border).
        final shortText = _FtpInfoBox.textWidth(
          info,
          MediaQuery.textScalerOf(context),
          maxProfile: 64,
        );
        final roomShortProfile = box.maxWidth - 12 - shortText - 10 - 5 - 2;
        // The profile name ellipsizes before the History button drops.
        final history = info.onTap == null
            ? _FtpHistoryButtonSize.none
            : roomShortProfile >= 38
                ? _FtpHistoryButtonSize.icon
                : _FtpHistoryButtonSize.none;
        return _FtpInfoBox(
          info: info,
          history: history,
          height: height,
          radius: radius,
          plain: plain,
          fill: fill,
        );
      },
    );
  }
}

/// The FTP summary box (destination, sent / to-send counts, History) on
/// its own, for layouts without the full dock (the Firebar layout).
class FtpInfoBar extends StatelessWidget {
  const FtpInfoBar({
    super.key,
    required this.info,
    this.height,
    this.radius,
    this.plain = false,
    this.fill = false,
  });

  final FtpInfoSummary info;

  /// Stretch to the width given, History button at the far end.
  final bool fill;

  /// No fill of its own (sits in a tray that has one); hover still shows.
  final bool plain;

  /// Match the row it sits in (defaults to the dock's row height).
  final double? height;
  final double? radius;

  @override
  Widget build(BuildContext context) => _FtpInfoFit(
        info: info,
        height: height,
        radius: radius,
        plain: plain,
        fill: fill,
      );
}

enum _FtpHistoryButtonSize { none, icon }

class _FtpInfoBox extends StatelessWidget {
  const _FtpInfoBox({
    required this.info,
    this.history = _FtpHistoryButtonSize.none,
    this.height,
    this.radius,
    this.plain = false,
    this.fill = false,
  });

  /// Stretch to the width given, History button at the far end.
  final bool fill;

  final bool plain;
  final FtpInfoSummary info;
  final _FtpHistoryButtonSize history;
  final double? height;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final hasProfile = info.profile.trim().isNotEmpty;
    return _build(hasProfile, _countsSpan(info, phone: _phone));
  }

  /// The phone's blue bar: light words, no etching (grey vanished on it).
  static const _phoneWord = Color(0xFFC3D2E2);
  static const _phoneName = Color(0xFFF2F7FC);

  static TextStyle _style(
    Color color, {
    FontWeight weight = FontWeight.w500,
    bool phone = false,
  }) =>
      TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        fontWeight: weight,
        color: color,
        height: 1.1,
        fontFeatures: const [FontFeature.tabularFigures()],
        // Etched into the bar: a dark lip above the glyphs and a faint
        // light catch below, as if cut into the surface.
        shadows: phone
            ? null
            : [
                Shadow(
                    color: ffAdapt(const Color(0xCC000000)),
                    offset: Offset(0, -1)),
                Shadow(
                    color: ffAdapt(const Color(0x1FFFFFFF)),
                    offset: Offset(0, 1)),
              ],
      );

  static String _profileText(FtpInfoSummary info) =>
      info.profile.trim().isNotEmpty ? info.profile.trim() : 'No profile';

  /// "FTP:" quiet, profile name bright.
  static TextSpan _profileSpan(FtpInfoSummary info, {bool phone = false}) {
    final hasProfile = info.profile.trim().isNotEmpty;
    return TextSpan(children: [
      TextSpan(
        text: 'FTP: ',
        style: _style(
          phone ? _phoneWord : FfTokens.nocturneT3,
          weight: FontWeight.w600,
          phone: phone,
        ),
      ),
      TextSpan(
        text: _profileText(info),
        style: _style(
          phone
              ? _phoneName
              : hasProfile
                  ? FfTokens.nocturneTx
                  : FfTokens.nocturneT2,
          weight: FontWeight.w600,
          phone: phone,
        ),
      ),
    ]);
  }

  /// Natural width of the panel's widest line.
  static double textWidth(
    FtpInfoSummary info,
    TextScaler scaler, {
    double? maxProfile,
  }) {
    double w(InlineSpan span) {
      final p = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: scaler,
      )..layout();
      final width = p.width;
      p.dispose();
      return width;
    }

    final profile = w(_profileSpan(info));
    final counts = w(_countsSpan(info));
    // One line: profile, divider (10 + 1 + 10), counts. [maxProfile] caps the
    // profile part for the smallest useful box (profile ellipsizes first).
    final shownProfile =
        maxProfile == null ? profile : math.min(profile, maxProfile);
    // + 14 for the status dot and its gap.
    return (shownProfile + 21 + counts + 14).ceilToDouble() + 1;
  }

  static TextSpan _countsSpan(FtpInfoSummary info, {bool phone = false}) {
    TextStyle style(Color color, {FontWeight weight = FontWeight.w500}) =>
        _style(color, weight: weight, phone: phone);
    final word3 = phone ? _phoneWord : FfTokens.nocturneT3;
    // Numbers bright, words quiet: one color, no traffic lights.
    InlineSpan count(int n, String word) => TextSpan(children: [
          TextSpan(
            text: '$n',
            style: style(FfTokens.nocturneTx, weight: FontWeight.w600),
          ),
          TextSpan(text: ' $word', style: style(word3)),
        ]);
    final sep = TextSpan(text: '  ·  ', style: style(word3));
    final counts = <InlineSpan>[
      count(info.sent, 'sent'),
      sep,
      count(info.toSend, 'to send'),
      sep,
      // Always shown; a failure is the one thing worth color.
      if (info.failed > 0)
        TextSpan(
          text: '${info.failed} failed',
          style: style(FfTokens.danger, weight: FontWeight.w600),
        )
      else
        count(0, 'failed'),
    ];
    return TextSpan(children: counts);
  }

  /// Green when ready, red when a file failed, grey with no profile.
  static Widget _statusDot(FtpInfoSummary info) {
    final hasProfile = info.profile.trim().isNotEmpty;
    final color = !hasProfile
        ? FfTokens.nocturneT3
        : info.failed > 0
            ? FfTokens.danger
            : _kFtpOk;
    return Container(
      width: 7,
      height: 7,
      margin: const EdgeInsets.only(right: 7),
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: hasProfile
            ? [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 6)]
            : null,
      ),
    );
  }

  /// The bar across the phone's header.
  bool get _phone => fill && plain;

  Widget _build(bool hasProfile, TextSpan counts) {
    TextStyle style(Color color, {FontWeight weight = FontWeight.w500}) =>
        _style(color, weight: weight);
    return _BarTap(
      tooltip: 'View FTP history',
      semanticLabel: 'FTP info',
      enabled: info.onTap != null,
      dimWhenDisabled: false,
      onTap: info.onTap,
      builder: (hovered, pressed) {
        return Container(
          height: height ?? _kActionRowHeight,
          padding: EdgeInsets.fromLTRB(
              12, 0, history == _FtpHistoryButtonSize.none ? 12 : 5, 0),
          decoration: BoxDecoration(
            color: hovered
                ? FfTokens.nocturneSunken
                : (plain ? Colors.transparent : _kActionSecondaryBg),
            borderRadius: BorderRadius.circular(radius ?? 10),
            border: Border.all(
              color: plain ? Colors.transparent : _kActionHairline,
            ),
          ),
          child: _JustSentSwap(
            info: info,
            normal: Row(
              mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
              // Filling: status on the left, History at the far end.
              mainAxisAlignment: fill
                  ? MainAxisAlignment.spaceBetween
                  : MainAxisAlignment.start,
              children: [
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _statusDot(info),
                      // Profile gives way (ellipsis) before the counts do.
                      Flexible(
                        child: Text.rich(
                          _profileSpan(info, phone: _phone),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: _kActionHairline,
                      ),
                      Text.rich(counts, maxLines: 1, softWrap: false),
                    ],
                  ),
                ),
                if (history != _FtpHistoryButtonSize.none) ...[
                  const SizedBox(width: 10),
                  _FtpHistoryChip(lit: hovered, phone: _phone),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Swaps the FTP info for a short "Sent" notice (check, last frame,
/// count, time taken) right after a batch finishes, then swaps back.
class _JustSentSwap extends StatefulWidget {
  const _JustSentSwap({required this.info, required this.normal});

  final FtpInfoSummary info;
  final Widget normal;

  @override
  State<_JustSentSwap> createState() => _JustSentSwapState();
}

class _JustSentSwapState extends State<_JustSentSwap> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _scheduleEnd() {
    _timer?.cancel();
    final at = widget.info.justSentAt;
    if (at == null) return;
    final left = FtpInfoSummary.justSentFor - DateTime.now().difference(at);
    if (left <= Duration.zero) return;
    _timer = Timer(left, () {
      if (mounted) setState(() {});
    });
  }

  static String _elapsed(Duration d) {
    final ms = d.inMilliseconds;
    if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)}s';
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m}m ${s.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final showing = info.showsJustSent;
    if (showing) _scheduleEnd();
    final path = info.justSentPath?.trim() ?? '';
    final elapsed = info.justSentElapsed;
    final profile = info.profile.trim();
    final sent = Row(
      key: const ValueKey('just-sent'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: _kFtpOk,
            shape: BoxShape.circle,
          ),
          child: Icon(
            PhosphorIconsBold.check,
            size: 10,
            color: ffAdapt(const Color(0xFF0B2A18)),
          ),
        ),
        if (path.isNotEmpty) ...[
          const SizedBox(width: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: 30,
              height: 20,
              child: OrientedFilePreview(
                path: path,
                fit: BoxFit.cover,
                cacheWidth: 120,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        Flexible(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                text: info.justSentCount == 1
                    ? 'Sent'
                    : 'Sent ${info.justSentCount}',
                style: _FtpInfoBox._style(
                  FfTokens.nocturneTx,
                  weight: FontWeight.w600,
                ),
              ),
              if (profile.isNotEmpty)
                TextSpan(
                  text: ' to $profile',
                  style: _FtpInfoBox._style(FfTokens.nocturneT2),
                ),
              if (elapsed != null)
                TextSpan(
                  text: '  ·  ${_elapsed(elapsed)}',
                  style: _FtpInfoBox._style(FfTokens.nocturneT3),
                ),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.25),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: showing
          ? sent
          : KeyedSubtree(key: const ValueKey('info'), child: widget.normal),
    );
  }
}

/// The History button inside the FTP info panel: an icon in a small boxed
/// container. Visual only: the whole panel is the tap target, so hovering
/// anywhere lights it.
class _FtpHistoryChip extends StatelessWidget {
  const _FtpHistoryChip({required this.lit, this.phone = false});

  /// On the phone's blue bar: blue glass, light icon.
  final bool phone;

  final bool lit;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: phone ? 34 : 36,
      height: phone ? 20 : 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: phone
            ? const Color(0x3394C3E8)
            : lit
                ? FfTokens.nocturneBg
                : FfTokens.nocturneSunken,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: lit
              ? ffAdapt(const Color(0x59FFFFFF))
              : ffAdapt(const Color(0x38FFFFFF)),
        ),
      ),
      child: Icon(
        PhosphorIconsRegular.clockCounterClockwise,
        size: 14,
        color: phone
            ? _FtpInfoBox._phoneName
            : lit
                ? FfTokens.nocturneTx
                : FfTokens.nocturneT2,
        semanticLabel: 'View history',
      ),
    );
  }
}

class _FtpSendingButton extends StatelessWidget {
  const _FtpSendingButton({
    required this.progress,
    required this.batchIndex,
    required this.batchTotal,
    required this.stopping,
    required this.compact,
    this.thumbPath,
    this.onOpen,
    this.onStop,
  });

  /// Photo on the wire right now; shown at the left of the button.
  final String? thumbPath;

  final double progress;
  final int batchIndex;
  final int batchTotal;
  final bool stopping;
  final bool compact;
  final VoidCallback? onOpen;
  final VoidCallback? onStop;

  static Color get _fill => ffAdapt(const Color(0xFF2F5670));
  static Color get _fillEdge => ffAdapt(const Color(0xFF4A7A96));

  bool get _hasThumb => !stopping && (thumbPath?.trim().isNotEmpty ?? false);

  String get _label {
    if (stopping) return 'Stopping…';
    final pct = '${(progress.clamp(0.0, 1.0) * 100).round()}%';
    if (batchTotal > 1 && batchIndex > 0) {
      return compact
          ? '$batchIndex/$batchTotal · $pct'
          : 'Sending $batchIndex of $batchTotal · $pct';
    }
    return compact ? pct : 'Sending · $pct';
  }

  @override
  Widget build(BuildContext context) {
    final value = stopping ? 0.0 : progress.clamp(0.0, 1.0);
    final body = _BarTap(
      tooltip: 'Show upload queue',
      semanticLabel: 'FTP upload progress',
      enabled: onOpen != null,
      dimWhenDisabled: false,
      onTap: onOpen,
      builder: (hovered, pressed) {
        return Container(
          width: (compact ? 116 : 212) + (_hasThumb ? 6 : 0),
          height: _kActionRowHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: hovered ? FfTokens.nocturneSunken : _kActionSecondaryBg,
            borderRadius:
                const BorderRadius.horizontal(left: Radius.circular(10)),
            border: Border.all(color: _kActionHairline),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: value),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  builder: (context, v, _) => FractionallySizedBox(
                    widthFactor: v,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _fill,
                        border: Border(
                          right: BorderSide(color: _fillEdge, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(_hasThumb ? 4 : 12, 0, 12, 0),
                child: Row(
                  children: [
                    if (_hasThumb) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 26,
                          height: 26,
                          child: OrientedFilePreview(
                            path: thumbPath!.trim(),
                            fit: BoxFit.cover,
                            cacheWidth: 96,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                      ),
                    ] else
                      Icon(
                        stopping
                            ? PhosphorIconsRegular.hourglassMedium
                            : PhosphorIconsRegular.rocketLaunch,
                        size: 15,
                        color: FfTokens.nocturneTx,
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: _barLabel(
                          FfTokens.nocturneTx,
                          size: 13,
                          weight: FontWeight.w600,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    final stop = _BarTap(
      tooltip: stopping ? 'Stopping…' : 'Stop upload',
      semanticLabel: 'Stop upload',
      enabled: onStop != null && !stopping,
      onTap: onStop,
      builder: (hovered, pressed) {
        return Container(
          width: _kActionRowHeight,
          height: _kActionRowHeight,
          decoration: BoxDecoration(
            color: hovered ? FfTokens.dangerBg : _kActionSecondaryBg,
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(10)),
            border: Border(
              top: BorderSide(
                color: hovered ? FfTokens.dangerBorder : _kActionHairline,
              ),
              right: BorderSide(
                color: hovered ? FfTokens.dangerBorder : _kActionHairline,
              ),
              bottom: BorderSide(
                color: hovered ? FfTokens.dangerBorder : _kActionHairline,
              ),
            ),
          ),
          child: Icon(
            PhosphorIconsBold.x,
            size: 14,
            color: FfTokens.danger,
          ),
        );
      },
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [body, stop],
    );
  }
}

class _FtpSendButton extends StatelessWidget {
  const _FtpSendButton({
    required this.label,
    required this.enabled,
    required this.expand,
    required this.onPressed,
    this.onHistory,
    this.onRefresh,
    this.shortcut,
  });

  final String label;
  final bool enabled;
  final bool expand;
  final VoidCallback? onPressed;
  final VoidCallback? onHistory;
  final VoidCallback? onRefresh;
  final String? shortcut;

  String get _destination {
    final trimmed = label.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'ftp') return '';
    // The profile name lives in the FTP info box now.
    if (lower.startsWith('ftp:')) return '';
    if (lower.startsWith('ftp ')) return trimmed.substring(4).trim();
    return trimmed;
  }

  Future<void> _openMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final size = box.size;
    final action = await showFfPopover<String>(
      context: context,
      globalPosition: Offset(origin.dx, origin.dy + size.height + 4),
      width: 190,
      builder: (context, close) => Padding(
        padding: const EdgeInsets.all(5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onRefresh != null)
              FfMenuActionRow(
                icon: PhosphorIconsRegular.arrowsClockwise,
                label: 'Refresh caption',
                onTap: () => close('refresh'),
              ),
            if (onHistory != null)
              FfMenuActionRow(
                icon: PhosphorIconsRegular.clockCounterClockwise,
                label: 'FTP history',
                onTap: () => close('history'),
              ),
          ],
        ),
      ),
    );
    if (action == 'refresh') {
      onRefresh?.call();
    } else if (action == 'history') {
      onHistory?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSend = enabled && onPressed != null;
    final status = _destination;
    final tip = shortcut == null
        ? (status.isEmpty ? 'FTP' : 'FTP · $status')
        : 'FTP · $shortcut';
    final hasMenu = onRefresh != null || onHistory != null;

    return _BarTap(
      tooltip: tip,
      semanticLabel: 'FTP',
      enabled: canSend || hasMenu,
      onTap: canSend
          ? onPressed
          : (hasMenu
              ? () {
                  unawaited(_openMenu(context));
                }
              : null),
      builder: (hovered, pressed) {
        final bg = hovered || pressed ? _kDockBtnBgHover : _kDockBtnBg;
        final ink = hovered || pressed ? _kDockBtnInkHover : _kDockBtnInk;
        final shell = _BarShell(
          height: _kActionRowHeight,
          width: expand ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          background: bg,
          radius: 12,
          outline: FfTokens.nocturneLn2,
          pressed: pressed,
          nudge: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Icon(Icons.rocket_launch_rounded, size: 15, color: ink),
              const SizedBox(width: 6),
              Text(
                'FTP',
                style: _barLabel(ink, size: 13, weight: FontWeight.w600),
              ),
              if (status.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    status,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: _barLabel(
                      FfTokens.nocturneT2,
                      size: 13,
                      weight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
        if (!hasMenu) return shell;
        // Secondary click opens the menu (Refresh / FTP history).
        return GestureDetector(
          onSecondaryTap: () => unawaited(_openMenu(context)),
          onLongPress: () => unawaited(_openMenu(context)),
          child: shell,
        );
      },
    );
  }
}

class _BarTap extends StatefulWidget {
  const _BarTap({
    required this.tooltip,
    required this.enabled,
    required this.onTap,
    required this.builder,
    this.semanticLabel,
    this.dimWhenDisabled = true,
  });

  final String tooltip;

  /// VoiceOver / test label. Defaults to [tooltip].
  final String? semanticLabel;
  final bool enabled;
  final bool dimWhenDisabled;
  final VoidCallback? onTap;
  final Widget Function(bool hovered, bool pressed) builder;

  @override
  State<_BarTap> createState() => _BarTapState();
}

class _BarTapState extends State<_BarTap> {
  bool _hovered = false;
  bool _pressed = false;

  void _setHover(bool hovered) {
    // Defer past the current frame so OverlayPortal/Tooltip updates don't
    // collide with LayoutBuilder scheduleLayoutCallback asserts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_hovered == hovered && (hovered || !_pressed)) return;
      setState(() {
        _hovered = hovered;
        if (!hovered) _pressed = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel ?? widget.tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.tooltip,
        child: Opacity(
          opacity: enabled || !widget.dimWhenDisabled ? 1 : 0.4,
          child: MouseRegion(
            cursor:
                enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            onEnter: enabled ? (_) => _setHover(true) : null,
            onExit: (_) => _setHover(false),
            child: GestureDetector(
              onTapDown:
                  enabled ? (_) => setState(() => _pressed = true) : null,
              onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
              onTapCancel:
                  enabled ? () => setState(() => _pressed = false) : null,
              onTap: enabled ? widget.onTap : null,
              child: widget.builder(enabled && _hovered, enabled && _pressed),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarShell extends StatelessWidget {
  const _BarShell({
    required this.height,
    required this.padding,
    required this.pressed,
    required this.child,
    this.background,
    this.gradient,
    this.width,
    this.outline,
    this.glow,
    this.radius = 9,
    this.nudge = true,
  });

  final double height;
  final double? width;
  final EdgeInsets padding;
  final Color? background;
  final Gradient? gradient;
  final bool pressed;
  final Widget child;
  final Color? outline;
  final Color? glow;
  final double radius;
  final bool nudge;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      transform: Matrix4.translationValues(0, pressed && nudge ? 1 : 0, 0),
      height: height,
      width: width,
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? background : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: outline == null ? null : Border.all(color: outline!),
        boxShadow: glow == null
            ? null
            : [
                BoxShadow(
                  color: glow!,
                  blurRadius: 16,
                  spreadRadius: 0,
                ),
              ],
      ),
      // Hug the content when no width is given: a plain centre alignment
      // made Save ‹ / Save › stretch edge to edge under the loose width of
      // the narrow (wrapping) dock, e.g. beside the Firebar.
      child: Center(widthFactor: width == null ? 1 : null, child: child),
    );
  }
}

TextStyle _barLabel(
  Color color, {
  FontWeight weight = FontWeight.w600,
  double size = 13,
}) {
  return TextStyle(
    fontFamily: FfTokens.fontFamily,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: 1,
  );
}

class FtpModeToggle extends StatelessWidget {
  const FtpModeToggle({
    super.key,
    required this.enabled,
    required this.tokens,
    required this.onChanged,
  });

  final bool enabled;
  final FfTokens tokens;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: enabled
          ? 'FTP mode on — FTP buttons and shortcuts are available'
          : 'FTP mode off — FTP buttons and shortcuts are hidden',
      waitDuration: const Duration(milliseconds: 400),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'FTP Mode',
            style: tokens.metaStyle.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 2),
          Transform.scale(
            scale: 0.55,
            alignment: Alignment.centerLeft,
            child: Switch.adaptive(
              value: enabled,
              onChanged: onChanged,
              activeTrackColor: tokens.accent,
              inactiveTrackColor: tokens.hover,
              thumbColor: const WidgetStatePropertyAll(Colors.white),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pinned bottom dock: modes, destination, queue, Transmit, Save & next.
///
/// Primary actions are always OUTLINED (accent border, transparent fill).
class TransmitDock extends StatelessWidget {
  const TransmitDock({
    super.key,
    this.modesLabel,
    this.sessionMeta,
    this.sentCount,
    this.savedCount,
    this.todoCount,
    this.destination,
    this.queueLabel,
    this.onPastePrevious,
    this.onCopy,
    this.onPaste,
    this.pasteEnabled = true,
    this.onTransmit,
    this.onSaveNext,
    this.transmitEnabled = true,
    this.saveNextEnabled = true,
  });

  /// e.g. "Modes 2 on"
  final String? modesLabel;

  /// e.g. "Burst detection"
  final String? sessionMeta;

  final int? sentCount;
  final int? savedCount;
  final int? todoCount;

  /// e.g. "Photoshelter · FTP"
  final String? destination;

  /// e.g. "4 queued · last sent 7:08 PM"
  final String? queueLabel;

  final VoidCallback? onPastePrevious;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final bool pasteEnabled;
  final VoidCallback? onTransmit;
  final VoidCallback? onSaveNext;
  final bool transmitEnabled;
  final bool saveNextEnabled;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final isMobile = MediaQuery.sizeOf(context).width < 1100;
    final btnMinH = isMobile ? FfTokens.hitDockButtonMobile : 32.0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.divider)),
      ),
      child: Row(
        children: [
          if (sentCount != null && savedCount != null && todoCount != null) ...[
            Text('SESSION', style: t.microStyle),
            const SizedBox(width: 12),
            _SessionCount(
              state: FrameState.sent,
              label: '$sentCount sent',
              tokens: t,
            ),
            const SizedBox(width: 14),
            _SessionCount(
              state: FrameState.saved,
              label: '$savedCount saved',
              tokens: t,
            ),
            const SizedBox(width: 14),
            _SessionCount(
              state: FrameState.todo,
              label: '$todoCount to do',
              tokens: t,
            ),
          ] else if (modesLabel != null) ...[
            Text(modesLabel!, style: t.secondaryLabelStyle),
          ],
          if (sessionMeta != null)
            Flexible(
              child: Text(
                sessionMeta!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.metaStyle,
              ),
            ),
          const Spacer(),
          if (destination != null) ...[
            Text(destination!, style: t.secondaryLabelStyle),
            const SizedBox(width: 12),
          ],
          if (queueLabel != null) ...[
            Text(queueLabel!, style: t.metaStyle),
            const SizedBox(width: 16),
          ],
          if (onCopy != null) ...[
            _UtilityButton(
              label: 'Copy',
              tokens: t,
              onPressed: onCopy,
            ),
            const SizedBox(width: 6),
          ],
          if (onPaste != null) ...[
            _UtilityButton(
              label: 'Paste',
              tokens: t,
              enabled: pasteEnabled,
              onPressed: onPaste,
            ),
            const SizedBox(width: 6),
          ],
          if (onPastePrevious != null) ...[
            _UtilityButton(
              label: 'Paste last',
              tokens: t,
              onPressed: onPastePrevious,
            ),
            const SizedBox(width: 8),
          ],
          _OutlinedActionButton(
            label: 'Save & Next',
            tokens: t,
            minHeight: btnMinH,
            enabled: saveNextEnabled,
            onPressed: onSaveNext,
          ),
          const SizedBox(width: 10),
          _OutlinedActionButton(
            label: 'Transmit',
            tokens: t,
            minHeight: btnMinH,
            enabled: transmitEnabled,
            onPressed: onTransmit,
          ),
        ],
      ),
    );
  }
}

class _UtilityButton extends StatefulWidget {
  const _UtilityButton({
    required this.label,
    required this.tokens,
    required this.onPressed,
    this.hint,
    this.enabled = true,
    this.dimWhenDisabled = true,
    this.primary = false,
  });

  final String label;
  final FfTokens tokens;
  final VoidCallback? onPressed;
  final String? hint;
  final bool enabled;
  final bool dimWhenDisabled;
  final bool primary;

  @override
  State<_UtilityButton> createState() => _UtilityButtonState();
}

class _UtilityButtonState extends State<_UtilityButton> {
  bool _hovered = false;
  bool _pressed = false;

  static List<Shadow> _textGlow(Color color) => [
        Shadow(color: color.withValues(alpha: 0.95), blurRadius: 2),
        Shadow(color: color.withValues(alpha: 0.75), blurRadius: 6),
        Shadow(color: color.withValues(alpha: 0.45), blurRadius: 12),
        Shadow(color: color.withValues(alpha: 0.22), blurRadius: 18),
      ];

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final primary = widget.primary;
    final enabled = widget.enabled;
    final dimWhenDisabled = widget.dimWhenDisabled;
    final hovering = enabled && _hovered;
    final pressing = enabled && _pressed;

    // Teal gradient fill for the caption action row; hover brightens the rim.
    final fg = ffAdapt(Colors.white)
        .withValues(alpha: enabled || !dimWhenDisabled ? 1 : 0.55);
    final border = hovering || primary
        ? ffAdapt(Colors.white).withValues(alpha: 0.92)
        : tokens.accent
            .withValues(alpha: enabled || !dimWhenDisabled ? 0.95 : 0.4);
    final glowColor =
        hovering || primary ? ffAdapt(Colors.white) : tokens.accent;
    final gradient = pressing
        ? _kActionTealGradientPressed
        : hovering
            ? _kActionTealGradientHover
            : _kActionTealGradient;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
        onExit: enabled
            ? (_) => setState(() {
                  _hovered = false;
                  _pressed = false;
                })
            : null,
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled
              ? (_) {
                  setState(() => _pressed = false);
                  widget.onPressed?.call();
                }
              : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: enabled || !dimWhenDisabled ? 1 : 0.55,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                gradient: gradient,
                border: Border.all(color: border),
                boxShadow:
                    enabled ? FfTokens.accentButtonGlow(glowColor) : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              alignment: Alignment.center,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.max,
                children: [
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 11.5,
                        letterSpacing: -0.2,
                        fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                        height: 1,
                        shadows: enabled ? _textGlow(glowColor) : null,
                      ),
                    ),
                  ),
                  if (widget.hint != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      widget.hint!,
                      softWrap: false,
                      style: tokens.keyHintStyle.copyWith(
                        fontSize: 10,
                        color: ffAdapt(Colors.white).withValues(alpha: 0.85),
                        shadows: enabled ? _textGlow(glowColor) : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionCount extends StatelessWidget {
  const _SessionCount({
    required this.state,
    required this.label,
    required this.tokens,
  });

  final FrameState state;
  final String label;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FrameStatusDot(state: state),
        const SizedBox(width: 5),
        Text(label, style: tokens.metaStyle),
      ],
    );
  }
}

class _OutlinedActionButton extends StatefulWidget {
  const _OutlinedActionButton({
    required this.label,
    required this.tokens,
    required this.minHeight,
    this.hint,
    this.emphasized = false,
    this.enabled = true,
    this.onPressed,
  });

  final String label;
  final FfTokens tokens;
  final double minHeight;
  final String? hint;
  final bool emphasized;
  final bool enabled;
  final VoidCallback? onPressed;

  @override
  State<_OutlinedActionButton> createState() => _OutlinedActionButtonState();
}

class _OutlinedActionButtonState extends State<_OutlinedActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final emphasized = widget.emphasized;
    final enabled = widget.enabled;
    final hovering = enabled && _hovered;
    final glowColor =
        hovering || emphasized ? ffAdapt(Colors.white) : tokens.accent;

    // Emphasized (Save & Next): dark teal fill + white glowing outline.
    // Secondary (Transmit): transparent + teal outline glow.
    // Hover: white rim + white glow.
    final borderColor = emphasized
        ? (enabled
            ? ffAdapt(Colors.white).withValues(alpha: 0.92)
            : ffAdapt(Colors.white).withValues(alpha: 0.35))
        : (enabled
            ? (hovering
                ? ffAdapt(Colors.white).withValues(alpha: 0.92)
                : tokens.accent)
            : tokens.accent.withValues(alpha: 0.35));
    final textColor = emphasized
        ? (enabled
            ? ffAdapt(Colors.white)
            : ffAdapt(Colors.white).withValues(alpha: 0.45))
        : (enabled ? tokens.text : tokens.textSecondary);
    final fill = emphasized
        ? (enabled
            ? FfTokens.nocturneAccentSoft
            : FfTokens.nocturneAccentSoft.withValues(alpha: 0.45))
        : Colors.transparent;
    final glow = !enabled ? null : FfTokens.accentButtonGlow(glowColor);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: Opacity(
        opacity: emphasized ? 1 : (enabled ? 1 : 0.55),
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
          onExit: enabled ? (_) => setState(() => _hovered = false) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FfTokens.radiusChip),
              boxShadow: glow,
            ),
            child: Material(
              color: fill,
              borderRadius: BorderRadius.circular(FfTokens.radiusChip),
              child: InkWell(
                onTap: enabled ? widget.onPressed : null,
                borderRadius: BorderRadius.circular(FfTokens.radiusChip),
                child: Container(
                  constraints:
                      BoxConstraints(minHeight: widget.minHeight, minWidth: 0),
                  padding: EdgeInsets.symmetric(
                    horizontal: emphasized ? 16 : 14,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(FfTokens.radiusChip),
                    border: Border.all(color: borderColor, width: 1.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.label,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.labelStyle.copyWith(
                          color: textColor,
                          fontWeight: emphasized ? FontWeight.w600 : null,
                          shadows: enabled
                              ? [
                                  Shadow(
                                    color: glowColor.withValues(alpha: 0.55),
                                    blurRadius: 7,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                      if (widget.hint != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          widget.hint!,
                          softWrap: false,
                          style: tokens.keyHintStyle.copyWith(
                            color: emphasized
                                ? ffAdapt(Colors.white).withValues(alpha: 0.78)
                                : null,
                            shadows: enabled
                                ? [
                                    Shadow(
                                      color: glowColor.withValues(alpha: 0.4),
                                      blurRadius: 5,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ],
                    ],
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
