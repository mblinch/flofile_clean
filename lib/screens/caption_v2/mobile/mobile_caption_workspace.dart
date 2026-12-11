import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../caption_style/caption_formula_renderer.dart';
import '../../../caption_style/caption_template.dart';
import '../../../caption_style/getty_note_variant.dart';
import '../../../photo_edit/photo_edit_session.dart';
import '../../../services/admin_service.dart';
import '../../../services/mlb_api_service.dart';
import '../../../services/preferences_service.dart';
import '../../../services/share_session_photos.dart';
import '../../../theme/ff_glass_sheen.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../utils/camera_ingest_bridge.dart';
import '../../../utils/oriented_image_bytes.dart';
import '../../../widgets/app_styled_dialogs.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../caption_v2_flag.dart';
import '../../../services/bluetooth_remote/remote_protocol.dart';
import '../data/caption_history.dart';
import '../data/caption_v2_controller.dart';
import '../data/effective_verb_catalog.dart';
import '../data/staff_line.dart';
import '../widgets/caption_strip.dart'
    show GameTimePicker, TimingCheck, captionTypedRange;
import '../widgets/frame_status_dot.dart';
import '../widgets/transmit_dock.dart'
    show CaptionDock, FtpInfoBar, FtpInfoSummary;
import '../widgets/ftp_history_dialog.dart';
import 'mobile_bluetooth_remote.dart';
import 'mobile_card_ingest_page.dart';
import 'mobile_design.dart';
import 'mobile_glass.dart';
import 'mobile_ftp_sheet.dart';
import 'mobile_phone_frame.dart';
import 'mobile_photos.dart';
import '../../../widgets/top_toast.dart';

/// Phone caption screen — layout from `Mobile Caption Viewer.html`.
// Remote-card tokens (match mobile_bluetooth_remote.dart).
const _hairline = Color(0x12FFFFFF);
const _barWash = Color(0x08FFFFFF);
const _rosterChip = Color(0xFF1C232D);

/// Coaching-staff chips: player chip, a tad lighter.
const _coachChip = Color(0xFF232B36);
const _rosterCardBg = Color(0x990A1019);
const _cardRadius = 14.0;

/// Space beside and between the cards: the same everywhere.
const _cardGap = 6.0;

/// Charcoal for the bars above and below the photo (header + tool bar).
const _photoBarBg = Color(0x991C232D);

/// Quiet text on the blue panels: the app's greys disappear on them.
const _softText = Color(0xFFC0C9D3);
const _mutedText = Color(0xFF98A4B1);

/// Phone glass panels: charcoal, a step above the ground.
const _phonePanel = Color(0xFF232B36);

class MobileCaptionWorkspace extends StatelessWidget {
  const MobileCaptionWorkspace({
    super.key,
    required this.controller,
    required this.editSession,
    required this.pageController,
    required this.onPageChanged,
    required this.onSettings,
    required this.onEditPhoto,
    required this.onViewIptc,
    required this.onOpenPhoto,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onSaveNext,
    required this.onFtp,
    this.voiceBar,
    this.barTapGroup,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onEditRosters,
    this.onEditVerbs,
    this.onOpenPhotos,
    this.onNewSession,
    this.onGameInfo,
    this.ftpLabel = 'FTP',
    this.showFtp = true,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onSettings;
  final VoidCallback onEditPhoto;
  final VoidCallback onViewIptc;
  final VoidCallback onOpenPhoto;
  final VoidCallback onSavePrevious;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onSaveNext;
  final VoidCallback? onFtp;
  final Widget? voiceBar;

  /// [voiceBar]'s tap group: taps in it don't close the Firebar.
  final Object? barTapGroup;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback? onEditRosters;
  final VoidCallback? onEditVerbs;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;
  final String ftpLabel;
  final bool showFtp;

  @override
  Widget build(BuildContext context) {
    // Phone: see-through glass, so Info's gradient shows through the panels.
    FfPanel.tintScale = 0.8;
    return AnimatedBuilder(
      animation: Listenable.merge([controller, editSession]),
      builder: (context, _) {
        // The app's backdrop: near black with colour washing in from the
        // corners; the glass cards blur it.
        return Stack(
          fit: StackFit.expand,
          children: [
            const Positioned.fill(child: MobileBackdrop()),
            _MobileLayoutBody(
              controller: controller,
              editSession: editSession,
              pageController: pageController,
              onPageChanged: onPageChanged,
              onSettings: onSettings,
              onEditPhoto: onEditPhoto,
              onViewIptc: onViewIptc,
              onOpenPhoto: onOpenPhoto,
              onSavePrevious: onSavePrevious,
              onCopy: onCopy,
              onPaste: onPaste,
              onPasteLast: onPasteLast,
              onSaveNext: onSaveNext,
              onFtp: showFtp ? onFtp : null,
              voiceBar: voiceBar,
              barTapGroup: barTapGroup,
              captionHistory: captionHistory,
              onCaptionHistorySelect: onCaptionHistorySelect,
              onEditRosters: onEditRosters,
              onEditVerbs: onEditVerbs,
              onOpenPhotos: onOpenPhotos,
              onNewSession: onNewSession,
              onGameInfo: onGameInfo,
              ftpLabel: ftpLabel,
            ),
          ],
        );
      },
    );
  }
}

enum _FootballUnit { off, def, st }

/// Session memory for football unit rail (home / away separately).
final Map<String, _FootballUnit> _footballUnitByTeamKey =
    <String, _FootballUnit>{};

/// Owns caption fold / personality compression so the roster can always fit.
class _MobileLayoutBody extends StatefulWidget {
  const _MobileLayoutBody({
    required this.controller,
    required this.editSession,
    required this.pageController,
    required this.onPageChanged,
    required this.onSettings,
    required this.onEditPhoto,
    required this.onViewIptc,
    required this.onOpenPhoto,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onSaveNext,
    required this.onFtp,
    this.voiceBar,
    this.barTapGroup,
    required this.captionHistory,
    required this.onCaptionHistorySelect,
    required this.onEditRosters,
    this.onEditVerbs,
    required this.onOpenPhotos,
    required this.onNewSession,
    required this.onGameInfo,
    required this.ftpLabel,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onSettings;
  final VoidCallback onEditPhoto;
  final VoidCallback onViewIptc;
  final VoidCallback onOpenPhoto;
  final VoidCallback onSavePrevious;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onSaveNext;
  final VoidCallback? onFtp;
  final Widget? voiceBar;

  /// [voiceBar]'s tap group: taps in it don't close the Firebar.
  final Object? barTapGroup;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback? onEditRosters;
  final VoidCallback? onEditVerbs;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;
  final String ftpLabel;

  @override
  State<_MobileLayoutBody> createState() => _MobileLayoutBodyState();
}

class _MobileLayoutBodyState extends State<_MobileLayoutBody>
    with WidgetsBindingObserver {
  /// An on-screen keyboard is up. Read from the window, since the Scaffold
  /// hides the keyboard's height from its body. None comes up with a
  /// hardware keyboard or in iPhone Mirroring.
  bool _keyboardUp = false;

  bool _readKeyboardUp() {
    final view = View.maybeOf(context);
    if (view == null) return false;
    return view.viewInsets.bottom / view.devicePixelRatio > 80;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final up = _readKeyboardUp();
    if (up != _keyboardUp) setState(() => _keyboardUp = up);
  }

  /// Max lines for folded caption (4 → 3 when roster needs room).
  int _captionMaxLines = 4;
  bool _hidePersonality = false;
  bool _captionExpanded = false;

  VoidCallback get _viewThumbs => () => _openPhotoGrid(
        context,
        controller: widget.controller,
        onEdit: widget.onEditPhoto,
        onOpenPhotos: widget.onOpenPhotos,
      );

  void _requestMoreRoom() {
    // Make room only when tiles would go under 36, in order:
    // (a) fold to 4 lines with “… more”  (b) fold to 3  (c) hide personality.
    if (_captionExpanded) {
      setState(() => _captionExpanded = false);
      return;
    }
    if (_captionMaxLines > 4) {
      setState(() => _captionMaxLines = 4);
      return;
    }
    if (_captionMaxLines > 3) {
      setState(() => _captionMaxLines = 3);
      return;
    }
    if (!_hidePersonality) {
      setState(() => _hidePersonality = true);
    }
  }

  /// Header and photo keep their state when typing moves them into the
  /// scroll view and back.
  final _headerKey = GlobalKey();
  final _photoKey = GlobalKey();

  /// Rosters / verbs pager: hidden while typing but kept alive, so it comes
  /// back on the same page.
  final _swipeKey = GlobalKey();
  final _voiceBarKey = GlobalKey(debugLabel: 'mobile-voice-bar');

  /// The pager's height when last shown; it keeps it while hidden.
  double _swipeHeight = 400;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _buildBody(
        context,
        // Typing in the Firebar (tapping it brings up the keyboard): the
        // rosters step aside and the photo shrinks to fit, with the caption,
        // bar and dock just above the keyboard. (The Scaffold hides the
        // keyboard's height from us, so this goes by the bar being open.)
        // Only once an on-screen keyboard is really up: with a hardware
        // keyboard (or iPhone Mirroring) none comes, and the bar stays under
        // the caption with the rosters below.
        typing: c.searchOpen && widget.voiceBar != null && _keyboardUp,
      ),
    );
  }

  Widget _buildBody(BuildContext context, {required bool typing}) {
    final c = widget.controller;
    final header = MobileCaptionHeader(
      key: _headerKey,
      controller: c,
      editSession: widget.editSession,
      onSettings: widget.onSettings,
      onNewSession: widget.onNewSession,
      onGameInfo: widget.onGameInfo,
      onViewThumbs: (scrollToPath) => _openPhotoGrid(
        context,
        controller: c,
        onEdit: widget.onEditPhoto,
        onOpenPhotos: widget.onOpenPhotos,
        scrollToPath: scrollToPath,
      ),
    );
    Widget photo({double? room}) => MobilePhotoCaptionSection(
          room: room,
          key: _photoKey,
          controller: c,
          editSession: widget.editSession,
          onOpen: () => _MobileFullscreenViewer.open(
            context,
            controller: c,
            editSession: widget.editSession,
          ),
          onEdit: widget.onEditPhoto,
          onViewIptc: widget.onViewIptc,
          onViewThumbs: _viewThumbs,
          onViewNew: () => _openCardIngestNew(
            context,
            controller: c,
            onViewThumbs: (scrollToPath) => _openPhotoGrid(
              context,
              controller: c,
              onEdit: widget.onEditPhoto,
              onOpenPhotos: widget.onOpenPhotos,
              scrollToPath: scrollToPath,
            ),
          ),
          captionMaxLines: _captionMaxLines,
          hidePersonality: _hidePersonality,
          captionExpanded: _captionExpanded,
          onToggleCaptionExpand: () {
            setState(() => _captionExpanded = !_captionExpanded);
          },
        );
    // Type-or-talk bar: right under the caption, typing or not. Keyed so it
    // keeps its mic and focus as it moves between the two layouts.
    final bar = widget.voiceBar == null
        ? null
        : Padding(
            key: _voiceBarKey,
            padding: const EdgeInsets.fromLTRB(_cardGap, _cardGap, _cardGap, 0),
            child: widget.voiceBar!,
          );
    final swipe = MobileSwipeBody(
      key: _swipeKey,
      controller: c,
      pageController: widget.pageController,
      onPageChanged: widget.onPageChanged,
      onEditRosters: widget.onEditRosters,
      onEditVerbs: widget.onEditVerbs,
      onNeedsMoreRoom: _requestMoreRoom,
    );
    // Keep clear of the home bar and the display's rounded corners. Read
    // from the screen itself: the MediaQuery here can have it stripped.
    final homeInset = math.max(
      14.0,
      math.max(
            MediaQuery.viewPaddingOf(context).bottom,
            View.of(context).viewPadding.bottom /
                View.of(context).devicePixelRatio,
          ) -
          12,
    );
    // The desktop Info layout's dock. Under the rosters; while the Firebar is
    // in use it moves up under it, to stay in reach above the keyboard. In
    // the bar's tap group: pressing a button doesn't close the Firebar first.
    final barActive = c.searchOpen && widget.voiceBar != null;
    final dock = TapRegion(
      key: const ValueKey('mobile-dock'),
      groupId: widget.barTapGroup,
      child: Padding(
        padding: barActive
            ? EdgeInsets.fromLTRB(_cardGap, _cardGap, _cardGap, typing ? _cardGap : 0)
            : EdgeInsets.fromLTRB(_cardGap, _cardGap, _cardGap, homeInset),
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) => CaptionDock(
              oneRow: true,
              onSavePrevious: widget.onSavePrevious,
              onSaveNext: widget.onSaveNext,
              onCopy: widget.onCopy,
              onPaste: widget.onPaste,
              onPasteLast: widget.onPasteLast,
              captionHistory: widget.captionHistory,
              onCaptionHistorySelect: widget.onCaptionHistorySelect,
              showTransmit: widget.onFtp != null,
              transmitLabel: widget.ftpLabel,
              onTransmit: widget.onFtp,
              onFtpHistory: () => showFtpHistoryDialog(context, c),
              ftpInfo: widget.onFtp == null
                  ? null
                  : FtpInfoSummary(
                      profile: c.ftpProfileName ?? '',
                      sent: c.sentCount,
                      toSend: c.savedNotSentCount,
                      failed: c.ftpUnresolvedFailedPaths.length,
                      onTap: () => showFtpHistoryDialog(context, c),
                      justSentCount: c.ftpJustSentCount,
                      justSentAt: c.ftpJustSentAt,
                      justSentPath: c.ftpJustSentPath,
                      justSentElapsed: c.ftpJustSentElapsed,
                    ),
              ftpActive: c.transmitting,
              ftpProgress: c.transmitProgress,
              ftpBatchIndex: c.ftpBatchIndex,
              ftpBatchTotal: c.ftpBatchTotal,
              ftpStopping: c.ftpStopping,
              ftpThumbPath: c.ftpPreviewPath,
              onFtpCancel: c.transmitting ? c.cancelFtp : null,
          ),
        ),
      ),
    );
    // The bar keeps the same place in the tree typing or not (only what's
    // above and below it changes): moving it would drop the text field's
    // keyboard connection, so tapping it wouldn't bring the keyboard up.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Caption and photo: scrolled up out of the keyboard's way while
        // typing.
        // The photo stays at the top: only when there's too little room
        // does it scroll up, keeping the caption just above the bar.
        // The top bar never leaves: it would slide under the status bar.
        if (typing) header,
        if (typing)
          Flexible(
            key: const ValueKey('mobile-top-typing'),
            // No scrollbar: the app's scrollbar keeps a gutter on the right,
            // which made the photo and caption narrower than the bar.
            child: ScrollConfiguration(
              behavior:
                  ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  // Not the shared controller: the pages' scrollbars already
                  // use it.
                  primary: false,
                  reverse: true,
                  // The photo gets smaller to fit instead of being cut off.
                  child: photo(room: box.maxHeight),
                ),
              ),
            ),
          )
        else
          Column(
            key: const ValueKey('mobile-top'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [header, photo()],
          ),
        // Right under the caption; while typing, just above the keyboard.
        bar ?? const SizedBox.shrink(key: ValueKey('mobile-no-bar')),
        if (barActive) dock,
        // Rosters / verbs: hidden while typing but kept alive.
        if (typing)
          Offstage(
            key: const ValueKey('mobile-swipe-typing'),
            child: SizedBox(height: _swipeHeight, child: swipe),
          )
        else
          Expanded(
            key: const ValueKey('mobile-swipe'),
            child: Padding(
              padding: EdgeInsets.only(bottom: barActive ? homeInset : 0),
              child: LayoutBuilder(builder: (context, box) {
                _swipeHeight = box.maxHeight;
                return swipe;
              }),
            ),
          ),
        if (!barActive) dock,
      ],
    );
  }
}

class MobileCaptionHeader extends StatelessWidget {
  const MobileCaptionHeader({
    super.key,
    required this.controller,
    required this.editSession,
    required this.onSettings,
    required this.onViewThumbs,
    this.onNewSession,
    this.onGameInfo,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final VoidCallback onSettings;
  final ValueChanged<String?> onViewThumbs;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;

  @override
  Widget build(BuildContext context) {
    // Status bar stays bg so the notch blends; header row is panel like desktop.
    // Header row is the top of the photo card (rounded top corners only);
    // the photo card below supplies the bottom corners.
    return MobileSafeHeader(
      // Two rows: Ingest / Share / Settings, then the desktop's FTP bar.
      height: MobileDesign.dockH + 4 + _ftpRowH,
      // Tuck the top bar right up under the Dynamic Island.
      topInsetSlack: 12,
      child: Container(
        margin: const EdgeInsets.fromLTRB(_cardGap, 2, _cardGap, 0),
        padding: const EdgeInsets.fromLTRB(4, 0, 2, 0),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          // Charcoal glass with the bar wash on top.
          color: Color.alphaBlend(FfTokens.glassBar, _photoBarBg),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(_cardRadius),
          ),
          border: Border.all(color: FfTokens.glassLine),
        ),
        child: Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(width: 4),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ValueListenableBuilder<ConnectedCamera?>(
                        valueListenable: CameraIngestBridge.connected,
                        builder: (context, camera, _) => _IngestPill(
                          controller: controller,
                          camera: camera,
                          onIngest: () => unawaited(
                            _ingestFromCard(context, controller),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (shareSessionPhotosSupported) ...[
                    const SizedBox(width: 6),
                    Builder(
                      builder: (buttonContext) {
                        return Tooltip(
                          message: 'Share',
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () async {
                                final paths = controller
                                        .orderedSelectedImagePaths.isNotEmpty
                                    ? controller.orderedSelectedImagePaths
                                    : [
                                        if (controller.currentPath != null)
                                          controller.currentPath!,
                                      ];
                                final ok = await shareSessionPhotos(
                                  buttonContext,
                                  paths,
                                  editSession: editSession,
                                );
                                if (!ok && context.mounted) {
                                  final err = editSession.error;
                                  ScaffoldMessenger.of(context).showTopSnackBar(
                                    SnackBar(
                                      content: Text(
                                        err == null || err.isEmpty
                                            ? 'Nothing to share'
                                            : err,
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: MobileDesign.dockH,
                                height: MobileDesign.dockH,
                                child: const Center(
                                  child: Icon(
                                    PhosphorIconsRegular.export,
                                    size: 22,
                                    color: MobileDesign.text,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(width: 6),
                  _GearMenu(
                    onSettings: onSettings,
                    onNewSession: onNewSession,
                    onGameInfo: onGameInfo,
                  ),
                ],
              ),
            ),
            // The desktop's FTP bar: status dot, destination, sent / to
            // send / failed and History. While a send runs (or stopped
            // part-way) the phone's progress pill takes its place.
            Container(
              height: _ftpRowH,
              padding: const EdgeInsets.only(bottom: 2, right: 2),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: FfTokens.glassLine)),
              ),
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final c = controller;
                  if (c.transmitting || c.ftpStoppedPending) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: _FtpStatusPill(controller: c),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: FtpInfoBar(
                      fill: true,
                      plain: true,
                      height: _ftpRowH - 4,
                      radius: 8,
                      info: FtpInfoSummary(
                        profile: c.ftpProfileName ?? '',
                        sent: c.sentCount,
                        toSend: c.savedNotSentCount,
                        failed: c.ftpUnresolvedFailedPaths.length,
                        onTap: () => c.ftpUnresolvedFailedPaths.isNotEmpty
                            ? _showFtpFailedSheet(context, c)
                            : showFtpHistoryDialog(context, c),
                        justSentCount: c.ftpJustSentCount,
                        justSentAt: c.ftpJustSentAt,
                        justSentPath: c.ftpJustSentPath,
                        justSentElapsed: c.ftpJustSentElapsed,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The FTP row under the top bar.
const _ftpRowH = 28.0;

class _IngestPill extends StatelessWidget {
  const _IngestPill({
    required this.controller,
    required this.onIngest,
    this.camera,
  });

  final CaptionV2Controller controller;
  final VoidCallback onIngest;

  /// Camera plugged in right now: the idle pill names it.
  final ConnectedCamera? camera;

  @override
  Widget build(BuildContext context) {
    final busy = controller.cardIngestBusy;
    final matched = controller.cardIngestMatched;
    final copied = controller.cardIngestCopied;

    final double progress;
    if (busy && matched > 0) {
      progress = (copied / matched).clamp(0.0, 1.0);
    } else if (busy) {
      progress = 0.0;
    } else {
      progress = 0.0;
    }

    final Color fill;
    final Color? border;
    final Color iconColor;
    final Color labelColor;
    final IconData icon;
    final String label;
    final VoidCallback? onTap;

    if (busy) {
      fill = MobileDesign.accentSoft;
      border = MobileDesign.accentEdge;
      iconColor = MobileDesign.accentBright;
      labelColor = MobileDesign.text;
      icon = PhosphorIconsBold.arrowDown;
      label = matched > 0 ? '$copied / $matched' : 'Scan…';
      onTap = null;
    } else if (camera != null) {
      // Camera plugged in: green, and it says which camera.
      fill = const Color(0xFF1B4034);
      border = MobileDesign.ok.withValues(alpha: 0.55);
      iconColor = MobileDesign.ok;
      labelColor = MobileDesign.text;
      icon = PhosphorIconsFill.camera;
      label = 'Ingest';
      onTap = onIngest;
    } else {
      // Idle: a lit glass button, same family as the dock's.
      fill = const Color(0xFF27303B);
      border = const Color(0x2EE8EEF4);
      iconColor = const Color(0xFFC9D6E4);
      labelColor = MobileDesign.text;
      icon = PhosphorIconsFill.camera;
      label = 'Ingest';
      onTap = onIngest;
    }

    const radius = 9.0;
    return Tooltip(
      message: camera != null && !busy
          ? 'Import locked photos from ${camera!.name}'
          : 'Import locked photos from a USB / SD card',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          child: Ink(
            height: 28,
            decoration: BoxDecoration(
              // Lit from above, so it reads as something to press.
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(fill, const Color(0xFF8CC4F0), 0.22)!,
                  fill,
                  Color.lerp(fill, const Color(0xFF0A1422), 0.25)!,
                ],
                stops: const [0, 0.5, 1],
              ),
              borderRadius: BorderRadius.circular(radius),
              border: border == null ? null : Border.all(color: border),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (busy && progress > 0)
                    Positioned.fill(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final w = constraints.maxWidth * progress;
                          return Stack(
                            children: [
                              Positioned(
                                left: 0,
                                top: 0,
                                bottom: 0,
                                width: w,
                                child: const ColoredBox(
                                  color: Color(0x4D4A7A96), // accent ~30%
                                ),
                              ),
                              Positioned(
                                left: 0,
                                bottom: 0,
                                width: w,
                                height: 2,
                                child: const ColoredBox(
                                  color: MobileDesign.accentBright,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(left: 10, right: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 16, color: iconColor),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: MobileDesign.textStyle(
                            size: 13,
                            weight: FontWeight.w600,
                            color: labelColor,
                          ),
                        ),
                        if (camera != null && !busy) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${camera!.name} attached',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: MobileDesign.textStyle(
                                size: 12,
                                weight: FontWeight.w600,
                                color: MobileDesign.ok,
                              ),
                            ),
                          ),
                        ],
                      ],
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

enum _FtpPillKind { idle, sending, justSent, failed, stopped }

class _FtpStatusPill extends StatefulWidget {
  const _FtpStatusPill({required this.controller});

  final CaptionV2Controller controller;

  @override
  State<_FtpStatusPill> createState() => _FtpStatusPillState();
}

class _FtpStatusPillState extends State<_FtpStatusPill>
    with SingleTickerProviderStateMixin {
  Timer? _justSentTimer;
  late final AnimationController _bob;

  CaptionV2Controller get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _bob = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    controller.addListener(_onController);
    _syncJustSentTimer();
    _syncBob();
  }

  @override
  void didUpdateWidget(covariant _FtpStatusPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _syncJustSentTimer();
      _syncBob();
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onController);
    _justSentTimer?.cancel();
    _bob.dispose();
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    _syncJustSentTimer();
    _syncBob();
    setState(() {});
  }

  void _syncBob() {
    if (controller.transmitting) {
      if (!_bob.isAnimating) _bob.repeat(reverse: true);
    } else if (_bob.isAnimating) {
      _bob.stop();
      _bob.value = 0;
    }
  }

  void _syncJustSentTimer() {
    final at = controller.ftpJustSentAt;
    if (at == null) {
      _justSentTimer?.cancel();
      _justSentTimer = null;
      return;
    }
    final remaining =
        const Duration(seconds: 5) - DateTime.now().difference(at);
    if (remaining <= Duration.zero) {
      controller.clearFtpJustSent();
      return;
    }
    _justSentTimer?.cancel();
    _justSentTimer = Timer(remaining, () {
      if (mounted) controller.clearFtpJustSent();
    });
  }

  _FtpPillKind get _kind {
    // Sending > Failed > Stopped > Just sent > Idle
    if (controller.transmitting) return _FtpPillKind.sending;
    if (controller.ftpUnresolvedFailedPaths.isNotEmpty) {
      return _FtpPillKind.failed;
    }
    if (controller.ftpStoppedPending) return _FtpPillKind.stopped;
    if (controller.ftpJustSentAt != null && controller.ftpJustSentCount > 0) {
      return _FtpPillKind.justSent;
    }
    return _FtpPillKind.idle;
  }

  Future<void> _onTap(BuildContext context) async {
    switch (_kind) {
      case _FtpPillKind.sending:
      case _FtpPillKind.stopped:
        await showMobileFtpSheet(context, controller);
      case _FtpPillKind.failed:
        await _showFtpFailedSheet(context, controller);
      case _FtpPillKind.justSent:
      case _FtpPillKind.idle:
        await showFtpHistoryDialog(context, controller);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final profile = (controller.ftpProfileName ?? '').trim();
    final sent = controller.sentCount;
    final batchIndex = controller.ftpBatchIndex;
    final batchTotal = controller.ftpBatchTotal;
    final queuedBehind = controller.ftpQueuedPaths.length;
    final progress = controller.transmitProgress.clamp(0.0, 1.0);
    final failedN = controller.ftpUnresolvedFailedPaths.length;
    final justN = controller.ftpJustSentCount;
    final stoppedSent = controller.ftpStoppedSent;
    final stoppedTotal = controller.ftpStoppedTotal;

    Color fill;
    Color? border;
    Color contentColor;
    Widget leading;
    Widget label;

    switch (kind) {
      case _FtpPillKind.sending:
        fill = MobileDesign.chip;
        border = MobileDesign.accentEdge;
        contentColor = MobileDesign.text;
        leading = AnimatedBuilder(
          animation: _bob,
          builder: (context, child) {
            return Transform.translate(
              offset: Offset(0, -2 * _bob.value),
              child: child,
            );
          },
          child: const Icon(
            PhosphorIconsBold.arrowUp,
            size: 14,
            color: MobileDesign.accentBright,
          ),
        );
        label = Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Sending '),
              TextSpan(
                text: '$batchIndex',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(text: ' of $batchTotal'),
              if (queuedBehind > 0)
                TextSpan(
                  text: ' · +$queuedBehind',
                  style: MobileDesign.textStyle(
                    size: 12,
                    weight: FontWeight.w500,
                    color: _mutedText,
                  ),
                ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MobileDesign.textStyle(
            size: 12,
            weight: FontWeight.w600,
            color: contentColor,
          ),
        );
      case _FtpPillKind.justSent:
        fill = MobileDesign.ok.withValues(alpha: 0.10);
        border = MobileDesign.ok.withValues(alpha: 0.45);
        contentColor = MobileDesign.ok;
        leading = Icon(
          PhosphorIconsBold.check,
          size: 14,
          color: contentColor,
        );
        label = Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Sent $justN',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const TextSpan(text: ' · just now'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MobileDesign.textStyle(
            size: 12,
            weight: FontWeight.w600,
            color: contentColor,
          ),
        );
      case _FtpPillKind.failed:
        fill = MobileDesign.danger.withValues(alpha: 0.10);
        border = MobileDesign.danger.withValues(alpha: 0.45);
        contentColor = MobileDesign.danger;
        leading = Icon(
          PhosphorIconsFill.warning,
          size: 14,
          color: contentColor,
        );
        label = Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$failedN failed',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const TextSpan(text: ' · Retry'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MobileDesign.textStyle(
            size: 12,
            weight: FontWeight.w600,
            color: contentColor,
          ),
        );
      case _FtpPillKind.stopped:
        fill = MobileDesign.gold.withValues(alpha: 0.10);
        border = MobileDesign.gold.withValues(alpha: 0.40);
        contentColor = MobileDesign.gold;
        leading = Icon(
          PhosphorIconsFill.pauseCircle,
          size: 14,
          color: contentColor,
        );
        label = Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'Stopped',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(text: ' · $stoppedSent of $stoppedTotal sent'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MobileDesign.textStyle(
            size: 12,
            weight: FontWeight.w600,
            color: contentColor,
          ),
        );
      case _FtpPillKind.idle:
        fill = Colors.transparent;
        border = null;
        contentColor = _mutedText;
        leading = const SizedBox.shrink();
        // Same read as the desktop FTP info box:
        // "FTP: Profile | 12 sent · 3 to send · 1 failed".
        TextStyle quiet({FontWeight w = FontWeight.w500}) =>
            MobileDesign.textStyle(
              size: 12,
              weight: w,
              color: FfTokens.nocturneT3,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
        TextStyle bright() => MobileDesign.textStyle(
              size: 12,
              weight: FontWeight.w600,
              color: FfTokens.nocturneTx,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
        InlineSpan count(int n, String word) => TextSpan(children: [
              TextSpan(text: '$n', style: bright()),
              TextSpan(text: ' $word', style: quiet()),
            ]);
        final sep = TextSpan(text: '  ·  ', style: quiet());
        final toSend = controller.savedNotSentCount;
        // Idle means nothing failed: centre the read in the pill.
        label = Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: 'FTP: ',
                    style: quiet(w: FontWeight.w600),
                  ),
                  TextSpan(
                    text: profile.isEmpty ? 'No profile' : profile,
                    style:
                        profile.isEmpty ? quiet(w: FontWeight.w600) : bright(),
                  ),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Container(
              width: 1,
              height: 14,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: _hairline,
            ),
            Text.rich(
              TextSpan(children: [
                count(sent, 'sent'),
                sep,
                count(toSend, 'to send'),
              ]),
              maxLines: 1,
              softWrap: false,
            ),
          ],
        );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => unawaited(_onTap(context)),
        borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
        child: Ink(
          height: MobileDesign.dockH,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
            border: border == null ? null : Border.all(color: border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (kind == _FtpPillKind.sending)
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final w = constraints.maxWidth * progress;
                        return Stack(
                          children: [
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: w,
                              child: const ColoredBox(
                                color: Color(0x2E4A7A96), // accent ~18%
                              ),
                            ),
                            Positioned(
                              left: 0,
                              bottom: 0,
                              width: w,
                              height: 2,
                              child: const ColoredBox(
                                color: MobileDesign.accentBright,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(left: 8, right: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      leading,
                      if (kind != _FtpPillKind.idle) const SizedBox(width: 6),
                      Expanded(child: label),
                      if (kind == _FtpPillKind.idle) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          PhosphorIconsRegular.caretDown,
                          size: 11,
                          color: _mutedText,
                        ),
                      ],
                    ],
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

class _GearMenu extends StatelessWidget {
  const _GearMenu({
    required this.onSettings,
    this.onNewSession,
    this.onGameInfo,
  });

  final VoidCallback onSettings;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      padding: EdgeInsets.zero,
      offset: const Offset(0, 30),
      color: MobileDesign.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: const BorderSide(color: MobileDesign.line2),
      ),
      onSelected: (value) async {
        if (value == 'exit_phone') {
          captionV2ForceMobilePreview.value = false;
          return;
        }
        if (value == 'new') {
          if (onNewSession == null) return;
          final ok = await showAppConfirmDialog(
            context: context,
            title: 'New session',
            message: 'Leave this caption session and start a new one?',
            cancelLabel: 'Cancel',
            confirmLabel: 'New session',
          );
          if (ok == true) onNewSession!();
          return;
        }
        if (value == 'game') {
          onGameInfo?.call();
          return;
        }
        if (value == 'admin') {
          onSettings();
        }
      },
      itemBuilder: (context) => [
        if (captionV2ForceMobilePreview.value)
          PopupMenuItem<String>(
            value: 'exit_phone',
            child: Text(
              'Exit phone layout',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
              ),
            ),
          ),
        if (onNewSession != null)
          PopupMenuItem<String>(
            value: 'new',
            child: Text(
              'New session',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
              ),
            ),
          ),
        if (onGameInfo != null)
          PopupMenuItem<String>(
            value: 'game',
            child: Text(
              'Game info',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
              ),
            ),
          ),
        PopupMenuItem<String>(
          value: 'admin',
          child: Text(
            AdminService.isActuallyAdminSync() ? 'Admin' : 'Settings',
            style: MobileDesign.textStyle(
              size: 14,
              weight: FontWeight.w500,
            ),
          ),
        ),
      ],
      child: const SizedBox(
        width: MobileDesign.dockH,
        height: MobileDesign.dockH,
        child: Center(
          child: Icon(
            PhosphorIconsRegular.gearSix,
            size: 22,
            color: MobileDesign.text,
          ),
        ),
      ),
    );
  }
}

/// Photo + info bar + personality/caption. Filmstrip lives above the dock.
class MobilePhotoCaptionSection extends StatefulWidget {
  const MobilePhotoCaptionSection({
    super.key,
    this.room,
    required this.controller,
    required this.editSession,
    required this.onOpen,
    required this.onEdit,
    required this.onViewIptc,
    required this.onViewThumbs,
    this.onViewNew,
    this.captionMaxLines = 4,
    this.hidePersonality = false,
    this.captionExpanded = false,
    this.onToggleCaptionExpand,
  });

  /// Height to fit in while typing; null for the normal layout.
  final double? room;

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onViewIptc;
  final VoidCallback onViewThumbs;

  /// Opens the grid at the first photo from the last card import.
  final VoidCallback? onViewNew;
  final int captionMaxLines;
  final bool hidePersonality;
  final bool captionExpanded;
  final VoidCallback? onToggleCaptionExpand;

  @override
  State<MobilePhotoCaptionSection> createState() =>
      _MobilePhotoCaptionSectionState();
}

class _MobilePhotoCaptionSectionState extends State<MobilePhotoCaptionSection> {
  static final Map<String, double> _aspectCache = {};
  double? _aspect;
  String? _loadingPath;

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _resolveAspect();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_maybeShowFreeformHint());
    });
  }

  Future<void> _maybeShowFreeformHint() async {
    if (!mounted) return;
    try {
      final prefs = await PreferencesService.getInstance();
      if (await prefs.getFreeformPillHintSeen()) return;
      await prefs.saveFreeformPillHintSeen(true);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideTopSnackBar();
      messenger.showTopSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 4),
          content: Text('Anthem, fans, ceremony? Tap the pencil for Freeform.'),
        ),
      );
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant MobilePhotoCaptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.currentPath != c.currentPath ||
        oldWidget.controller.currentIndex != c.currentIndex) {
      _resolveAspect();
    }
  }

  void _resolveAspect() {
    final path = c.currentPath;
    if (path == null) {
      setState(() {
        _aspect = null;
        _loadingPath = null;
      });
      return;
    }
    final cached = _aspectCache[path];
    if (cached != null) {
      setState(() {
        _aspect = cached;
        _loadingPath = path;
      });
      return;
    }
    _loadingPath = path;
    unawaited(_loadAspect(path));
  }

  Future<void> _loadAspect(String path) async {
    try {
      final bytes = await OrientedImageBytes.load(path, maxWidth: 96);
      if (bytes == null || bytes.isEmpty) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null || decoded.height <= 0) return;
      final aspect = decoded.width / decoded.height;
      _aspectCache[path] = aspect;
      if (!mounted || _loadingPath != path) return;
      setState(() => _aspect = aspect);
    } catch (_) {
      // Keep last known / null; layout falls back to landscape-ish.
    }
  }

  String _captureTimeLabel() {
    final path = c.currentPath;
    if (path == null) return '';
    final value = c.captureByPath[path];
    if (value == null) return '';
    return _twelveHourTime(value);
  }

  void _showFreeformSnack(FreeformToggleResult result) {
    if (!result.hadUserContent && !result.wasExternal) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideTopSnackBar();
    messenger.showTopSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        content: Row(
          children: [
            const Expanded(child: Text('Switched to Freeform · Undo')),
            TextButton(
              onPressed: () {
                messenger.hideTopSnackBar();
                c.restoreCaptionUndoSnapshot(result.undo);
              },
              child: const Text('Undo'),
            ),
            if (result.wasExternal)
              TextButton(
                onPressed: () {
                  messenger.hideTopSnackBar();
                  unawaited(c.treatCurrentCaptionAsTemplate());
                },
                child: const Text('Treat as template'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final aspect = (_aspect ?? 1.5).clamp(0.35, 3.0);
    final total = c.imagePaths.length;
    final current = total == 0 ? 0 : c.currentIndex + 1;
    final timeLabel = _captureTimeLabel();
    final hasUnseen = c.cardIngestUnseen > 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenH = MediaQuery.sizeOf(context).height;
        // Full width on top; height follows aspect so the whole frame fits.
        // Keep the band compact so roster/actions stay usable.
        // Photo + tool bar sit in their own rounded card (6pt margin, 1pt
        // hairline each side), like the roster card below.
        final w = constraints.maxWidth - 2 * _cardGap - 2;
        final naturalH = w / aspect;
        // Info bar + filmstrip are gone, so the photo gets that height.
        final maxH = screenH * 0.26;
        // 4px go to the taller header above.
        var h = naturalH.clamp(100.0, maxH) - 4;
        // Typing: leave room for the tool bar and a full caption card.
        final room = widget.room;
        if (room != null) {
          h = math.min(h, math.max(96.0, room - MobileDesign.dockH - 94));
        }
        // Bottom half of the header's card: square top, rounded bottom.
        // Nudged up 1pt so its top line lands on the header's bottom line.
        final photoCard = Container(
          margin: const EdgeInsets.symmetric(horizontal: _cardGap),
          clipBehavior: Clip.antiAlias,
          transform: Matrix4.translationValues(0, -1, 0),
          decoration: BoxDecoration(
            color: _rosterCardBg,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(_cardRadius),
            ),
            border: Border.all(color: FfTokens.glassLine),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PhotoFrame(
                controller: c,
                editSession: widget.editSession,
                width: w,
                height: h,
                imageAspect: aspect,
                radius: 0,
                current: current,
                total: total,
                highlightNew: hasUnseen,
                unseen: c.cardIngestUnseen,
                onOpen: widget.onOpen,
                onViewThumbs: widget.onViewThumbs,
                onViewNew: widget.onViewNew,
              ),
              // Same glass bar as the caption panel's header (Info).
              DecoratedBox(
                decoration: BoxDecoration(
                  color: FfTokens.glassBar,
                  border: Border(top: BorderSide(color: FfTokens.glassLine)),
                ),
                child: _PhotoToolBar(
                  info: timeLabel,
                  current: current,
                  total: total,
                  enabled: c.currentPath != null,
                  onIptc: widget.onViewIptc,
                  onEdit: widget.onEdit,
                ),
              ),
            ],
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            photoCard,
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _cardGap,
                _cardGap - 1, // the photo card sits 1pt up
                _cardGap,
                0,
              ),
              child: MobileCaptionContent(
                controller: c,
                maxLines: widget.captionMaxLines,
                hidePersonality: widget.hidePersonality,
                expanded: widget.captionExpanded,
                onToggleExpand: widget.onToggleCaptionExpand,
                onFreeformSnack: _showFreeformSnack,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Bar under the photo: time · status, IPTC · time · Edit.
class _PhotoToolBar extends StatelessWidget {
  const _PhotoToolBar({
    required this.info,
    required this.enabled,
    required this.onIptc,
    required this.onEdit,
    this.current = 0,
    this.total = 0,
  });

  final String info;
  final int current;
  final int total;
  final bool enabled;
  final VoidCallback onIptc;
  final VoidCallback onEdit;

  Widget _tool(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 19,
              color: enabled ? MobileDesign.accentBright : _mutedText,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w600,
                color: enabled ? MobileDesign.text : _mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MobileDesign.dockH,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: const BoxDecoration(
        // Lifted slate so the tool bar reads as its own band under the photo.
        color: _photoBarBg,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      // IPTC · time (centred) · Edit.
      child: Row(
        children: [
          _tool(PhosphorIconsRegular.tag, 'IPTC', onIptc),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (info.isNotEmpty)
                  Text(
                    info,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 12,
                      height: 1.1,
                      weight: FontWeight.w500,
                      color: _softText,
                    ),
                  ),
                if (total > 0)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$current',
                          style: MobileDesign.textStyle(
                            size: 13,
                            height: 1.1,
                            weight: FontWeight.w700,
                            color: MobileDesign.text,
                          ),
                        ),
                        TextSpan(
                          text: ' / $total',
                          style: MobileDesign.textStyle(
                            size: 13,
                            height: 1.1,
                            weight: FontWeight.w600,
                            color: _softText,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    textAlign: TextAlign.center,
                  ),
              ],
            ),
          ),
          _tool(PhosphorIconsRegular.slidersHorizontal, 'Edit', onEdit),
        ],
      ),
    );
  }
}

class _PhotoFrame extends StatefulWidget {
  const _PhotoFrame({
    required this.controller,
    required this.editSession,
    required this.width,
    required this.height,
    required this.imageAspect,
    required this.radius,
    required this.current,
    required this.total,
    required this.highlightNew,
    required this.onOpen,
    required this.onViewThumbs,
    this.unseen = 0,
    this.onViewNew,
    this.infoLabel = '',
    this.onViewIptc,
    this.onEdit,
  });

  /// Time · status shown after the frame counter on the photo.
  final String infoLabel;
  final VoidCallback? onViewIptc;
  final VoidCallback? onEdit;

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final double width;
  final double height;
  final double imageAspect;
  final double radius;
  final int current;
  final int total;
  final bool highlightNew;
  final VoidCallback onOpen;
  final VoidCallback onViewThumbs;

  /// Photos from the last card import not looked at yet.
  final int unseen;
  final VoidCallback? onViewNew;

  @override
  State<_PhotoFrame> createState() => _PhotoFrameState();
}

class _PhotoFrameState extends State<_PhotoFrame> {
  late PageController _pages;
  int _pageIndex = 0;
  bool _ignorePageCallback = false;
  int _pathsEpoch = 0;

  CaptionV2Controller get controller => widget.controller;
  PhotoEditSession get editSession => widget.editSession;

  @override
  void initState() {
    super.initState();
    _pageIndex = controller.currentIndex.clamp(0, _maxIndex);
    _pages = PageController(initialPage: _pageIndex);
  }

  int get _maxIndex {
    final n = controller.imagePaths.length;
    return n <= 0 ? 0 : n - 1;
  }

  @override
  void didUpdateWidget(covariant _PhotoFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final paths = controller.imagePaths;
    final oldPaths = oldWidget.controller.imagePaths;
    final folderChanged = paths.length != oldPaths.length ||
        (paths.isNotEmpty &&
            oldPaths.isNotEmpty &&
            (paths.first != oldPaths.first || paths.last != oldPaths.last));
    if (folderChanged) {
      _pathsEpoch++;
      _pageIndex = controller.currentIndex.clamp(0, _maxIndex);
      final old = _pages;
      _pages = PageController(initialPage: _pageIndex);
      // Dispose after this frame so the outgoing PageView can detach first.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      return;
    }

    final target = controller.currentIndex.clamp(0, _maxIndex);
    if (target != _pageIndex && _pages.hasClients) {
      _pageIndex = target;
      _ignorePageCallback = true;
      _pages.jumpToPage(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ignorePageCallback = false;
      });
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    if (_ignorePageCallback) return;
    _pageIndex = index;
    if (index != controller.currentIndex) {
      // Browse only — PageView owns the animation; never saves.
      controller.goToIndex(index);
    }
  }

  Widget _pageFor(String path) {
    final grade = editSession.adjustmentsFor(path);
    final cropping = editSession.cropping;
    final viewCrop = cropping ? null : editSession.cropFor(path);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: cropping ? null : widget.onOpen,
      child: OrientedFilePreview(
        key: ValueKey(
          'mobile-band-$path-${controller.imageContentStamp(path)}',
        ),
        path: path,
        version: controller.imageContentStamp(path),
        fit: BoxFit.contain,
        cacheWidth: OrientedImageBytes.mobilePreviewMaxWidth,
        adjustments: grade.isNeutral ? null : grade,
        viewCrop: viewCrop != null && !viewCrop.isFull ? viewCrop : null,
        quarterTurns: editSession.rotationFor(path),
      ),
    );
  }

  Rect _containedImageRect() {
    final window = Size(widget.width, widget.height);
    final aspect = widget.imageAspect <= 0 ? 1.5 : widget.imageAspect;
    final windowAspect = window.width / window.height;
    if (windowAspect > aspect) {
      final h = window.height;
      final w = h * aspect;
      final left = (window.width - w) / 2;
      return Rect.fromLTWH(left, 0, w, h);
    }
    final w = window.width;
    final h = w / aspect;
    final top = (window.height - h) / 2;
    return Rect.fromLTWH(0, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final paths = controller.imagePaths;
    final cropping = editSession.cropping;
    final imageRect = _containedImageRect();

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: ColoredBox(
          color: MobileDesign.photoChrome,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (paths.isEmpty)
                const Center(
                  child: Icon(
                    PhosphorIconsRegular.image,
                    size: 36,
                    color: _mutedText,
                  ),
                )
              else
                PageView.builder(
                  key: ValueKey('band-pager-$_pathsEpoch'),
                  controller: _pages,
                  itemCount: paths.length,
                  physics: cropping
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  onPageChanged: _onPageChanged,
                  itemBuilder: (context, index) => _pageFor(paths[index]),
                ),
              if (widget.total > 0)
                Positioned(
                  // Card's bottom-left corner, not the photo's (narrow photos
                  // are letterboxed), inset slightly.
                  left: 6,
                  bottom: 6,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _FrameCounterTag(
                        current: widget.current,
                        total: widget.total,
                        highlightNew: widget.highlightNew,
                        onTap: widget.onViewThumbs,
                        info: widget.infoLabel,
                      ),
                      if (widget.unseen > 0 && widget.onViewNew != null) ...[
                        const SizedBox(width: 6),
                        _NewPhotosTag(
                          count: widget.unseen,
                          onTap: widget.onViewNew!,
                        ),
                      ],
                    ],
                  ),
                ),
              if (paths.isNotEmpty && !cropping)
                Positioned(
                  right: widget.width - imageRect.right + 6,
                  top: imageRect.top + 6,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onViewIptc != null)
                        _PhotoOverlayButton(
                          icon: PhosphorIconsRegular.tag,
                          tooltip: 'IPTC',
                          onTap: widget.onViewIptc!,
                        ),
                      if (widget.onEdit != null) ...[
                        const SizedBox(width: 6),
                        _PhotoOverlayButton(
                          icon: PhosphorIconsRegular.crop,
                          tooltip: 'Edit photo',
                          onTap: widget.onEdit!,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small dark icon button floating on the photo (IPTC / Edit).
class _PhotoOverlayButton extends StatelessWidget {
  const _PhotoOverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Ink(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: const Color(0xD10A1019),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0x24E8EEF4)),
            ),
            child: Icon(icon, size: 16, color: MobileDesign.text),
          ),
        ),
      ),
    );
  }
}

/// "2 new" next to View all: jumps to the photos from the last import.
class _NewPhotosTag extends StatelessWidget {
  const _NewPhotosTag({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          height: 28,
          padding: const EdgeInsets.only(left: 8, right: 10),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              MobileDesign.newWord.withValues(alpha: 0.16),
              const Color(0xD10A1019),
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: MobileDesign.newWord.withValues(alpha: 0.70),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                PhosphorIconsBold.sparkle,
                size: 13,
                color: MobileDesign.newWord,
              ),
              const SizedBox(width: 5),
              Text(
                '$count new',
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color: MobileDesign.newWord,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FrameCounterTag extends StatelessWidget {
  const _FrameCounterTag({
    required this.current,
    required this.total,
    required this.highlightNew,
    required this.onTap,
    this.info = '',
  });

  final int current;
  final int total;
  final bool highlightNew;
  final VoidCallback onTap;
  final String info;

  @override
  Widget build(BuildContext context) {
    final border = highlightNew
        ? MobileDesign.newWord.withValues(alpha: 0.70)
        : const Color(0x24E8EEF4); // rgba(232,238,244,.14)
    final iconColor = highlightNew ? MobileDesign.newWord : _softText;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          height: 28,
          padding: const EdgeInsets.only(left: 8, right: 10),
          decoration: BoxDecoration(
            color: const Color(0xD10A1019),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                PhosphorIconsRegular.squaresFour,
                size: 14,
                color: iconColor,
              ),
              const SizedBox(width: 5),
              Text(
                'View all',
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color:
                      highlightNew ? MobileDesign.newWord : MobileDesign.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MobileCaptionContent extends StatelessWidget {
  const MobileCaptionContent({
    super.key,
    required this.controller,
    this.maxLines = 4,
    this.hidePersonality = false,
    this.expanded = false,
    this.onToggleExpand,
    this.onFreeformSnack,
    this.footer,
  });

  final CaptionV2Controller controller;
  final int maxLines;
  final bool hidePersonality;
  final bool expanded;
  final VoidCallback? onToggleExpand;
  final void Function(FreeformToggleResult result)? onFreeformSnack;

  /// Pinned strip at the bottom of the card (period row).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final showPersonality = controller.showPersonalityField && !hidePersonality;
    final personality = _personalityLabel(controller);
    final fileLabel = controller.fileCaptionLabel;
    final edited = fileLabel != null && fileLabel.startsWith('Edited');
    final ff = controller.freeformMode;

    // Headerless card: caption text with a Freeform pencil in the corner,
    // period strip as the footer. Frosted glass, as in the app.
    return FfPanel(
      color: ffAdapt(_phonePanel),
      radius: _cardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 40, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showPersonality && personality.isNotEmpty) ...[
                      Text(
                        personality,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MobileDesign.textStyle(
                          size: 11.5,
                          weight: FontWeight.w600,
                          color: _softText,
                        ),
                      ),
                      const SizedBox(height: 3),
                    ],
                    _TypingCaption(
                      controller: controller,
                      builder: (typing) => _MobileCaptionText(
                        controller: controller,
                        maxLines: maxLines,
                        expanded: expanded,
                        onToggleExpand: onToggleExpand,
                        typing: typing,
                      ),
                    ),
                    if (edited) ...[
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: controller.revertToFileCaption,
                        child: Text(
                          '$fileLabel',
                          style: MobileDesign.textStyle(
                            size: 11,
                            weight: FontWeight.w600,
                            color: MobileDesign.accentBright,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: Tooltip(
                  message: ff ? 'Freeform on' : 'Freeform',
                  child: Material(
                    color: ff ? MobileDesign.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        final result = ff
                            ? controller.turnFreeformOff()
                            : controller.turnFreeformOn();
                        onFreeformSnack?.call(result);
                      },
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: ff
                              ? Border.all(color: MobileDesign.accentEdge)
                              : null,
                        ),
                        child: Icon(
                          PhosphorIconsRegular.pencilSimple,
                          size: 16,
                          color: ff ? MobileDesign.accentBright : _softText,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (footer != null) footer!,
        ],
      ),
    );
  }
}

typedef _CaptionTyping = ({int start, int end, double at});

/// Letters in [t.start, t.end) appear one by one: those before [t.at] are
/// shown, the newest few fade in, the rest are still hidden.
TextSpan _typeIn(TextSpan root, _CaptionTyping t) {
  const fade = 3.0;
  var offset = 0;
  InlineSpan walk(InlineSpan span, TextStyle? inherited) {
    if (span is! TextSpan) return span;
    final style = inherited?.merge(span.style) ?? span.style;
    final out = <InlineSpan>[];
    final text = span.text ?? '';
    if (text.isNotEmpty) {
      final from = offset;
      offset += text.length;
      final lo = (t.start - from).clamp(0, text.length);
      final hi = (t.end - from).clamp(0, text.length);
      if (lo >= hi) {
        out.add(TextSpan(text: text, style: style));
      } else {
        if (lo > 0)
          out.add(TextSpan(text: text.substring(0, lo), style: style));
        final base = style?.color ?? MobileDesign.text;
        for (var i = lo; i < hi; i++) {
          final a = ((t.at - (from + i)) / fade).clamp(0.0, 1.0);
          out.add(TextSpan(
            text: text[i],
            style: (style ?? const TextStyle()).copyWith(
              color: base.withValues(alpha: base.a * a),
            ),
          ));
        }
        if (hi < text.length) {
          out.add(TextSpan(text: text.substring(hi), style: style));
        }
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      out.add(walk(child, style));
    }
    return TextSpan(children: out);
  }

  return walk(root, null) as TextSpan;
}

/// Phone typewriter, as in the app: when a pick adds words to the same
/// photo's caption, they type in letter by letter (~26 ms each).
class _TypingCaption extends StatefulWidget {
  const _TypingCaption({required this.controller, required this.builder});

  final CaptionV2Controller controller;
  final Widget Function(_CaptionTyping? typing) builder;

  @override
  State<_TypingCaption> createState() => _TypingCaptionState();
}

class _TypingCaptionState extends State<_TypingCaption>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) {
        setState(() => _range = null);
      }
    });
  String? _last;
  String? _lastPath;
  ({int start, int end})? _range;

  void _track() {
    final text = widget.controller.displayedCaption.trim();
    final path = widget.controller.currentPath;
    if (_last != null && text != _last) {
      // A caption already in the photo just appears; only picks type in.
      final range = path == _lastPath && !widget.controller.showsFileCaption
          ? captionTypedRange(_last!, text)
          : null;
      _range = range;
      if (range != null) {
        final ms = ((range.end - range.start) * 26).clamp(180, 1000);
        _anim
          ..duration = Duration(milliseconds: ms)
          ..forward(from: 0);
      } else {
        _anim.stop();
      }
    }
    _last = text;
    _lastPath = path;
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _track();
    if (_range == null) return widget.builder(null);
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final r = _range;
        if (r == null) return widget.builder(null);
        final p = Curves.easeInOutSine.transform(_anim.value);
        return widget.builder((
          start: r.start,
          end: r.end,
          at: r.start + (r.end - r.start + 3) * p,
        ));
      },
    );
  }
}

class _MobileCaptionText extends StatelessWidget {
  const _MobileCaptionText({
    required this.controller,
    required this.maxLines,
    required this.expanded,
    this.onToggleExpand,
    this.typing,
  });

  /// Typewriter state for words a pick just added (see [_TypingCaption]).
  final _CaptionTyping? typing;

  final CaptionV2Controller controller;
  final int maxLines;
  final bool expanded;
  final VoidCallback? onToggleExpand;

  static const _styleSize = 13.0;
  static const _styleHeight = 1.3;
  static const _playerSlot = '\uFFF0';

  Widget _freeformCaptionPreview() {
    final c = controller;
    final primary = MobileDesign.textStyle(
      size: _styleSize,
      height: _styleHeight,
      color: MobileDesign.text,
    );
    final secondary = MobileDesign.textStyle(
      size: _styleSize,
      height: _styleHeight,
      color: _softText,
    );
    final muted = MobileDesign.textStyle(
      size: _styleSize,
      height: _styleHeight,
      color: _mutedText,
    );

    if (c.freeformFrozen) {
      return Text(c.displayedCaption, style: primary);
    }

    final full = c.displayedCaption;
    final clause = c.freeformMatchupClause();
    final lead = c.freeformLead.trim();
    final children = <InlineSpan>[];

    if (lead.isEmpty) {
      children.add(TextSpan(text: "Type what's happening…", style: muted));
      if (clause.isNotEmpty) {
        children.add(TextSpan(text: ' $clause', style: secondary));
      }
    } else {
      final body = c.buildCaptionBody();
      final idx = full.indexOf(body);
      if (idx > 0) {
        children.add(TextSpan(text: full.substring(0, idx), style: secondary));
      }
      final clauseIdx = body.toLowerCase().indexOf(clause.toLowerCase());
      if (clause.isNotEmpty && clauseIdx > 0) {
        children.add(
          TextSpan(
              text: body.substring(0, clauseIdx).trimRight(), style: primary),
        );
        children.add(
            TextSpan(text: ' ${body.substring(clauseIdx)}', style: secondary));
      } else {
        children.add(TextSpan(text: body, style: primary));
      }
      if (idx >= 0 && idx + body.length < full.length) {
        children.add(
          TextSpan(text: full.substring(idx + body.length), style: secondary),
        );
      }
    }

    return Text.rich(TextSpan(children: children));
  }

  /// Greyed caption template with a "Player" chip where the user part goes.
  Widget? _emptyTemplatePreview() {
    final c = controller;
    final team = c.homeTeam.trim();
    final opp = c.awayTeam.trim();
    if (team.isEmpty && opp.isEmpty) return null;

    final teamLabel = team.isEmpty ? 'the home team' : team;
    final oppLabel = opp.isEmpty ? 'the visiting team' : opp;
    final timing = c.timingCaptionClause.trim();
    final body = '$_playerSlot of the $teamLabel … against the $oppLabel'
        '${timing.isEmpty ? '' : ' $timing'}';

    try {
      final game = c.currentGameInfoForCaption();
      final template = c.captionTemplateForGame(game);
      final agency = switch (template.wireStyle) {
        WireStyle.imagn => CreditSampleAgency.imagn,
        WireStyle.ap || WireStyle.cp => CreditSampleAgency.ap,
        WireStyle.getty ||
        WireStyle.gettyInternational ||
        WireStyle.custom =>
          CreditSampleAgency.gettyImages,
      };
      final rendered = CaptionFormulaRenderer.render(
        template: template,
        game: game,
        sampleAgency: agency,
        captionOverride: body,
        sport: c.sport,
        applyGettyNoteVariant: true,
        gettyNbaeNote: GettyNoteVariant.applies(
          enabled: c.gettyNoteIsNbae,
          wire: template.wireStyle,
          sport: c.sport,
        ),
      ).trim();
      if (rendered.isEmpty || !rendered.contains(_playerSlot)) return null;

      final muted = MobileDesign.textStyle(
        size: _styleSize,
        height: _styleHeight,
        color: _mutedText,
      );
      final parts = rendered.split(_playerSlot);
      return Text.rich(
        TextSpan(
          style: muted,
          // No player yet: the slot is simply left out.
          children: [
            TextSpan(
              text: parts.join(' ').replaceAll(RegExp(r' {2,}'), ' ').trim(),
            ),
          ],
        ),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final caption = controller.displayedCaption.trim();

    if (controller.freeformMode && !controller.hasCaptionSubject) {
      return _freeformCaptionPreview();
    }

    // EXTERNAL / FLO_SAVED file caption (no player subject).
    if (controller.showsFileCaption) {
      return Text(
        caption.isEmpty ? '—' : caption,
        style: MobileDesign.textStyle(
          size: _styleSize,
          height: _styleHeight,
          color: MobileDesign.text,
        ),
      );
    }

    // Fresh photo / blank / boilerplate — greyed template with Player chip.
    if (!controller.hasCaptionSubject) {
      return _emptyTemplatePreview() ??
          Text(
            'Tap a player to start the caption.',
            style: MobileDesign.textStyle(
              size: _styleSize,
              height: _styleHeight,
              color: _mutedText,
            ),
          );
    }

    final body = controller.buildCaptionBody().trim();
    final typed = typing;
    final span = typed == null
        ? _buildCaptionSpan(controller, caption)
        : _typeIn(_buildCaptionSpan(controller, caption), typed);
    final baseStyle = MobileDesign.textStyle(
      size: _styleSize,
      height: _styleHeight,
      color: MobileDesign.text,
    );

    Widget moreButton(String label) {
      if (onToggleExpand == null) return const SizedBox.shrink();
      return GestureDetector(
        onTap: onToggleExpand,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            label,
            style: MobileDesign.textStyle(
              size: 11,
              weight: FontWeight.w600,
              color: MobileDesign.accentBright,
            ),
          ),
        ),
      );
    }

    if (expanded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(span, style: baseStyle),
          moreButton('… less'),
        ],
      );
    }

    if (onToggleExpand == null) {
      return Text.rich(span, style: baseStyle);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final fullPainter = TextPainter(
          text: TextSpan(text: caption, style: baseStyle),
          textDirection: TextDirection.ltr,
          maxLines: null,
        )..layout(maxWidth: width);
        final fullLines = fullPainter.computeLineMetrics().length;

        // Never cut the user part (body). If body alone exceeds maxLines,
        // show all of it and only fold template text after.
        var effectiveMax = maxLines;
        if (body.isNotEmpty) {
          final bodyPainter = TextPainter(
            text: TextSpan(text: body, style: baseStyle),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: width);
          final bodyLines = bodyPainter.computeLineMetrics().length;
          if (bodyLines > effectiveMax) {
            final idx = caption.indexOf(body);
            final after = idx >= 0 ? caption.substring(idx + body.length) : '';
            if (after.trim().isEmpty) {
              return Text.rich(span, style: baseStyle);
            }
            effectiveMax = bodyLines;
          }
        }

        final needsFold = fullLines > effectiveMax;
        if (!needsFold) {
          return Text.rich(span, style: baseStyle);
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              span,
              style: baseStyle,
              maxLines: effectiveMax,
              overflow: TextOverflow.ellipsis,
            ),
            moreButton('… more'),
          ],
        );
      },
    );
  }
}

TextSpan _buildCaptionSpan(CaptionV2Controller c, String full) {
  final templateStyle = MobileDesign.textStyle(
    size: 12,
    height: 15 / 12,
    weight: FontWeight.w500,
    color: _softText,
  );
  final bodyStyle = MobileDesign.textStyle(
    size: 12,
    height: 15 / 12,
    weight: FontWeight.w500,
    color: MobileDesign.text,
  );
  final playerStyle = bodyStyle.copyWith(fontWeight: FontWeight.w600);
  // White like the names: the caption sticks to grey and white.
  final verbStyle = playerStyle;

  final body = c.buildCaptionBody().trim();
  final verb = c.verbChipLabel.trim();
  final player = (c.selectedPlayer?.fullName ?? '').trim();

  if (body.isEmpty) {
    return TextSpan(text: full, style: templateStyle);
  }

  final idx = full.indexOf(body);
  if (idx < 0) {
    return TextSpan(text: full, style: bodyStyle);
  }

  final children = <InlineSpan>[];
  if (idx > 0) {
    children.add(TextSpan(text: full.substring(0, idx), style: templateStyle));
  }
  children.addAll(
      _annotateBody(body, player, verb, bodyStyle, playerStyle, verbStyle));
  final end = idx + body.length;
  if (end < full.length) {
    children.add(TextSpan(text: full.substring(end), style: templateStyle));
  }
  return TextSpan(children: children);
}

List<InlineSpan> _annotateBody(
  String body,
  String player,
  String verb,
  TextStyle bodyStyle,
  TextStyle playerStyle,
  TextStyle verbStyle,
) {
  final marks = <({int start, int end, bool verb, bool player})>[];
  void addMark(String phrase, {required bool isVerb, required bool isPlayer}) {
    if (phrase.isEmpty) return;
    var from = 0;
    while (from < body.length) {
      final i = body.toLowerCase().indexOf(phrase.toLowerCase(), from);
      if (i < 0) break;
      marks.add((
        start: i,
        end: i + phrase.length,
        verb: isVerb,
        player: isPlayer,
      ));
      from = i + phrase.length;
    }
  }

  addMark(verb, isVerb: true, isPlayer: false);
  addMark(player, isVerb: false, isPlayer: true);
  if (marks.isEmpty) {
    return [TextSpan(text: body, style: bodyStyle)];
  }
  marks.sort((a, b) => a.start.compareTo(b.start));

  final out = <InlineSpan>[];
  var cursor = 0;
  for (final m in marks) {
    if (m.start < cursor) continue;
    if (m.start > cursor) {
      out.add(
          TextSpan(text: body.substring(cursor, m.start), style: bodyStyle));
    }
    final style = m.verb ? verbStyle : (m.player ? playerStyle : bodyStyle);
    out.add(TextSpan(text: body.substring(m.start, m.end), style: style));
    cursor = m.end;
  }
  if (cursor < body.length) {
    out.add(TextSpan(text: body.substring(cursor), style: bodyStyle));
  }
  return out;
}

String _personalityLabel(CaptionV2Controller c) {
  // Controller field is source of truth (embedded IPTC after load, or roster
  // names once the user has real frame picks). Pin-only must not hide file
  // Personality. Getty form: Name;Name — no spaces around the semicolon.
  final live = c.personality.trim();
  if (live.isNotEmpty) return live.replaceAll(RegExp(r'\s*;\s*'), ';');
  final embedded = c.originalPersonality.trim();
  if (embedded.isNotEmpty) {
    return embedded.replaceAll(RegExp(r'\s*;\s*'), ';');
  }
  if (c.selectedPlayers.isNotEmpty) {
    final names = <String>[
      for (final row in c.selectedPlayers)
        if (row.player.fullName.trim().isNotEmpty) row.player.fullName.trim(),
    ];
    if (names.isNotEmpty) return names.join(';');
  }
  return '';
}

/// The Info layout's game-time picker for the phone: Pre-game / Game /
/// Post-game tabs, the periods under Game, and the timing check.
Widget mobileGameTimePicker(CaptionV2Controller c) {
  TimingCheck? check;
  final path = c.currentPath;
  if (path != null) {
    final expected = c.timingOrderConflicts()[path];
    final said = c.photoTimingTag(path);
    if (expected != null && said != null) {
      check = TimingCheck(
        said: said,
        expected: expected,
        saidWords: c.timingTagWords(said),
        expectedWords: c.timingTagWords(expected),
        onFix: () => c.applyTimingTag(expected),
      );
    }
  }
  final halves = c.supportsTimingHalves;
  return GameTimePicker(
    inning: c.pickedInning,
    regulationCount: c.timingRegulationCount,
    maxInning: c.timingMaxInning,
    extraLabel: c.timingExtraLabel,
    segmentPrefix: halves ? 'Q' : null,
    selectedHalf: c.pickedTimingHalf,
    quarterMode: c.timingByQuarter,
    onQuarterModeChanged: halves ? c.setTimingByQuarter : null,
    onHalfSelected: halves ? c.pickTimingHalf : null,
    onInningSelected: c.pickInning,
    preSelected: c.preGame,
    postSelected: c.postGame,
    onPreTap: () => c.setPre(!c.preGame),
    onPostTap: () => c.setPost(!c.postGame),
    timingCheck: check,
    // Phone: one compact row, so the roster keeps its room.
    compactRow: true,
    unitLabel: c.timingTrackLabel == 'HALF' ? 'Half' : c.timingUnitTitle,
  );
}

class MobilePeriodRow extends StatelessWidget {
  const MobilePeriodRow({super.key, required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final reg = controller.timingRegulationCount;
    final otLabel = controller.timingExtraLabel;
    final showHalves =
        controller.supportsTimingHalves && !controller.timingByQuarter;
    final chips = <_PeriodChip>[
      _PeriodChip(
        label: 'Pre',
        selected: controller.preGame,
        onTap: () => controller.setPre(!controller.preGame),
      ),
      if (showHalves) ...[
        _PeriodChip(
          label: '1H',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.pickedTimingHalf == '1H',
          onTap: () => controller.pickTimingHalf('1H'),
        ),
        _PeriodChip(
          label: '2H',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.pickedTimingHalf == '2H',
          onTap: () => controller.pickTimingHalf('2H'),
        ),
      ] else ...[
        for (var i = 1; i <= reg; i++)
          _PeriodChip(
            label: '$i',
            selected: !controller.preGame &&
                !controller.postGame &&
                controller.timingHalf == null &&
                controller.pickedInning == i,
            onTap: () {
              controller.activateInning();
              controller.pickInning(i);
            },
          ),
      ],
      _PeriodChip(
        label: otLabel,
        selected: !controller.preGame &&
            !controller.postGame &&
            controller.timingHalf == null &&
            controller.pickedInning > reg,
        onTap: () {
          controller.activateInning();
          controller.pickInning(reg + 1);
        },
      ),
      _PeriodChip(
        label: 'Post',
        selected: controller.postGame,
        onTap: () => controller.setPost(!controller.postGame),
      ),
    ];

    // Footer strip of the caption card — same as the remote.
    return Container(
      height: 32,
      padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
      decoration: const BoxDecoration(
        color: _barWash,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      child: Row(
        children: [
          Text(
            controller.timingTrackLabel.toUpperCase(),
            style: MobileDesign.textStyle(
              size: 10.5,
              weight: FontWeight.w700,
              letterSpacing: 1.4,
              height: 1,
              color: _mutedText,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                for (final chip in chips)
                  Expanded(child: _PeriodChipButton(chip: chip)),
              ],
            ),
          ),
          if (controller.supportsTimingHalves) ...[
            const SizedBox(width: 6),
            _MobileHalfQuarterToggle(
              quarterMode: controller.timingByQuarter,
              onChanged: controller.setTimingByQuarter,
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileHalfQuarterToggle extends StatelessWidget {
  const _MobileHalfQuarterToggle({
    required this.quarterMode,
    required this.onChanged,
  });

  final bool quarterMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: MobileDesign.chip,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment('Half', !quarterMode, () => onChanged(false)),
          _segment('Quarter', quarterMode, () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _segment(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 20,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: selected ? MobileDesign.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
          border: selected ? Border.all(color: MobileDesign.accentEdge) : null,
        ),
        child: Text(
          label,
          style: MobileDesign.textStyle(
            size: 11,
            weight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? MobileDesign.text : _softText,
          ),
        ),
      ),
    );
  }
}

class _PeriodChip {
  const _PeriodChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
}

class _PeriodChipButton extends StatelessWidget {
  const _PeriodChipButton({required this.chip});
  final _PeriodChip chip;

  @override
  Widget build(BuildContext context) {
    final selected = chip.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Material(
        color: selected ? MobileDesign.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: chip.onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border:
                  selected ? Border.all(color: MobileDesign.accentEdge) : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                chip.label,
                style: MobileDesign.textStyle(
                  size: 14,
                  weight: FontWeight.w600,
                  height: 1,
                  color: selected ? MobileDesign.text : _softText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MobileSwipeBody extends StatefulWidget {
  const MobileSwipeBody({
    super.key,
    required this.controller,
    required this.pageController,
    required this.onPageChanged,
    this.onEditRosters,
    this.onEditVerbs,
    this.onNeedsMoreRoom,
  });

  final CaptionV2Controller controller;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback? onEditRosters;
  final VoidCallback? onEditVerbs;
  final VoidCallback? onNeedsMoreRoom;

  @override
  State<MobileSwipeBody> createState() => _MobileSwipeBodyState();
}

class _MobileSwipeBodyState extends State<MobileSwipeBody> {
  double _tabProgress = 0;
  int _scrollLock = -1;

  /// Tabs showing favourites only (0 home, 1 verbs, 2 away), like the remote.
  final Set<int> _favesOnly = {};

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _tabProgress = c.columnFocus.clamp(0, 2).toDouble();
    widget.pageController.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.pageController.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!widget.pageController.hasClients || _scrollLock >= 0) return;
    final page = widget.pageController.page ?? _tabProgress;
    if ((page - _tabProgress).abs() > 0.001) {
      setState(() => _tabProgress = page);
    }
  }

  void _go(int i) {
    _scrollLock = i;
    setState(() => _tabProgress = i.toDouble());
    widget.onPageChanged(i);
    widget.pageController
        .animateToPage(
      i,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    )
        .whenComplete(() {
      if (mounted) setState(() => _scrollLock = -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final single = c.singleTeamMode;
    final pageCount = single ? 2 : 3;
    final focus = _tabProgress.round().clamp(0, pageCount - 1);
    String abbr(String v, String fallback) =>
        v.trim().isEmpty ? fallback : v.trim().toUpperCase();
    final homeSel = c.selectedPlayers.where((r) => r.isHome).length;
    final awaySel = c.selectedPlayers.where((r) => !r.isHome).length;
    final verbOn = (c.selectedVerb ?? '').trim().isNotEmpty;
    final tabs = <({String label, IconData? icon, int badge, bool dot})>[
      (
        label: abbr(c.homeAbbr, 'HOME'),
        icon: null,
        badge: focus == 0 ? 0 : homeSel,
        dot: false,
      ),
      (
        label: 'VERBS',
        icon: null,
        badge: 0,
        dot: focus != 1 && verbOn,
      ),
      if (!single)
        (
          label: abbr(c.awayAbbr, 'AWAY'),
          icon: null,
          badge: focus == 2 ? 0 : awaySel,
          dot: false,
        ),
    ];

    // Near-black roster card like the remote: tab bar on top, pages below.
    return Padding(
      padding: const EdgeInsets.fromLTRB(_cardGap, _cardGap, _cardGap, 0),
      child: FfPanel(
        color: ffAdapt(_phonePanel),
        radius: _cardRadius,
        child: Column(
          children: [
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              // Info's glass bar: a cool blue-white wash over the panel.
              decoration: BoxDecoration(
                color: FfTokens.glassBar,
                border: Border(
                  bottom: BorderSide(color: FfTokens.glassLine),
                ),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      child: _SegmentTab(
                        label: tabs[i].label,
                        icon: tabs[i].icon,
                        badge: tabs[i].badge,
                        dot: tabs[i].dot,
                        selected: focus == i,
                        onTap: () => _go(i),
                        favesOn: _favesOnly.contains(i),
                        onToggleFaves: () => setState(() {
                          if (!_favesOnly.remove(i)) _favesOnly.add(i);
                        }),
                        // Away (right) tab mirrors: ★ after the name.
                        starOnRight: i == 2,
                        editTooltip: i == 1 ? 'Edit verbs' : 'Edit roster',
                        onEdit:
                            i == 1 ? widget.onEditVerbs : widget.onEditRosters,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  gestureSettings: DeviceGestureSettings(
                    touchSlop: (MediaQuery.maybeGestureSettingsOf(context)
                                ?.touchSlop ??
                            kTouchSlop) +
                        8,
                  ),
                ),
                child: ScrollConfiguration(
                  behavior: const MobileDragScrollBehavior(),
                  child: PageView(
                    controller: widget.pageController,
                    onPageChanged: (i) {
                      if (_scrollLock < 0) {
                        setState(() => _tabProgress = i.toDouble());
                      }
                      widget.onPageChanged(i);
                    },
                    children: [
                      MobilePlayerPane(
                        controller: c,
                        isHome: true,
                        favouritesOnly: _favesOnly.contains(0),
                        onNeedsMoreRoom: widget.onNeedsMoreRoom,
                      ),
                      MobileActionsPane(
                        controller: c,
                        onNeedsMoreRoom: widget.onNeedsMoreRoom,
                        remoteStyle: true,
                        favouritesOnly: _favesOnly.contains(1),
                      ),
                      if (!single)
                        MobilePlayerPane(
                          controller: c,
                          isHome: false,
                          favouritesOnly: _favesOnly.contains(2),
                          onNeedsMoreRoom: widget.onNeedsMoreRoom,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.badge = 0,
    this.dot = false,
    this.favesOn = false,
    this.onToggleFaves,
    this.onEdit,
    this.editTooltip = 'Edit',
    this.starOnRight = false,
  });

  /// Mirror the corners: ★ on the right, pencil on the left.
  final bool starOnRight;

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final int badge;
  final bool dot;
  final bool favesOn;
  final VoidCallback? onToggleFaves;
  final VoidCallback? onEdit;
  final String editTooltip;

  static const _muted = MobileDesign.textMuted;
  static const _gold = Color(0xFFF2C14E);

  Widget _corner({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
    required Alignment align,
    double size = 14,
  }) {
    // Icon hugs the tab's outer edge so it sits clear of the centred label.
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 30,
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Align(
              alignment: align,
              child: Icon(icon, size: size, color: color),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = selected ? MobileDesign.text : _softText;
    return Material(
      color: selected ? MobileDesign.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border:
                selected ? Border.all(color: MobileDesign.accentEdge) : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: onToggleFaves != null || onEdit != null ? 26 : 0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null)
                      Icon(
                        icon,
                        size: 18,
                        color: selected ? MobileDesign.accentBright : ink,
                      ),
                    if (label.isNotEmpty)
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MobileDesign.textStyle(
                            size: 13,
                            weight: FontWeight.w700,
                            letterSpacing: 0.4,
                            height: 1,
                            color: ink,
                          ),
                        ),
                      ),
                    if (badge > 0) ...[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: MobileDesign.accentBright,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$badge',
                          style: MobileDesign.textStyle(
                            size: 10,
                            weight: FontWeight.w700,
                            color: const Color(0xFF0E181F),
                          ),
                        ),
                      ),
                    ],
                    if (dot) ...[
                      const SizedBox(width: 5),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: MobileDesign.accentBright,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onToggleFaves != null)
                Positioned(
                  left: starOnRight ? null : 0,
                  right: starOnRight ? 0 : null,
                  top: 0,
                  bottom: 0,
                  child: _corner(
                    icon: favesOn
                        ? PhosphorIconsFill.star
                        : PhosphorIconsRegular.star,
                    color: favesOn ? _gold : _muted,
                    tooltip: favesOn ? 'Show all' : 'Favourites only',
                    onPressed: onToggleFaves!,
                    align: starOnRight
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                  ),
                ),
              if (selected && onEdit != null)
                Positioned(
                  left: starOnRight ? 0 : null,
                  right: starOnRight ? null : 0,
                  top: 0,
                  bottom: 0,
                  child: _corner(
                    icon: PhosphorIconsRegular.pencilSimple,
                    color: _muted,
                    tooltip: editTooltip,
                    onPressed: onEdit!,
                    align: starOnRight
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    size: 13,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MobilePlayerPane extends StatefulWidget {
  const MobilePlayerPane({
    super.key,
    required this.controller,
    required this.isHome,
    this.onNeedsMoreRoom,
    this.favouritesOnly = false,
  });

  final CaptionV2Controller controller;
  final bool isHome;
  final VoidCallback? onNeedsMoreRoom;

  /// Show only starred players (the tab's ★ toggle).
  final bool favouritesOnly;

  @override
  State<MobilePlayerPane> createState() => _MobilePlayerPaneState();
}

class _MobilePlayerPaneState extends State<MobilePlayerPane> {
  static const _offPos = {
    'QB',
    'RB',
    'FB',
    'HB',
    'WR',
    'TE',
    'OT',
    'OG',
    'OL',
    'T',
    'G',
    'C',
  };
  static const _defPos = {
    'DE',
    'DT',
    'NT',
    'DL',
    'EDGE',
    'LB',
    'ILB',
    'OLB',
    'MLB',
    'CB',
    'S',
    'SS',
    'FS',
    'DB',
  };
  static const _stPos = {'K', 'P', 'LS', 'KR', 'PR'};

  CaptionV2Controller get controller => widget.controller;
  bool get isHome => widget.isHome;

  bool get _isFootball {
    final s = controller.sport.trim().toLowerCase();
    return s == 'football' || s == 'nfl' || s == 'ncaafb' || s == 'ncaaf';
  }

  String get _teamKey {
    final abbr = (isHome ? controller.homeAbbr : controller.awayAbbr).trim();
    final side = isHome ? 'H' : 'A';
    return '$side:${abbr.isEmpty ? side : abbr}';
  }

  static String? _jersey(Player player) {
    var raw = player.jerseyNumber?.trim() ?? '';
    while (raw.startsWith('#')) {
      raw = raw.substring(1).trim();
    }
    return raw.isEmpty ? null : raw;
  }

  static _FootballUnit _unitFor(Player player) {
    final raw = (player.position ?? '').trim().toUpperCase();
    if (raw.isEmpty) return _FootballUnit.off;
    // Take primary token when dual-listed ("WR/RB", "LB-S").
    final token = raw
        .split(RegExp(r'[/,\-|]'))
        .map((e) => e.trim())
        .firstWhere((e) => e.isNotEmpty, orElse: () => raw);
    if (_stPos.contains(token)) return _FootballUnit.st;
    if (_defPos.contains(token)) return _FootballUnit.def;
    if (_offPos.contains(token)) return _FootballUnit.off;
    return _FootballUnit.off;
  }

  /// True when enough players have position data to justify OFF/DEF/ST split.
  bool _shouldSplitUnits(List<Player> players) {
    if (!_isFootball || players.isEmpty) return false;
    var withPos = 0;
    for (final p in players) {
      final pos = p.position?.trim() ?? '';
      if (pos.isNotEmpty) withPos++;
    }
    return withPos * 2 >= players.length; // most have position data
  }

  _FootballUnit get _selectedUnit =>
      _footballUnitByTeamKey[_teamKey] ?? _FootballUnit.off;

  void _setUnit(_FootballUnit unit) {
    if (_selectedUnit == unit) return;
    setState(() => _footballUnitByTeamKey[_teamKey] = unit);
  }

  /// Square tiles: the fewest columns (biggest squares) whose rows fit
  /// [height]; past 10 columns the grid scrolls instead.
  ({int cols, double tile, bool scroll}) _fitSquare({
    required int count,
    required double width,
    required double height,
  }) {
    const gap = MobileDesign.playerGap;
    var w = 0.0;
    for (var c = 5; c <= 10; c++) {
      w = (width - gap * (c - 1)) / c;
      final rows = (count / c).ceil().clamp(1, 999);
      if (rows * w + gap * (rows - 1) <= height + 0.5) {
        return (cols: c, tile: w, scroll: false);
      }
    }
    return (cols: 10, tile: w, scroll: true);
  }

  Widget _chipButton({
    required String top,
    required String bottom,
    required bool selected,
    required bool favourite,
    required VoidCallback onTap,
    required double tileH,
    bool coach = false,
  }) {
    // Remote proportions: big jersey, small surname.
    final numberSize = (tileH * 0.42).clamp(14.0, 30.0);
    final nameSize = (tileH * 0.16).clamp(8.0, 11.0);
    // The app's roster tile: one even cool-blue wash and a hairline,
    // surname in spaced capitals over a glowing Inter Tight number.
    final wash = ffAdapt(const Color(0xFF94B3DA));
    final numberColor = favourite
        ? FfTokens.gold
        : (selected ? ffAdapt(const Color(0xFFEAF5FB)) : ffAdapt(Colors.white));
    final nameColor = selected
        ? ffAdapt(const Color(0xFFB4D4E6))
        : ffAdapt(Colors.white).withValues(alpha: 0.55);
    return _MobileQuickTap(
      onTap: onTap,
      color: selected
          ? FfTokens.accentHover.withValues(alpha: 0.18)
          : wash.withValues(alpha: coach ? 0.10 : 0.06),
      pressedColor: wash.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: selected
            ? FfTokens.accentHover.withValues(alpha: 0.9)
            : wash.withValues(alpha: 0.08),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 1),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Same height whatever the name's length, so the numbers line up
            // across a row. Long names shrink to fit; only the very
            // longest trail off.
            SizedBox(
              height: nameSize,
              child: LayoutBuilder(
                builder: (context, box) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth / 0.5),
                    child: Text(
                      top.toUpperCase(),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: MobileDesign.textStyle(
                        size: nameSize * 0.92,
                        weight: FontWeight.w600,
                        letterSpacing: top.length > 5 ? 0 : 0.4,
                        height: 1,
                        color: nameColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
            // Flexible gives the FittedBox a bounded height so the number
            // scales down on short tiles instead of overflowing by a pixel
            // or two.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  bottom,
                  maxLines: 1,
                  style: TextStyle(
                    fontFamily: 'InterTight',
                    fontSize: numberSize * 1.06,
                    fontWeight: FontWeight.w800,
                    fontVariations: const [FontVariation('wght', 800)],
                    height: 1.04,
                    letterSpacing: -0.035 * numberSize,
                    color: numberColor,
                  ).copyWith(
                    fontFeatures: MobileDesign.tabular,
                    // Only picked and favourite numbers glow; on every tile
                    // it made the whole roster look soft.
                    shadows: selected || favourite
                        ? FfTokens.jerseyGlow(
                            color: numberColor,
                            selected: selected,
                            favourite: favourite,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _unitRail({
    required Map<_FootballUnit, int> counts,
    required _FootballUnit selected,
  }) {
    Widget button(_FootballUnit unit, String label) {
      final on = selected == unit;
      return Expanded(
        child: Material(
          color: on ? MobileDesign.accentSoft : MobileDesign.chip,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: () => _setUnit(unit),
            borderRadius: BorderRadius.circular(8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: on ? MobileDesign.accent : MobileDesign.line,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: MobileDesign.textStyle(
                      size: 10,
                      weight: FontWeight.w700,
                      letterSpacing: 0.6, // .06em
                      color: on ? MobileDesign.text : _softText,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${counts[unit] ?? 0}',
                    style: MobileDesign.textStyle(
                      size: 9,
                      weight: FontWeight.w600,
                      color: on ? const Color(0xFF9FC3D8) : _mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 38,
      child: Column(
        children: [
          button(_FootballUnit.off, 'OFF'),
          const SizedBox(height: 5),
          button(_FootballUnit.def, 'DEF'),
          const SizedBox(height: 5),
          button(_FootballUnit.st, 'ST'),
        ],
      ),
    );
  }

  /// Exact pixel height of a fitted grid (rows × tileH + gaps).
  double _gridHeight({
    required int count,
    required double tileH,
    required int cols,
  }) {
    final rows = (count / cols).ceil().clamp(1, 999);
    return rows * tileH + MobileDesign.playerGap * (rows - 1);
  }

  Widget _playerGrid({
    required List<Player> players,
    required List<StaffLine> staff,
    required double tileH,
    required int cols,
    bool scroll = false,
  }) {
    if (players.isEmpty && staff.isEmpty) {
      return Center(
        child: Text(
          'No players',
          style: MobileDesign.textStyle(
            size: 13,
            color: _mutedText,
          ),
        ),
      );
    }

    return GridView.builder(
      padding: EdgeInsets.zero,
      physics: scroll
          ? const BouncingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: MobileDesign.playerGap,
        crossAxisSpacing: MobileDesign.playerGap,
        mainAxisExtent: tileH,
      ),
      itemCount: players.length + staff.length,
      itemBuilder: (context, index) {
        if (index >= players.length) {
          // Coaching staff as player-style chips: surname + role (MGR / HC …).
          final line = staff[index - players.length];
          return _chipButton(
            top: line.shortLastName,
            bottom: line.roleAbbrev,
            selected: controller.isStaffSelected(line, isHome: isHome),
            favourite: false,
            tileH: tileH,
            coach: true,
            onTap: () => controller.toggleStaffLine(line, isHome: isHome),
          );
        }
        final player = players[index];
        final selected = controller.isPlayerSelected(
          player,
          isHome: isHome,
        );
        final favourite = controller.isPlayerFavorite(player, isHome: isHome);
        final jersey = _jersey(player) ?? '—';
        final last = CaptionV2Controller.playerLastName(player).trim();
        final short = last.isEmpty
            ? player.fullName.trim()
            : last.split(RegExp(r'\s+')).first;
        return _chipButton(
          top: short,
          bottom: jersey,
          selected: selected,
          favourite: favourite,
          tileH: tileH,
          onTap: () {
            controller.selectPlayer(
              player,
              isHome: isHome,
              advanceTab: false,
            );
          },
        );
      },
    );
  }

  Widget _alsoRow({
    required bool playersOn,
    required bool teamOn,
    required bool teamsOn,
  }) {
    // Compact: three equal chips, as in the app.
    Widget chip(String label, bool on, TeamSubjectKind kind) => Expanded(
          child: _AlsoPill(
            label: label,
            selected: on,
            onTap: () =>
                controller.toggleTeamSubject(isHome: isHome, kind: kind),
          ),
        );
    return SizedBox(
      height: 26,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          chip('Players', playersOn, TeamSubjectKind.players),
          const SizedBox(width: 5),
          chip('Team', teamOn, TeamSubjectKind.name),
          const SizedBox(width: 5),
          chip('Teammates', teamsOn, TeamSubjectKind.teammates),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Hot-reload / mid-session: fetch coaches if roster is up but staff isn't.
    if (controller.sessionReady &&
        ((isHome ? controller.homeRoster : controller.awayRoster).isNotEmpty) &&
        ((isHome ? controller.homeStaff : controller.awayStaff).isEmpty)) {
      unawaited(controller.ensureStaffLoaded());
    }
    final faves = widget.favouritesOnly;
    final roster = isHome ? controller.homeRoster : controller.awayRoster;
    final allPlayers = faves
        ? [
            for (final p in roster)
              if (controller.isPlayerFavorite(p, isHome: isHome)) p,
          ]
        : roster;
    final staff = faves
        ? const <StaffLine>[]
        : (isHome ? controller.homeStaff : controller.awayStaff);
    if (faves && allPlayers.isEmpty) {
      return Center(
        child: Text(
          'No favourite players',
          style: MobileDesign.textStyle(
            size: 14,
            color: _softText,
          ),
        ),
      );
    }
    if (allPlayers.isEmpty && staff.isEmpty) {
      return Center(
        child: Text(
          'No roster',
          style: MobileDesign.textStyle(
            size: 14,
            color: _softText,
          ),
        ),
      );
    }
    final playersOn = controller.isTeamSubjectSelected(
      isHome: isHome,
      kind: TeamSubjectKind.players,
    );
    final teamOn = controller.isTeamSubjectSelected(
      isHome: isHome,
      kind: TeamSubjectKind.name,
    );
    final teamsOn = controller.withTeammatesIsHome == isHome ||
        controller.isTeamSubjectSelected(
          isHome: isHome,
          kind: TeamSubjectKind.teammates,
        );

    final split = _shouldSplitUnits(allPlayers);
    final counts = <_FootballUnit, int>{
      _FootballUnit.off: 0,
      _FootballUnit.def: 0,
      _FootballUnit.st: 0,
    };
    if (split) {
      for (final p in allPlayers) {
        final u = _unitFor(p);
        counts[u] = (counts[u] ?? 0) + 1;
      }
    }
    final unit = _selectedUnit;
    final visible = !split
        ? allPlayers
        : allPlayers.where((p) => _unitFor(p) == unit).toList(growable: false);

    // Also-row estimate so leftover space falls below it, not between grid & chips.
    const alsoGap = 6.0;
    const alsoRowH = 26.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availForGrid = (constraints.maxHeight - alsoGap - alsoRowH)
              .clamp(0.0, double.infinity);
          if (visible.isEmpty && staff.isEmpty) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _alsoRow(
                  playersOn: playersOn,
                  teamOn: teamOn,
                  teamsOn: teamsOn,
                ),
                const Spacer(),
              ],
            );
          }

          // Square tiles, as wide as they are tall.
          final square = _fitSquare(
            count: visible.length + staff.length,
            width: constraints.maxWidth - (split ? 44 : 0),
            height: availForGrid,
          );
          // Start square, then stretch the rows to fill every bit of the
          // height that is left (never shorter than square).
          final count = visible.length + staff.length;
          final rowCount = (count / square.cols).ceil().clamp(1, 999);
          final fillH =
              (availForGrid - MobileDesign.playerGap * (rowCount - 1)) /
                  rowCount;
          final fit = (
            cols: square.cols,
            tileH: square.scroll ? square.tile : math.max(square.tile, fillH),
          );
          if (square.scroll && widget.onNeedsMoreRoom != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) widget.onNeedsMoreRoom!();
            });
          }

          final gridH = math.min(
            availForGrid,
            _gridHeight(
              count: visible.length + staff.length,
              tileH: fit.tileH,
              cols: fit.cols,
            ),
          );
          final grid = _playerGrid(
            players: visible,
            staff: staff,
            tileH: fit.tileH,
            cols: fit.cols,
            scroll: square.scroll,
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: gridH,
                child: !split
                    ? grid
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _unitRail(counts: counts, selected: unit),
                          const SizedBox(width: 6),
                          Expanded(child: grid),
                        ],
                      ),
              ),
              const SizedBox(height: alsoGap),
              _alsoRow(
                playersOn: playersOn,
                teamOn: teamOn,
                teamsOn: teamsOn,
              ),
              const Spacer(),
            ],
          );
        },
      ),
    );
  }
}

class _AlsoPill extends StatelessWidget {
  const _AlsoPill({
    required this.selected,
    required this.onTap,
    this.label,
    this.child,
  }) : assert(label != null || child != null);

  final bool selected;
  final VoidCallback onTap;
  final String? label;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // Flat, like the app's Players / Team / Teammates chips.
    final wash = ffAdapt(const Color(0xFF94B3DA));
    return _MobileQuickTap(
      onTap: onTap,
      color: selected
          ? FfTokens.accentHover.withValues(alpha: 0.18)
          : wash.withValues(alpha: 0.06),
      pressedColor: wash.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: selected
            ? FfTokens.accentHover.withValues(alpha: 0.9)
            : wash.withValues(alpha: 0.08),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: child ??
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label!,
                  maxLines: 1,
                  style: MobileDesign.textStyle(
                    size: 11.5,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
        ),
      ),
    );
  }
}

class MobileActionsPane extends StatelessWidget {
  const MobileActionsPane({
    super.key,
    required this.controller,
    this.onNeedsMoreRoom,
    this.columns = 5,
    this.scrollWhenTight = false,
    this.remoteStyle = false,
    this.favouritesOnly = false,
  });

  /// Show only starred verbs (the tab's ★ toggle).
  final bool favouritesOnly;

  final CaptionV2Controller controller;
  final VoidCallback? onNeedsMoreRoom;

  /// Phone: centred labels on the remote's roster-chip fill.
  final bool remoteStyle;

  /// Verb columns. Phone stays at 5; desktop may use more so the grid fits.
  final int columns;

  /// When the grid cannot hold every verb at a readable height, scroll
  /// instead of shrinking tiles. Phone leaves this off and asks for room.
  final bool scrollWhenTight;

  List<EffectiveVerb> _allVerbs() {
    final out = <EffectiveVerb>[];
    final seen = <String>{};
    final phase = controller.gamePhase;
    final picked = controller.selectedVerb;
    for (final cat in controller.verbCategories) {
      for (final v in controller.verbDefinitionsByCategory[cat] ??
          const <EffectiveVerb>[]) {
        // Only verbs for this photo's time of game (warm-ups before the
        // game, celebrations after…); the one already picked always stays.
        if (!v.fitsPhase(phase) && v.key != picked) continue;
        if (seen.add(v.key)) out.add(v);
      }
    }
    out.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return out;
  }

  void _toggleVerb(EffectiveVerb verb) {
    final selected = controller.selectedVerb;
    if (selected == verb.key) {
      controller.clearSelectedVerb();
    } else {
      controller.selectVerb(verb.key);
    }
  }

  @override
  Widget build(BuildContext context) {
    final verbs = favouritesOnly
        ? [
            for (final v in _allVerbs())
              if (controller.isVerbFavorite(v.key)) v,
          ]
        : _allVerbs();
    final selected = controller.selectedVerb;
    if (verbs.isEmpty) {
      return Center(
        child: Text(
          favouritesOnly ? 'No favourite verbs' : 'No verbs',
          style: MobileDesign.textStyle(
            size: 14,
            color: _softText,
          ),
        ),
      );
    }
    if (remoteStyle) {
      // Same lettered A–Z list as the remote's verb page.
      // No fill of its own: the blue glass panel shows, as on the rosters.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: RemoteVerbIndexList(
          verbs: [
            for (final v in verbs) RemoteVerbInfo(key: v.key, label: v.label),
          ],
          selectedKey: selected,
          pinnedKey: controller.pinnedVerb,
          onTap: (key) {
            if (controller.selectedVerb == key) {
              controller.clearSelectedVerb();
            } else {
              controller.selectVerb(key);
            }
          },
          onLongPress: controller.toggleVerbPin,
          columns: 4,
          wrapLongLabels: true,
        ),
      );
    }
    return _MobileFiveColVerbsPanel(
      verbs: verbs,
      selectedKey: selected,
      pinnedKey: controller.pinnedVerb,
      onSelect: _toggleVerb,
      onTogglePin: controller.toggleVerbPin,
      onNeedsMoreRoom: onNeedsMoreRoom,
      columns: columns,
      scrollWhenTight: scrollWhenTight,
      remoteStyle: remoteStyle,
    );
  }
}

/// Alphabetical fills down column 1, then column 2, … (5 columns).
class _MobileFiveColVerbsPanel extends StatelessWidget {
  const _MobileFiveColVerbsPanel({
    required this.verbs,
    required this.selectedKey,
    required this.pinnedKey,
    required this.onSelect,
    required this.onTogglePin,
    this.onNeedsMoreRoom,
    this.columns = 5,
    this.scrollWhenTight = false,
    this.remoteStyle = false,
  });

  final bool remoteStyle;
  final List<EffectiveVerb> verbs;
  final String? selectedKey;
  final String? pinnedKey;
  final ValueChanged<EffectiveVerb> onSelect;
  final ValueChanged<String> onTogglePin;
  final VoidCallback? onNeedsMoreRoom;
  final int columns;
  final bool scrollWhenTight;

  /// Same face as the remote's verb tiles.
  Widget _remoteTile(EffectiveVerb verb, double height, bool on, bool pinned) {
    final radius = BorderRadius.circular(MobileDesign.playerRadius);
    return SizedBox(
      height: height,
      child: _MobileQuickTap(
        onTap: () => onSelect(verb),
        onLongPress: () => onTogglePin(verb.key),
        color: on ? MobileDesign.accentSoft : _rosterChip,
        pressedColor: on ? MobileDesign.accentSoft : MobileDesign.hover,
        borderRadius: radius,
        glass: true,
        glassStrength: on ? 0.7 : 1.0,
        border: Border.all(
          color: on
              ? MobileDesign.accentBright
              : (pinned ? MobileDesign.accentEdge : Colors.transparent),
          width: on ? 1.5 : 1,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (pinned) ...[
                  const Icon(
                    PhosphorIconsFill.pushPin,
                    size: 10,
                    color: Color(0xFF7FB4CF),
                  ),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    verb.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: height < 32 ? 11 : 12,
                      weight: FontWeight.w500,
                      height: 1.15,
                      color: on
                          ? const Color(0xFFCFE7F3)
                          : const Color(0xFFDDE3E8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(EffectiveVerb verb, double height) {
    final on = selectedKey == verb.key;
    final pinned = pinnedKey == verb.key;
    if (remoteStyle) return _remoteTile(verb, height, on, pinned);
    return SizedBox(
      height: height,
      child: _MobileQuickTap(
        onTap: () => onSelect(verb),
        onLongPress: () => onTogglePin(verb.key),
        color: on ? MobileDesign.accentSoft : MobileDesign.chip,
        pressedColor: on ? MobileDesign.accentSoft : MobileDesign.hover,
        borderRadius: BorderRadius.circular(MobileDesign.playerRadius),
        border: Border.all(
          color: on
              ? MobileDesign.accentEdge
              : (pinned ? MobileDesign.accentBright : Colors.transparent),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              verb.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MobileDesign.textStyle(
                size: height < 32 ? 11 : 12,
                weight: (on || pinned) ? FontWeight.w700 : FontWeight.w600,
                height: 1.15,
                color: MobileDesign.text,
              ),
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
        const pad = 12.0;
        const gap = 6.0;
        final cols = columns.clamp(1, 12);
        final rows = (verbs.length / cols).ceil().clamp(1, 99);
        final availableH = constraints.maxHeight - pad * 2;
        const idealH = 38.0;
        const minH = 28.0;
        final rawH =
            rows <= 1 ? idealH : (availableH - gap * (rows - 1)) / rows;
        // Fit rule only when it would overflow — shrink tiles, never scroll.
        final wouldOverflow = rawH < minH - 0.5;
        if (wouldOverflow && !scrollWhenTight && onNeedsMoreRoom != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            onNeedsMoreRoom!();
          });
        }
        final fitH = scrollWhenTight && wouldOverflow
            ? idealH
            : rawH.clamp(wouldOverflow ? 1.0 : minH, idealH);

        final bands = List.generate(cols, (col) {
          final start = col * rows;
          if (start >= verbs.length) return const <EffectiveVerb>[];
          final end = (start + rows).clamp(0, verbs.length);
          return verbs.sublist(start, end);
        });

        final grid = Padding(
          padding: const EdgeInsets.fromLTRB(pad, 4, pad, pad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++) ...[
                if (c > 0) const SizedBox(width: gap),
                Expanded(
                  child: Column(
                    children: [
                      for (var r = 0; r < bands[c].length; r++) ...[
                        if (r > 0) SizedBox(height: gap),
                        _tile(bands[c][r], fitH),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
        if (scrollWhenTight && wouldOverflow) {
          return SingleChildScrollView(child: grid);
        }
        return grid;
      },
    );
  }
}

class _MobileQuickTap extends StatefulWidget {
  const _MobileQuickTap({
    required this.onTap,
    required this.color,
    required this.pressedColor,
    required this.borderRadius,
    required this.child,
    this.onLongPress,
    this.border,
    this.bottomBorder = false,
    this.glass = false,
    this.glassStrength = 1.0,
  });

  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Color color;
  final Color pressedColor;
  final BorderRadius borderRadius;
  final Widget child;
  final BoxBorder? border;
  final bool bottomBorder;

  /// Frosted-glass face with a reflection ([FfGlassSheen]).
  final bool glass;
  final double glassStrength;

  @override
  State<_MobileQuickTap> createState() => _MobileQuickTapState();
}

class _MobileQuickTapState extends State<_MobileQuickTap> {
  static const _slop = 14.0;
  static const _longPressDelay = Duration(milliseconds: 450);

  int? _pointer;
  Offset? _down;
  bool _pressed = false;
  bool _armed = false;
  Timer? _longPressTimer;
  bool _longPressFired = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _startLongPressTimer() {
    _longPressTimer?.cancel();
    if (widget.onLongPress == null) return;
    _longPressFired = false;
    _longPressTimer = Timer(_longPressDelay, () {
      if (!_armed) return;
      _longPressFired = true;
      HapticFeedback.mediumImpact();
      widget.onLongPress?.call();
      _clearPointer();
    });
  }

  void _clearPointer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _pointer = null;
    _down = null;
    _armed = false;
    _setPressed(false);
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        _down = event.position;
        _armed = true;
        _startLongPressTimer();
        _setPressed(true);
      },
      onPointerMove: (event) {
        if (event.pointer != _pointer || _down == null) return;
        if ((event.position - _down!).distance > _slop) {
          _armed = false;
          _setPressed(false);
        }
      },
      onPointerUp: (event) {
        if (event.pointer != _pointer) return;
        final fire = _armed && !_longPressFired;
        _clearPointer();
        if (fire) widget.onTap();
      },
      onPointerCancel: (event) {
        if (event.pointer != _pointer) return;
        _clearPointer();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 40),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: _pressed ? widget.pressedColor : widget.color,
          borderRadius: widget.borderRadius,
          border: widget.border ??
              (widget.bottomBorder
                  ? const Border(
                      bottom: BorderSide(color: MobileDesign.line),
                    )
                  : null),
        ),
        child: widget.glass
            ? CustomPaint(
                painter: FfGlassSheen(
                  radius: widget.borderRadius.topLeft.x,
                  pressed: _pressed,
                  strength: widget.glassStrength,
                ),
                child: widget.child,
              )
            : widget.child,
      ),
    );
  }
}

Future<void> _openPhotoGrid(
  BuildContext context, {
  required CaptionV2Controller controller,
  required VoidCallback onEdit,
  VoidCallback? onOpenPhotos,
  String? scrollToPath,
}) async {
  if (onOpenPhotos != null && scrollToPath == null) {
    onOpenPhotos();
    return;
  }
  await MobilePhotosPage.open(
    context,
    controller: controller,
    onEdit: onEdit,
    scrollToPath: scrollToPath,
  );
}

void _openCardIngestNew(
  BuildContext context, {
  required CaptionV2Controller controller,
  required ValueChanged<String?> onViewThumbs,
}) {
  final index = controller.firstCardIngestNewIndex();
  String? scrollTo;
  if (index != null) {
    controller.goToIndex(index);
    scrollTo = controller.imagePaths[index];
  }
  controller.acknowledgeCardIngestUnseen();
  onViewThumbs(scrollTo);
}

Future<void> _ingestFromCard(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MobileCardIngestPage(controller: controller),
    ),
  );
}

Future<void> _showFtpFailedSheet(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  final failed = List<String>.from(controller.ftpUnresolvedFailedPaths);
  if (failed.isEmpty) return;
  String nameOf(String path) => path.split(RegExp(r'[/\\]')).last;
  final reasons = {
    for (final path in failed) path: controller.ftpFailureReason(path),
  };
  final distinct = {
    for (final reason in reasons.values)
      if (reason != null && reason.isNotEmpty) reason,
  };
  // One reason for all: say it once. Several: each photo shows its own.
  final shared = distinct.length == 1 &&
          reasons.values.every((reason) => reason == distinct.first)
      ? distinct.first
      : null;
  final n = failed.length;
  const shown = 8;
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: MobileGlass.barrier,
    isScrollControlled: true,
    builder: (sheetContext) => MobileGlassActionSheet(
      icon: PhosphorIconsRegular.warningCircle,
      iconColor: MobileDesign.danger,
      title: n == 1 ? '1 photo didn\'t send' : '$n photos didn\'t send',
      body: [
        if (shared != null) ...[
          const SizedBox(height: 12),
          MobileGlassNotice(
            message: shared,
            tone: MobileNoticeTone.error,
          ),
        ],
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.4,
          ),
          child: MobileGlassTile(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final path in failed.take(shown))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: shared == null
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Text(
                            nameOf(path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MobileDesign.textStyle(
                              size: 13,
                              weight: FontWeight.w600,
                              height: 18 / 13,
                              color: shared == null
                                  ? MobileDesign.text
                                  : _softText,
                            ),
                          ),
                          if (shared == null)
                            Text(
                              reasons[path] ?? 'No reason was given.',
                              style: MobileDesign.textStyle(
                                size: 12,
                                height: 16 / 12,
                                color: MobileDesign.errorFg,
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (n > shown)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '+${n - shown} more',
                        textAlign: TextAlign.center,
                        style: MobileDesign.textStyle(
                          size: 12,
                          color: _mutedText,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
      actions: [
        MobileSheetButton(
          label: 'Retry $n',
          kind: MobileSheetButtonKind.primary,
          onTap: () => Navigator.of(sheetContext).pop('retry'),
        ),
        MobileSheetButton(
          label: 'Dismiss',
          muted: true,
          onTap: () => Navigator.of(sheetContext).pop('dismiss'),
        ),
      ],
    ),
  );
  if (!context.mounted || action == null) return;
  if (action == 'dismiss') {
    controller.dismissFtpFailures();
    return;
  }
  if (action == 'retry') {
    controller.dismissFtpFailures();
    await controller.transmitPaths(failed);
  }
}

const _dockBarH = 40.0;
const _dockBarRadius = 10.0;

class MobileDockBar extends StatelessWidget {
  const MobileDockBar({
    super.key,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onSaveNext,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onFtp,
    this.ftpLabel = 'FTP',
  });

  final VoidCallback onSavePrevious;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onSaveNext;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback? onFtp;
  final String ftpLabel;

  @override
  Widget build(BuildContext context) {
    // ‹ · Save › · FTP · ••• — caption tools live in the ••• menu.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: FfTokens.nocturneDeep,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Row(
          children: [
            Tooltip(
              message: 'Save and previous photo',
              child: Material(
                color: MobileDesign.chip,
                borderRadius: BorderRadius.circular(_dockBarRadius),
                child: InkWell(
                  onTap: onSavePrevious,
                  borderRadius: BorderRadius.circular(_dockBarRadius),
                  child: const SizedBox(
                    width: 48,
                    height: _dockBarH,
                    child: Icon(
                      PhosphorIconsRegular.caretLeft,
                      size: 18,
                      color: MobileDesign.text,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _DockTools(
                onCopy: onCopy,
                onPaste: onPaste,
                onPasteLast: onPasteLast,
                history: captionHistory,
                onHistorySelect: onCaptionHistorySelect,
              ),
            ),
            const SizedBox(width: 6),
            _DockPrimary(label: 'Save', onTap: onSaveNext, expand: false),
            if (onFtp != null) ...[
              const SizedBox(width: 6),
              SizedBox(
                width: 64,
                child: _DockFtp(label: ftpLabel, onTap: onFtp),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Copy · Paste · Last · History — same cluster as the main app's dock.
class _DockTools extends StatelessWidget {
  const _DockTools({
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.history,
    this.onHistorySelect,
  });

  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final List<CaptionHistoryEntry> history;
  final ValueChanged<CaptionHistoryEntry>? onHistorySelect;

  static Widget _face(IconData icon, String label, {bool enabled = true}) {
    final fg = enabled ? _softText : _mutedText;
    return SizedBox(
      height: _dockBarH,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: enabled ? MobileDesign.text : fg),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: MobileDesign.textStyle(
                size: 10,
                weight: FontWeight.w600,
                height: 1,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tool(IconData icon, String label, String tip, VoidCallback onTap) {
    return Expanded(
      child: Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: _face(icon, label),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recent = onHistorySelect == null
        ? const <CaptionHistoryEntry>[]
        : history.take(5).toList(growable: false);
    return Container(
      height: _dockBarH,
      decoration: BoxDecoration(
        color: _barWash,
        borderRadius: BorderRadius.circular(_dockBarRadius),
        border: Border.all(color: _hairline),
      ),
      child: Row(
        children: [
          _tool(PhosphorIconsRegular.copy, 'Copy', 'Copy caption', onCopy),
          _tool(PhosphorIconsRegular.clipboardText, 'Paste', 'Paste caption',
              onPaste),
          _tool(PhosphorIconsRegular.arrowBendDownLeft, 'Last',
              'Paste last caption', onPasteLast),
          Expanded(
            child: PopupMenuButton<int>(
              tooltip: 'Caption history',
              enabled: recent.isNotEmpty,
              padding: EdgeInsets.zero,
              position: PopupMenuPosition.over,
              offset: const Offset(0, -8),
              color: MobileDesign.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: MobileDesign.line2),
              ),
              onSelected: (i) {
                if (i >= 0 && i < recent.length) {
                  onHistorySelect?.call(recent[i]);
                }
              },
              itemBuilder: (context) => [
                for (var i = 0; i < recent.length; i++)
                  PopupMenuItem<int>(
                    value: i,
                    child: SizedBox(
                      width: 260,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            recent[i].body.trim().isEmpty
                                ? '(empty caption)'
                                : recent[i].body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MobileDesign.textStyle(
                              size: 13,
                              weight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatCaptionHistoryAgo(recent[i].savedAt),
                            style: MobileDesign.textStyle(
                              size: 11,
                              color: _softText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              child: _face(
                PhosphorIconsRegular.clockCounterClockwise,
                'History',
                enabled: recent.isNotEmpty,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockFtp extends StatelessWidget {
  const _DockFtp({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_dockBarRadius),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF243848),
            Color(0xFF15242E),
            Color(0xFF0E181F),
          ],
          stops: [0.0, 0.6, 1.0],
        ),
        border: Border.all(color: const Color(0xF24A7A96)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x404A7A96),
            blurRadius: 18,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_dockBarRadius),
          child: SizedBox(
            height: _dockBarH,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 17,
                      weight: FontWeight.w700,
                      height: 1,
                      color: Colors.white,
                    ),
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

class _DockPrimary extends StatelessWidget {
  const _DockPrimary({
    required this.label,
    required this.onTap,
    this.expand = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final body = Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(_dockBarRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(_dockBarRadius),
        child: SizedBox(
          height: _dockBarH,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: expand ? 0 : 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              children: [
                Text(
                  '$label \u203a',
                  style: MobileDesign.textStyle(
                    size: 16,
                    weight: FontWeight.w700,
                    color: MobileDesign.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (expand) return Expanded(child: body);
    return body;
  }
}

/// Full-screen black viewer: contain, swipe, pinch, ✕.
class _MobileFullscreenViewer extends StatefulWidget {
  const _MobileFullscreenViewer({
    required this.controller,
    required this.editSession,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;

  static Future<void> open(
    BuildContext context, {
    required CaptionV2Controller controller,
    required PhotoEditSession editSession,
  }) {
    // Priority-warm current (and neighbors) at fullscreen size so the first
    // enlarge isn't stuck on a cold full-JPEG decode.
    final paths = controller.imagePaths;
    final index = controller.currentIndex;
    if (index >= 0 && index < paths.length) {
      unawaited(
        OrientedImageBytes.load(
          paths[index],
          maxWidth: OrientedImageBytes.mobileFullscreenMaxWidth,
          priority: true,
        ),
      );
    }
    final neighborJobs = <OrientedPrefetchJob>[];
    for (final i in [index + 1, index - 1]) {
      if (i < 0 || i >= paths.length) continue;
      neighborJobs.add(
        OrientedPrefetchJob(
          path: paths[i],
          maxWidth: OrientedImageBytes.mobileFullscreenMaxWidth,
        ),
      );
    }
    if (neighborJobs.isNotEmpty) {
      unawaited(
        OrientedImageBytes.prefetchAll(
          neighborJobs,
          isCurrent: () => true,
        ),
      );
    }

    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        barrierColor: Colors.black,
        pageBuilder: (_, __, ___) => _MobileFullscreenViewer(
          controller: controller,
          editSession: editSession,
        ),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  State<_MobileFullscreenViewer> createState() =>
      _MobileFullscreenViewerState();
}

class _MobileFullscreenViewerState extends State<_MobileFullscreenViewer> {
  late final PageController _pages;
  final Map<int, TransformationController> _transforms = {};

  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: widget.controller.currentIndex);
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final t in _transforms.values) {
      t.dispose();
    }
    super.dispose();
  }

  TransformationController _transformFor(int index) {
    return _transforms.putIfAbsent(index, TransformationController.new);
  }

  void _onPageChanged(int index) {
    widget.controller.goToIndex(index);
    for (final entry in _transforms.entries) {
      if (entry.key != index) {
        entry.value.value = Matrix4.identity();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final paths = widget.controller.imagePaths;
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, widget.editSession]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _pages,
                itemCount: paths.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, index) {
                  final path = paths[index];
                  final grade = widget.editSession.adjustmentsFor(path);
                  final crop = widget.editSession.cropFor(path);
                  return InteractiveViewer(
                    transformationController: _transformFor(index),
                    minScale: 1,
                    maxScale: 5,
                    child: Center(
                      child: OrientedFilePreview(
                        path: path,
                        version: widget.controller.imageContentStamp(path),
                        fit: BoxFit.contain,
                        // Match warmup — full-res decode made first open crawl.
                        cacheWidth: OrientedImageBytes.mobileFullscreenMaxWidth,
                        adjustments: grade.isNeutral ? null : grade,
                        viewCrop: crop.isFull ? null : crop,
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 8,
                right: 12,
                child: Material(
                  color: const Color(0xB3101418),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: () => Navigator.of(context).maybePop(),
                    borderRadius: BorderRadius.circular(10),
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: Icon(
                          PhosphorIconsRegular.x,
                          size: 18,
                          color: MobileDesign.text,
                        ),
                      ),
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

String _twelveHourTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final second = value.second.toString().padLeft(2, '0');
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute:$second $suffix';
}
