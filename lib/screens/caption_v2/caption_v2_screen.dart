import 'data/effective_verb_catalog.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../photo_edit/photo_edit_panel.dart';
import '../../photo_edit/photo_edit_session.dart';
import '../../dev/detection_test/detection_test_entry.dart';
import '../../services/ai_captioner.dart';
import '../../services/admin_service.dart';
import '../../services/ai_features.dart';
import '../../services/training_print_service.dart';
import '../../services/verb_classifier_channel.dart';
import '../../caption_style/sport_verb_categories.dart';
import '../../services/incoming_files_service.dart';
import '../../services/verb_admin_choice.dart';
import '../../services/auth_service.dart';
import '../../services/mlb_api_service.dart';
import '../../flo_layout_constants.dart';
import '../../theme/ff_backdrop.dart';
import '../../theme/ff_panel.dart';
import '../../theme/ff_tokens.dart';
import '../../widgets/flo_caption_typing_loader.dart';
import '../../widgets/flo_orbit_breach.dart';
import '../../widgets/admin_screen.dart';
import '../../widgets/admin_face_id_dialog.dart';
import '../../widgets/app_styled_dialogs.dart';
import '../../widgets/caption_layout_builder_dialog.dart';
import '../../widgets/oriented_file_preview.dart';
import '../../utils/account_initials.dart';
import '../../utils/oriented_image_bytes.dart';
import '../../services/camera_serial_service.dart';
import '../../services/crash_reporting_service.dart';
import '../../widgets/bug_report_dialog.dart';
import '../../widgets/flo_boot_splash.dart';
import '../../widgets/flo_loading_caption.dart';
import '../../widgets/flo_loading_rocket.dart';
import '../../widgets/preferences_dialog.dart';
import '../../widgets/older_roster_dialog.dart';
import '../../widgets/unknown_serial_dialog.dart';
import 'caption_v2_flag.dart';
import 'caption_v2_shortcuts.dart';
import 'data/caption_history.dart';
import 'data/caption_transfer_payload.dart';
import 'data/caption_v2_controller.dart';
import 'data/team_abbrev.dart';
import 'layout/ai_folder_options_dialog.dart';
import 'layout/duplicate_jersey_dialog.dart';
import 'layout/caption_v2_search.dart';
import 'layout/caption_v2_iptc_dialog.dart';
import 'layout/caption_v2_photo_actions.dart';
import 'layout/caption_v2_startup_screen.dart';
import 'layout/desktop_drum_picker.dart';
import 'layout/desktop_start_screen.dart';
import 'layout/frame_review_route.dart';
import 'layout/photo_column.dart';
import 'layout/roster_column.dart';
import 'layout/roster_import_dialog.dart';
import 'layout/verbs_column.dart';
import '../../services/mac_menu_bridge.dart';
import '../../services/mac_spell_check_service.dart';
import '../../services/preferences_service.dart';
import '../../services/flofile_storage_service.dart';
import '../../services/bluetooth_remote/bluetooth_remote_client.dart';
import '../../services/bluetooth_remote/bluetooth_remote_host.dart';
import '../../services/bluetooth_remote/remote_protocol.dart';
import '../../services/voice_pick_channel.dart';
import 'mobile/mobile_bluetooth_remote.dart';
import 'mobile/mobile_caption_workspace.dart';
import 'mobile/mobile_camera_import_sheet.dart';
import 'mobile/mobile_card_ingest_page.dart';
import '../../utils/camera_ingest_bridge.dart';
import 'mobile/tag_to_ftp_page.dart';
import 'mobile/mobile_edit_photo.dart';
import 'mobile/mobile_phone_frame.dart';
import 'mobile/mobile_settings.dart';
import 'mobile/mobile_start_screen.dart';
import 'mobile/mobile_design.dart';
import 'mobile/mobile_glass.dart';
import 'widgets/auto_caption_notice.dart';
import 'widgets/caption_strip.dart';
import 'widgets/frame_status_dot.dart';
import 'widgets/freeform_pill.dart';
import 'widgets/voice_live_panel.dart';
import 'widgets/voice_pick_button.dart';
import 'widgets/ftp_active_dialog.dart';
import 'widgets/ftp_history_dialog.dart';
import 'widgets/mobile_photo_filmstrip.dart';
import 'widgets/shortcuts_menu.dart';
import 'widgets/transmit_dock.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import '../../widgets/ff_menu.dart';
import '../../widgets/top_toast.dart';
import 'widgets/ai_caption_review.dart';

/// Caption V2 screen — full layout + behaviour behind `CAPTION_V2`.
class CaptionV2Screen extends StatefulWidget {
  const CaptionV2Screen({super.key});

  @override
  State<CaptionV2Screen> createState() => _CaptionV2ScreenState();
}

/// Desktop layouts: Info (rosters + verbs), Visual (big picture) and
/// Firebar (type-only command palette).
/// Little mic badge on the Firebar flame (the layout listens as well as
/// types). Draws over the corner of the icon it sits on.
class FireMicBadge extends StatelessWidget {
  const FireMicBadge({super.key, required this.color, this.size = 9});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0xFF14181C),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(Icons.mic_rounded, size: size * 0.78, color: color),
    );
  }
}

/// Desktop layouts. The switcher offers Info, Visual and Firebar.
///
/// The enum names are what's saved in preferences, so they stay as they are
/// even where the name shown has changed.
enum DesktopLayoutMode {
  /// "Info".
  captioning,

  /// "Visual".
  bigPicture,

  /// Firebar Original: the type-only Firebar layout. Hidden (not in the
  /// switcher; a saved choice opens [superbar]) but kept.
  firebar,

  /// Voice Bar: the talk-only layout. Hidden like [firebar], but kept.
  voice,

  /// "Firebar": Firebar Original and the Voice Bar combined, one bar to type
  /// or talk into (shown with a little mic on its flame).
  superbar,
}

/// Visual-mode stages: a photo is in exactly one (sent wins over captioned).
enum _BigPictureBrowseScope { all, toCaption, ready, sent }

enum _BigPictureBrowseSort {
  captureAscending,
  captureDescending,
  filenameAscending,
  filenameDescending,
}

class _CaptionV2ScreenState extends State<CaptionV2Screen>
    with WidgetsBindingObserver {
  final _controller = CaptionV2Controller();
  late final PhotoEditSession _photoEdit = PhotoEditSession(
    onReplaced: _controller.noteImageFileReplaced,
  );
  final _searchFocus = FocusNode();
  final _searchText = TextEditingController();
  final _firebarShellKey = GlobalKey();
  final _rootFocus = FocusNode();
  PageController? _pageController;
  String? _lastObservedStatus;
  int _lastAiFolderOfferId = 0;
  int _lastShownTipId = 0;
  double? _photoWidth;

  /// Firebar layout: photo column width the user dragged to (else auto).
  double? _firebarPhotoWidth;
  LayerLink? _minimalBarLinkStore;
  bool? _minimalListOpen;

  /// Firebar layout pop-up tab: 'teams' or 'verbs'.
  String? _minimalListTab;

  LayerLink get _minimalBarLink => _minimalBarLinkStore ??= LayerLink();
  double? _captionBoxHeight;
  final _captionMeasureKey = GlobalKey();
  bool _burstSaveDialogOpen = false;
  StreamSubscription<List<String>>? _incomingFilesSub;
  StreamSubscription<ConnectedCamera>? _cameraAttachedSub;
  bool _ingestPageOpen = false;
  bool _cameraPromptOpen = false;

  /// Plugged in outside a session; offered once a session opens.
  ConnectedCamera? _pendingCamera;
  bool _incomingIngestInFlight = false;
  bool _incomingNeedsSessionSnackShown = false;

  @override
  void reassemble() {
    super.reassemble();
    unawaited(_controller.reloadVerbCatalog());
  }

  bool _saveInFlight = false;
  VoidCallback? _confirmBurstSaveSelected;

  /// True only while the Save-to-Burst popover is open (not merely because a
  /// confirm callback is non-null).
  bool _burstPopoverOpen = false;
  VoidCallback? _dismissBurstPopoverFn;
  bool _serialBylinesPromptOpen = false;
  bool _mobileThumbsOpen = false;
  bool _captionExpanded = false;
  int _lastSyncedColumnFocus = -1;

  /// Auto-open IPTC once per session when caption fields are still missing.
  bool _captionIptcAutoPromptDone = false;
  bool _captionIptcDialogOpen = false;
  int _captionIptcPromptSessionGen = -1;
  bool? _lastBluetoothHostSessionReady;

  /// Phone hub → New Caption Session. Reset when leaving the session.
  bool _mobileCaptionSetup = false;

  /// Desktop hub → New Caption Session. Reset when leaving the session.
  bool _desktopCaptionSetup = false;
  bool _wasSessionReady = false;
  bool _wasSessionLoading = false;

  /// True while the session rocket was on-screen this load (not jersey gate).
  bool _sessionHadRocket = false;

  /// Hold the loading pane after load ends so the rocket can fly off.
  bool _sessionRocketDeparting = false;

  /// True from the land handoff until the workspace has fully faded up.
  /// The camera import prompt waits for this.
  bool _revealSettling = false;

  /// Set when the moon-land finale hands off; the workspace fades in once.
  bool _revealFromLand = false;
  final ValueNotifier<DesktopLayoutMode> _desktopLayoutMode =
      ValueNotifier(DesktopLayoutMode.captioning);

  /// Mode whose palette the ground shows. Leads [_desktopLayoutMode] on a
  /// mode switch, so the old layout slides out over the new background.
  final ValueNotifier<DesktopLayoutMode> _backdropMode =
      ValueNotifier(DesktopLayoutMode.captioning);

  /// Mode pinned with right-click → "Use as Default"; opens at launch.
  final ValueNotifier<DesktopLayoutMode?> _defaultLayoutMode =
      ValueNotifier(null);

  Future<void> _setDefaultLayoutMode(DesktopLayoutMode? mode) async {
    _defaultLayoutMode.value = mode;
    final prefs = await PreferencesService.getInstance();
    await prefs.saveDesktopDefaultLayoutMode(mode?.name);
  }

  /// Every mode change goes through here so the ground follows it.
  void _applyDesktopLayoutMode(DesktopLayoutMode mode) {
    // Superbar wears the Voice Bar's violet where the Firebar is orange.
    FfTokens.superbarAccent =
        mode == DesktopLayoutMode.superbar && VoicePickChannel.supported
            ? FfTokens.superbarViolet
            : null;
    _desktopLayoutMode.value = mode;
    _backdropMode.value = mode;
  }

  /// Slides the workspace out/in around a desktop mode switch.
  final GlobalKey<_LayoutSlideState> _layoutSlide = GlobalKey();
  bool _layoutSwitchBusy = false;

  /// Latest mode clicked while a slide was running; played after it lands.
  DesktopLayoutMode? _queuedLayoutMode;

  /// Mode toggle crossfade: a frozen picture of the old layout drawn over
  /// the new one, faded away once the new layout has painted.
  _BigPictureBrowseScope _bigPictureScope = _BigPictureBrowseScope.all;
  _BigPictureBrowseSort _bigPictureSort =
      _BigPictureBrowseSort.captureAscending;
  int _captionFocusRequest = 0;
  bool? _lastRemoteConnected;

  /// Enter Big Picture once the session is ready after a remote open.
  bool _pendingBigPictureForRemote = false;

  /// The phone has its Remote page open. A Bluetooth pair alone (the phone
  /// connects in the background) does not count.
  bool _phoneRemoteOpen = false;

  /// Big Picture was entered by the phone remote, not picked on the Mac.
  bool _bigPictureFromRemote = false;

  /// Phone start hub remote tile — auto-reconnect when a desktop was paired.
  String? _hubRememberedPin;
  String? _hubRememberedHostName;
  bool _hubRemoteListening = false;
  String _remoteTileStatus = 'Not connected';
  bool _remoteTileLive = false;
  bool _remoteTilePending = false;

  /// Inherited widgets (MediaQuery) are unsafe until [didChangeDependencies].
  bool _inheritedReady = false;
  bool _loadedDesktopLayoutPreference = false;
  static const double _desktopBreakpoint = kCaptionV2MobileBreakpoint;
  static double get _gap => 6;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CrashReportingService.updateSessionContext(screen: 'caption_v2');
    _pageController = PageController(initialPage: 0);
    _controller.addListener(_onController);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_maybeShowFreeformHint());
    });
    _controller.onSaveTransmit = ({required bool transmit}) async {
      await _saveInDirection(next: true, transmit: transmit);
    };
    _controller.confirmRetransmit = (alreadySent) async {
      if (!mounted || alreadySent.isEmpty) return false;
      final single = alreadySent.length == 1;
      if (_isPhoneLayout) {
        return showMobileGlassConfirm(
          context: context,
          icon: PhosphorIconsRegular.arrowsClockwise,
          iconColor: MobileDesign.gold,
          title: 'Already uploaded',
          message: single
              ? 'This photo was already FTP’d. Send it again?'
              : '${alreadySent.length} of these were already FTP’d. '
                  'Send them again?',
          confirmLabel: 'Upload again',
        );
      }
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'Already uploaded',
        message: single
            ? 'This photo was already FTP’d. Send it again?'
            : '${alreadySent.length} of these were already FTP’d. Send them again?',
        cancelLabel: 'Cancel',
        confirmLabel: 'Upload again',
      );
      return ok == true;
    };
    _controller.confirmFtpDestination = ({
      required String profileName,
      required String host,
      required String remoteDir,
    }) async {
      if (!mounted) return false;
      final folder = remoteDir.trim();
      final destination =
          folder.isEmpty || folder == '/' ? host : '$host\n$folder';
      if (_isPhoneLayout) {
        return showMobileGlassConfirm(
          context: context,
          icon: PhosphorIconsRegular.paperPlaneTilt,
          title: 'Send to “$profileName”?',
          message: destination,
          confirmLabel: 'FTP',
        );
      }
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'Confirm FTP',
        message: 'Send to “$profileName”?\n\n$destination',
        cancelLabel: 'Cancel',
        confirmLabel: 'FTP',
      );
      return ok == true;
    };
    _searchFocus.addListener(() {
      if (_searchFocus.hasFocus) {
        _controller.setSearchOpen(true);
      }
      if (mounted) setState(() {});
    });
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    // App-wide: mouse back / forward → save & previous / save & next.
    // A widget Listener often misses these side buttons on macOS.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointerEvent);
    _installMacMenuHandlers();
    _installIncomingFilesListener();
    if (CameraIngestBridge.supported) {
      _cameraAttachedSub =
          CameraIngestBridge.attached.listen(_onCameraAttached);
    }
    PreferencesService.getInstance().then((prefs) {
      if (!mounted) return;
      prefs.applicationModesRevision.addListener(_syncBluetoothRemoteHost);
    });
    BluetoothRemoteHost.instance.addListener(_onBluetoothRemoteHostChanged);
    FloLaunchRoot.hubStarfield.addListener(_onHubStarfieldChanged);
    _controller.bootstrap();
    _syncBluetoothRemoteHost();
    // Prefetch remembered pair labels. BLE only starts when a PIN was saved
    // before (or the user opens Remote) so first-run never prompts early.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_loadHubRemoteLabels(startPresenceIfReady: true));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isPhoneLayout) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_onPhoneAppResumed());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      // Keep an active pair; only pause scanning / reconnect attempts.
      unawaited(_stopHubRemoteProbe());
    }
  }

  Future<void> _onPhoneAppResumed() async {
    if (!mounted || !_isPhoneLayout) return;
    await _loadHubRemoteLabels(startPresenceIfReady: true);
  }

  void _onHubStarfieldChanged() {
    if (!mounted) return;
    if (!_isPhoneLayout || _mobileCaptionSetup) {
      unawaited(_stopHubRemoteProbe());
      return;
    }
    // Keep looking for a remembered desktop during cold-start rocket and after
    // the hub takes over — connection is part of app loading, not only the hub.
    if (FloLaunchRoot.hubStarfield.value || FloLoadingRocket.hasActive) {
      unawaited(_ensurePhoneLooksForDesktop());
    } else {
      unawaited(_stopHubRemoteProbe());
    }
  }

  /// Hub tile copy from prefs; optionally begin remembered-host presence.
  Future<void> _loadHubRemoteLabels({bool startPresenceIfReady = false}) async {
    if (!_isPhoneLayout) return;
    final remembered =
        await BluetoothRemoteClient.instance.loadRememberedPairing();
    if (!mounted) return;
    _hubRememberedPin = remembered.pin;
    _hubRememberedHostName = remembered.hostName;
    _updateRemoteTileStatus();
    if (startPresenceIfReady) {
      await _ensurePhoneLooksForDesktop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inheritedReady = true;
    if (!_loadedDesktopLayoutPreference) {
      _loadedDesktopLayoutPreference = true;
      unawaited(_loadDesktopLayoutPreference());
    }
  }

  void _installIncomingFilesListener() {
    if (!IncomingFilesService.isApplePlatform) return;
    IncomingFilesService.ensureListening();
    _incomingFilesSub = IncomingFilesService.stream.listen((_) {
      unawaited(_drainIncomingFiles());
    });
    // Cold-start files may already be queued before this screen mounts.
    unawaited(_drainIncomingFiles());
  }

  /// A folder opened with photos that have no caption: offer to AI-caption
  /// them all (admin, API mode). Nothing runs unless the photographer asks.
  void _offerAiFolderCaptioning() {
    final c = _controller;
    final n = c.aiFolderOfferCount;
    final model = c.aiApiModel;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideTopSnackBar()
      ..showTopSnackBar(
        SnackBar(
          content: Text(
            '$n of ${c.imagePaths.length} photos have no caption. '
            'AI-caption them${model.isEmpty ? '' : ' with $model'}?',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 15),
          action: SnackBarAction(
            label: 'Caption all',
            onPressed: () => unawaited(_runAiFolderCaptioning()),
          ),
        ),
      );
  }

  /// Whole-folder AI run, then a notice with how it ended.
  Future<void> _runAiFolderCaptioning() async {
    final c = _controller;
    final options = await AiFolderOptions.load();
    if (!mounted) return;
    // While it runs: progress and a Stop button that stays up.
    ScaffoldMessenger.maybeOf(context)
      ?..hideTopSnackBar()
      ..showTopSnackBar(
        SnackBar(
          content: ListenableBuilder(
            listenable: c.aiCaptioner,
            builder: (context, _) {
              final ai = c.aiCaptioner;
              return Text(
                ai.stopping
                    ? 'Stopping after this photo…'
                    : 'AI is captioning the folder · ${ai.summary}',
              );
            },
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(days: 1),
          action: SnackBarAction(
            label: 'Stop',
            onPressed: c.stopAiCaptioning,
          ),
        ),
      );
    await c.startAiCaptioning(
      wholeFolder: true,
      // Whole folder: no photo limit for now.
      maxPhotos: null,
      instructions: [
        if (options.instructions != null) options.instructions!,
        if (c.aiFolderTimeline != null) c.aiFolderTimeline!,
      ].join('\n\n'),
    );
    if (!mounted) return;
    final ai = c.aiCaptioner;
    ScaffoldMessenger.maybeOf(context)
      ?..hideTopSnackBar()
      ..showTopSnackBar(
        SnackBar(
          content: Text(ai.error ?? 'AI: ${ai.summary}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _drainIncomingFiles() async {
    if (!IncomingFilesService.isApplePlatform) return;
    if (_incomingIngestInFlight) return;
    if (!IncomingFilesService.hasPending) return;

    final folder = _controller.sessionFolderPath;
    final ready = _controller.sessionReady &&
        !_controller.sessionLoading &&
        folder != null &&
        folder.isNotEmpty;

    if (!ready) {
      if (mounted && !_incomingNeedsSessionSnackShown) {
        _incomingNeedsSessionSnackShown = true;
        ScaffoldMessenger.of(context).showTopSnackBar(
          const SnackBar(
            content: Text(
              'Start or open a game session to import AirDropped photos',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    _incomingNeedsSessionSnackShown = false;
    final paths = IncomingFilesService.takePending();
    if (paths.isEmpty) return;

    _incomingIngestInFlight = true;
    try {
      final result = await _controller.ingestExternalFiles(paths);
      if (!mounted) return;
      final message = result.error ??
          _controller.cardIngestStatus ??
          (result.copied > 0
              ? 'Imported ${result.copied} photo${result.copied == 1 ? '' : 's'}'
              : 'No new photos to import');
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      _incomingIngestInFlight = false;
      // Session may have become ready while more files arrived.
      if (IncomingFilesService.hasPending) {
        unawaited(_drainIncomingFiles());
      }
    }
  }

  void _installMacMenuHandlers() {
    if (kIsWeb || !Platform.isMacOS) return;
    MacMenuBridge.ftpModeEnabled = () => _controller.ftpModeEnabled;
    MacMenuBridge.onNewSession = () => unawaited(_menuNewSession());
    MacMenuBridge.onCloseSession =
        () => unawaited(_menuNewSession(closing: true));
    MacMenuBridge.onOpenFolder = () => unawaited(_menuOpenFolder());
    MacMenuBridge.onSaveNext = () {
      if (!_controller.sessionReady || _controller.sessionLoading) return;
      unawaited(_saveAndNext());
    };
    MacMenuBridge.onSavePrevious = () {
      if (!_controller.sessionReady || _controller.sessionLoading) return;
      unawaited(_saveAndPrevious());
    };
    MacMenuBridge.onSaveBurst = () {
      if (!_controller.sessionReady || _controller.sessionLoading) return;
      _saveToBurstFromShortcut();
    };
    MacMenuBridge.onTransmit = () {
      if (!_controller.sessionReady || _controller.sessionLoading) return;
      if (_controller.ftpModeEnabled) {
        unawaited(_saveTransmitAndNext());
      } else {
        unawaited(_saveAndNext());
      }
    };
    MacMenuBridge.onRevealInFinder = () => unawaited(_menuRevealInFinder());
    MacMenuBridge.onPastePreviousCaption = () {
      if (!_controller.sessionReady) return;
      unawaited(_pastePreviousSelection());
    };
    MacMenuBridge.onFocusFirebar = () {
      if (!_controller.sessionReady || _controller.hideFirebar) return;
      _openSearch();
    };
    MacMenuBridge.onEditIptc = () {
      if (!_controller.sessionReady || _controller.sessionLoading) return;
      unawaited(_openCaptionIptcEditor(force: true));
    };
    MacMenuBridge.onSelectAll = _menuSelectAll;
  }

  Future<void> _menuNewSession({bool closing = false}) async {
    if (!mounted) return;
    if (!_controller.sessionReady) return;
    final startNew = await showAppConfirmDialog(
      context: context,
      title: closing ? 'Close session' : 'New session',
      message: closing
          ? 'Close this caption session?'
          : 'Leave this caption session and start a new one?',
      cancelLabel: 'Cancel',
      confirmLabel: closing ? 'Close session' : 'New session',
    );
    if (startNew == true && mounted) {
      _controller.resetToStartup();
    }
  }

  Future<void> _menuOpenFolder() async {
    if (!mounted) return;
    if (!_controller.sessionReady) {
      ScaffoldMessenger.of(context).showTopSnackBar(
        const SnackBar(content: Text('Start a session first')),
      );
      return;
    }
    await _controller.pickImageFolder();
  }

  Future<void> _menuRevealInFinder() async {
    if (!mounted) return;
    final path = _controller.currentPath ?? _controller.sessionFolderPath;
    if (path == null || path.trim().isEmpty) {
      ScaffoldMessenger.of(context).showTopSnackBar(
        const SnackBar(content: Text('No photo folder open')),
      );
      return;
    }
    await Process.run('open', ['-R', path]);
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
          content: Text('Anthem, fans, ceremony? Tap Freeform.'),
        ),
      );
    } catch (_) {}
  }

  /// Shared end of the load finale: fade the workspace up from black.
  void _finishSessionLand() {
    if (!mounted) return;
    setState(() {
      _revealFromLand = true;
      _revealSettling = true;
      _sessionRocketDeparting = false;
      _sessionHadRocket = false;
    });
    // Matches _LandReveal: 220 ms hold + 1800 ms fade, plus a beat.
    Future<void>.delayed(const Duration(milliseconds: 2400), () {
      if (!mounted) return;
      _revealSettling = false;
      _offerPendingCamera();
    });
  }

  void _onController() {
    if (!mounted) return;
    final sessionReady = _controller.sessionReady;
    final sessionLoading = _controller.sessionLoading;
    if (sessionLoading) {
      // Continuous boot rocket: leave the corner and cruise while we load.
      // Dark shows the orbit scene instead; the boot rocket stays parked.
      if (!_sessionHadRocket && ffLightMode.value) {
        FloLoadingRocket.beginSessionCruise();
      }
      _sessionHadRocket = true;
    }
    if (_wasSessionLoading &&
        !sessionLoading &&
        _sessionHadRocket &&
        !_sessionRocketDeparting) {
      _sessionRocketDeparting = true;
      if (!ffLightMode.value) {
        // Dark: the orbit scene plays its own exit, then calls
        // [_finishSessionLand] via the pane's onDeparted. No moon finale.
      } else if (FloLoadingRocket.hasActive) {
        FloLoadingRocket.beginSessionLand(onDone: _finishSessionLand);
      } else {
        _sessionRocketDeparting = false;
      }
    }
    if (!sessionLoading && !_sessionRocketDeparting) {
      _sessionHadRocket = false;
    }
    _wasSessionLoading = sessionLoading;
    if (_wasSessionReady && !sessionReady) {
      _revealSettling = false;
      _mobileCaptionSetup = false;
      _desktopCaptionSetup = false;
      _sessionRocketDeparting = false;
      _sessionHadRocket = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_loadHubRemoteLabels(startPresenceIfReady: true));
        }
      });
    }
    if (!_wasSessionReady && sessionReady && !_phoneUi) {
      // New session normally starts in captioning — unless the phone remote
      // is already open, in which case Big Picture takes priority.
      if (_phoneRemoteOpen || _pendingBigPictureForRemote) {
        unawaited(_enterBigPictureForRemote());
      } else if (!_isFirebarMode(_desktopLayoutMode.value)) {
        _applyDesktopLayoutMode(DesktopLayoutMode.captioning);
      }
    }
    _wasSessionReady = sessionReady;
    _offerPendingCamera();
    _flushPendingBigPictureForRemote();
    final ready = sessionReady && !_controller.sessionLoading;
    if (_lastBluetoothHostSessionReady != ready) {
      _lastBluetoothHostSessionReady = ready;
      _syncBluetoothRemoteHost();
    }
    if (IncomingFilesService.hasPending &&
        _controller.sessionReady &&
        !_controller.sessionLoading) {
      unawaited(_drainIncomingFiles());
    }
    if (_searchText.text != _controller.searchQuery) {
      final query = _controller.searchQuery;
      _searchText.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    if (_controller.aiFolderOfferId != _lastAiFolderOfferId) {
      _lastAiFolderOfferId = _controller.aiFolderOfferId;
      final admin = AdminService.isActuallyAdminSync() &&
          !AdminService.previewAsNonAdmin.value;
      if (admin) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          // Own AI connected: Claude captions through the connector, so
          // FloFile does not run its own AI on this folder.
          if ((await AiFolderOptions.load()).connect) {
            if (!mounted) return;
            ScaffoldMessenger.maybeOf(context)
              ?..hideTopSnackBar()
              ..showTopSnackBar(
                const SnackBar(
                  content: Text(
                    'Folder is ready. Ask Claude to caption the photos in '
                    'FloFile.',
                  ),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            return;
          }
          if (!mounted) return;
          if (_controller.aiFolderAutoStart) {
            unawaited(_runAiFolderCaptioning());
          } else {
            _offerAiFolderCaptioning();
          }
        });
      }
    }
    final tip = _controller.pendingTip;
    if (tip != null && tip.id != _lastShownTipId) {
      _lastShownTipId = tip.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final onAction = tip.onAction;
        ScaffoldMessenger.maybeOf(context)
          ?..hideTopSnackBar()
          ..showTopSnackBar(
            SnackBar(
              content: Text(tip.message),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: onAction != null ? 8 : 5),
              action: (onAction != null && tip.actionLabel != null)
                  ? SnackBarAction(label: tip.actionLabel!, onPressed: onAction)
                  : null,
            ),
          );
      });
    }
    final status = _controller.statusMessage;
    if (status != _lastObservedStatus) {
      _lastObservedStatus = status;
      // Save-gate warnings stay inline near the caption — no snackbar.
      if (status == CaptionV2Controller.incompleteCaptionWarning) {
        // Design: refuse save and swipe to Actions.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _controller.setColumnFocus(1);
        });
      } else if (_controller.hasInlineSaveWarning) {
        // Missing photographer: reserved banner only (no Actions swipe).
      } else if (status != null &&
          (_isErrorStatus(status) || _isFtpStatus(status)) &&
          !(_phoneUi && _isRoutineCaptionToast(status))) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger
            ?..hideTopSnackBar()
            ..showTopSnackBar(
              SnackBar(
                content: Text(status),
                behavior: SnackBarBehavior.floating,
              ),
            );
        });
      }
    }
    if (_controller.serialBylinesEnabled &&
        _controller.pendingSerialBylinesPrompt != null &&
        !_serialBylinesPromptOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_promptSerialBylines());
      });
    }
    final focus = _controller.columnFocus.clamp(0, 2);
    if (focus != _lastSyncedColumnFocus) {
      _lastSyncedColumnFocus = focus;
      final pc = _pageController;
      if (pc != null && pc.hasClients) {
        final page = pc.page?.round() ?? pc.initialPage;
        if (page != focus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _pageController == null) return;
            _pageController!.animateToPage(
              focus,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            );
          });
        }
      }
    }
    setState(() {});
  }

  Map<String, String> _snapshotSavedCaptionValues() {
    final previous = _controller.previousCaption;
    // Prefer the live caption when the user is actively captioning so
    // "Apply to next N" stamps what they see, not a stale previous save.
    final live = _controller.hasCaptionSubject ||
        _controller.manualCaptionOverride != null ||
        (_controller.freeformMode && _controller.hasFreeformUserContent) ||
        (_controller.hasVerbSelection &&
            !_controller.pinDefersCaptionUntilPlayer);
    final liveValues = live ? _controller.captionValues() : null;
    final caption =
        (liveValues?['IPTC:Caption-Abstract'] ?? previous?.caption ?? '')
            .trim();
    final personality = (liveValues?['XMP-getty:Personality'] ??
            previous?.personality ??
            _controller.personality)
        .trim();
    final headline = (liveValues?['IPTC:Headline'] ??
            (previous?.headline.isNotEmpty == true
                ? previous!.headline
                : _controller.headline))
        .trim();
    final keywords = (liveValues?['IPTC:Keywords'] ??
            (previous?.keywords.isNotEmpty == true
                ? previous!.keywords
                : _controller.keywords))
        .trim();
    return {
      'IPTC:Caption-Abstract': caption,
      'Caption-Abstract': caption,
      'IPTC:Description': caption,
      'Description': caption,
      'XMP:Description': caption,
      'XMP-getty:Personality': personality,
      'IPTC:Headline': headline,
      'Headline': headline,
      'XMP:Headline': headline,
      'IPTC:Keywords': keywords,
      'Keywords': keywords,
      'XMP:Subject': keywords,
      'XMP-dc:Subject': keywords,
    };
  }

  /// Live caption only for Save-to-Burst — never fall back to a previous
  /// frame's caption/verb (that would bleed an unselected frame onto the set).
  Map<String, String>? _snapshotBurstCaptionValues() {
    final live = _controller.hasCaptionSubject ||
        _controller.manualCaptionOverride != null ||
        (_controller.freeformMode && _controller.hasFreeformUserContent) ||
        (_controller.hasVerbSelection &&
            !_controller.pinDefersCaptionUntilPlayer);
    if (!live) return null;
    final values = _controller.captionValues();
    final caption = (values['IPTC:Caption-Abstract'] ?? '').trim();
    if (caption.isEmpty) return null;
    return values;
  }

  Future<void> _promptSerialBylines() async {
    if (!mounted || _serialBylinesPromptOpen) return;
    if (!_controller.serialBylinesEnabled) return;
    if (_controller.pendingSerialBylinesPrompt == null) return;
    _serialBylinesPromptOpen = true;
    try {
      while (mounted && _controller.serialBylinesEnabled) {
        final pending = _controller.pendingSerialBylinesPrompt;
        if (pending == null) break;
        final serial = pending.trim().isEmpty ? null : pending.trim();
        final assignment = await UnknownSerialDialog.show(
          context,
          cameraService: CameraSerialService.instance,
          serialNumber: serial,
          imagePath: _controller.pendingSerialBylinesImagePath,
          cameraBody: _controller.pendingSerialBylinesBody,
        );
        if (!mounted) return;
        if (assignment != null && assignment.name.trim().isNotEmpty) {
          _controller.applySerialBylinesAssignment(
            name: assignment.name,
            initials: assignment.initials,
          );
        } else {
          _controller.dismissSerialBylinesPrompt();
        }
      }
    } finally {
      _serialBylinesPromptOpen = false;
    }
  }

  static bool _isRoutineCaptionToast(String message) {
    final value = message.toLowerCase().trim();
    return value == 'saved' ||
        value.startsWith('saved ') ||
        value.startsWith('caption saved') ||
        value.startsWith('caption pasted') ||
        value.startsWith('caption copied');
  }

  static bool _isErrorStatus(String message) {
    final value = message.toLowerCase();
    return value.startsWith('no ') ||
        value.startsWith('select ') ||
        value.startsWith('nothing ') ||
        value.startsWith('invalid ') ||
        value.startsWith('could not ') ||
        value.startsWith('configure ') ||
        value.startsWith('ftp ') ||
        value.contains('not enabled') ||
        value.contains(' failed') ||
        value.contains('incomplete') ||
        value.endsWith('failed');
  }

  static bool _isFtpStatus(String message) {
    final value = message.toLowerCase();
    return value.startsWith('ftp ') ||
        value.startsWith('sent ') ||
        value.startsWith('configure ') ||
        value.contains('ftp');
  }

  Future<void> _onStartupComplete(CaptionV2StartupResult result) async {
    _captionIptcAutoPromptDone = false;
    _captionIptcPromptSessionGen = -1;
    await _controller.applyStartup(
      sport: result.sport,
      homeTeam: result.homeTeam,
      awayTeam: result.awayTeam,
      folderPath: result.folderPath,
      homeRosterOverride: result.homeRoster,
      awayRosterOverride: result.awayRoster,
      singleTeamMode: result.singleTeamMode,
      homeWearsDark: result.homeWearsDark,
      homeWearsDarkAnswered: !result.singleTeamMode,
      venue: result.venue,
      city: result.city,
      region: result.region,
      country: result.country,
      countryCode: result.countryCode,
      chooseOlderRoster: (gameDate, teams) => OlderRosterDialog.show(
        context,
        gameDate: gameDate,
        teams: teams,
      ),
    );
    if (!mounted) return;
    // Persist after load so remembered teams match what the session actually
    // used (including last-teams fallback for assignment folders).
    unawaited(_rememberRecentGameSession(result));
    await _confirmLoadedDuplicateJerseys(result);
    if (!mounted) return;
    // Ready for jersey codes without an extra click into the workspace.
    _rootFocus.requestFocus();
  }

  Future<void> _rememberRecentGameSession(CaptionV2StartupResult result) async {
    try {
      final prefs = await PreferencesService.getInstance();
      final count = await FloFileStorage.countImagesInFolder(result.folderPath);
      final home = _controller.homeTeam.trim().isNotEmpty
          ? _controller.homeTeam
          : result.homeTeam;
      final away = _controller.awayTeam.trim().isNotEmpty
          ? _controller.awayTeam
          : result.awayTeam;
      await prefs.pushRecentGameSession(
        folderPath: result.folderPath,
        sport: _controller.sport.trim().isNotEmpty
            ? _controller.sport
            : result.sport,
        homeTeam: home,
        awayTeam: away,
        photoCount: count,
      );
      if (home.trim().isNotEmpty || away.trim().isNotEmpty) {
        await prefs.saveStartupLastTeams(
          sport: _controller.sport.trim().isNotEmpty
              ? _controller.sport
              : result.sport,
          homeTeam: home,
          awayTeam: away,
        );
      }
    } catch (_) {}
  }

  Future<void> _openCaptionIptcEditor({bool force = false}) async {
    if (!mounted || _captionIptcDialogOpen) return;
    final c = _controller;
    final missing = c.missingCaptionIptcLabels;
    if (!force && missing.isEmpty) return;

    // Match the session caption style so red gaps match the chip warning.
    final game = c.currentGameInfoForCaption();
    final template = c.captionTemplateForGame(game);
    // Panel field ids are title-case ('Country Code'); missing labels may
    // lower-case the trailing word ('Country code').
    String? focusField;
    if (missing.isNotEmpty) {
      final raw = missing.first.trim();
      focusField = raw.toLowerCase() == 'country code' ? 'Country Code' : raw;
    }

    _captionIptcDialogOpen = true;
    try {
      final summary = await showCaptionV2IptcDialog(
        context,
        folderPath: c.sessionFolderPath,
        enableWriting: true,
        populateFromFolder: true,
        captionTemplate: template,
        initialFocusField: focusField,
        initialMissingHighlight:
            missing.isNotEmpty ? IptcMissingHighlight.caption : null,
      );
      if (!mounted || summary == null) return;

      final prefs = await PreferencesService.getInstance();
      await prefs.saveIptcApplyMode(summary.mode);
      await c.applyIptcTemplateToSessionImages();
    } finally {
      _captionIptcDialogOpen = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _confirmLoadedDuplicateJerseys(
    CaptionV2StartupResult result,
  ) async {
    List<Player>? home;
    List<Player>? away;
    if (result.homeRoster == null && _controller.homeRoster.isNotEmpty) {
      home = await confirmDuplicateJerseys(
        context,
        players: _controller.homeRoster,
        teamName: _controller.homeTeam,
        sportId: _controller.sport,
      );
      if (!mounted) return;
    }
    final awayWasLoaded = !result.singleTeamMode && result.awayRoster == null;
    if (awayWasLoaded && _controller.awayRoster.isNotEmpty) {
      away = await confirmDuplicateJerseys(
        context,
        players: _controller.awayRoster,
        teamName: _controller.awayTeam,
        sportId: _controller.sport,
      );
      if (!mounted) return;
    }
    if (home == null && away == null) return;
    _controller.replaceLoadedRosters(home: home, away: away);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_remoteVisualNotice?.mounted ?? false) _remoteVisualNotice!.remove();
    unawaited(_incomingFilesSub?.cancel());
    _incomingFilesSub = null;
    unawaited(_cameraAttachedSub?.cancel());
    _cameraAttachedSub = null;
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    GestureBinding.instance.pointerRouter
        .removeGlobalRoute(_onGlobalPointerEvent);
    MacMenuBridge.clearSessionHandlers();
    unawaited(PreferencesService.getInstance().then((prefs) {
      prefs.applicationModesRevision.removeListener(_syncBluetoothRemoteHost);
    }));
    BluetoothRemoteHost.instance.removeListener(_onBluetoothRemoteHostChanged);
    FloLaunchRoot.hubStarfield.removeListener(_onHubStarfieldChanged);
    unawaited(_stopHubRemoteProbe());
    unawaited(BluetoothRemoteClient.instance.shutdown());
    _desktopLayoutMode.dispose();
    _backdropMode.dispose();
    _defaultLayoutMode.dispose();
    unawaited(BluetoothRemoteHost.instance.stopListening());
    unawaited(BluetoothRemoteHost.instance.detachController());
    _controller.onSaveTransmit = null;
    _controller.confirmRetransmit = null;
    _controller.confirmFtpDestination = null;
    _controller.removeListener(_onController);
    _controller.dispose();
    _photoEdit.dispose();
    _searchFocus.dispose();
    _searchText.dispose();
    _rootFocus.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  void _syncBluetoothRemoteHost() {
    unawaited(_syncBluetoothRemoteHostAsync());
  }

  bool get _isPhoneLayout => _phoneUi;

  bool get _hubShouldWatchDesktop {
    // Hub only — caption sessions and first-run unpaired phones stay quiet.
    if (!_isPhoneLayout || _mobileCaptionSetup || _controller.sessionReady) {
      return false;
    }
    return (_hubRememberedPin ?? '').trim().length == 4;
  }

  /// Look for the remembered desktop while the phone app is foregrounded.
  Future<void> _ensurePhoneLooksForDesktop() async {
    if (!_hubShouldWatchDesktop) {
      await _stopHubRemoteProbe();
      return;
    }

    final client = BluetoothRemoteClient.instance;
    final pin = (_hubRememberedPin ?? '').trim();
    if (pin.length != 4) {
      // First-run / unpaired: wait for the user to open Remote.
      await _stopHubRemoteProbe();
      _updateRemoteTileStatus();
      return;
    }

    if (!_hubRemoteListening) {
      _hubRemoteListening = true;
      client.addListener(_onHubRemoteProbe);
    }
    client.startPresenceWatch();
    _updateRemoteTileStatus();
  }

  void _onHubRemoteProbe() {
    if (!mounted) return;
    _updateRemoteTileStatus();
  }

  void _updateRemoteTileStatus() {
    if (!mounted) return;
    final client = BluetoothRemoteClient.instance;
    final host = _recognizedHubHostLabel(client);

    String status;
    var live = false;
    var pending = false;
    if (client.isPairedLive) {
      // Green live dot already means connected — keep the label to the name.
      status = host;
      live = true;
    } else if (client.connecting || (client.connected && !client.authed)) {
      status = client.connected ? host : 'Pairing…';
      pending = true;
    } else if (client.scanning || client.isPresenceWatchActive) {
      status = host == 'Desktop' ? 'Looking for desktop…' : 'Looking…';
      pending = true;
    } else if ((_hubRememberedPin ?? '').trim().length == 4) {
      status = 'Not connected';
    } else {
      status = 'Tap to pair';
    }

    if (status != _remoteTileStatus ||
        live != _remoteTileLive ||
        pending != _remoteTilePending) {
      setState(() {
        _remoteTileStatus = status;
        _remoteTileLive = live;
        _remoteTilePending = pending;
      });
    }
  }

  String _recognizedHubHostLabel(BluetoothRemoteClient client) {
    final fromState = client.session.hostName.trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(fromState)) {
      return fromState;
    }
    final connected = (client.connectedName ?? '').trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(connected)) {
      return connected;
    }
    final remembered = (_hubRememberedHostName ?? '').trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(remembered)) {
      return remembered;
    }
    if (client.hosts.isNotEmpty) {
      final match = client.findRememberedHost(
        pin: (_hubRememberedPin ?? '').trim(),
        hostName: _hubRememberedHostName,
      );
      final name = (match?.name ?? client.hosts.first.name).trim();
      if (FlofileRemoteBle.isUsefulHostDisplayName(name)) return name;
    }
    return 'Desktop';
  }

  Future<void> _stopHubRemoteProbe() async {
    final client = BluetoothRemoteClient.instance;
    if (_hubRemoteListening) {
      client.removeListener(_onHubRemoteProbe);
      _hubRemoteListening = false;
    }
    // Keep an active pair alive when leaving the hub; only stop scanning /
    // reconnect attempts.
    client.stopPresenceWatch(stopScanning: true);
  }

  Future<void> _openRemoteFromHub() async {
    // Stay paired — Remote page uses the same shared client.
    if (!mounted) return;
    await MobileBluetoothRemotePage.open(context);
    if (mounted && !_mobileCaptionSetup) {
      await _loadHubRemoteLabels(startPresenceIfReady: true);
    }
  }

  Future<void> _syncBluetoothRemoteHostAsync() async {
    final host = BluetoothRemoteHost.instance;
    if (!host.isDesktopHostPlatform) return;
    await host.attachController(_controller);
    host.onRemoteCopy = _copySelection;
    host.onRemotePaste = () async {
      if (await _pasteSelection()) return null;
      return 'No caption found on clipboard';
    };
    host.onRemotePasteLast = () async {
      if (await _pastePreviousSelection()) return null;
      return 'No previous caption available';
    };
    host.onRemoteFtp = _saveAndFtpCurrent;
    host.onRemoteOpened = _onRemoteOpenedFromPhone;
    host.onRemoteClosed = _onRemoteClosedFromPhone;
    host.onRemoteActivity = _onRemoteActivityFromPhone;
    final prefs = await PreferencesService.getInstance();
    final enabled = await prefs.getBluetoothRemoteHostEnabled();
    if (!mounted) return;
    if (enabled) {
      await host.ensurePinLoaded();
      // Advertise as soon as FloFile opens so a remembered phone can pair
      // immediately — even before a caption session is loaded.
      if (!host.isListening) {
        await host.startListening();
      } else {
        await host.attachController(_controller);
      }
    } else if (host.isListening) {
      await host.stopListening();
    }
  }

  DesktopLayoutMode get _desktopLayoutModeValue => _desktopLayoutMode.value;

  bool get _desktopBigPicture =>
      !_phoneUi && _desktopLayoutModeValue == DesktopLayoutMode.bigPicture;

  /// Firebar and Superbar share the Firebar workspace and its always-on bar.
  static bool _isFirebarMode(DesktopLayoutMode m) =>
      m == DesktopLayoutMode.firebar || m == DesktopLayoutMode.superbar;

  bool get _desktopFirebarLayout =>
      !_phoneUi && _isFirebarMode(_desktopLayoutModeValue);

  /// Superbar: the Firebar with the mic built in (macOS only).
  bool get _desktopSuperbarLayout =>
      !_phoneUi &&
      VoicePickChannel.supported &&
      _desktopLayoutModeValue == DesktopLayoutMode.superbar;

  /// Voice layout: photo, mic, period picker and verbs (macOS only).
  bool get _desktopVoiceLayout =>
      !_phoneUi &&
      VoicePickChannel.supported &&
      _desktopLayoutModeValue == DesktopLayoutMode.voice;

  /// Info layout: roster and caption details, no voice.
  bool get _desktopInfoLayout =>
      !_phoneUi && _desktopLayoutModeValue == DesktopLayoutMode.captioning;

  /// Photo the Firebar layout last auto-armed the palette for.
  String? _firebarAutoPath;

  Future<void> _loadDesktopLayoutPreference() async {
    if (_phoneUi) return;
    final prefs = await PreferencesService.getInstance();
    final pinned = await prefs.getDesktopDefaultLayoutMode();
    final saved = pinned ?? await prefs.getDesktopCaptionLayoutMode();
    if (!mounted) return;
    // Firebar and Voice Bar aren't offered any more: a saved choice of
    // either opens the Superbar.
    DesktopLayoutMode? byName(String? n) {
      final m = DesktopLayoutMode.values.where((m) => m.name == n).firstOrNull;
      return m == DesktopLayoutMode.firebar || m == DesktopLayoutMode.voice
          ? DesktopLayoutMode.superbar
          : m;
    }

    _defaultLayoutMode.value = byName(pinned);
    _applyDesktopLayoutMode(byName(saved) ?? DesktopLayoutMode.captioning);
  }

  Future<void> _setDesktopLayoutMode(
    DesktopLayoutMode mode, {
    bool persist = true,
  }) async {
    if (_phoneUi) return;
    if (_desktopLayoutMode.value == mode) {
      if (persist) {
        final prefs = await PreferencesService.getInstance();
        await prefs.saveDesktopCaptionLayoutMode(mode.name);
      }
      return;
    }
    // Only the Firebar layout has a Firebar; leaving it closes the search.
    if (!_isFirebarMode(mode) && _controller.searchOpen) {
      _closeSearch();
    }
    _firebarAutoPath = null;
    if (mode != DesktopLayoutMode.bigPicture) _bigPictureFromRemote = false;
    // Big Picture Save/FTP follow selection — never carry a sticky select-all.
    if (mode == DesktopLayoutMode.bigPicture) {
      _controller.clearSelectedImagePaths();
      unawaited(_controller.reclassifyAllFolderCaptions());
    }
    _applyDesktopLayoutMode(mode);
    // Switch on this frame; saving the choice must not hold up the click.
    if (mounted) setState(() {});
    if (persist) {
      final prefs = await PreferencesService.getInstance();
      await prefs.saveDesktopCaptionLayoutMode(mode.name);
    }
  }

  /// Mode toggle: slide the old layout out toward the picked mode, build
  /// the new one just off-screen (that first frame is the heavy one, and
  /// it lands in the gap), then slide it in from the other side. Clicks
  /// during a slide queue up; only the latest one plays.
  Future<void> _switchDesktopLayoutModeWithLoader(
      DesktopLayoutMode mode) async {
    final slide = _layoutSlide.currentState;
    if (_phoneUi || slide == null) return _setDesktopLayoutMode(mode);
    if (_layoutSwitchBusy) {
      _queuedLayoutMode = mode;
      _backdropMode.value = mode;
      return;
    }
    final from = _desktopLayoutMode.value;
    if (from == mode) return _setDesktopLayoutMode(mode);
    _layoutSwitchBusy = true;
    try {
      final dir = mode.index > from.index ? 1.0 : -1.0;
      // New palette first: the old layout leaves over the new ground.
      _backdropMode.value = mode;
      await slide.slideOut(dir);
      if (!mounted) return;
      slide.parkOpposite(dir);
      final saving = _setDesktopLayoutMode(mode);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await slide.slideIn();
      await saving;
    } finally {
      _layoutSwitchBusy = false;
    }
    if (!mounted) return;
    final queued = _queuedLayoutMode;
    _queuedLayoutMode = null;
    if (queued != null && queued != _desktopLayoutMode.value) {
      await _switchDesktopLayoutModeWithLoader(queued);
    } else {
      _backdropMode.value = _desktopLayoutMode.value;
    }
  }

  // TEMP: timing probe stand-in for this running session; remove next edit.
  // ignore: unused_element
  static void _perfLog(String m) {}

  void _onRemoteOpenedFromPhone() {
    debugPrint('REMOTE: phone opened remote (phoneUi=$_phoneUi)');
    if (_phoneUi) return;
    _phoneRemoteOpen = true;
    unawaited(_enterBigPictureForRemote());
  }

  void _onRemoteClosedFromPhone() {
    debugPrint('REMOTE: phone closed remote');
    _phoneRemoteOpen = false;
    _pendingBigPictureForRemote = false;
  }

  /// Any phone press while not in Visual (e.g. switched to Info mid-game)
  /// brings Big Picture back so the press shows on screen.
  void _onRemoteActivityFromPhone() {
    if (_phoneUi || _desktopBigPicture || _pendingBigPictureForRemote) return;
    debugPrint('REMOTE: phone activity while in Info — switching to Visual');
    unawaited(_enterBigPictureForRemote());
  }

  Future<void> _enterBigPictureForRemote() async {
    if (_phoneUi) return;
    final prefs = await PreferencesService.getInstance();
    if (!await prefs.getBigPictureOnRemoteConnect()) {
      debugPrint('REMOTE: Visual skipped — preference off');
      return;
    }
    if (!_controller.sessionReady) {
      debugPrint('REMOTE: Visual pending — session not ready');
      _pendingBigPictureForRemote = true;
      return;
    }
    _pendingBigPictureForRemote = false;
    debugPrint('REMOTE: entering Visual (Big Picture)');
    final wasVisual = _desktopBigPicture;
    await _setDesktopLayoutMode(DesktopLayoutMode.bigPicture);
    if (!wasVisual) {
      _bigPictureFromRemote = true;
      if (mounted) _showRemoteVisualNotice();
    }
  }

  OverlayEntry? _remoteVisualNotice;

  /// Centered notice when the phone remote flips the Mac into Visual.
  void _showRemoteVisualNotice() {
    _remoteVisualNotice?.remove();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _RemoteVisualNotice(
        onDone: () {
          if (_remoteVisualNotice == entry) _remoteVisualNotice = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _remoteVisualNotice = entry;
    overlay.insert(entry);
  }

  void _flushPendingBigPictureForRemote() {
    if (!_pendingBigPictureForRemote) return;
    if (_phoneUi || !_controller.sessionReady) return;
    _pendingBigPictureForRemote = false;
    unawaited(_enterBigPictureForRemote());
  }

  void _onBluetoothRemoteHostChanged() {
    final host = BluetoothRemoteHost.instance;
    final connected = host.isConnected;
    if (_lastRemoteConnected == connected) {
      if (mounted) setState(() {});
      return;
    }
    final previous = _lastRemoteConnected;
    _lastRemoteConnected = connected;
    debugPrint('REMOTE: connected $previous -> $connected');
    if (mounted) setState(() {});
    if (_phoneUi) return;
    // Connecting changes nothing on screen: the phone pairs in the background.
    // Big Picture waits for the Remote page (_onRemoteOpenedFromPhone).
    if (connected || previous != true) return;
    _phoneRemoteOpen = false;
    _pendingBigPictureForRemote = false;
    host.remoteView.value = null;
    // Only undo a switch the remote made; leave the user's own layout alone.
    if (!_desktopBigPicture || !_bigPictureFromRemote) return;
    unawaited(() async {
      final prefs = await PreferencesService.getInstance();
      if (!await prefs.getBigPictureOnRemoteConnect()) return;
      if (!mounted || !_desktopBigPicture) return;
      await _setDesktopLayoutMode(DesktopLayoutMode.captioning);
    }());
  }

  bool _handleHardwareKey(KeyEvent event) {
    // Esc leaves header 📌 pin mode before anything else claims it.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _controller.pinModeActive) {
      _controller.cancelPinMode();
      return true;
    }
    if (_finishCropOnEnter(event)) return true;
    if (_handleCropShortcut(event)) return true;
    if (_handleCropSwapShortcut(event)) return true;
    if (_handleSaveShortcut(event)) return true;
    if (_handleSelectAllShortcut(event)) return true;
    if (_handleIptcShortcut(event)) return true;
    if (_handleFirebarUndoShortcut(event)) return true;
    if (_handleFirebarFocusShortcut(event)) return true;
    // Escape before other Firebar keys so one press always exits and the
    // key is consumed (avoids macOS beeps when focus is mid-rebuild).
    if (_handleFirebarEscape(event)) return true;
    if (_searchFocus.hasFocus && _handleFirebarMenuKey(event)) return true;
    if (_handleJerseySideChoiceKey(event)) return true;
    if (_handleVoiceHoldKey(event)) return true;
    // Tab / Space outside the Shortcuts focus tree (same pattern as save).
    if (_handleTeamColumnHardwareKey(event)) return true;
    return false;
  }

  /// Enter while the crop frame is up shows that crop and leaves the tool.
  bool _finishCropOnEnter(KeyEvent event) {
    if (event is! KeyDownEvent || !_photoEdit.cropping) return false;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return false;
    }
    if (captionV2FocusIsEditable()) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    _photoEdit.finishCropping();
    return true;
  }

  /// C toggles crop while editing: enter the tool, or finish and show the crop.
  bool _handleCropShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !_photoEdit.editing) return false;
    final isC = event.logicalKey == LogicalKeyboardKey.keyC ||
        event.character?.toLowerCase() == 'c';
    if (!isC) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    // Grade slider / firebar fields keep focus; C isn't needed in those.
    if (captionV2FocusIsEditable()) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    _controller.noteShortcutUsed(ShortcutTip.crop);
    return _photoEdit.shortcutToggleCrop();
  }

  /// X swaps the crop between portrait and landscape (Lightroom/Photoshop).
  bool _handleCropSwapShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !_photoEdit.cropping) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyX) return false;
    if (captionV2FocusIsEditable()) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    final path = _controller.currentPath;
    if (path == null) return false;
    _controller.noteShortcutUsed(ShortcutTip.cropSwap);
    _photoEdit.swapOrientation(path);
    return true;
  }

  /// ⌘A / Ctrl+A selects every visible thumbnail (text fields keep select-all).
  bool _handleSelectAllShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_controller.sessionReady || _controller.sessionLoading) return false;
    if (captionV2FocusIsEditable()) return false;
    final keys = HardwareKeyboard.instance;
    final chord = (keys.isMetaPressed || keys.isControlPressed) &&
        !keys.isAltPressed &&
        !keys.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyA;
    if (!chord) return false;
    return _controller.selectAllThumbnails();
  }

  /// Edit → Select All (and ⌘A via the macOS menu key equivalent).
  void _menuSelectAll() {
    if (!_controller.sessionReady || _controller.sessionLoading) return;
    if (captionV2FocusIsEditable()) {
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx != null) {
        Actions.maybeInvoke<SelectAllTextIntent>(
          ctx,
          const SelectAllTextIntent(SelectionChangedCause.toolbar),
        );
      }
      return;
    }
    _controller.selectAllThumbnails();
  }

  /// I opens the IPTC editor while the thumbnail / photo column is focused.
  bool _handleIptcShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_controller.sessionReady || _controller.sessionLoading) return false;
    if (_controller.columnFocus != 3) return false;
    if (captionV2FocusIsEditable()) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    final isI = event.logicalKey == LogicalKeyboardKey.keyI ||
        event.character?.toLowerCase() == 'i';
    if (!isI) return false;
    _controller.noteShortcutUsed(ShortcutTip.iptc);
    unawaited(_openCaptionIptcEditor(force: true));
    return true;
  }

  /// ⌘K / Ctrl+K focuses Firebar from anywhere except an active text field.
  bool _handleFirebarFocusShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    final chord = (keys.isMetaPressed || keys.isControlPressed) &&
        !keys.isAltPressed &&
        event.logicalKey == LogicalKeyboardKey.keyK;
    if (!chord) return false;
    if (captionV2FocusIsEditable() && !_searchFocus.hasFocus) {
      return false;
    }
    _controller.noteShortcutUsed(ShortcutTip.firebar);
    // The Firebar lives in its own layout on desktop: ⌘K goes there.
    if (!_phoneUi && !_desktopFirebarLayout) {
      unawaited(_setDesktopLayoutMode(DesktopLayoutMode.superbar));
    }
    _openSearch();
    return true;
  }

  /// ⌘Z / Ctrl+Z undoes the last Firebar commit or chip removal.
  bool _handleFirebarUndoShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    final chord = (keys.isMetaPressed || keys.isControlPressed) &&
        !keys.isAltPressed &&
        !keys.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyZ;
    if (!chord) return false;
    if (!_controller.canUndoFirebar) return false;
    // Prefer Firebar undo while Firebar is open, or whenever a Firebar
    // snapshot exists and focus isn't in another multiline editor.
    if (!_controller.searchOpen && _searchFocus.hasFocus == false) {
      if (captionV2FocusIsEditable()) return false;
    }
    return _controller.undoFirebar();
  }

  /// Esc: dismiss an open choice first (keep chips); otherwise leave Firebar.
  bool _handleFirebarEscape(KeyEvent event) {
    final pressed = event is KeyDownEvent || event is KeyRepeatEvent;
    if (!pressed || event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return false;
    }
    if (_controller.firebarJerseySideChoiceOpen) {
      _controller.cancelFirebarJerseySidePrompt();
      final query = _controller.searchQuery;
      _searchText.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
      _retainFirebarFocusAfterPick();
      return true;
    }
    // RBI / base / celebration / Save-or-FTP — leave Firebar open with chips.
    if (_controller.firebarOptions.isNotEmpty) {
      _controller.dismissFirebarChoicePrompt();
      _retainFirebarFocusAfterPick();
      return true;
    }
    final active = _controller.searchOpen || _searchFocus.hasFocus;
    if (!active) return false;
    _closeSearch();
    return true;
  }

  /// Menu keys run before the text field so arrows move the menu instead of
  /// editing the query. A chip is committed only with Enter.
  bool _handleFirebarMenuKey(KeyEvent event) {
    final pressed = event is KeyDownEvent || event is KeyRepeatEvent;
    if (!pressed || _controller.firebarOptions.isNotEmpty) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return false;
    }
    final key = event.logicalKey;
    final query = _controller.searchQuery;
    if (_controller.firebarMenuOpen && key == LogicalKeyboardKey.arrowUp) {
      _controller.moveFirebarMenu(-1);
      return true;
    }
    if (_controller.firebarMenuOpen && key == LogicalKeyboardKey.arrowDown) {
      _controller.moveFirebarMenu(1);
      return true;
    }
    if (query.isEmpty && key == LogicalKeyboardKey.arrowLeft) {
      _controller.moveFirebarChipCursor(-1);
      return true;
    }
    if (query.isEmpty && key == LogicalKeyboardKey.arrowRight) {
      _controller.moveFirebarChipCursor(1);
      return true;
    }
    if (query.isEmpty && key == LogicalKeyboardKey.backspace) {
      // One chip per press: holding the key doesn't clear the bar.
      if (event is KeyDownEvent) _controller.backspaceFirebarChip();
      return true;
    }
    return false;
  }

  /// While H/V is open: only h/v (or click). Every other key is blocked.
  bool _handleJerseySideChoiceKey(KeyEvent event) {
    final pressed = event is KeyDownEvent || event is KeyRepeatEvent;
    if (!pressed || !_controller.firebarJerseySideChoiceOpen) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return false;
    }
    if (keys.isShiftPressed) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyH) {
      _controller.chooseFirebarJerseySide(isHome: true);
      _retainFirebarFocusAfterPick();
      return true;
    }
    if (key == LogicalKeyboardKey.keyV) {
      _controller.chooseFirebarJerseySide(isHome: false);
      _retainFirebarFocusAfterPick();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _controller.moveFirebarSelection(
        key == LogicalKeyboardKey.arrowUp ? -1 : 1,
      );
      return true;
    }
    // Swallow digits, letters, space, etc. until H or V is chosen.
    return true;
  }

  /// Hold V to talk (voice pick); let go to select what was heard. Only
  /// outside text fields and the Firebar, so typing "v88" still works.
  bool _handleVoiceHoldKey(KeyEvent event) {
    if (!VoicePickChannel.supported) return false;
    // The Voice layout is always listening; V is just a letter there.
    if (_desktopVoiceLayout || _desktopSuperbarLayout) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyV) return false;
    final held = VoicePushToTalk.held;
    if (event is KeyUpEvent) {
      if (!held.value) return false;
      held.value = false;
      return true;
    }
    // Info has no voice. Checked after the release above, so switching to
    // Info with V down still lets go.
    if (_desktopInfoLayout) return false;
    if (event is KeyRepeatEvent) return held.value;
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    if (captionV2FocusIsEditable() || _searchFocus.hasFocus) return false;
    if (!_controller.sessionReady || _controller.sessionLoading) return false;
    held.value = true;
    return true;
  }

  /// H/V teardown rebuilds the Firebar field — keep the cursor ready.
  void _retainFirebarFocusAfterPick() {
    if (!_controller.searchOpen) {
      _controller.setSearchOpen(true);
    }
    final query = _controller.searchQuery;
    _searchText.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    void focusIfReady() {
      if (!mounted || !_controller.searchOpen) return;
      _searchFocus.requestFocus();
    }

    focusIfReady();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      focusIfReady();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        focusIfReady();
      });
    });
  }

  /// Global ⌘↵ / ⌘S / Shift+Enter / ⌘⇧Enter / ⌘E / ⌘B.
  ///
  /// ⌘Enter, ⌘S, and Shift+Enter save & next. With FTP on, ⌘⇧Enter or ⌘E
  /// saves and FTPs. Plain Enter applies the Firebar line.
  /// Flutter [Shortcuts] only fire when focus is inside that subtree; this
  /// handler still works when focus is in a text field, drum lane, or lost.
  /// Save buttons / photo arrows: same as the shortcut, plus a title-bar
  /// hint naming the shortcut (see CaptionV2Controller.noteMouseAction).
  Future<void> _mouseSaveNext() {
    _controller.noteMouseAction(ShortcutTip.saveNext);
    return _saveAndNext();
  }

  Future<void> _mouseSavePrevious() {
    // No keyboard chord for this one any more (⌘⇧↵ is FTP), so no tip.
    return _saveAndPrevious();
  }

  bool _handleSaveShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;

    final keys = HardwareKeyboard.instance;
    final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final isS = event.logicalKey == LogicalKeyboardKey.keyS;

    // Legacy burst *dialog*: Enter / ⌘S / ⌘↵ confirm the checked selection.
    if (_burstSaveDialogOpen) {
      final confirmSelected = isEnter &&
          !keys.isShiftPressed &&
          !keys.isMetaPressed &&
          !keys.isControlPressed &&
          !keys.isAltPressed;
      final confirmCmdS = isS &&
          (keys.isMetaPressed || keys.isControlPressed) &&
          !keys.isAltPressed;
      final confirmCmdEnter = isEnter &&
          (keys.isMetaPressed || keys.isControlPressed) &&
          !keys.isShiftPressed &&
          !keys.isAltPressed;
      if (confirmSelected || confirmCmdS || confirmCmdEnter) {
        _confirmBurstSaveSelected?.call();
        return true;
      }
      return false;
    }

    // Save-to-Burst *popover*: plain Enter or ⌘B confirms checked frames.
    // ⌘↵ / ⌘S must stay Save & next — never write the whole burst / jump to
    // the last frame when the user is just advancing the queue.
    if (_burstPopoverOpen) {
      final isB = event.logicalKey == LogicalKeyboardKey.keyB;
      final plainEnter = isEnter &&
          !keys.isShiftPressed &&
          !keys.isMetaPressed &&
          !keys.isControlPressed &&
          !keys.isAltPressed;
      final cmdB = isB &&
          (keys.isMetaPressed || keys.isControlPressed) &&
          !keys.isShiftPressed &&
          !keys.isAltPressed;
      if (plainEnter || cmdB) {
        _confirmBurstSaveSelected?.call();
        return true;
      }
    }

    if (!_controller.sessionReady || _controller.sessionLoading) return false;

    final chord = captionV2SaveChord(
      key: event.logicalKey,
      shift: keys.isShiftPressed,
      meta: keys.isMetaPressed,
      control: keys.isControlPressed,
      alt: keys.isAltPressed,
      ftpMode: _controller.ftpModeEnabled,
    );
    if (chord == CaptionV2SaveChord.none) return false;
    _controller.noteShortcutUsed(switch (chord) {
      CaptionV2SaveChord.transmit => ShortcutTip.ftp,
      CaptionV2SaveChord.savePrevious => ShortcutTip.savePrevious,
      CaptionV2SaveChord.burst => ShortcutTip.saveToBurst,
      _ => ShortcutTip.saveNext,
    });

    // ⌘↵ / ⌘S / ⇧↵ → save; ⌘⇧↵ / ⌘E → FTP; ⌘B → burst.
    // Dismiss an open burst popover first so Save & next never confirms it.
    if (chord == CaptionV2SaveChord.transmit) {
      _dismissBurstPopover();
      unawaited(_saveTransmitAndNext());
    } else if (chord == CaptionV2SaveChord.savePrevious) {
      _dismissBurstPopover();
      unawaited(_saveAndPrevious());
    } else if (chord == CaptionV2SaveChord.burst) {
      return _saveToBurstFromShortcut();
    } else {
      _dismissBurstPopover();
      unawaited(_saveAndNext());
    }
    return true;
  }

  void _dismissBurstPopover() {
    final dismiss = _dismissBurstPopoverFn;
    _burstPopoverOpen = false;
    _confirmBurstSaveSelected = null;
    _dismissBurstPopoverFn = null;
    dismiss?.call();
  }

  /// ⌘B / Ctrl+B — default selection when the popover is closed; when open,
  /// the early handler above confirms only the checked thumbs.
  bool _saveToBurstFromShortcut() {
    final confirm = _confirmBurstSaveSelected;
    if (confirm != null) {
      confirm();
      return true;
    }
    if (!_controller.burstDetectionEnabled) return false;
    final dock = _controller.forwardBurstChainForSaveDock;
    if (dock.length <= 1) return false;
    unawaited(
      _applyCaptionToBurst(
        _controller.defaultBurstSaveTargets,
        chain: dock,
      ),
    );
    return true;
  }

  void _setColumnFocus(int col) {
    _controller.setColumnFocus(col);
    final width = MediaQuery.sizeOf(context).width;
    if (width < _desktopBreakpoint && _pageController != null) {
      _pageController!.animateToPage(
        col,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  /// Tab / ⇧Tab: Home ↔ Away. Space: Verbs.
  ///
  /// Hardware path so keys work when focus is outside the Shortcuts tree.
  /// In Big Picture the remote also handles these and syncs via columnFocus.
  bool _handleTeamColumnHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    if (_phoneUi) return false;
    if (_controller.sessionLoading || !_controller.sessionReady) return false;
    if (captionV2FocusIsEditable()) return false;
    if (_controller.searchOpen || _searchFocus.hasFocus) return false;
    if (_burstPopoverOpen ||
        _burstSaveDialogOpen ||
        _captionIptcDialogOpen ||
        _serialBylinesPromptOpen) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return false;
    }
    final key = event.logicalKey;
    final isTab = key == LogicalKeyboardKey.tab;
    final isSpace = key == LogicalKeyboardKey.space;
    if (!isTab && !isSpace) return false;
    // HardwareKeyboard invokes every handler. In Big Picture the remote
    // already toggles Home↔Away / Verbs — if we also set columnFocus, the
    // remote listener follows it onto Verbs (autoAdvance / this Space path).
    if (_desktopBigPicture) return true;
    if (isTab) {
      _cycleTeamColumnFocus(keys.isShiftPressed ? -1 : 1);
      return true;
    }
    _focusVerbsColumn();
    return true;
  }

  void _cycleTeamColumnFocus(int delta) {
    final c = _controller;
    if (c.singleTeamMode) {
      const order = [0, 3];
      var i = order.indexOf(c.columnFocus);
      if (i < 0) i = 0;
      _setColumnFocus(order[(i + delta + order.length) % order.length]);
      return;
    }
    final int next;
    if (c.columnFocus == 0) {
      next = 2;
    } else if (c.columnFocus == 2) {
      next = 0;
    } else {
      next = delta > 0 ? 2 : 0;
    }
    _setColumnFocus(next);
  }

  void _focusVerbsColumn() {
    _setColumnFocus(1);
  }

  void _openSearch() {
    _controller.setSearchOpen(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    // The Firebar's full list closes with the bar.
    if (_minimalListOpen == true) setState(() => _minimalListOpen = false);
    _searchText.clear();
    // A finished name or verb still in the field (no Space yet) is in the
    // caption already: closing keeps it. Anything unfinished is dropped.
    if (_controller.firebarHeldChip == null) _controller.setSearchQuery('');
    _controller.setSearchOpen(false);
    // Drop focus immediately so Escape isn't delivered again into the
    // TextField (macOS beeps on unhandled Esc in an editable).
    _searchFocus.unfocus();
    if (!_rootFocus.hasFocus) {
      _rootFocus.requestFocus();
    }
  }

  void _handleDigit(int digit) {
    if (_controller.searchOpen &&
        (_controller.searchQuery.isNotEmpty || _controller.searchGuided)) {
      _controller.applySearchHitByNumber(digit);
      if (!_controller.searchGuided) {
        _closeSearch();
      } else {
        _searchText.clear();
        _controller.setSearchQuery('');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _searchFocus.requestFocus();
        });
      }
      return;
    }
  }

  Future<void> _openFrameReview() async {
    if (_controller.imagePaths.isEmpty) {
      await _controller.pickImageFolder();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: Theme.of(context),
          child: FrameReviewRoute(
            controller: _controller,
            editSession: _photoEdit,
            onSavePrevious: _mouseSavePrevious,
            onSaveNext: _mouseSaveNext,
          ),
        ),
      ),
    );
  }

  /// Phone/mobile layout. Avoids MediaQuery.dependOn during [initState].
  bool get _phoneUi {
    if (kCaptionV2MobileDefine || captionV2ForceMobilePreview.value) {
      return true;
    }
    if (!_inheritedReady || !mounted) {
      // Safe read: no inherited dependency (legal before initState finishes).
      final element =
          context.getElementForInheritedWidgetOfExactType<MediaQuery>();
      if (element != null) {
        final width = (element.widget as MediaQuery).data.size.width;
        return useCaptionV2MobileLayout(width);
      }
      return _phoneUiWithoutMediaQuery;
    }
    return useIsMobile(context);
  }

  /// Platform heuristic used only when MediaQuery is not in the tree yet.
  bool get _phoneUiWithoutMediaQuery {
    if (kIsWeb) return false;
    return Platform.isIOS || Platform.isAndroid;
  }

  /// Phone: no bottom toast for routine caption feedback (saved / pasted / copied).
  void _toastIfDesktop(String message) {
    if (!mounted || _phoneUi) return;
    ScaffoldMessenger.of(context).showTopSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// The caption last copied here, shown on the Voice Bar's clipboard.
  final ValueNotifier<String?> _copiedCaption = ValueNotifier<String?>(null);

  Future<void> _copySelection() async {
    final payload = CaptionTransferPayload(
      caption: _controller.displayedCaption,
      personality: _controller.personality,
      headline: _controller.headline,
      keywords: _controller.keywords,
      photographerName: _controller.photographerName,
      clicks: _controller.currentPath == null
          ? null
          : _controller.clicksForTransfer(_controller.currentPath!),
    );
    await Clipboard.setData(ClipboardData(text: payload.encode()));
    _copiedCaption.value = payload.caption.trim();
    if (!mounted) return;
    _toastIfDesktop('Caption copied');
  }

  Future<bool> _pasteSelection() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final payload = CaptionTransferPayload.decode(data?.text ?? '');
    if (!mounted) return false;
    if (payload == null) {
      _toastIfDesktop('No caption found on clipboard');
      return false;
    }
    await _controller.applyTransferredCaption(payload);
    if (!mounted) return true;
    _toastIfDesktop('Caption pasted');
    return true;
  }

  Future<bool> _pastePreviousSelection() async {
    if (!await _controller.applyPreviousCaption()) {
      _toastIfDesktop('No previous caption available');
      return false;
    }
    return true;
  }

  Future<void> _applyCaptionHistoryEntry(CaptionHistoryEntry entry) async {
    var applyTiming = true;
    final clicks = entry.clicks;
    if (clicks != null && _controller.captionClicksWouldChangeTiming(clicks)) {
      final historyLabel = _controller.timingChoiceLabelForClicks(clicks);
      final currentLabel = _controller.timingChoiceLabel;
      final choice = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) {
          final t =
              Theme.of(dialogContext).extension<FfTokens>() ?? FfTokens.dark;
          return AlertDialog(
            backgroundColor: t.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
              side: BorderSide(color: t.divider),
            ),
            title: Text(
              'Change time of game?',
              style: t.labelStyle.copyWith(fontSize: 16),
            ),
            content: Text(
              'This caption used $historyLabel.\n'
              'Current is $currentLabel.',
              style: t.bodyStyle,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('Keep $currentLabel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: FilledButton.styleFrom(
                  backgroundColor: FfTokens.nocturneAc,
                  foregroundColor: ffAdapt(Colors.white),
                ),
                child: Text('Use $historyLabel'),
              ),
            ],
          );
        },
      );
      // Dismiss / Esc aborts applying the caption entirely.
      if (choice == null) return;
      applyTiming = choice;
    }

    if (!await _controller.applyCaptionHistoryEntry(
      entry,
      applyTiming: applyTiming,
    )) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showTopSnackBar(
        const SnackBar(content: Text('Could not apply caption')),
      );
    }
  }

  /// Apply a typed Firebar line before Save & Next. Empty line is fine.
  /// Returns false when the line is red/ambiguous (save aborted).
  bool _applyFirebarLineBeforeSave() {
    if (!_controller.searchOpen) return true;
    if (_controller.searchQuery.trim().isEmpty &&
        _controller.firebarOptions.isEmpty) {
      return true;
    }
    final ok = _controller.applyFirebarLine();
    _searchText.value = TextEditingValue(
      text: _controller.searchQuery,
      selection: TextSelection.collapsed(
        offset: _controller.searchQuery.length,
      ),
    );
    return ok;
  }

  Future<void> _saveAndNext() async {
    _dismissBurstPopover();
    if (!_applyFirebarLineBeforeSave()) return;
    await _saveInDirection(next: true);
  }

  Future<void> _saveAndPrevious() async {
    _dismissBurstPopover();
    await _saveInDirection(next: false);
  }

  DateTime? _lastMouseSaveButtonAt;

  /// Mouse back / forward → save & previous / save & next (global route).
  void _onGlobalPointerEvent(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    _handleMouseSaveButtons(event.buttons);
  }

  void _handleMouseSaveButtons(int buttons) {
    final isBack = (buttons & kBackMouseButton) != 0;
    final isForward = (buttons & kForwardMouseButton) != 0;
    if (!isBack && !isForward) return;
    if (!_controller.sessionReady || _controller.sessionLoading) return;
    if (_phoneUi) return;
    // Side buttons can re-fire quickly; ignore duplicates.
    final now = DateTime.now();
    final last = _lastMouseSaveButtonAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 280)) {
      return;
    }
    _lastMouseSaveButtonAt = now;
    if (isBack) {
      unawaited(_saveAndPrevious());
    } else {
      unawaited(_saveAndNext());
    }
  }

  /// Write the current caption to [paths] (current + checked burst frames).
  ///
  /// Same landing rule as hold-burst: after a successful write, go to the
  /// first frame in [chain] that was not saved (e.g. a deselected thumb).
  /// If every frame was saved, advance past the burst.
  ///
  /// Deselected frames in [chain] are never written and keep their prior
  /// click memory / on-disk caption.
  Future<void> _applyCaptionToBurst(
    List<String> paths, {
    List<String>? chain,
  }) async {
    if (_burstSaveDialogOpen || _saveInFlight) return;
    if (!_applyFirebarLineBeforeSave()) return;
    // Burst-memory ghost is preview-only until confirmed — promote it so the
    // written caption, keywords, and per-frame click restore all include the
    // verb (otherwise the last frame can reopen as player-only).
    _controller.commitBurstVerbGhost();
    final advanceChain = (chain != null && chain.length >= 2)
        ? chain
        : _controller.forwardBurstChain;
    if (advanceChain.length < 2 || paths.isEmpty) return;

    // Only the explicitly selected paths — never the rest of the chain.
    final selected = <String>[
      for (final path in paths)
        if (advanceChain.contains(path) || path == _controller.currentPath)
          path,
    ];
    if (selected.isEmpty) return;
    final leaveUntouched = advanceChain.where((p) => !selected.contains(p));

    // Live caption only — do not pull a previous/unselected frame's verb.
    final captionValues = _snapshotBurstCaptionValues();
    if (captionValues == null) return;

    _saveInFlight = true;
    try {
      final result = await _controller.savePathsWithFixedValues(
        selected,
        captionValues,
        leaveUntouched: leaveUntouched,
      );
      if (!mounted) return;
      _controller.setSelectedImagePaths(result.failedPaths);
      if (result.anySucceeded) {
        _controller.advanceAfterBurstSelection(
          chain: advanceChain,
          savedPaths: result.succeededPaths.toSet(),
          keepSearchOpen: _controller.searchOpen,
        );
      }
      setState(() {});
    } finally {
      _saveInFlight = false;
    }
  }

  Future<void> _saveTransmitAndNext() async {
    if (!_applyFirebarLineBeforeSave()) return;
    await _saveInDirection(next: true, transmit: true);
  }

  /// Save current (with burst UI if needed), start FTP, and move on
  /// without waiting for the upload to finish.
  Future<void> _saveAndFtpCurrent() async {
    final selected = _controller.orderedSelectedImagePaths;
    if (selected.length > 1) {
      final n = selected.length;
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'FTP $n images',
        message: 'Upload $n selected photos.',
        cancelLabel: 'Cancel',
        confirmLabel: 'FTP',
      );
      if (ok != true || !mounted) return;
      if (_saveInFlight) return;
      _saveInFlight = true;
      try {
        final result = await _controller.savePaths(selected);
        if (!mounted) return;
        unawaited(_transmitSaved(result));
        _controller.setSelectedImagePaths(result.failedPaths);
      } finally {
        _saveInFlight = false;
      }
      return;
    }
    await _saveInDirection(next: true, transmit: true);
  }

  Future<void> _transmitSaved(CaptionSaveResult result) async {
    final paths = result.succeededPaths;
    if (paths.isEmpty) return;
    await _controller.transmitPaths(paths);
  }

  Future<void> _saveInDirection({
    required bool next,
    bool transmit = false,
    bool advance = true,
    bool allowIncomplete = false,
  }) async {
    // Avoid stacking another burst picker while one is already open
    // (e.g. ⌘S while the dialog is visible).
    if (_burstSaveDialogOpen || _saveInFlight) return;
    // Save & next must never confirm an open burst popover (that wrote the
    // whole group and jumped to the last frame).
    _dismissBurstPopover();
    _saveInFlight = true;
    try {
      // Shift held (or explicit allowIncomplete) saves player-only captions.
      final forceIncomplete = allowIncomplete ||
          HardwareKeyboard.instance.logicalKeysPressed.contains(
            LogicalKeyboardKey.shiftLeft,
          ) ||
          HardwareKeyboard.instance.logicalKeysPressed.contains(
            LogicalKeyboardKey.shiftRight,
          );
      final keepFirebar = _controller.searchOpen;

      void restoreFirebarFocus() {
        if (!keepFirebar || !mounted) return;
        _searchText.clear();
        if (!_controller.searchOpen) {
          _controller.setSearchOpen(true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _searchFocus.requestFocus();
        });
      }

      final selected = _controller.orderedSelectedImagePaths;
      // 2+ thumbs selected → write the same caption to every selected image.
      if (selected.length >= 2) {
        final n = selected.length;
        // Guard against accidental ⌘A / sticky select-all writing one caption
        // across the whole shoot (emptied Needs caption on 82 identical saves).
        final ok = await showAppConfirmDialog(
          context: context,
          title: 'Save $n images',
          message: transmit
              ? 'Write this caption to $n selected photos, then FTP.'
              : 'Write this caption to $n selected photos.',
          cancelLabel: 'Cancel',
          confirmLabel: transmit ? 'Save & FTP' : 'Save',
        );
        if (ok != true || !mounted) {
          restoreFirebarFocus();
          return;
        }
        final result = await _controller.savePaths(
          selected,
          allowIncomplete: forceIncomplete,
        );
        if (!mounted) return;
        if (transmit) unawaited(_transmitSaved(result));
        _controller.setSelectedImagePaths(result.failedPaths);
        if (result.anySucceeded && advance && mounted) {
          if (next) {
            // Land on the frame after the last saved selection, not current+1.
            _controller.advancePastHandledChain(
              result.succeededPaths,
              keepSearchOpen: keepFirebar,
            );
          } else {
            _controller.prevFrame(keepSearchOpen: keepFirebar);
          }
          if (useIsMobile(context) || captionV2ForceMobilePreview.value) {
            _controller.setColumnFocus(0);
          }
          restoreFirebarFocus();
        } else {
          restoreFirebarFocus();
        }
        return;
      }

      final path = _controller.currentPath;
      if (path == null) {
        await _controller.savePaths(const []);
        return;
      }

      // Single-frame save: drop a leftover 1-thumb highlight so it cannot grow
      // into a sticky multi-select on the next click.
      if (_controller.selectedImagePaths.isNotEmpty) {
        _controller.setSelectedImagePaths(const []);
      }

      // Decode the destination frame while ExifTool writes, so Save & Next
      // paints from cache instead of stalling on a cold decode.
      final phone = useIsMobile(context) || captionV2ForceMobilePreview.value;
      final previewW = phone
          ? OrientedImageBytes.mobilePreviewMaxWidth
          : OrientedImageBytes.previewMaxWidth;
      Future<Uint8List?>? destWarm;
      if (advance) {
        final paths = _controller.imagePaths;
        final i = paths.indexOf(path);
        if (i >= 0) {
          final dest = next
              ? (i + 1 < paths.length ? paths[i + 1] : null)
              : (i > 0 ? paths[i - 1] : null);
          if (dest != null) {
            destWarm = OrientedImageBytes.load(
              dest,
              maxWidth: previewW,
              priority: true,
            );
          }
        }
      }

      _controller.selectionRepairEpoch++;
      final saveFuture = _controller.savePaths(
        [path],
        allowIncomplete: forceIncomplete,
      );
      // Finish save + next-frame decode together so the advance paints hot.
      late final CaptionSaveResult result;
      if (destWarm != null) {
        final pair = await Future.wait<Object?>([saveFuture, destWarm]);
        result = pair[0]! as CaptionSaveResult;
      } else {
        result = await saveFuture;
      }
      if (!mounted) return;
      if (transmit) unawaited(_transmitSaved(result));
      if (result.anySucceeded && advance && mounted) {
        if (next) {
          _controller.goToFrameAfter(
            result.pathAfterSave(path),
            keepSearchOpen: keepFirebar,
          );
        } else {
          _controller.prevFrame(keepSearchOpen: keepFirebar);
        }
        if (phone) {
          _controller.setColumnFocus(0);
        }
        restoreFirebarFocus();
      }
    } finally {
      _saveInFlight = false;
    }
  }

  Future<_BurstSaveDecision?> _showBurstSaveDialog(
    List<String> chain, {
    Set<String>? initiallySelected,
    bool selectionOnly = false,
  }) async {
    final fromSelection = initiallySelected != null;
    final selected = <String>{
      ...(initiallySelected == null
          ? chain
          : chain.where(initiallySelected.contains)),
    };
    if (selected.isEmpty) selected.addAll(chain);

    _burstSaveDialogOpen = true;
    try {
      return await showDialog<_BurstSaveDecision>(
        context: context,
        barrierDismissible: true,
        useRootNavigator: true,
        builder: (dialogContext) {
          final t =
              Theme.of(dialogContext).extension<FfTokens>() ?? FfTokens.dark;

          var closed = false;
          void closeWith(_BurstSaveDecision? decision) {
            if (closed) return;
            closed = true;
            _confirmBurstSaveSelected = null;
            _burstSaveDialogOpen = false;
            final nav = Navigator.of(dialogContext, rootNavigator: true);
            if (nav.canPop()) nav.pop(decision);
          }

          return StatefulBuilder(
            builder: (context, setDialogState) {
              void confirmSelected() {
                if (selected.isEmpty || closed) return;
                closeWith(
                  _BurstSaveDecision.burst(
                    chain.where(selected.contains).toList(),
                  ),
                );
              }

              void confirmCurrentOnly() {
                if (closed) return;
                closeWith(_BurstSaveDecision.current());
              }

              _confirmBurstSaveSelected = confirmSelected;

              // Enter / ⌘S are handled by the screen hardware key handler so we
              // do not also bind them here (that double-popped the root nav).
              return Dialog(
                backgroundColor: t.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
                  side: BorderSide(color: t.divider),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: 480,
                    maxWidth: math.min(
                      720,
                      MediaQuery.sizeOf(dialogContext).width * 0.92,
                    ),
                    maxHeight: math.min(
                      640,
                      MediaQuery.sizeOf(dialogContext).height * 0.85,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Burst detected',
                          style: t.labelStyle.copyWith(fontSize: 16),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          selectionOnly
                              ? 'Choose which burst frames should get this caption. '
                                  'They will be written now.'
                              : fromSelection
                                  ? 'Your selection is part of a ${chain.length}-frame '
                                      'burst. Save the selection only, or choose frames '
                                      'from the full burst?'
                                  : 'Apply this caption to the current frame only, or '
                                      'choose frames from the forward burst?',
                          style: t.secondaryLabelStyle,
                        ),
                        const SizedBox(height: 14),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: t.sunken,
                              borderRadius: BorderRadius.circular(
                                FfTokens.radiusCard,
                              ),
                              border: Border.all(color: t.divider),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                const spacing = 8.0;
                                final n = chain.length;
                                final cols = math
                                    .min(
                                      4,
                                      math.max(1, math.sqrt(n).ceil()),
                                    )
                                    .toInt();
                                final cellW = (constraints.maxWidth -
                                        (cols - 1) * spacing) /
                                    cols;
                                final cacheW = (cellW *
                                        MediaQuery.devicePixelRatioOf(
                                          context,
                                        ))
                                    .round()
                                    .clamp(96, 512);
                                return GridView.builder(
                                  shrinkWrap: true,
                                  itemCount: n,
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    crossAxisSpacing: spacing,
                                    mainAxisSpacing: spacing,
                                    childAspectRatio: 1,
                                  ),
                                  itemBuilder: (context, index) {
                                    final path = chain[index];
                                    final checked = selected.contains(path);
                                    final isCurrent =
                                        !fromSelection && index == 0;
                                    return Tooltip(
                                      message: isCurrent
                                          ? '${p.basename(path)} — current frame'
                                          : p.basename(path),
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: GestureDetector(
                                          onTap: () => setDialogState(() {
                                            checked
                                                ? selected.remove(path)
                                                : selected.add(path);
                                          }),
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 120,
                                            ),
                                            decoration: BoxDecoration(
                                              color: t.bg,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                FfTokens.radiusTile,
                                              ),
                                              border: Border.all(
                                                color: checked
                                                    ? (isCurrent
                                                        ? t.accent
                                                        : t.accent.withValues(
                                                            alpha: 0.7,
                                                          ))
                                                    : t.divider,
                                                width: checked || isCurrent
                                                    ? 2
                                                    : 1,
                                              ),
                                            ),
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                FfTokens.radiusTile - 1,
                                              ),
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  ColoredBox(color: t.bg),
                                                  OrientedFilePreview(
                                                    path: path,
                                                    version: _controller
                                                        .imageContentStamp(
                                                            path),
                                                    fit: BoxFit.contain,
                                                    cacheWidth: cacheW,
                                                    filterQuality:
                                                        FilterQuality.medium,
                                                  ),
                                                  if (!checked)
                                                    ColoredBox(
                                                      color: Colors.black
                                                          .withValues(
                                                        alpha: 0.45,
                                                      ),
                                                    ),
                                                  if (isCurrent)
                                                    Positioned(
                                                      left: 6,
                                                      top: 6,
                                                      child: Material(
                                                        color: t.accent,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(
                                                          FfTokens.radiusChip,
                                                        ),
                                                        child: InkWell(
                                                          onTap:
                                                              confirmCurrentOnly,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(
                                                            FfTokens.radiusChip,
                                                          ),
                                                          child: Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                              horizontal: 5,
                                                              vertical: 2,
                                                            ),
                                                            child: Text(
                                                              'Current',
                                                              style: t.metaStyle
                                                                  .copyWith(
                                                                color: t.bg,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                fontSize: 10,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  Positioned(
                                                    right: 6,
                                                    bottom: 6,
                                                    child: Container(
                                                      width: 22,
                                                      height: 22,
                                                      decoration: BoxDecoration(
                                                        color: checked
                                                            ? t.accent
                                                            : t.surface
                                                                .withValues(
                                                                alpha: 0.9,
                                                              ),
                                                        shape: BoxShape.circle,
                                                        border: Border.all(
                                                          color: checked
                                                              ? t.accent
                                                              : t.divider,
                                                        ),
                                                      ),
                                                      child: Icon(
                                                        checked
                                                            ? PhosphorIconsRegular
                                                                .check
                                                            : PhosphorIconsRegular
                                                                .x,
                                                        size: 14,
                                                        color: checked
                                                            ? t.bg
                                                            : t.textSecondary,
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
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            TextButton(
                              onPressed: () => closeWith(null),
                              child: const Text('Cancel'),
                            ),
                            const Spacer(),
                            OutlinedButton(
                              onPressed: confirmCurrentOnly,
                              child: Text(
                                selectionOnly
                                    ? 'This photo only'
                                    : fromSelection
                                        ? 'Selection only'
                                        : 'Current only',
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed:
                                  selected.isEmpty ? null : confirmSelected,
                              child: Text(
                                selectionOnly
                                    ? 'Write to these photos (${selected.length})'
                                    : 'Save selected (${selected.length})',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      _burstSaveDialogOpen = false;
      _confirmBurstSaveSelected = null;
    }
  }

  Future<void> _editRosters() async {
    final c = _controller;
    final result = await showRosterImportDialog(
      context,
      sport: c.sport,
      homeTeamLabel: c.homeTeam,
      awayTeamLabel: c.singleTeamMode ? null : c.awayTeam,
      homePlayers: c.homeRoster,
      awayPlayers: c.singleTeamMode ? null : c.awayRoster,
      title: 'Edit rosters',
      saveLabel: 'Save',
      subtitle: 'Rename teams, paste a new roster, or add players.',
    );
    if (!mounted || result == null) return;
    c.applyRosterEdits(
      homeTeamName: result.homeTeamName,
      homePlayers: result.homePlayers,
      awayTeamName: result.awayTeamName,
      awayPlayers: result.awayPlayers,
    );
  }

  Future<void> _editVerbs(CaptionV2Controller c) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (context) => PreferencesDialog(
        openVerbs: true,
        onVerbCatalogChanged: (sport, bundle) {
          if (sport == c.sport) c.showVerbBundle(bundle);
        },
        onVerbCatalogPersisted: (sport) async {
          if (sport == c.sport) await c.commitVerbBundleFromDisk();
        },
      ),
    );
    await c.reloadVerbCatalog();
  }

  void _toggleMobileLayoutPreview() {
    final next = !captionV2ForceMobilePreview.value;
    if (next && _photoEdit.editing) {
      _photoEdit.toggleEditing();
    }
    captionV2ForceMobilePreview.value = next;
  }

  /// Imports go into the open game only. The caption workspace shows
  /// exactly when a session is ready; the hub and setup screens show when
  /// it is not, even if a past game folder is still remembered.
  bool get _inCaptionSession {
    final folder = _controller.sessionFolderPath;
    if (folder == null || folder.isEmpty) return false;
    return _controller.sessionReady && !_controller.sessionLoading;
  }

  /// In a session with the landing animation over and the workspace fully
  /// faded in: safe to put a prompt on top.
  bool get _sessionSettled =>
      _inCaptionSession &&
      !_sessionRocketDeparting &&
      !_sessionHadRocket &&
      !_revealSettling;

  /// A camera was plugged in while the app runs: offer to import from it,
  /// but only inside a caption session.
  Future<void> _onCameraAttached(ConnectedCamera camera) async {
    if (!mounted || _ingestPageOpen || _cameraPromptOpen) return;
    if (_controller.cardIngestBusy) return;
    if (!_sessionSettled) {
      _pendingCamera = camera;
      return;
    }
    _pendingCamera = null;
    _cameraPromptOpen = true;
    bool go;
    try {
      go = await showMobileCameraImportSheet(
        context,
        cameraName: camera.name,
      );
    } finally {
      _cameraPromptOpen = false;
    }
    if (!go || !mounted) return;
    await _openMobileIngestFromHub(context, autoStart: true);
  }

  /// A camera plugged in on the hub: once a session is open (and the
  /// landing animation is done), offer it if it is still connected.
  void _offerPendingCamera() {
    final camera = _pendingCamera;
    if (camera == null || !_sessionSettled) return;
    _pendingCamera = null;
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      if (!_sessionSettled) {
        _pendingCamera ??= camera;
        return;
      }
      List<ConnectedCamera> attached;
      try {
        attached = await CameraIngestBridge.findCameras(
          timeout: const Duration(milliseconds: 800),
        );
      } catch (_) {
        return;
      }
      if (attached.any((c) => c.id == camera.id)) {
        await _onCameraAttached(camera);
      }
    }());
  }

  Future<void> _openMobileIngestFromHub(
    BuildContext context, {
    bool autoStart = false,
  }) async {
    if (_ingestPageOpen) return;
    if (!_inCaptionSession) {
      final startSetup = await showAppConfirmDialog(
        context: context,
        title: 'Ingest needs a session',
        message:
            'Import copies locked photos into a game folder. Start a new caption session first, then ingest from the header.',
        cancelLabel: 'Cancel',
        confirmLabel: 'New Caption Session',
      );
      if (startSetup == true && mounted) {
        setState(() => _mobileCaptionSetup = true);
      }
      return;
    }
    if (!context.mounted) return;
    _ingestPageOpen = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileCardIngestPage(
            controller: _controller,
            autoStart: autoStart,
          ),
        ),
      );
    } finally {
      _ingestPageOpen = false;
    }
  }

  /// Reopen a FloFile game folder straight into captioning from the hub.
  Future<void> _openGameFolderFromHub(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;
    final parsed = FloFileStorage.parseGameFolderName(p.basename(trimmed));
    final prefs = await PreferencesService.getInstance();
    final sport = await prefs.getCurrentSport();
    var home = parsed.homeTeam?.trim() ?? '';
    var away = parsed.awayTeam?.trim() ?? '';
    if (home.isEmpty && away.isEmpty) {
      final last = await prefs.getStartupLastTeams(sport: sport);
      home = last.key?.trim() ?? '';
      away = last.value?.trim() ?? '';
    }
    if (!mounted) return;
    await _onStartupComplete(
      CaptionV2StartupResult(
        sport: sport,
        folderPath: trimmed,
        homeTeam: home,
        awayTeam: away,
        singleTeamMode: home.isNotEmpty && away.isEmpty,
        homeWearsDark: defaultHomeWearsDark(sport),
      ),
    );
  }

  /// Title bar while a session opens: the matchup when teams are known
  /// (reopening a past game), otherwise the generic label.
  String _loadingTitle(CaptionV2Controller c) {
    final away = c.awayAbbr;
    final home = c.homeAbbr;
    if (away.isNotEmpty && home.isNotEmpty) return '$away @ $home';
    if (home.isNotEmpty) return home;
    return c.sessionReady ? 'Loading folder' : 'New session';
  }

  Widget _withChrome(
    Widget body, {
    bool sessionActive = false,
    String? title,
    bool sessionChrome = false,
    bool mobile = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Mobile session chrome lives in the workspace header / Settings.
        if (!mobile && sessionActive)
          _UnifiedTitleBar(
            controller: _controller,
            onResetSession: _controller.resetToStartup,
            onToggleMobileLayout: _toggleMobileLayoutPreview,
            desktopLayoutMode: _desktopLayoutMode,
            onDesktopLayoutModeChanged: (mode) =>
                unawaited(_switchDesktopLayoutModeWithLoader(mode)),
            defaultLayoutMode: _defaultLayoutMode,
            onSetDefaultLayoutMode: (mode) =>
                unawaited(_setDefaultLayoutMode(mode)),
          )
        else if (!mobile && !sessionActive)
          _TopChrome(
            controller: null,
            onResetSession: null,
            onToggleMobileLayout: _toggleMobileLayoutPreview,
            title: title,
            sessionChrome: sessionChrome,
          ),
        Expanded(child: body),
      ],
    );
  }

  Future<void> _openMobileFirebarSheet() async {
    final c = _controller;
    if (c.hideFirebar) return;
    _openSearch();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Material(
            color: t.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: t.divider,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    CaptionV2SearchBar(
                      controller: c,
                      focusNode: _searchFocus,
                      textController: _searchText,
                      onActivate: _openSearch,
                      onExit: () {
                        _closeSearch();
                        Navigator.of(context).maybePop();
                      },
                      onSave: () => unawaited(_saveAndNext()),
                      onTransmit: () => unawaited(_saveTransmitAndNext()),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (mounted) _closeSearch();
  }

  @override
  Widget build(BuildContext context) {
    // Survive hot reload (new fields reset) and mark context safe for MediaQuery.
    _inheritedReady = true;
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = _controller;

    if (c.sessionLoading || _sessionRocketDeparting) {
      final landing = _sessionRocketDeparting;
      final startupChrome = !c.sessionReady;
      // Continuous launch rocket paints under the hub — keep this pane clear
      // through the moon-land finale so the landing isn't covered by chrome.
      final sharedRocket = FloLoadingRocket.hasActive;
      final clearBg =
          sharedRocket || FloLaunchRoot.hubStarfield.value || landing;
      return Scaffold(
        backgroundColor: clearBg
            ? Colors.transparent
            : (startupChrome ? FfTokens.nocturneBg : t.bg),
        body: ValueListenableBuilder<bool>(
          valueListenable: captionV2ForceMobilePreview,
          builder: (context, forceMobile, _) {
            final phone = forceMobile ||
                MediaQuery.sizeOf(context).width < kCaptionV2MobileBreakpoint;
            final loading = _withChrome(
              _SessionLoadingPane(
                tokens: t,
                label: c.sessionLoadingLabel ?? 'Loading…',
                caption: _loadingCaption(c.awayTeam, c.homeTeam),
                progress: c.sessionLoadProgress,
                depart: landing,
                useSharedRocket: sharedRocket,
                onDeparted: () {
                  if (!mounted) return;
                  if (!ffLightMode.value) {
                    _finishSessionLand();
                    return;
                  }
                  setState(() {
                    _sessionRocketDeparting = false;
                    _sessionHadRocket = false;
                  });
                },
                onStop: landing
                    ? null
                    : c.aiCaptioner.running
                        ? (c.aiCaptioner.stopping ? null : c.stopAiCaptioning)
                        : ((c.sessionLoadingLabel ?? '')
                                .startsWith('Reading jersey numbers')
                            ? c.stopJerseyOcrPrescan
                            : null),
              ),
              title: _loadingTitle(c),
              sessionChrome: startupChrome,
              // Phone New Session owns its header (avatar menu).
              mobile: startupChrome && phone,
            );
            // Stay clear for the land beat even after sessionReady flips true.
            if (startupChrome || landing || clearBg) {
              if (clearBg) return loading;
              // Loading: drift through the three layout palettes.
              return Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: FfTokens.nocturneBg),
                  const FfBackdropCycle(),
                  loading,
                ],
              );
            }
            return _onGround(t, loading);
          },
        ),
      );
    }

    if (!c.sessionReady) {
      return ValueListenableBuilder<bool>(
        valueListenable: FloLaunchRoot.hubStarfield,
        builder: (context, overStarfield, _) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: ValueListenableBuilder<bool>(
              valueListenable: captionV2ForceMobilePreview,
              builder: (context, forceMobile, _) {
                final phone = forceMobile ||
                    MediaQuery.sizeOf(context).width <
                        kCaptionV2MobileBreakpoint;
                final phoneHub = phone && !_mobileCaptionSetup;
                final desktopHub = !phone && !_desktopCaptionSetup;
                // Also clear while the boot rocket is still flying, so the
                // loading colours aren't covered by flat black before hub exit.
                final bootRocket = FloLoadingRocket.hasActive &&
                    !FloLoadingRocket.departed.value;
                final desktopSetup = !phone && _desktopCaptionSetup;
                final clearBg = (overStarfield || bootRocket) &&
                    (phoneHub || desktopHub || desktopSetup);
                Widget body;
                if (phoneHub) {
                  Widget hub = MobileStartScreen(
                    remoteStatus: _remoteTileStatus,
                    remoteLive: _remoteTileLive,
                    remotePending: _remoteTilePending,
                    onNewCaptionSession: () {
                      unawaited(_stopHubRemoteProbe());
                      setState(() => _mobileCaptionSetup = true);
                    },
                    onRemoteControl: () {
                      unawaited(_openRemoteFromHub());
                    },
                    onIngest: () {
                      unawaited(_openMobileIngestFromHub(context));
                    },
                    onTagToFtp: () {
                      unawaited(
                        TagToFtpPage.open(context, controller: _controller),
                      );
                    },
                    onOpenGameFolder: (path) {
                      unawaited(_openGameFolderFromHub(path));
                    },
                    onOpenSettings: () {
                      unawaited(
                        MobileSettingsPage.open(
                          context,
                          controller: c,
                          onToggleMobileLayout: _toggleMobileLayoutPreview,
                        ),
                      );
                    },
                  );
                  if (forceMobile) {
                    hub = MobilePhoneFrame(
                      background:
                          clearBg ? Colors.transparent : FfTokens.nocturneBg,
                      child: hub,
                    );
                  }
                  body = _withChrome(
                    hub,
                    title: 'FloFile',
                    sessionChrome: true,
                    mobile: true,
                  );
                } else if (desktopHub) {
                  body = _withChrome(
                    DesktopStartScreen(
                      onNewSession: () {
                        setState(() => _desktopCaptionSetup = true);
                      },
                      onTagToFtp: () {
                        unawaited(
                          TagToFtpPage.open(context, controller: _controller),
                        );
                      },
                      onOpenSession: (result) {
                        unawaited(_onStartupComplete(result));
                      },
                    ),
                    title: 'FloFile',
                    sessionChrome: true,
                    // Own header over the starfield — skip opaque title bar.
                    mobile: true,
                  );
                } else {
                  Widget setup = CaptionV2StartupScreen(
                    onComplete: _onStartupComplete,
                    onAiModeChanged: _controller.setAiMode,
                  );
                  if (phone && _mobileCaptionSetup) {
                    setup = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ColoredBox(
                          color: MobileDesign.bg,
                          child: SafeArea(
                            bottom: false,
                            child: SizedBox(
                              height: 40,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      _mobileCaptionSetup = false;
                                    });
                                    unawaited(
                                      _loadHubRemoteLabels(
                                        startPresenceIfReady: true,
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    PhosphorIconsRegular.caretLeft,
                                    size: 18,
                                    color: MobileDesign.text,
                                  ),
                                  label: const Text(
                                    'Start',
                                    style: TextStyle(
                                      fontFamily: MobileDesign.font,
                                      fontWeight: FontWeight.w600,
                                      color: MobileDesign.text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(child: setup),
                      ],
                    );
                  } else if (!phone && _desktopCaptionSetup) {
                    // Glass New Session card floats over the backdrop.
                    setup = Stack(
                      fit: StackFit.expand,
                      children: [
                        // Same stars as the welcome screen when they are
                        // running behind; otherwise the plain backdrop.
                        if (!clearBg)
                          const Positioned.fill(child: FfBackdrop()),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ColoredBox(
                              color: Colors.transparent,
                              child: SizedBox(
                                height: 40,
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 12,
                                    right: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      TextButton.icon(
                                        onPressed: () {
                                          setState(
                                            () => _desktopCaptionSetup = false,
                                          );
                                        },
                                        icon: Icon(
                                          PhosphorIconsRegular.caretLeft,
                                          size: 18,
                                          color: FfTokens.sessionTx,
                                        ),
                                        label: Text(
                                          'Welcome screen',
                                          style: TextStyle(
                                            fontFamily: FfTokens.fontFamily,
                                            fontWeight: FontWeight.w600,
                                            color: FfTokens.sessionTx,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      TextButton.icon(
                                        onPressed: () => unawaited(
                                          showPastGamesDialog(
                                            context,
                                            onOpen: (result) => unawaited(
                                              _onStartupComplete(result),
                                            ),
                                          ),
                                        ),
                                        icon: Icon(
                                          PhosphorIconsRegular
                                              .clockCounterClockwise,
                                          size: 16,
                                          color: FfTokens.sessionTx,
                                        ),
                                        label: Text(
                                          'Past games',
                                          style: TextStyle(
                                            fontFamily: FfTokens.fontFamily,
                                            fontWeight: FontWeight.w600,
                                            color: FfTokens.sessionTx,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(child: setup),
                          ],
                        ),
                      ],
                    );
                  }
                  body = _withChrome(
                    setup,
                    title: 'New session',
                    sessionChrome: true,
                    // Phone layout builds its own New session header.
                    mobile: phone,
                  );
                }
                return ColoredBox(
                  color: clearBg ? Colors.transparent : FfTokens.nocturneBg,
                  child: body,
                );
              },
            ),
          );
        },
      );
    }

    final workspace = Shortcuts(
      shortcuts: buildCaptionV2Shortcuts(),
      child: Actions(
        actions: <Type, Action<Intent>>{
          OpenSearchIntent: CallbackAction<OpenSearchIntent>(
            onInvoke: (_) {
              c.noteShortcutUsed(ShortcutTip.firebar);
              c.searchOpen ? _closeSearch() : _openSearch();
              return null;
            },
          ),
          CloseSearchIntent: CallbackAction<CloseSearchIntent>(
            onInvoke: (_) {
              if (c.firebarJerseySideChoiceOpen) {
                c.cancelFirebarJerseySidePrompt();
                final query = c.searchQuery;
                _searchText.value = TextEditingValue(
                  text: query,
                  selection: TextSelection.collapsed(offset: query.length),
                );
                return null;
              }
              if (c.firebarOptions.isNotEmpty) {
                c.dismissFirebarChoicePrompt();
                return null;
              }
              if (c.searchOpen ||
                  c.searchQuery.isNotEmpty ||
                  _searchFocus.hasFocus) {
                _closeSearch();
              }
              return null;
            },
          ),
          // Save shortcuts stay active in text fields (like ⌘S in any editor).
          SaveNextIntent: CallbackAction<SaveNextIntent>(
            onInvoke: (_) {
              unawaited(_saveAndNext());
              return null;
            },
          ),
          SaveTransmitNextIntent: CallbackAction<SaveTransmitNextIntent>(
            onInvoke: (_) {
              if (!c.ftpModeEnabled) return null;
              unawaited(_saveTransmitAndNext());
              return null;
            },
          ),
          PastePreviousIntent: CaptionV2GuardedAction<PastePreviousIntent>(
            onInvoke: (_) {
              c.noteShortcutUsed(ShortcutTip.pasteLast);
              _pastePreviousSelection();
              return null;
            },
          ),
          SearchHitIntent: CaptionV2GuardedAction<SearchHitIntent>(
            enabledWhen: () =>
                c.searchOpen && (c.searchQuery.isNotEmpty || c.searchGuided),
            onInvoke: (intent) {
              _handleDigit(intent.digit);
              return null;
            },
          ),
          TransmitIntent: CaptionV2GuardedAction<TransmitIntent>(
            enabledWhen: () => c.ftpModeEnabled,
            onInvoke: (_) {
              unawaited(_saveAndFtpCurrent());
              return null;
            },
          ),
          NavigateFrameIntent: CaptionV2GuardedAction<NavigateFrameIntent>(
            onInvoke: (intent) {
              c.clearSelectedImagePaths();
              final keepFirebar = c.searchOpen;
              intent.delta < 0
                  ? c.prevFrame(keepSearchOpen: keepFirebar)
                  : c.nextFrame(keepSearchOpen: keepFirebar);
              if (keepFirebar) {
                _searchText.clear();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _searchFocus.requestFocus();
                });
              }
              return null;
            },
          ),
          // Not guarded — must consume Tab/Space so WidgetsApp NextFocusIntent
          // cannot walk Home → Verbs → Away (that looked like paging Verbs).
          CycleColumnIntent: CallbackAction<CycleColumnIntent>(
            onInvoke: (intent) {
              if (captionV2FocusIsEditable()) return null;
              if (_desktopBigPicture) return null;
              _cycleTeamColumnFocus(intent.delta);
              return null;
            },
          ),
          FocusVerbsIntent: CaptionV2EditorPassThroughAction<FocusVerbsIntent>(
            onInvoke: (intent) {
              if (captionV2FocusIsEditable()) return null;
              if (_phoneUi || _desktopBigPicture) return null;
              _focusVerbsColumn();
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          child: Scaffold(
            backgroundColor: t.bg,
            body: _onGround(
              t,
              ValueListenableBuilder<bool>(
                valueListenable: captionV2ForceMobilePreview,
                builder: (context, forceMobile, _) {
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      // Read the flag from this rebuild — do not rely on a
                      // stale width-only check when the admin toggle flips.
                      final useMobile = forceMobile ||
                          constraints.maxWidth < kCaptionV2MobileBreakpoint;
                      c.setPreviewWarmMaxWidth(
                        useMobile
                            ? OrientedImageBytes.mobilePreviewMaxWidth
                            : OrientedImageBytes.previewMaxWidth,
                      );
                      return _withChrome(
                        _PhotoEditShell(
                          session: _photoEdit,
                          controller: c,
                          tokens: t,
                          useMobile: useMobile,
                          forceMobile: forceMobile,
                          maxWidth: constraints.maxWidth,
                          buildDesktop: (width) => Stack(
                            fit: StackFit.expand,
                            children: [
                              _LayoutSlide(
                                key: _layoutSlide,
                                child: _buildDesktopWorkspace(c, t, width),
                              ),
                            ],
                          ),
                          buildMobile: () => _buildMobileWorkspace(c),
                        ),
                        sessionActive: true,
                        mobile: useMobile,
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    // Moon-land handoff: fade the workspace up out of the black dive.
    final fadeIn = _revealFromLand;
    if (fadeIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealFromLand = false;
      });
    }
    return _LandReveal(fadeIn: fadeIn, child: workspace);
  }

  Widget _onGround(FfTokens t, Widget child) {
    // Stylised gradient ground; the frosted panels blur it.
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ValueListenableBuilder<DesktopLayoutMode>(
            valueListenable: _backdropMode,
            builder: (context, m, __) => FfBackdrop(
              ember: !_phoneUi && m == DesktopLayoutMode.firebar,
              teal: !_phoneUi && m == DesktopLayoutMode.bigPicture,
              violet: !_phoneUi &&
                  (m == DesktopLayoutMode.voice ||
                      m == DesktopLayoutMode.superbar),
              fade: const Duration(milliseconds: 200),
            ),
          ),
        ),
        child,
      ],
    );
  }

  Widget _buildDesktopWorkspace(
    CaptionV2Controller c,
    FfTokens t,
    double workspaceWidth,
  ) {
    if (_desktopBigPicture) {
      return _BigPictureWorkspace(
        controller: c,
        tokens: t,
        editSession: _photoEdit,
        scope: _bigPictureScope,
        sort: _bigPictureSort,
        onScopeChanged: (scope) {
          // Drop sticky select-all so FTP doesn't keep showing "82".
          c.clearSelectedImagePaths();
          unawaited(c.reclassifyAllFolderCaptions());
          setState(() => _bigPictureScope = scope);
        },
        onSortChanged: (sort) => setState(() => _bigPictureSort = sort),
        onPrevious: c.currentIndex > 0
            ? () {
                c.clearSelectedImagePaths();
                c.prevFrame(keepSearchOpen: c.searchOpen);
              }
            : null,
        onNext: c.currentIndex + 1 < c.imagePaths.length
            ? () {
                c.clearSelectedImagePaths();
                c.nextFrame(keepSearchOpen: c.searchOpen);
              }
            : null,
        onSavePrevious: _mouseSavePrevious,
        onSaveNext: _mouseSaveNext,
        onFtp: c.ftpModeEnabled ? () => unawaited(_saveAndFtpCurrent()) : null,
        ftpLabel: c.ftpMobileButtonLabel,
        onCopy: () => unawaited(_copySelection()),
        onPaste: () => unawaited(_pasteSelection()),
        onPasteLast: () => unawaited(_pastePreviousSelection()),
        onClear: c.resetCurrentCaption,
        captionHistory: List<CaptionHistoryEntry>.from(c.captionHistory),
        onCaptionHistorySelect: (entry) =>
            unawaited(_applyCaptionHistoryEntry(entry)),
        onBrowsePrevious: () {
          c.clearSelectedImagePaths();
          c.prevFrame(keepSearchOpen: c.searchOpen);
        },
        onBrowseNext: () {
          c.clearSelectedImagePaths();
          c.nextFrame(keepSearchOpen: c.searchOpen);
        },
        onEditCaptionStyle: () => unawaited(_openCaptionStyleEditor(c)),
        onEditRosters: () => unawaited(_editRosters()),
        onEditVerbs: () => unawaited(_editVerbs(c)),
      );
    }
    // Firebar: the Voice Bar layout, with the type-or-talk bar in place of
    // the Voice Bar.
    if (_desktopSuperbarLayout) {
      return _buildVoiceWorkspace(c, t, combined: true);
    }
    if (_desktopFirebarLayout) return _buildMinimalFirebarWorkspace(c, t);
    if (_desktopVoiceLayout) return _buildVoiceWorkspace(c, t);
    const pad = 10.0;
    const bottomPad = 10.0;
    final inner = math.max(0.0, workspaceWidth - pad * 2 - _gap);
    final preferred = inner * 0.30;
    final double minPhotoWidth;
    final double maxPhotoWidth;
    final double defaultPhotoWidth;
    if (floWindowIsCompact(MediaQuery.sizeOf(context))) {
      // 1280×800: the preview column stays put. A few pixels of drag only.
      const slack = 12.0;
      defaultPhotoWidth = preferred;
      minPhotoWidth = math.max(0.0, preferred - slack);
      maxPhotoWidth = preferred + slack;
    } else {
      maxPhotoWidth = inner * 0.40;
      minPhotoWidth = math.min(350.0, maxPhotoWidth);
      defaultPhotoWidth = preferred.clamp(minPhotoWidth, maxPhotoWidth);
    }
    final photoWidth =
        (_photoWidth ?? defaultPhotoWidth).clamp(minPhotoWidth, maxPhotoWidth);
    final firebar = _desktopFirebarLayout;
    final aspect = firebar ? _currentPhotoAspect(c) : null;
    // Near-black ground behind grey cards — same as Big Picture / remote.
    return ColoredBox(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(pad, 10, pad, bottomPad),
        child: LayoutBuilder(builder: (context, box) {
          // Firebar layout: give the photo all the width it can use. The
          // palette keeps ~760px (Save dock stays on one row); the column is as wide as the photo can be
          // at ~72% of the height (thumbnails get the rest).
          var colW = photoWidth;
          var colMin = minPhotoWidth;
          var colMax = maxPhotoWidth;
          if (firebar) {
            colMax = math.max(360.0, inner - 760);
            colMin = math.min(320.0, colMax);
            final photoH = math.max(0.0, box.maxHeight * 0.72 - 108);
            colW =
                (_firebarPhotoWidth ?? photoH * aspect!).clamp(colMin, colMax);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedContainer(
                duration: firebar && _firebarPhotoWidth == null
                    ? const Duration(milliseconds: 280)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                width: colW,
                child: Stack(
                  children: [
                    PhotoColumn(
                      key: const ValueKey('photo-column-preview-60'),
                      fitAspect: aspect,
                      controller: c,
                      editSession: _photoEdit,
                      focused: c.columnFocus == 3,
                      onSavePrevious: _mouseSavePrevious,
                      onSaveNext: _mouseSaveNext,
                      onEditMissing: () {
                        c.noteMouseAction(ShortcutTip.iptc);
                        unawaited(_openCaptionIptcEditor(force: true));
                      },
                    ),
                  ],
                ),
              ),
              _WorkspaceResizeHandle(
                onDrag: (delta) => setState(() {
                  if (firebar) {
                    _firebarPhotoWidth = (colW + delta).clamp(colMin, colMax);
                  } else {
                    _photoWidth = (photoWidth + delta)
                        .clamp(minPhotoWidth, maxPhotoWidth);
                  }
                }),
                onReset: () => setState(() {
                  if (firebar) {
                    _firebarPhotoWidth = null;
                  } else {
                    _photoWidth = null;
                  }
                }),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _resizableCaption(c, periodElsewhere: true),
                    if (c.hasInlineSaveWarning)
                      _IncompleteCaptionWarning(
                        tokens: t,
                        message: c.statusMessage ??
                            CaptionV2Controller.incompleteCaptionWarning,
                        onSaveAnyway: () => unawaited(
                          _saveInDirection(next: true, allowIncomplete: true),
                        ),
                      ),
                    const SizedBox(height: 8),
                    _buildSearchBlock(c),
                    const SizedBox(height: 8),
                    Expanded(
                      child: _DesktopBody(
                        controller: c,
                        gap: _gap,
                        onEditRosters: _editRosters,
                        verbHeaderAccessory:
                            (_buildCaptionStrip(c) as CaptionStrip)
                                .periodRow(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  /// Width ÷ height of the current photo as shown (EXIF rotation applied).
  double _currentPhotoAspect(CaptionV2Controller c) {
    final meta = c.currentIptcMeta;
    double? px(List<String> keys) {
      for (final k in keys) {
        final m = RegExp(r'\d+').firstMatch(meta[k] ?? '');
        final v = m == null ? null : double.tryParse(m.group(0)!);
        if (v != null && v > 0) return v;
      }
      return null;
    }

    final w = px(const ['ImageWidth', 'ExifImageWidth']);
    final h = px(const ['ImageHeight', 'ExifImageHeight']);
    if (w == null || h == null) return 1.5;
    final o = (meta['Orientation'] ?? '').toLowerCase();
    final turned = o.contains('90') ||
        o.contains('270') ||
        o.trim() == '6' ||
        o.trim() == '8';
    return (turned ? h / w : w / h).clamp(0.4, 3.0);
  }

  /// Firebar Original layout (hidden; also the body of the new Firebar).
  /// Minimal Firebar layout: photo on the left; caption card, verbs, the
  /// Firebar and Save on the right. Matches show over the caption card.
  /// Widest the Firebar layout's caption, bar and buttons grow.
  static const double _kMinimalBandMax = 1440;

  Widget _buildMinimalFirebarWorkspace(
    CaptionV2Controller c,
    FfTokens t, {
    bool superbar = false,
  }) {
    final path = c.currentPath;
    _firebarAutoPath = path;
    // Firebar mode keeps the bar on: whenever it closes (Esc, a dialog
    // taking focus), it comes back once this screen is on top again.
    if (!c.searchOpen && path != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_desktopFirebarLayout || _photoEdit.editing) return;
        if (_controller.searchOpen) return;
        if (ModalRoute.of(context)?.isCurrent == false) return;
        _openSearch();
      });
    }
    const g = SizedBox(width: 6);
    final listOpen = _minimalListOpen == true && c.searchOpen;
    final listTab = _minimalListTab ?? 'teams';
    // Verbs / Teams open the one pop-up on their tab; again closes it.
    void toggleList(String tab) {
      final showing = listOpen && listTab == tab;
      if (!showing && !c.searchOpen) _openSearch();
      setState(() {
        _minimalListTab = tab;
        _minimalListOpen = !showing;
      });
      _searchFocus.requestFocus();
    }

    // Verbs and Teams sit to the right of the Firebar, its height.
    Widget listToggle(String label, IconData icon, String tab, String tip,
            {double? height = 54}) =>
        TapRegion(
          // Same group as the pop-up: clicking here isn't "outside".
          groupId: _minimalBarLink,
          child: _MinimalBarButton(
            label: label,
            icon: icon,
            tooltip: tip,
            small: true,
            accent: true,
            height: height,
            on: listOpen && listTab == tab,
            onTap: () => toggleList(tab),
          ),
        );
    final listToggles = <Widget>[
      if (!superbar) ...[
        listToggle('Verbs', Icons.bolt_rounded, 'verbs', 'Show the verbs'),
        g,
      ],
      listToggle('Teams', Icons.groups_rounded, 'teams', 'Show both rosters'),
    ];
    return ColoredBox(
      color: Colors.transparent,
      child: Padding(
        padding: superbar
            ? const EdgeInsets.fromLTRB(12, 0, 14, 0)
            : const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: LayoutBuilder(builder: (context, box) {
          // One centred column: photo, caption, Firebar, buttons.
          // Full window width: no side gutters.
          final contentW = box.maxWidth;
          final showThumbs = c.imagePaths.length > 1 && !_photoEdit.editing;
          final captionH =
              (box.maxHeight * 0.34).clamp(220.0, 320.0).toDouble();
          // Caption, Firebar and buttons stop growing on very wide windows.
          Widget band(Widget child) => Center(
                child: SizedBox(
                  width: math.min(contentW, _kMinimalBandMax),
                  child: child,
                ),
              );
          // Info-style thumbnail grid beside the photo: about a quarter of
          // the width, two or three across. The period picker and the
          // Verbs / Teams buttons sit under it at the same width; the
          // caption and Firebar match the photo.
          final thumbsW = (contentW * 0.37).clamp(380.0, 560.0).toDouble();
          // [stretch] only inside an IntrinsicHeight (caption + period).
          Widget split(Widget left, Widget right, {bool stretch = false}) =>
              showThumbs
                  ? Row(
                      crossAxisAlignment: stretch
                          ? CrossAxisAlignment.stretch
                          : CrossAxisAlignment.center,
                      children: [
                        Expanded(child: left),
                        const SizedBox(width: 10),
                        SizedBox(width: thumbsW, child: right),
                      ],
                    )
                  : band(Row(children: [Expanded(child: left), g, right]));
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: contentW,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    // Photo row takes whatever height the rest leaves. The
                    // photo gets the width a 3:2 frame needs at this height
                    // (no dead letterbox at the sides); the thumbs take the
                    // rest as a grid.
                    child: Builder(builder: (context) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: PhotoColumn(
                              key: const ValueKey('photo-column-minimal'),
                              minimal: true,
                              controller: c,
                              editSession: _photoEdit,
                              focused: c.columnFocus == 3,
                              onSavePrevious: _mouseSavePrevious,
                              onSaveNext: _mouseSaveNext,
                              onEditMissing: () {
                                c.noteMouseAction(ShortcutTip.iptc);
                                unawaited(_openCaptionIptcEditor(force: true));
                              },
                            ),
                          ),
                          // Firebar: the Voice Bar's single strip of
                          // thumbs down the photo's right side.
                          if (showThumbs && superbar) ...[
                            const SizedBox(width: 8),
                            _MinimalFilmstrip(controller: c, vertical: true),
                          ] else if (showThumbs) ...[
                            const SizedBox(width: 10),
                            SizedBox(
                              width: thumbsW,
                              child: ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(FfTokens.radiusCard),
                                child: PhotoThumbnailGrid(
                                  controller: c,
                                  editSession: _photoEdit,
                                  // −/+ steps 1…4 across; starts at 2
                                  // (3 on a wide panel).
                                  minColumns: 1,
                                  maxColumns: 4,
                                  focused: c.columnFocus == 3,
                                  splitBars: true,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    }),
                  ),
                  // Thumbs sit beside the photo; no timeline here.
                  const SizedBox(height: 12),
                  // Caption card; matches show over it while you type.
                  if (showThumbs)
                    // The caption card sets the height; Verbs / Teams fill
                    // it as tall tiles in the right column (a Stack, since
                    // the buttons can't report intrinsic height).
                    Stack(
                      children: [
                        Padding(
                          padding: EdgeInsets.only(right: thumbsW + 10),
                          child: CompositedTransformTarget(
                            link: _minimalBarLink,
                            child: _MinimalCaptionCard(
                              controller: c,
                              compact: true,
                              showChips: false,
                              colorPicks: superbar,
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          bottom: 0,
                          right: 0,
                          width: thumbsW,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!superbar) ...[
                                Expanded(
                                  child: listToggle('Verbs', Icons.bolt_rounded,
                                      'verbs', 'Show the verbs',
                                      height: null),
                                ),
                                g,
                              ],
                              Expanded(
                                child: listToggle('Teams', Icons.groups_rounded,
                                    'teams', 'Show both rosters',
                                    height: null),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  else
                    band(
                      CompositedTransformTarget(
                        link: _minimalBarLink,
                        child:
                            _MinimalCaptionCard(controller: c, compact: true),
                      ),
                    ),
                  if (c.hasInlineSaveWarning)
                    _IncompleteCaptionWarning(
                      tokens: t,
                      message: c.statusMessage ??
                          CaptionV2Controller.incompleteCaptionWarning,
                      onSaveAnyway: () => unawaited(
                        _saveInDirection(next: true, allowIncomplete: true),
                      ),
                    ),
                  const SizedBox(height: 12),
                  split(
                      _typeOrTalkBar(
                        c,
                        (bare) => CaptionV2SearchBar(
                          key: const ValueKey('firebar-minimal'),
                          bare: bare,
                          controller: c,
                          focusNode: _searchFocus,
                          textController: _searchText,
                          onActivate: () {
                            c.noteMouseAction(ShortcutTip.firebar);
                            _openSearch();
                          },
                          onExit: _closeSearch,
                          onSave: () => unawaited(_saveAndNext()),
                          onTransmit: () => unawaited(_saveTransmitAndNext()),
                          palette: true,
                          minimal: true,
                          overlayLink: _minimalBarLink,
                          listOpen: _minimalListOpen == true,
                          listTapGroup: _minimalBarLink,
                          listTab: listTab,
                          // Pop-up: about half the window, over the photo.
                          listHeight: box.maxHeight * 0.5,
                          onListTab: (t) => setState(() => _minimalListTab = t),
                          // Matches grow up from the caption card to this height.
                          overlayHeight: captionH,
                          onToggleList: () => setState(
                            () =>
                                _minimalListOpen = !(_minimalListOpen ?? false),
                          ),
                        ),
                      ),
                      showThumbs
                          // Game timing beside the Firebar, its height.
                          // Info's game-time picker (Pre-game / Game /
                          // Post-game tabs, periods, timing check).
                          ? _firebarPeriodPanel(c)
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: listToggles,
                            )),
                  const SizedBox(height: 12),
                  // Same Save / Copy / Paste / FTP dock as the Info layout,
                  // exactly as wide as the Firebar above it.
                  split(
                    _buildSearchBlock(c),
                    showThumbs
                        ? const SizedBox.shrink()
                        // Invisible copy of the toggles keeps the widths equal.
                        : IgnorePointer(
                            child: Opacity(
                              opacity: 0,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: listToggles,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  /// Info's game-time row (from the caption card) in its own glass card,
  /// beside the Firebar.
  /// Voice Bar layout (hidden, kept).
  /// Voice layout — a recording studio rather than a gallery: the verb rail
  /// (with the period picker on top) down the left, the photo centre stage,
  /// and under it a full-width "on air" bar that is always listening. Each
  /// pause turns what you said into picks; then it asks to save ("save"
  /// saves and moves to the next photo). Caption and Save dock below.
  /// [combined]: the Firebar layout. Same screen, with the type-or-talk bar
  /// (Firebar and mic in one) where the Voice Bar sits, and verbs picked
  /// from the wheel going into that bar.
  Widget _buildVoiceWorkspace(
    CaptionV2Controller c,
    FfTokens t, {
    bool combined = false,
  }) {
    return ColoredBox(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: LayoutBuilder(builder: (context, box) {
          final railW = (box.maxWidth * 0.24).clamp(300.0, 400.0).toDouble();
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: railW,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FfPanel(
                        color: ffAdapt(const Color(0xFF140F1C)),
                        radius: 18,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          // Keep the letter keys and A–Z toggle off the edge.
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                            child: _VoiceVerbWheel(
                              controller: c,
                              onPick: combined ? c.pickVerbIntoFirebar : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      // Photo with the thumbnails down its right side.
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: PhotoColumn(
                              key: const ValueKey('photo-column-voice'),
                              minimal: true,
                              controller: c,
                              editSession: _photoEdit,
                              focused: c.columnFocus == 3,
                              onSavePrevious: _mouseSavePrevious,
                              onSaveNext: _mouseSaveNext,
                              onEditMissing: () {
                                c.noteMouseAction(ShortcutTip.iptc);
                                unawaited(_openCaptionIptcEditor(force: true));
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          _MinimalFilmstrip(controller: c, vertical: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Firebar matches show over the caption card.
                    CompositedTransformTarget(
                      link: _minimalBarLink,
                      child: _MinimalCaptionCard(
                        controller: c,
                        compact: true,
                        showChips: false,
                        minLines: 3,
                        colorPicks: true,
                      ),
                    ),
                    if (c.hasInlineSaveWarning)
                      _IncompleteCaptionWarning(
                        tokens: t,
                        message: c.statusMessage ??
                            CaptionV2Controller.incompleteCaptionWarning,
                        onSaveAnyway: () => unawaited(
                          _saveInDirection(next: true, allowIncomplete: true),
                        ),
                      ),
                    const SizedBox(height: 12),
                    // Period picker, then a chip per pick (× takes it out).
                    // Firebar: the period picker lives in the bar instead.
                    if (!combined) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 300,
                            child: FfPanel(
                              color: ffAdapt(const Color(0xFF13171A)),
                              radius: 14,
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: Row(
                                  children: [
                                    for (final chip
                                        in _minimalPeriodChips(c, fill: true))
                                      Expanded(child: chip),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: SizedBox(
                              height: 26,
                              child: _PickChips(controller: c),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    // The Voice Bar spans the full width (the Firebar's
                    // type-or-talk bar in the Firebar layout).
                    if (combined)
                      _typeOrTalkBar(
                        c,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: _minimalPeriodChips(c, onMetal: true),
                        ),
                        (bare) => CaptionV2SearchBar(
                          key: const ValueKey('firebar-voice-layout'),
                          bare: bare,
                          controller: c,
                          focusNode: _searchFocus,
                          textController: _searchText,
                          onActivate: () {
                            c.noteMouseAction(ShortcutTip.firebar);
                            _openSearch();
                          },
                          onExit: _closeSearch,
                          onSave: () => unawaited(_saveAndNext()),
                          onTransmit: () => unawaited(_saveTransmitAndNext()),
                          palette: true,
                          minimal: true,
                          overlayLink: _minimalBarLink,
                          listOpen: _minimalListOpen == true,
                          listTapGroup: _minimalBarLink,
                          listTab: _minimalListTab ?? 'teams',
                          listHeight: box.maxHeight * 0.5,
                          onListTab: (t) => setState(() => _minimalListTab = t),
                          overlayHeight: 240,
                          onToggleList: () => setState(
                            () =>
                                _minimalListOpen = !(_minimalListOpen ?? false),
                          ),
                        ),
                      )
                    else
                      VoiceLivePanel(
                        controller: c,
                        onSave: () => unawaited(_saveAndNext()),
                        onSend: c.ftpModeEnabled
                            ? () => unawaited(_saveTransmitAndNext())
                            : null,
                        onClear: c.resetCurrentCaption,
                        onSkip: () => c.nextFrame(keepSearchOpen: false),
                        onLast: () => unawaited(_pastePreviousSelection()),
                        onCopy: () => unawaited(_copySelection()),
                        onPaste: () => unawaited(_pasteSelection()),
                        clipboard: _copiedCaption,
                      ),
                    const SizedBox(height: 12),
                    _buildSearchBlock(c),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  /// The Firebar workspace's bar. In the Superbar layout the Firebar sits
  /// inside the voice panel as one type-or-talk bar; in the Firebar layout
  /// it is the plain Firebar.
  Widget _typeOrTalkBar(
    CaptionV2Controller c,
    Widget Function(bool bare) firebar, {
    Widget? trailing,
  }) {
    if (!_desktopSuperbarLayout) return firebar(false);
    return VoiceLivePanel(
      key: const ValueKey('type-or-talk-bar'),
      controller: c,
      typing: firebar(true),
      typingActive: c.searchOpen,
      trailing: trailing,
      onSave: () => unawaited(_saveAndNext()),
      onSend: c.ftpModeEnabled ? () => unawaited(_saveTransmitAndNext()) : null,
      onClear: c.resetCurrentCaption,
      onSkip: () => c.nextFrame(keepSearchOpen: true),
      onLast: () => unawaited(_pastePreviousSelection()),
      onCopy: () => unawaited(_copySelection()),
      onPaste: () => unawaited(_pasteSelection()),
      clipboard: _copiedCaption,
    );
  }

  Widget _firebarPeriodPanel(CaptionV2Controller c) {
    final row = (_buildCaptionStrip(c) as CaptionStrip).periodRow(context);
    if (row == null) return const SizedBox.shrink();
    return FfPanel(
      color: ffAdapt(const Color(0xFF13171A)),
      radius: 14,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: row,
        ),
      ),
    );
  }

  /// Phone Firebar, drawn bare inside the type-or-talk bar. Tapping it
  /// opens the keyboard; matches pop up just above where you type.
  Widget _mobileFirebar(CaptionV2Controller c, {Widget? wave}) {
    return CaptionV2SearchBar(
      key: const ValueKey('firebar-mobile'),
      bare: true,
      controller: c,
      focusNode: _searchFocus,
      textController: _searchText,
      onActivate: _openSearch,
      onExit: _closeSearch,
      onSave: () => unawaited(_saveAndNext()),
      onTransmit: () => unawaited(_saveTransmitAndNext()),
      palette: true,
      minimal: true,
      listTapGroup: _minimalBarLink,
      // Phone: picked players shrink to "H 34" to leave room.
      shortChips: true,
      trailing: wave,
    );
  }

  Widget _buildMobileWorkspace(CaptionV2Controller c) {
    final pageController = _pageController;
    if (pageController == null) return const SizedBox.shrink();
    // Like the desktop Firebar: the type-or-talk bar wears the Voice Bar's
    // violet, not the old Firebar orange.
    FfTokens.superbarAccent =
        VoicePickChannel.supportedOnPhone ? FfTokens.superbarViolet : null;

    return MobileCaptionWorkspace(
      controller: c,
      editSession: _photoEdit,
      pageController: pageController,
      onPageChanged: (i) {
        _lastSyncedColumnFocus = i;
        c.setColumnFocus(i);
      },
      onSettings: () => unawaited(
        MobileSettingsPage.open(
          context,
          controller: c,
          onLeaveSession: c.resetToStartup,
          onNewSession: c.resetToStartup,
          onGameInfo: () => unawaited(_openGameGoogleSearch(c)),
          onToggleMobileLayout: _toggleMobileLayoutPreview,
          onEditRosters: _editRosters,
        ),
      ),
      barTapGroup: _minimalBarLink,
      voiceBar: VoicePickChannel.supportedOnPhone
          // A tap outside the bar (and its matches) closes the Firebar and
          // the keyboard; picks already made stay on the caption.
          ? TapRegion(
              groupId: _minimalBarLink,
              onTapOutside: (_) {
                if (_controller.searchOpen) _closeSearch();
              },
              child: VoiceLivePanel(
                key: const ValueKey('mobile-type-or-talk-bar'),
                compact: true,
                controller: c,
                // Firebar: one bar to type or talk into, like the desktop.
                typing: _mobileFirebar(c),
                typingWithWave: (wave) => _mobileFirebar(c, wave: wave),
                // The period picker sits in the bar's title strip, like
                // the desktop Firebar.
                trailing: ListenableBuilder(
                  listenable: c,
                  builder: (context, _) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _minimalPeriodChips(c, onMetal: true),
                  ),
                ),
                typingActive: c.searchOpen,
                onSave: () => unawaited(_saveAndNext()),
                onSend: c.ftpModeEnabled
                    ? () => unawaited(_saveTransmitAndNext())
                    : null,
                onClear: c.resetCurrentCaption,
                onSkip: () => c.nextFrame(keepSearchOpen: false),
                onLast: () => unawaited(_pastePreviousSelection()),
                onCopy: () => unawaited(_copySelection()),
                onPaste: () => unawaited(_pasteSelection()),
              ),
            )
          : null,
      onNewSession: c.resetToStartup,
      onGameInfo: () => unawaited(_openGameGoogleSearch(c)),
      onEditPhoto: () {
        if (!_photoEdit.editing) _photoEdit.toggleEditing();
      },
      onViewIptc: () {
        final paths = c.imagePaths;
        if (paths.isEmpty) return;
        final path = paths[c.currentIndex.clamp(0, paths.length - 1)];
        unawaited(showCaptionV2MetadataEditor(context, c, path));
      },
      onOpenPhoto: _openFrameReview,
      onSavePrevious: _mouseSavePrevious,
      onCopy: () => unawaited(_copySelection()),
      onPaste: () => unawaited(_pasteSelection()),
      onPasteLast: () => unawaited(_pastePreviousSelection()),
      captionHistory: List<CaptionHistoryEntry>.from(c.captionHistory),
      onCaptionHistorySelect: (entry) =>
          unawaited(_applyCaptionHistoryEntry(entry)),
      onSaveNext: _mouseSaveNext,
      onFtp: c.ftpModeEnabled ? () => unawaited(_saveAndFtpCurrent()) : null,
      ftpLabel: c.ftpMobileButtonLabel,
      showFtp: c.ftpModeEnabled,
      onEditRosters: _editRosters,
      onEditVerbs: () => unawaited(_editVerbs(c)),
    );
  }

  Widget _buildSearchBlock(
    CaptionV2Controller c, {
    bool singleRow = false,
    bool mobileDock = false,
    bool thumbsOpen = false,
    VoidCallback? onThumbs,
  }) {
    // Dock list: current first, already-captioned frames omitted.
    final burstDockPaths = c.burstDetectionEnabled
        ? c.forwardBurstChainForSaveDock
        : const <String>[];
    return CaptionV2ActionRow(
      // Mouse use of a shortcut-backed button names the shortcut in the
      // title bar (see CaptionV2Controller.noteMouseAction).
      onSavePrevious: _mouseSavePrevious,
      onCopy: _copySelection,
      onPaste: _pasteSelection,
      onPastePrevious: () {
        c.noteMouseAction(ShortcutTip.pasteLast);
        unawaited(_pastePreviousSelection());
      },
      pasteEnabled: true,
      onSaveNext: _mouseSaveNext,
      onTransmit: () {
        c.noteMouseAction(ShortcutTip.ftp);
        unawaited(_saveAndFtpCurrent());
      },
      transmitLabel: c.ftpButtonLabel,
      transmitEnabled: c.savedNotSentCount > 0 || c.currentPath != null,
      showTransmit: c.ftpModeEnabled && !mobileDock,
      hideOrangeActions: false,
      burstPaths: burstDockPaths.length > 1 ? burstDockPaths : const [],
      // Advance/landing uses the dock list (uncaptioned only), not the full
      // coherent chain — so already-captioned frames are never landing targets.
      onSaveToBurst: burstDockPaths.length > 1
          ? (selected, dock) {
              c.noteMouseAction(ShortcutTip.saveToBurst);
              unawaited(_applyCaptionToBurst(selected, chain: dock));
            }
          : null,
      onBurstConfirmChanged: (confirm) {
        _confirmBurstSaveSelected = confirm;
        _burstPopoverOpen = confirm != null;
      },
      onBurstDismissChanged: (dismiss) {
        _dismissBurstPopoverFn = dismiss;
        if (dismiss == null) _burstPopoverOpen = false;
      },
      ftpActive: c.transmitting,
      ftpProgress: c.transmitProgress,
      ftpThumbPath: c.ftpPreviewPath,
      onFtpCancel: c.transmitting ? c.cancelFtp : null,
      ftpStopping: c.ftpStopping,
      ftpInfo: c.ftpModeEnabled
          ? FtpInfoSummary(
              profile: c.ftpProfileName ?? '',
              sent: c.sentCount,
              toSend: c.savedNotSentCount,
              failed: c.ftpUnresolvedFailedPaths.length,
              onTap: () => showFtpHistoryDialog(context, c),
              justSentCount: c.ftpJustSentCount,
              justSentAt: c.ftpJustSentAt,
              justSentPath: c.ftpJustSentPath,
              justSentElapsed: c.ftpJustSentElapsed,
            )
          : null,
      ftpQueued: c.transmitting ? c.queuedCount : 0,
      ftpBatchIndex: c.ftpBatchIndex,
      ftpBatchTotal: c.ftpBatchTotal,
      onFtpHistory:
          c.ftpModeEnabled ? () => showFtpHistoryDialog(context, c) : null,
      onFtpProgress:
          c.transmitting ? () => showFtpActiveDialog(context, c) : null,
      captionHistory: List<CaptionHistoryEntry>.from(c.captionHistory),
      onCaptionHistorySelect: (entry) =>
          unawaited(_applyCaptionHistoryEntry(entry)),
      onRefresh: () {
        c.resetCurrentCaption();
      },
      singleRow: singleRow,
      mobileDock: mobileDock,
      thumbsSelected: thumbsOpen,
      onThumbs: onThumbs,
    );
  }

  Widget _resizableCaption(
    CaptionV2Controller c, {
    bool inningStepperOnly = false,
    bool periodElsewhere = false,
  }) {
    // Desktop Info / Firebar layouts: the Firebar is never in the caption
    // card (Firebar layout has its own palette panel).
    final height = _captionBoxHeight;
    // Grip is an invisible strip overlaid on the box's bottom edge.
    const absorbedGrip = 0.0;
    final grip = _CaptionResizeHandle(
      onDrag: (delta) {
        final measured = _captionMeasureKey.currentContext?.size?.height ??
            ((_captionBoxHeight ?? 160) + absorbedGrip);
        setState(() {
          _captionBoxHeight =
              (measured + delta - absorbedGrip).clamp(120.0, 640.0);
        });
      },
      onReset: () => setState(() => _captionBoxHeight = null),
    );
    return KeyedSubtree(
      key: _captionMeasureKey,
      child: height == null
          ? _buildCaptionStrip(
              c,
              inningStepperOnly: inningStepperOnly,
              resizeGrip: grip,
              hideFirebarFooter: true,
              periodElsewhere: periodElsewhere,
            )
          : SizedBox(
              height: height + absorbedGrip,
              child: _buildCaptionStrip(
                c,
                inningStepperOnly: inningStepperOnly,
                fillHeight: true,
                resizeGrip: grip,
                hideFirebarFooter: true,
                periodElsewhere: periodElsewhere,
              ),
            ),
    );
  }

  Widget _buildCaptionStrip(
    CaptionV2Controller c, {
    bool inningStepperOnly = false,
    bool fillHeight = false,
    Widget? resizeGrip,
    bool compact = false,
    bool captionExpanded = false,
    ValueChanged<bool>? onCaptionExpandedChanged,
    VoidCallback? onClear,
    bool hideFirebarFooter = false,
    bool periodElsewhere = false,
  }) {
    final isBaseball = c.sport.toLowerCase() == 'baseball';
    final hasLiveCaption = c.manualCaptionOverride != null ||
        c.hasCaptionSubject ||
        c.freeformMode ||
        c.showsFileCaption ||
        (c.hasVerbSelection && !c.pinDefersCaptionUntilPlayer) ||
        c.originalCaption.trim().isNotEmpty;
    final captionText = c.displayedCaption;
    final multiWriteCount = c.orderedSelectedImagePaths.length;
    String subjectName = '';
    if (c.selectedPlayers.isNotEmpty) {
      subjectName = [
        for (final row in c.selectedPlayers)
          if (row.player.fullName.trim().isNotEmpty)
            (() {
              final name = row.player.fullName.trim();
              final jersey = (row.player.jerseyNumber ?? '').trim();
              return jersey.isEmpty ? name : '$name #$jersey';
            })(),
      ].join('; ');
    }
    void toggleFreeform() {
      final result = c.freeformMode ? c.turnFreeformOff() : c.turnFreeformOn();
      if (!mounted) return;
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

    TimingCheck? timingCheck;
    final checkPath = c.currentPath;
    if (checkPath != null) {
      final expected = c.timingOrderConflicts()[checkPath];
      final said = c.photoTimingTag(checkPath);
      if (expected != null && said != null) {
        timingCheck = TimingCheck(
          said: said,
          expected: expected,
          saidWords: c.timingTagWords(said),
          expectedWords: c.timingTagWords(expected),
          onFix: inningStepperOnly ? null : () => c.applyTimingTag(expected),
        );
      }
    }

    return CaptionStrip(
      leading: '',
      chips: const [],
      trailing: '',
      periodElsewhere: periodElsewhere,
      timingCheck: timingCheck,
      fillHeight: fillHeight,
      resizeGrip: resizeGrip,
      compact: compact,
      captionExpanded: captionExpanded,
      onCaptionExpandedChanged: onCaptionExpandedChanged,
      onClear: onClear,
      freeformOn: c.freeformMode,
      subjectName: subjectName,
      fileCaptionLabel: c.fileCaptionLabel,
      onRevertFileCaption: c.revertToFileCaption,
      onFreeformToggle: toggleFreeform,
      headerActions: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // AI captioning (API mode, admin): hides itself otherwise.
          if (kAiFeaturesEnabled) _TitleAiCaptionChip(controller: c),
          if (VoicePickChannel.supported && !_desktopInfoLayout) ...[
            VoicePickButton(controller: c, height: 24),
            const SizedBox(width: 8),
          ],
          FreeformPill(
            on: c.freeformMode,
            onTap: toggleFreeform,
            height: 24,
          ),
        ],
      ),
      fullCaption: captionText,
      captionFrame: c.captionFrame(),
      multiWriteCount: multiWriteCount,
      highlightPhrases: c.firebarInsertedHighlights,
      verbHighlightPhrases: c.firebarInsertedVerbHighlights,
      pinnedVerbPhrase: c.pinnedVerbDefinition?.label,
      provenanceSpans: c.captionProvenanceSpans,
      unmatchedTip: c.captionUnmatchedTip,
      captionHint: c.freeformMode && !c.hasFreeformLead
          ? "Type what's happening…"
          : c.showsPlayerTemplateEmpty || hasLiveCaption
              ? 'Caption will appear here as you add players and a verb.'
              : 'No caption embedded in image.',
      onCaptionChanged: (value) => c.setManualCaption(value, notify: false),
      onCaptionEditingComplete: c.commitManualCaptionEdits,
      captionFocusRequest: _captionFocusRequest,
      captionIdentity: c.currentPath,
      captionFromFile: c.showsFileCaption,
      autoCaption: _autoCaptionCheck(c),
      personality: c.personality,
      onPersonalityChanged: c.showPersonalityField ? c.setPersonality : null,
      headline: compact ? null : c.headline,
      onHeadlineChanged: compact || !c.showHeadlineField ? null : c.setHeadline,
      keywords: compact ? null : c.keywords,
      onKeywordsChanged: compact || !c.showKeywordsField ? null : c.setKeywords,
      onEditTap: () => _openCaptionStyleEditor(c),
      firebarActive: c.searchOpen && !hideFirebarFooter && !c.hideFirebar,
      firebarShellKey: _firebarShellKey,
      footer: hideFirebarFooter || c.hideFirebar
          ? null
          : CaptionV2SearchBar(
              controller: c,
              focusNode: _searchFocus,
              textController: _searchText,
              onActivate: () {
                c.noteMouseAction(ShortcutTip.firebar);
                _openSearch();
              },
              onExit: _closeSearch,
              onSave: () => unawaited(_saveAndNext()),
              onTransmit: () => unawaited(_saveTransmitAndNext()),
              embedded: c.searchOpen,
              spotlightKey: _firebarShellKey,
            ),
      inningLabel: c.inningLabel,
      timingUnitLabel: c.timingUnitTitle,
      inning: c.pickedInning,
      regulationCount: c.timingRegulationCount,
      maxInning: c.timingMaxInning,
      segmentPrefix: c.supportsTimingHalves ? 'Q' : null,
      selectedHalf: c.pickedTimingHalf,
      quarterMode: c.timingByQuarter,
      onQuarterModeChanged: inningStepperOnly || !c.supportsTimingHalves
          ? null
          : c.setTimingByQuarter,
      onHalfSelected: inningStepperOnly || !c.supportsTimingHalves
          ? null
          : c.pickTimingHalf,
      extraLabel: c.sport.toLowerCase() == 'soccer'
          ? 'ET'
          : (c.sport.toLowerCase() == 'baseball' ? 'X' : 'OT'),
      onInningSelected: inningStepperOnly ? null : c.pickInning,
      preSelected: c.preGame,
      postSelected: c.postGame,
      onInningDecrement: () => c.bumpInning(-1),
      onInningIncrement: () => c.bumpInning(1),
      inningDisabled: c.preGame || c.postGame,
      onInningActivate: c.activateInning,
      onPreTap: inningStepperOnly ? null : () => c.setPre(!c.preGame),
      onPostTap: inningStepperOnly ? null : () => c.setPost(!c.postGame),
      inningStepperOnly: inningStepperOnly,
      mlbTimestampVisible:
          !inningStepperOnly && isBaseball && c.mlbTimestampAvailable,
      mlbTimestampEnabled: c.mlbTimestampEnabled,
      mlbTimestampLoading: c.mlbTimestampLoading,
      mlbTimestampMatched: c.mlbTimestampMatched,
      onMlbTimestampTap: c.toggleMlbTimestamp,
      showGettyEditorsNotes: c.isGettyWire,
      selectedGettyEditorsNote: c.gettyEditorsNote,
      gettyEditorsNoteCustomText: c.gettyEditorsNoteCustomText,
      onGettyEditorsNoteChanged: c.setGettyEditorsNote,
    );
  }

  Future<void> _openCaptionStyleEditor(CaptionV2Controller c) async {
    final applied = await CaptionLayoutBuilderDialog.show(
      context,
      initialSport: c.sport,
      previewHomeTeam: c.homeTeam.trim().isEmpty ? null : c.homeTeam,
      previewAwayTeam:
          c.singleTeamMode || c.awayTeam.trim().isEmpty ? null : c.awayTeam,
      previewGameInfo: c.currentGameInfoForCaption(),
    );
    if (!mounted) return;
    if (applied != null) {
      c.captionTemplate = applied;
      await c.reloadCaptionStyle();
      return;
    }
    await c.reloadCaptionStyle();
  }
}

/// Switches edit vs caption workspace only when [PhotoEditSession.editing]
/// flips — crop/grade notifies must not rebuild this shell or pan gestures
/// on the crop overlay get cancelled mid-drag.
class _PhotoEditShell extends StatefulWidget {
  const _PhotoEditShell({
    required this.session,
    required this.controller,
    required this.tokens,
    required this.useMobile,
    required this.forceMobile,
    required this.maxWidth,
    required this.buildDesktop,
    required this.buildMobile,
  });

  final PhotoEditSession session;
  final CaptionV2Controller controller;
  final FfTokens tokens;
  final bool useMobile;
  final bool forceMobile;
  final double maxWidth;
  final Widget Function(double width) buildDesktop;
  final Widget Function() buildMobile;

  @override
  State<_PhotoEditShell> createState() => _PhotoEditShellState();
}

class _PhotoEditShellState extends State<_PhotoEditShell> {
  late bool _editing = widget.session.editing;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSession);
  }

  @override
  void didUpdateWidget(covariant _PhotoEditShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_onSession);
      widget.session.addListener(_onSession);
      _editing = widget.session.editing;
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    final next = widget.session.editing;
    if (next == _editing) return;
    setState(() => _editing = next);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.useMobile && _editing) {
      return PhotoEditWorkspace(
        session: widget.session,
        controller: widget.controller,
      );
    }
    if (!widget.useMobile) {
      return widget.buildDesktop(widget.maxWidth);
    }
    final mobile = _editing
        ? MobileEditPhoto(
            controller: widget.controller,
            session: widget.session,
          )
        : widget.buildMobile();
    if (!widget.forceMobile) return mobile;
    return MobilePhoneFrame(
      background: widget.tokens.bg,
      child: mobile,
    );
  }
}

/// Inline (non-modal) prompt when Save is blocked (no action / no Creator).
class _IncompleteCaptionWarning extends StatelessWidget {
  const _IncompleteCaptionWarning({
    required this.tokens,
    required this.message,
    required this.onSaveAnyway,
  });

  final FfTokens tokens;
  final String message;
  final VoidCallback onSaveAnyway;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Material(
        color: FfTokens.dangerBg,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: FfTokens.dangerBorder),
          ),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.warning,
                size: 14,
                color: FfTokens.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.danger,
                  ),
                ),
              ),
              TextButton(
                onPressed: onSaveAnyway,
                style: TextButton.styleFrom(
                  foregroundColor: tokens.text,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Save anyway',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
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

class _BurstSaveDecision {
  const _BurstSaveDecision._({
    required this.currentOnly,
    this.paths = const [],
  });

  factory _BurstSaveDecision.current() =>
      const _BurstSaveDecision._(currentOnly: true);

  factory _BurstSaveDecision.burst(List<String> paths) =>
      _BurstSaveDecision._(currentOnly: false, paths: paths);

  final bool currentOnly;
  final List<String> paths;
}

class _CaptionResizeHandle extends StatelessWidget {
  const _CaptionResizeHandle({
    required this.onDrag,
    required this.onReset,
  });

  final ValueChanged<double> onDrag;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    // Invisible full-width strip along the caption box's bottom edge: the
    // resize cursor appears when hovering the foot, no visible grab bar.
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) => onDrag(details.delta.dy),
        onDoubleTap: onReset,
        child: const SizedBox(height: 6, width: double.infinity),
      ),
    );
  }
}

class _WorkspaceResizeHandle extends StatelessWidget {
  const _WorkspaceResizeHandle({
    required this.onDrag,
    required this.onReset,
  });

  final ValueChanged<double> onDrag;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) =>
      _WorkspaceResizeGrip(onDrag: onDrag, onReset: onReset);
}

/// No visible divider: the gap between the preview and the workspace is the
/// grab area. The resize cursor shows where it is.
class _WorkspaceResizeGrip extends StatefulWidget {
  const _WorkspaceResizeGrip({required this.onDrag, required this.onReset});

  final ValueChanged<double> onDrag;
  final VoidCallback onReset;

  @override
  State<_WorkspaceResizeGrip> createState() => _WorkspaceResizeGripState();
}

class _WorkspaceResizeGripState extends State<_WorkspaceResizeGrip> {
  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) => widget.onDrag(details.delta.dx),
        onDoubleTap: widget.onReset,
        child: const Tooltip(
          message: 'Drag to resize the preview. Double-click to reset.',
          waitDuration: Duration(milliseconds: 400),
          child: SizedBox(width: 8),
        ),
      ),
    );
  }
}

/// Flutter controls drawn into the macOS unified title bar.
/// Title bar ground: lit from the top like the panels, fading into the
/// workspace ground so there is no seam between bar and app.
final BoxDecoration _titleBarWash = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color.lerp(FfTokens.nocturneBg, ffAdapt(Colors.white), 0.045)!
          .withValues(alpha: 0.55),
      FfTokens.nocturneDeep.withValues(alpha: 0),
    ],
  ),
);

class _UnifiedTitleBar extends StatelessWidget {
  const _UnifiedTitleBar({
    required this.controller,
    required this.onResetSession,
    required this.desktopLayoutMode,
    required this.onDesktopLayoutModeChanged,
    required this.defaultLayoutMode,
    required this.onSetDefaultLayoutMode,
    this.onToggleMobileLayout,
  });

  final CaptionV2Controller controller;
  final VoidCallback onResetSession;
  final ValueNotifier<DesktopLayoutMode> desktopLayoutMode;
  final ValueChanged<DesktopLayoutMode> onDesktopLayoutModeChanged;
  final ValueListenable<DesktopLayoutMode?> defaultLayoutMode;
  final ValueChanged<DesktopLayoutMode?> onSetDefaultLayoutMode;
  final VoidCallback? onToggleMobileLayout;

  static const _windowChannel = MethodChannel('window_control');

  Future<void> _startDrag() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _windowChannel.invokeMethod<void>('startWindowDrag');
    } catch (_) {}
  }

  Future<void> _toggleZoom() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _windowChannel.invokeMethod<void>('toggleZoom');
    } catch (_) {}
  }

  Future<void> _confirmNewSession(BuildContext context) async {
    final startNew = await showAppConfirmDialog(
      context: context,
      title: 'New session',
      message: 'Leave this caption session and start a new one?',
      cancelLabel: 'Cancel',
      confirmLabel: 'New session',
    );
    if (startNew == true) onResetSession();
  }

  Future<void> _onAdminClosed(BuildContext context) async {
    final sport = controller.sport;
    if (sport.trim().isNotEmpty && context.mounted) {
      await VerbAdminChoice.offer(context: context, sport: sport);
    }
    await controller.reloadVerbCatalog();
    await controller.reloadCaptionStyle();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final trafficInset = defaultTargetPlatform == TargetPlatform.macOS
        ? kFloTrafficLightInset
        : 12.0;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final topInset = MediaQuery.viewPaddingOf(context).top;
        return Material(
          color: Colors.transparent,
          child: Container(
            height: kFloUnifiedTitleBarHeight + topInset,
            padding: EdgeInsets.only(top: topInset),
            decoration: _titleBarWash,
            child: Row(
              children: [
                SizedBox(width: trafficInset),
                Container(
                  width: 1,
                  height: 18,
                  color: FfTokens.nocturneLn2,
                ),
                const SizedBox(width: 12),
                _TitleMatchup(controller: controller),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onPanStart: (_) => unawaited(_startDrag()),
                          onDoubleTap: () => unawaited(_toggleZoom()),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      // Contextual shortcut / pin tips, with snackbar-style
                      // toasts beside them. Ignores the pointer so the bar
                      // still drags the window (toasts draw above it).
                      Positioned.fill(
                        child: IgnorePointer(
                          child: _TitleTip(controller: controller),
                        ),
                      ),
                    ],
                  ),
                ),
                _TitleTeamColorQuestion(controller: controller),
                _TitlePrescanStatus(controller: controller),
                if (kAiFeaturesEnabled)
                  _TitleAiModePicker(controller: controller),
                if (kClaudeConnectorAvailable)
                  _TitleClaudeConnectorChip(controller: controller),
                _TitleRemoteReadyButton(controller: controller),
                const SizedBox(width: 12),
                _TitleLayoutToggle(
                  mode: desktopLayoutMode,
                  onChanged: onDesktopLayoutModeChanged,
                  defaultMode: defaultLayoutMode,
                  onSetDefault: onSetDefaultLayoutMode,
                ),
                const SizedBox(width: 8),
                _TitleAccountChip(
                  tokens: t,
                  controller: controller,
                  desktopLayoutMode: desktopLayoutMode,
                  onDesktopLayoutModeChanged: onDesktopLayoutModeChanged,
                  onToggleMobileLayout: onToggleMobileLayout,
                  onNewSession: () => unawaited(_confirmNewSession(context)),
                  onOpenSettings: () =>
                      _TopChrome._openPreferences(context, controller),
                  onAdminClosed: () => _onAdminClosed(context),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One-line tip in the title bar's empty middle: shortcut hints after a
/// mouse action, pin explanations after pinning. Fades out after a while.
class _TitleTip extends StatefulWidget {
  const _TitleTip({required this.controller});

  final CaptionV2Controller controller;

  @override
  State<_TitleTip> createState() => _TitleTipState();
}

class _TitleTipState extends State<_TitleTip> {
  static const _visibleFor = Duration(seconds: 9);

  /// After a toast beside it goes away, the tip stays at least this long.
  static const _outlastToastBy = Duration(seconds: 4);

  int _shownId = 0;
  String? _text;
  HeaderTipKind _kind = HeaderTipKind.shortcut;
  bool _visible = false;
  bool _toastShowing = TopToastSlot.showing.value;
  bool _hideAfterToast = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    TopToastSlot.showing.addListener(_onToast);
  }

  void _onToast() {
    final showing = TopToastSlot.showing.value;
    if (showing == _toastShowing) return;
    setState(() => _toastShowing = showing);
    // The tip outlasts the toast: if it was due to fade while the toast was
    // up, give it a few more seconds on its own.
    if (!showing && _visible && _hideAfterToast) {
      _hideAfterToast = false;
      _armHide(_outlastToastBy);
    }
  }

  void _armHide(Duration after) {
    _hide?.cancel();
    _hide = Timer(after, () {
      if (!mounted) return;
      if (_toastShowing) {
        _hideAfterToast = true;
        return;
      }
      setState(() => _visible = false);
    });
  }

  @override
  void didUpdateWidget(covariant _TitleTip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    widget.controller.removeListener(_onController);
    TopToastSlot.showing.removeListener(_onToast);
    final tipShowing = TopToastSlot.tipShowing;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tipShowing.value = false;
    });
    super.dispose();
  }

  void _onController() {
    final c = widget.controller;
    final text = c.headerTip;
    if (c.headerTipId == _shownId) return;
    _shownId = c.headerTipId;
    if (text == null || text.isEmpty) {
      // Tip dismissed (e.g. Esc out of pin mode): fade out now.
      _hide?.cancel();
      if (_visible) setState(() => _visible = false);
      return;
    }
    _hide?.cancel();
    setState(() {
      _text = text;
      _kind = c.headerTipKind;
      _visible = true;
    });
    _hideAfterToast = false;
    _armHide(_visibleFor);
  }

  static const String _hintLabel = 'Shortcut hint:';

  /// Splits `[[⌘K]]` markers into raised keycaps.
  List<InlineSpan> _spans(String text) {
    final style = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.2,
      color: FfTokens.nocturneTx,
      decoration: TextDecoration.none,
    );
    final spans = <InlineSpan>[];
    final re = RegExp(r'\[\[(.+?)\]\]');
    var at = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > at) {
        spans.add(TextSpan(text: text.substring(at, m.start), style: style));
      }
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                ffAdapt(const Color(0xFF323A43)),
                ffAdapt(const Color(0xFF222C39))
              ],
            ),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: FfTokens.nocturneLn2),
            // Raised keycap: a hard 2px "key side" under the cap.
            boxShadow: [
              BoxShadow(
                  color: ffAdapt(const Color(0xFF0B0E10)),
                  offset: Offset(0, 2)),
            ],
          ),
          child: Text(
            m.group(1)!,
            style: style.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ));
      at = m.end;
    }
    if (at < text.length) {
      spans.add(TextSpan(text: text.substring(at), style: style));
    }
    return spans;
  }

  Widget _pill(String text, HeaderTipKind kind) {
    final phone = kind != HeaderTipKind.shortcut;
    final warn = kind == HeaderTipKind.phoneDisconnected;
    final ink = !phone
        ? FfTokens.focus
        : (warn ? FfTokens.sessionWarn : FfTokens.sessionOk);
    var body = text.trim();
    final labelled = body.startsWith(_hintLabel);
    if (labelled) body = body.substring(_hintLabel.length).trim();
    return Container(
      height: 28,
      padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
      decoration: BoxDecoration(
        color: !phone
            ? FfTokens.nocturneAccentSoft
            : (warn
                ? ffAdapt(const Color(0xFF2A2716))
                : ffAdapt(const Color(0xFF17271F))),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: !phone
              ? FfTokens.nocturneAccentEdge
              : (warn
                  ? FfTokens.sessionWarnRing
                  : ffAdapt(const Color(0x4D7FD6A0))),
        ),
        boxShadow: [
          BoxShadow(
            color: ffAdapt(const Color(0x59000000)),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: phone
                  ? ink.withValues(alpha: 0.16)
                  : FfTokens.nocturneAccentDeep,
              shape: BoxShape.circle,
            ),
            child: PhosphorIcon(
              phone
                  ? PhosphorIconsFill.deviceMobile
                  : PhosphorIconsFill.lightning,
              size: 11,
              color: ink,
            ),
          ),
          const SizedBox(width: 7),
          if (labelled) ...[
            Text(
              'SHORTCUT HINT',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
                height: 1,
                color: FfTokens.focus,
                decoration: TextDecoration.none,
              ),
            ),
            Container(
              width: 1,
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: FfTokens.nocturneAccentEdge,
            ),
          ],
          Flexible(
            child: Text.rich(
              TextSpan(children: _spans(body)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
            ),
          ),
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tip = _tip();
    // Tip and toast side by side: tip ends just left of centre, toast starts
    // just right of it. Alone, either one is centred.
    final sideBySide = _visible && _toastShowing;
    if (TopToastSlot.tipShowing.value != _visible) {
      final visible = _visible;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) TopToastSlot.tipShowing.value = visible;
      });
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final half = constraints.maxWidth / 2;
        return Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              left: 0,
              top: 0,
              bottom: 0,
              right: sideBySide ? half - 12 : 0,
              child: Align(
                alignment:
                    sideBySide ? Alignment.centerRight : Alignment.center,
                child: tip,
              ),
            ),
            Positioned(
              left: _visible ? half + 4 : 0,
              right: 0,
              top: 0,
              bottom: 0,
              child: TopToastSlot(
                alignment: _visible ? Alignment.centerLeft : Alignment.center,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tip() {
    final text = _text;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: AnimatedSlide(
          offset: _visible ? Offset.zero : const Offset(0, -0.35),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: text == null ? const SizedBox.shrink() : _pill(text, _kind),
          ),
        ),
      ),
    );
  }
}

class _TopChrome extends StatelessWidget {
  const _TopChrome({
    this.controller,
    this.onResetSession,
    this.onToggleMobileLayout,
    this.title,
    this.sessionChrome = false,
  });

  final CaptionV2Controller? controller;
  final VoidCallback? onResetSession;
  final VoidCallback? onToggleMobileLayout;
  final String? title;
  final bool sessionChrome;

  @override
  Widget build(BuildContext context) {
    return _buildChrome(context);
  }

  Widget _buildChrome(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = controller;
    final headerTitle = title?.trim();
    final trafficInset = defaultTargetPlatform == TargetPlatform.macOS
        ? kFloTrafficLightInset
        : 10.0;

    if (sessionChrome) {
      return _buildSessionChrome(context, headerTitle);
    }

    final topInset = MediaQuery.viewPaddingOf(context).top;
    return Container(
      height: kFloUnifiedTitleBarHeight + topInset,
      padding: EdgeInsets.fromLTRB(trafficInset, topInset, 10, 0),
      decoration: _titleBarWash,
      child: Row(
        children: [
          if (c != null) ...[
            Container(
              width: 1,
              height: 18,
              color: FfTokens.nocturneLn2,
            ),
            const SizedBox(width: 12),
            _TitleMatchup(controller: c),
          ] else if (headerTitle != null && headerTitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                headerTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  color: t.text,
                ),
              ),
            ),
          const Expanded(child: IgnorePointer(child: TopToastSlot())),
          if (c != null) _TitlePrescanStatus(controller: c),
          if (c?.rostersLoading == true) ...[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.accent,
              ),
            ),
            const SizedBox(width: 12),
          ],
          _TitleAccountChip(
            tokens: t,
            controller: c,
            onToggleMobileLayout: onToggleMobileLayout,
            onNewSession: onResetSession == null
                ? null
                : () async {
                    final startNew = await showAppConfirmDialog(
                      context: context,
                      title: 'New session',
                      message:
                          'Leave this caption session and start a new one?',
                      cancelLabel: 'Cancel',
                      confirmLabel: 'New session',
                    );
                    if (startNew == true) onResetSession!();
                  },
            onOpenSettings: () => _openPreferences(context, c),
            onAdminClosed: () async {
              final sport = c?.sport;
              if (sport != null && sport.trim().isNotEmpty && context.mounted) {
                await VerbAdminChoice.offer(
                  context: context,
                  sport: sport,
                );
              }
              await c?.reloadVerbCatalog();
              await c?.reloadCaptionStyle();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSessionChrome(BuildContext context, String? headerTitle) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final trafficInset = defaultTargetPlatform == TargetPlatform.macOS
        ? kFloTrafficLightInset
        : 12.0;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    return Container(
      height: kFloUnifiedTitleBarHeight + topInset,
      padding: EdgeInsets.fromLTRB(trafficInset, topInset, 10, 0),
      decoration: _titleBarWash,
      child: Row(
        children: [
          Expanded(
            child: Text(
              headerTitle ?? 'New session',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1,
                color: FfTokens.sessionTx,
              ),
            ),
          ),
          const _TitleRemoteReadyButton(),
          const SizedBox(width: 12),
          _TitleAccountChip(
            tokens: t,
            controller: null,
            onToggleMobileLayout: onToggleMobileLayout,
            onOpenSettings: () => _openPreferences(context, null),
            onAdminClosed: () async {},
          ),
        ],
      ),
    );
  }

  static Future<void> _openPreferences(
    BuildContext context,
    CaptionV2Controller? controller, {
    bool openAccount = false,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (context) => PreferencesDialog(
        openAccount: openAccount,
        onVerbCatalogChanged: controller == null
            ? null
            : (sport, bundle) {
                if (sport == controller.sport) {
                  controller.showVerbBundle(bundle);
                }
              },
        onVerbCatalogPersisted: controller == null
            ? null
            : (sport) async {
                if (sport == controller.sport) {
                  await controller.commitVerbBundleFromDisk();
                }
              },
      ),
    );
    await controller?.reloadVerbCatalog();
    await controller?.reloadCaptionStyle();
    await controller?.reloadApplicationModes();
  }
}

/// Short team label for Google game queries — e.g. "Predators", "Maple Leafs".
String _teamSearchNickname(String teamName) {
  final parts = teamName.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty) return '';
  if (parts.length == 1) return parts.first;
  const twoWordNicknames = <String>{
    'maple leafs',
    'blue jays',
    'blue jackets',
    'red sox',
    'white sox',
    'red wings',
    'golden knights',
    'trail blazers',
    'timber wolves',
    'blue bombers',
  };
  final lastTwo =
      '${parts[parts.length - 2]} ${parts[parts.length - 1]}'.toLowerCase();
  if (twoWordNicknames.contains(lastTwo)) {
    return '${parts[parts.length - 2]} ${parts[parts.length - 1]}';
  }
  return parts.last;
}

/// Club suffixes that do not identify a team on their own.
const _genericClubTokens = <String>{
  'fc',
  'sc',
  'cf',
  'afc',
  'cfc',
  'city',
  'united',
  'club',
};

/// Google label for one side. Nicknames stay short ("Yankees", "Crew").
/// When the nickname is only a club suffix ("SC", "FC"), keep the full name
/// so the city is in the query ("Nashville SC", "Austin FC").
String _teamSearchLabel(String teamName) {
  final trimmed = teamName.trim();
  if (trimmed.isEmpty) return '';
  final nickname = _teamSearchNickname(trimmed);
  if (_genericClubTokens.contains(nickname.toLowerCase())) return trimmed;
  return nickname;
}

String _gameMatchupLabel(CaptionV2Controller controller) {
  final away = _teamSearchLabel(controller.awayTeam);
  final home = _teamSearchLabel(controller.homeTeam);
  if (away.isNotEmpty && home.isNotEmpty) return '$away @ $home';
  if (home.isNotEmpty) return home;
  if (away.isNotEmpty) return away;
  return '';
}

String _gameGoogleSearchQuery(CaptionV2Controller controller) {
  final matchup = _gameMatchupLabel(controller);
  final date =
      controller.currentGameInfoForCaption().gameDate ?? DateTime.now();
  const months = <String>[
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
  if (matchup.isEmpty) return '';
  final dateBit = '${months[date.month - 1]} ${date.day} ${date.year}';
  return '$matchup $dateBit';
}

Future<void> _openGameGoogleSearch(CaptionV2Controller controller) async {
  final query = _gameGoogleSearchQuery(controller);
  if (query.isEmpty) return;
  final url = Uri.https('www.google.com', '/search', {'q': query}).toString();
  try {
    if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  } catch (_) {
    // Best-effort only.
  }
}

/// Away @ Home matchup. Click the names or the glass to search Google.
class _TitleMatchup extends StatelessWidget {
  const _TitleMatchup({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final away = mlbTeamAbbreviation(controller.awayTeam);
    final home = mlbTeamAbbreviation(controller.homeTeam);
    final awayLabel = away.isNotEmpty ? away : '—';
    final homeLabel = home.isNotEmpty ? home : '—';
    final query = _gameGoogleSearchQuery(controller);
    final enabled = query.isNotEmpty;
    final glassColor = enabled ? FfTokens.nocturneT2 : FfTokens.nocturneT3;

    Widget teamCode(String code) => Text(
          code,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            height: 1,
            color: FfTokens.nocturneTx,
          ),
        );

    final matchup = Tooltip(
      message: enabled
          ? 'Search this game on Google'
          : 'Pick teams to search for game info',
      waitDuration: const Duration(milliseconds: 350),
      child: _TitleHoverChip(
        height: 28,
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
        onTap: enabled
            ? () => unawaited(_openGameGoogleSearch(controller))
            : () {},
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            teamCode(awayLabel),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '@',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  color: FfTokens.nocturneT3,
                ),
              ),
            ),
            teamCode(homeLabel),
            const SizedBox(width: 8),
            PhosphorIcon(
              PhosphorIconsRegular.magnifyingGlass,
              size: 13,
              color: glassColor,
            ),
          ],
        ),
      ),
    );
    return matchup;
  }
}

/// Single desktop title-bar control for the phone remote.
/// "Pre-scan 12/80 ✕" in the title bar — background OCR warming the rest of
/// the folder. Lives up here so it never stacks on the photo's own chips.
/// After loading, text recognition splits the jersey colours it has read into
/// two kits. The title bar asks once which one the home team wears.
class _TitleTeamColorQuestion extends StatelessWidget {
  const _TitleTeamColorQuestion({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final choices = controller.teamColorChoices;
        if (!controller.showTeamColorQuestion || choices == null) {
          return const SizedBox.shrink();
        }
        final team = controller.homeTeam.trim().isEmpty
            ? 'home'
            : controller.homeTeam.trim();
        Widget swatch(int index) => Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Tooltip(
                waitDuration: const Duration(milliseconds: 350),
                message: '$team wears this colour',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => controller.answerTeamColor(index),
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: choices[index],
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: FfTokens.nocturneLn2,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
        return Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Container(
            height: 30,
            padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
            decoration: BoxDecoration(
              color: FfTokens.nocturneAccentSoft,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    'Which jersey is $team?',
                    overflow: TextOverflow.ellipsis,
                    style: t.metaStyle.copyWith(
                      fontSize: 12,
                      color: t.text,
                    ),
                  ),
                ),
                swatch(0),
                swatch(1),
                const SizedBox(width: 2),
                IconButton(
                  onPressed: controller.dismissTeamColorQuestion,
                  tooltip: 'Not now',
                  icon: const Icon(Icons.close_rounded),
                  iconSize: 13,
                  color: t.textSecondary,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TitlePrescanStatus extends StatelessWidget {
  const _TitlePrescanStatus({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.jerseyOcrEnabled ||
            !controller.jerseyOcrPrescanActive) {
          return const SizedBox.shrink();
        }
        final style = t.metaStyle.copyWith(
          fontSize: 11,
          color: t.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        return Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Tooltip(
            waitDuration: const Duration(milliseconds: 350),
            message: 'Text recognition is scanning the rest of the folder in '
                'the background so each frame is ready when you get to it.',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: t.textTertiary,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Pre-scan ${controller.jerseyOcrPrescanDone}/'
                  '${controller.jerseyOcrPrescanTotal}',
                  style: style,
                ),
                const SizedBox(width: 2),
                IconButton(
                  onPressed: controller.stopJerseyOcrPrescan,
                  tooltip: 'Stop pre-scan',
                  icon: const Icon(Icons.close_rounded),
                  iconSize: 13,
                  color: t.textSecondary,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Admin-only picker for which AI helps with captions: the on-device
/// FloFile model (Suggest), the Claude connector, or the API model from
/// Preferences. One at a time. Right-click opens the folder the verb models
/// go in.
class _TitleAiModePicker extends StatelessWidget {
  const _TitleAiModePicker({required this.controller});

  final CaptionV2Controller controller;

  Future<void> _openModelFolder() async {
    final folder = await VerbClassifierChannel.modelFolder();
    if (folder != null) await Process.run('open', [folder]);
  }

  String _label(AiMode mode) =>
      mode == AiMode.api ? controller.aiApiModelLabel : mode.label;

  /// Saves contributors' shared prints next to the models, for
  /// tool/train_verb_prints.swift, and opens the folder.
  Future<void> _downloadPrints() async {
    final models = await VerbClassifierChannel.modelFolder();
    if (models == null) return;
    final folder = p.join(models, 'Training Prints');
    controller.showStatus('Downloading shared training prints…');
    try {
      final summary =
          await TrainingPrintService.instance.downloadPrints(folder);
      controller.showStatus(summary);
      await Process.run('open', [folder]);
    } catch (e) {
      controller.showStatus('Could not download training prints: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, AdminService.previewAsNonAdmin]),
      builder: (context, _) {
        if (!AdminService.isActuallyAdminSync() ||
            AdminService.previewAsNonAdmin.value) {
          return const SizedBox.shrink();
        }
        final mode = c.aiMode;
        final on = mode != AiMode.off;
        final sport = SportVerbCategories.displayLabel(c.sport);
        final noModel = mode == AiMode.flofile && !c.photoVerbModelAvailable;
        final status = switch (mode) {
          AiMode.off => 'No AI is helping with captions.',
          AiMode.flofile => noModel
              ? 'FloFile model: no $sport model yet, so only nearby-frame '
                  'verb suggestions show. Right-click to open the model '
                  'folder.'
              : 'FloFile model: verb suggestions from the on-device '
                  '$sport model.',
          AiMode.connector => c.claudeConnectorRunning
              ? 'Claude Connector: the Claude desktop app can caption in '
                  'FloFile, on your Claude plan.'
              : 'Claude Connector is picked but not running.',
          AiMode.api => '${c.aiApiModelLabel}: FloFile captions photos '
              'itself with your API key (${c.aiApiModel}). Use the AI '
              'caption button to start.',
        };
        final ink = on ? t.accent : t.textSecondary;
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            waitDuration: const Duration(milliseconds: 350),
            message: '$status\n'
                '${c.claudeConnectorRunning && mode != AiMode.connector ? 'The Claude desktop app can connect too.\n' : ''}'
                'Click to change. One at a time. Admin only.',
            child: GestureDetector(
              onSecondaryTap: () => unawaited(_openModelFolder()),
              child: PopupMenuButton<Object>(
                tooltip: '',
                padding: EdgeInsets.zero,
                position: PopupMenuPosition.under,
                onOpened: () => unawaited(c.refreshAiApiModel()),
                onSelected: (m) {
                  if (m is AiMode) {
                    unawaited(c.setAiMode(m));
                  } else if (m == 'download-prints') {
                    unawaited(_downloadPrints());
                  }
                },
                itemBuilder: (context) => [
                  for (final m in const [
                    AiMode.flofile,
                    AiMode.connector,
                    AiMode.api,
                    AiMode.off,
                  ])
                    CheckedPopupMenuItem<Object>(
                      value: m,
                      checked: m == mode,
                      child: Text(_label(m)),
                    ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<Object>(
                    value: 'download-prints',
                    child: Text('Download shared training prints…'),
                  ),
                ],
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.only(left: 8, right: 4),
                  decoration: BoxDecoration(
                    color: FfTokens.flatFill,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: FfTokens.flatEdge),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome_rounded, size: 13, color: ink),
                      const SizedBox(width: 5),
                      Text(
                        on ? _label(mode) : 'AI off',
                        style: t.metaStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      if (noModel) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: t.textTertiary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                      Icon(Icons.arrow_drop_down_rounded, size: 16, color: ink),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// AI captioning on the user's own API key (Preferences → Admin): starts a
/// run from the open photo, shows progress and cost while it works, and
/// stops it. Admin only while it is being tested.
class _TitleAiCaptionChip extends StatelessWidget {
  const _TitleAiCaptionChip({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, AdminService.previewAsNonAdmin]),
      builder: (context, _) {
        final admin = AdminService.isActuallyAdminSync() &&
            !AdminService.previewAsNonAdmin.value;
        if (!admin || c.imagePaths.isEmpty || c.aiMode != AiMode.api) {
          return const SizedBox.shrink();
        }
        final ai = c.aiCaptioner;
        final running = ai.running;
        final ink = running ? t.text : t.textSecondary;
        final label = running
            ? (ai.stopping ? 'Stopping…' : 'Stop AI · ${ai.summary}')
            : 'AI caption';
        final tip = [
          if (running)
            'FloFile AI is captioning. Click to stop after this photo.'
          else
            'Caption the photos that have none, from the open one on, with '
                'FloFile AI.',
          if (!running && ai.error != null) 'Last run stopped: ${ai.error}',
          if (!running && ai.error == null && ai.photos > 0)
            'Last run: ${ai.summary}.',
          if (ai.log.isNotEmpty) ...[
            '',
            ...ai.log.reversed.take(6),
          ],
          'Admin only.',
        ].join('\n');
        final chip = Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: running
                ? Colors.white.withValues(alpha: 0.08)
                : FfTokens.flatFill,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: running
                  ? Colors.white.withValues(alpha: 0.45)
                  : FfTokens.flatEdge,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                running ? Icons.stop_rounded : Icons.bolt_rounded,
                size: 13,
                color: ink,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: t.metaStyle.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ],
          ),
        );
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            waitDuration: const Duration(milliseconds: 350),
            message: tip,
            child: running
                ? InkWell(
                    onTap: c.stopAiCaptioning,
                    borderRadius: BorderRadius.circular(7),
                    child: chip,
                  )
                : PopupMenuButton<int>(
                    tooltip: '',
                    padding: EdgeInsets.zero,
                    position: PopupMenuPosition.under,
                    onSelected: (n) async {
                      await c.startAiCaptioning(
                        maxPhotos: n <= 0 ? null : n,
                        onlyOpenPhoto: n == 1,
                        wholeFolder: n == -1,
                      );
                      if (!context.mounted) return;
                      // Say how the run ended: a run with nothing to do
                      // otherwise looks like the button did nothing.
                      ScaffoldMessenger.maybeOf(context)
                        ?..hideTopSnackBar()
                        ..showTopSnackBar(
                          SnackBar(
                            content: Text(ai.error ?? 'AI: ${ai.summary}'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                    },
                    itemBuilder: (context) {
                      // Counted when the menu opens: photos come and go
                      // while a card ingests.
                      final fromHere = c.uncaptionedCount(from: c.currentIndex);
                      final all = c.uncaptionedCount();
                      return [
                        const PopupMenuItem(
                          value: 1,
                          child: Text('This photo'),
                        ),
                        PopupMenuItem(
                          value: 5,
                          enabled: fromHere > 0,
                          child: const Text('Next 5 uncaptioned (test)'),
                        ),
                        PopupMenuItem(
                          value: 0,
                          enabled: fromHere > 0,
                          child: Text('All uncaptioned from here '
                              '($fromHere)'),
                        ),
                        PopupMenuItem(
                          value: -1,
                          enabled: all > 0,
                          child: Text(all == 0
                              ? 'Whole folder: all captioned'
                              : 'Whole folder: $all uncaptioned of '
                                  '${c.imagePaths.length}'),
                        ),
                      ];
                    },
                    child: chip,
                  ),
          ),
        );
      },
    );
  }
}

/// Connector mode: shows that Claude is driving FloFile (pulses while it
/// works), lets the photographer pause it, and counts the captions Claude
/// wrote that still need checking. Admin only, like the connector.
class _TitleClaudeConnectorChip extends StatefulWidget {
  const _TitleClaudeConnectorChip({required this.controller});

  final CaptionV2Controller controller;

  @override
  State<_TitleClaudeConnectorChip> createState() =>
      _TitleClaudeConnectorChipState();
}

class _TitleClaudeConnectorChipState extends State<_TitleClaudeConnectorChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  static Color _blue(double a) => FfTokens.accentHover.withValues(alpha: a);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, AdminService.previewAsNonAdmin]),
      builder: (context, _) {
        final active = c.claudeConnectorActive && !c.claudeConnectorPaused;
        final paused = c.claudeConnectorPaused;
        final toReview = c.aiCaptionsToReview;
        final show = (active || paused || toReview > 0) &&
            (c.claudeConnectorEnabled || toReview > 0);
        if (active && !_pulse.isAnimating) {
          _pulse.repeat(reverse: true);
        } else if (!active && _pulse.isAnimating) {
          _pulse.stop();
          _pulse.value = 0;
        }
        if (!show) return const SizedBox.shrink();
        // Why Claude left the open photo to the photographer.
        final note = active ? c.claudeNoteForCurrentPhoto : null;
        final label = paused
            ? 'Claude paused'
            : note != null
                ? 'Claude: $note'
                : active
                    ? (c.claudeConnectorWaiting
                        ? 'Claude is following you'
                        : 'Claude is captioning')
                    : 'Written by Claude';
        final tip = [
          if (note != null) 'No caption from Claude here: $note',
          if (active)
            'Claude is working in FloFile through the connector. '
                'Pause stops its next step.',
          if (paused) 'Claude is paused: its next call is refused.',
          if (toReview > 0)
            '$toReview caption${toReview == 1 ? '' : 's'} written by Claude '
                'to check. Click to open the next one.',
        ].join('\n');
        final ink = paused ? t.textSecondary : _blue(1);
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            waitDuration: const Duration(milliseconds: 350),
            message: tip,
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) => DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: _blue(0.18 + 0.32 * _pulse.value),
                            blurRadius: 6 + 8 * _pulse.value,
                          ),
                        ]
                      : const [],
                ),
                child: child,
              ),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.only(left: 8, right: 2),
                  decoration: BoxDecoration(
                    color: paused ? FfTokens.flatFill : _blue(0.16),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: paused ? FfTokens.flatEdge : _blue(0.6),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: toReview > 0 ? c.goToNextAiCaption : null,
                        borderRadius: BorderRadius.circular(5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_awesome_rounded,
                                size: 13, color: ink),
                            const SizedBox(width: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.metaStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                            ),
                            if (toReview > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: _blue(0.35),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '$toReview to check',
                                  style: t.metaStyle.copyWith(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: ffAdapt(Colors.white),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                      if (active || paused)
                        IconButton(
                          tooltip: paused ? 'Resume Claude' : 'Pause Claude',
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                              width: 22, height: 22),
                          iconSize: 13,
                          onPressed: () => c.setClaudeConnectorPaused(!paused),
                          icon: Icon(
                            paused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            color: ink,
                          ),
                        )
                      else
                        const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TitleRemoteReadyButton extends StatefulWidget {
  const _TitleRemoteReadyButton({this.controller});

  /// For "iPhone connected / disconnected" notices in the title bar.
  final CaptionV2Controller? controller;

  @override
  State<_TitleRemoteReadyButton> createState() =>
      _TitleRemoteReadyButtonState();
}

class _TitleRemoteReadyButtonState extends State<_TitleRemoteReadyButton>
    with SingleTickerProviderStateMixin {
  bool _busy = false;
  bool _hover = false;
  AnimationController? _pulse;

  /// Pulse only briefly after launch; then "waiting" goes quiet (the phone
  /// is often on the desk with the app closed).
  static const _pulseWindow = Duration(seconds: 10);
  bool _pulseWindowOpen = true;
  Timer? _pulseWindowTimer;

  /// Last connection state, to spot connect / drop transitions.
  bool _wasConnected = false;
  String? _lastPhoneLabel;

  /// Set when a connected phone drops; amber until reconnect or a click.
  bool _dropped = false;

  static Color get _accentBright => ffAdapt(const Color(0xFF5A8EAB));
  static Color get _connectedIcon => ffAdapt(const Color(0xFFCFE7F3));
  static Color get _waitingText => ffAdapt(const Color(0xFF8EC8E6));
  static Color get _offDot => ffAdapt(const Color(0xFF5A636B));
  static Color get _spinnerTrack => ffAdapt(const Color(0xFF3A434B));
  static Color get _connectedTop => ffAdapt(const Color(0xFF1B2A33));
  static Color get _connectedBottom => ffAdapt(const Color(0xFF152027));

  AnimationController get _pulseController {
    return _pulse ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void initState() {
    super.initState();
    BluetoothRemoteHost.instance.addListener(_onHost);
    _wasConnected = BluetoothRemoteHost.instance.isConnected;
    _pulseWindowTimer = Timer(_pulseWindow, () {
      if (mounted) setState(() => _pulseWindowOpen = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_ensureLookingForPhone());
    });
  }

  @override
  void dispose() {
    _pulse?.dispose();
    _pulseWindowTimer?.cancel();
    BluetoothRemoteHost.instance.removeListener(_onHost);
    super.dispose();
  }

  void _onHost() {
    if (!mounted) return;
    final host = BluetoothRemoteHost.instance;
    final connected = host.isConnected;
    if (connected) _lastPhoneLabel = host.connectedDeviceDisplayLabel;
    if (connected != _wasConnected) {
      final name = _lastPhoneLabel ?? 'Phone';
      if (connected) {
        _dropped = false;
        widget.controller?.showHeaderNotice(
          '$name connected',
          HeaderTipKind.phoneConnected,
        );
      } else {
        _dropped = true;
        widget.controller?.showHeaderNotice(
          '$name disconnected',
          HeaderTipKind.phoneDisconnected,
        );
      }
      _wasConnected = connected;
    }
    setState(() {});
  }

  void _syncPulse(bool waiting) {
    final pulse = _pulseController;
    if (waiting) {
      if (!pulse.isAnimating) {
        pulse.repeat(reverse: true);
      }
    } else if (pulse.isAnimating || pulse.value != 1.0) {
      pulse
        ..stop()
        ..value = 1.0;
    }
  }

  /// Turns remote on and starts advertising so the phone can find this Mac.
  Future<void> _ensureLookingForPhone() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.saveBluetoothRemoteHostEnabled(true);
      final host = BluetoothRemoteHost.instance;
      await host.ensurePinLoaded();
      // Stay listening if already up — don't bounce an active / ready host.
      if (host.isConnected || host.isListening) return;
      await host.startListening();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return const SizedBox.shrink();
    }
    final host = BluetoothRemoteHost.instance;
    final connected = host.isConnected;
    final ready = host.isListening || connected;
    final waiting = ready && !connected && !_busy;
    final dropped = _dropped && !connected && !_busy;
    // Loud (pulsing, blue) only right after launch; then quiet.
    final quiet = waiting && !dropped && !_pulseWindowOpen;
    final phoneLabel = host.connectedDeviceDisplayLabel;
    final tooltip = connected
        ? '$phoneLabel is connected'
        : dropped
            ? '${_lastPhoneLabel ?? 'Your phone'} disconnected — open '
                'FloFile on it to reconnect'
            : ready
                ? 'Open FloFile on your phone to connect'
                : 'Tap to start remote mode';

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPulse(waiting && !quiet && !dropped);
    });

    final Color iconColor;
    final Color dotColor;
    final Color stateColor;
    final FontWeight stateWeight;
    final String stateText;
    if (_busy) {
      iconColor = FfTokens.nocturneT2;
      dotColor = _offDot;
      stateColor = FfTokens.nocturneT3;
      stateWeight = FontWeight.w600;
      stateText = 'Starting…';
    } else if (connected) {
      iconColor = _connectedIcon;
      dotColor = FfTokens.sessionOk;
      stateColor = FfTokens.nocturneTx;
      stateWeight = FontWeight.w600;
      stateText = phoneLabel;
    } else if (dropped) {
      iconColor = FfTokens.sessionWarn;
      dotColor = FfTokens.sessionWarn;
      stateColor = FfTokens.sessionWarn;
      stateWeight = FontWeight.w600;
      stateText = 'Phone disconnected';
    } else if (quiet) {
      iconColor = FfTokens.nocturneT2;
      dotColor = FfTokens.nocturneT3;
      stateColor = FfTokens.nocturneT3;
      stateWeight = FontWeight.w500;
      stateText = '';
    } else if (waiting) {
      iconColor = _accentBright;
      dotColor = _accentBright;
      stateColor = _waitingText;
      stateWeight = FontWeight.w600;
      stateText = 'Waiting for phone';
    } else {
      iconColor = FfTokens.nocturneT2;
      dotColor = _offDot;
      stateColor = FfTokens.nocturneT2;
      stateWeight = FontWeight.w600;
      stateText = 'Off';
    }

    final pillFill = connected
        ? null
        : dropped
            ? (_hover
                ? ffAdapt(const Color(0xFF332F1A))
                : ffAdapt(const Color(0xFF2A2716)))
            : (_hover ? FfTokens.flatHover : FfTokens.flatFill);
    final borderColor = connected
        ? FfTokens.nocturneAccentEdge
        : (dropped ? FfTokens.sessionWarnRing : FfTokens.flatEdge);
    // The status dot's ring is opaque, so it takes the bar colour under the
    // translucent wash rather than the wash itself.
    final pillRingColor = connected
        ? _connectedBottom
        : (dropped ? pillFill! : FfTokens.nocturneBg);

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              // Click acknowledges a drop (back to the quiet state).
              if (_dropped) setState(() => _dropped = false);
              if (!_busy) unawaited(_ensureLookingForPhone());
            },
            borderRadius: BorderRadius.circular(14),
            hoverColor: Colors.transparent,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: 28,
              padding: const EdgeInsets.fromLTRB(9, 0, 11, 0),
              decoration: BoxDecoration(
                color: pillFill,
                gradient: connected
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [_connectedTop, _connectedBottom],
                      )
                    : null,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: _busy
                        ? Center(
                            child: SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: _accentBright,
                                backgroundColor: _spinnerTrack,
                              ),
                            ),
                          )
                        : Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Center(
                                child: Icon(
                                  PhosphorIconsRegular.deviceMobile,
                                  size: 15,
                                  color: iconColor,
                                ),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -1,
                                child: AnimatedBuilder(
                                  animation: _pulseController,
                                  builder: (context, child) {
                                    final opacity = waiting
                                        ? (1.0 -
                                            (0.45 *
                                                Curves.easeInOut.transform(
                                                  _pulseController.value,
                                                )))
                                        : 1.0;
                                    return Opacity(
                                      opacity: opacity,
                                      child: child,
                                    );
                                  },
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: pillRingColor,
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Remote',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      color: FfTokens.nocturneT2,
                    ),
                  ),
                  if (stateText.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 1,
                      height: 12,
                      child: ColoredBox(color: FfTokens.nocturneLn),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (stateText.isNotEmpty)
                    Text(
                      stateText,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12,
                        fontWeight: stateWeight,
                        height: 1,
                        color: stateColor,
                      ),
                    ),
                  if (!_busy && !connected && !waiting) ...[
                    const SizedBox(width: 2),
                    Text(
                      'Turn on',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: _waitingText,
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

/// Icon + label on the left, an inline control (segmented switch) on the
/// right — same rhythm as the menu's tappable rows.
class _AccountMenuControlRow extends StatelessWidget {
  const _AccountMenuControlRow({
    required this.icon,
    required this.label,
    required this.control,
  });

  final IconData icon;
  final String label;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
      child: Row(
        children: [
          Icon(icon, size: 16, color: FfTokens.nocturneT2),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: FfTokens.nocturneTx,
              ),
            ),
          ),
          control,
        ],
      ),
    );
  }
}

class _AccountMenuKeycap extends StatelessWidget {
  const _AccountMenuKeycap(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: ffAdapt(Colors.white).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1.1,
          color: FfTokens.nocturneT3,
        ),
      ),
    );
  }
}

/// Shared width for the account menu's stacked segmented switches
/// (Preview, Window) so their edges and segments line up.
const double _kAccountMenuSegWidth = 176;

class _AccountMenuSegSwitch extends StatelessWidget {
  const _AccountMenuSegSwitch({
    required this.segments,
    this.denseWell = false,
    this.width,
  });

  final List<_AccountMenuSeg> segments;
  final bool denseWell;

  /// Fixed overall width; segments then split it evenly so stacked
  /// switches line up edge to edge.
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: denseWell
            ? ffAdapt(const Color(0xFF0F1316))
            : ffAdapt(const Color(0xFF13171B)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FfTokens.nocturneLn),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            if (width != null)
              Expanded(child: _AccountMenuSegChip(segment: segments[i]))
            else
              _AccountMenuSegChip(segment: segments[i]),
          ],
        ],
      ),
    );
  }
}

class _AccountMenuSeg {
  const _AccountMenuSeg({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
}

class _AccountMenuSegChip extends StatefulWidget {
  const _AccountMenuSegChip({required this.segment});

  final _AccountMenuSeg segment;

  @override
  State<_AccountMenuSegChip> createState() => _AccountMenuSegChipState();
}

class _AccountMenuSegChipState extends State<_AccountMenuSegChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final seg = widget.segment;
    final on = seg.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: seg.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 24,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: on
                ? FfTokens.nocturneAccentSoft
                : (_hover ? FfTokens.nocturneHv : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
            border: on
                ? Border.all(color: FfTokens.nocturneAccentEdge)
                : Border.all(color: Colors.transparent),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (seg.icon != null) ...[
                Icon(
                  seg.icon,
                  size: 12,
                  color: on ? FfTokens.nocturneTx : FfTokens.nocturneT2,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                seg.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  color: on ? FfTokens.nocturneTx : FfTokens.nocturneT2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TitleHoverChip extends StatefulWidget {
  const _TitleHoverChip({
    required this.child,
    required this.onTap,
    this.height = 24,
    this.padding = const EdgeInsets.symmetric(horizontal: 8),
  });

  final Widget child;
  final VoidCallback onTap;
  final double height;
  final EdgeInsetsGeometry padding;

  @override
  State<_TitleHoverChip> createState() => _TitleHoverChipState();
}

class _TitleHoverChipState extends State<_TitleHoverChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(6),
          hoverColor: Colors.transparent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: widget.height,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: _hover ? FfTokens.flatHover : FfTokens.flatFill,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: FfTokens.flatEdge),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Horizontal slide for desktop mode switches. The controller value is
/// the workspace's offset in widths (0 = in place, ±1 = fully off-screen).
///
/// What moves is a snapshot, not the live workspace: the frosted panels
/// re-blur the ground every frame they move, which stutters. The live
/// workspace is hidden (not painted, state kept) while a picture of it
/// slides, and comes back the moment the picture lands.
class _LayoutSlide extends StatefulWidget {
  const _LayoutSlide({super.key, required this.child});

  final Widget child;

  @override
  State<_LayoutSlide> createState() => _LayoutSlideState();
}

class _LayoutSlideState extends State<_LayoutSlide>
    with SingleTickerProviderStateMixin {
  // Out: gentle acceleration so it visibly starts moving on the click.
  // In: longer, with a soft settle, so the new layout glides to rest.
  static const _out = Duration(milliseconds: 300);
  static const _in = Duration(milliseconds: 520);

  late final AnimationController _c = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 1,
    value: 0,
  );

  final GlobalKey _boundary = GlobalKey();

  /// Picture currently sliding in place of the live workspace.
  ui.Image? _picture;

  Future<void> _to(double target, Duration d, Curve curve) async {
    if (!mounted) return;
    final dist = (target - _c.value).abs();
    if (dist == 0) return;
    await _c
        .animateTo(target, duration: d * dist, curve: curve)
        .orCancel
        .catchError((_) {});
  }

  /// Picture of the live workspace as last painted, or null.
  ui.Image? _capture() {
    final ro = _boundary.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary || !ro.hasSize) return null;
    try {
      return ro.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
    } catch (_) {
      return null;
    }
  }

  void _showPicture(ui.Image? image) {
    final old = _picture;
    setState(() => _picture = image);
    if (old != null && old != image) {
      // Drop it after the frame that stops drawing it.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  /// Slide off toward [dir] (+1 = content leaves to the left).
  Future<void> slideOut(double dir) {
    _showPicture(_capture());
    return _to(-dir, _out, Curves.easeInQuad);
  }

  /// Jump to the far side and show the live workspace there (off-screen),
  /// so the new layout's heavy first frame paints out of sight.
  void parkOpposite(double dir) {
    _c.stop();
    _c.value = dir;
    _showPicture(null);
  }

  /// Picture the freshly built layout and slide that in, then hand back
  /// to the live workspace.
  Future<void> slideIn() async {
    _showPicture(_capture());
    await _to(0, _in, Curves.easeOutQuart);
    if (mounted) _showPicture(null);
  }

  @override
  void dispose() {
    _c.dispose();
    _picture?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    final live = RepaintBoundary(key: _boundary, child: widget.child);
    return AnimatedBuilder(
      animation: _c,
      child: live,
      builder: (context, live) {
        final v = _c.value;
        final moving = v != 0 || picture != null;
        // Spinner in the gap, only while the workspace is (almost) gone —
        // a fast switch never shows it.
        final spin = ((v.abs() - 0.85) / 0.15).clamp(0.0, 1.0);
        // Same tree shape at rest and mid-slide, so the workspace's state
        // is never torn down by the transition itself.
        return Stack(
          fit: StackFit.expand,
          children: [
            spin == 0
                ? const SizedBox.shrink()
                : Center(
                    child: Opacity(
                      opacity: spin,
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: FfTokens.nocturneTx,
                          backgroundColor: ffAdapt(const Color(0x1FE8EEF4)),
                        ),
                      ),
                    ),
                  ),
            ClipRect(
              clipBehavior: moving ? Clip.hardEdge : Clip.none,
              child: AbsorbPointer(
                absorbing: moving,
                child: FractionalTranslation(
                  translation: Offset(v, 0),
                  // Hidden while its picture stands in: not painted at all.
                  child: Opacity(
                    opacity: picture == null ? 1 : 0,
                    child: live,
                  ),
                ),
              ),
            ),
            picture == null
                ? const SizedBox.shrink()
                : IgnorePointer(
                    child: ClipRect(
                      child: FractionalTranslation(
                        translation: Offset(v, 0),
                        child: RawImage(
                          image: picture,
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.low,
                        ),
                      ),
                    ),
                  ),
          ],
        );
      },
    );
  }
}

/// Title-bar view switch beside the gear: Info / Visual / Firebar.
/// A frosted track with a lit pill that glides to the active view.
/// Right-click a mode to make it the one the app opens in.
class _TitleLayoutToggle extends StatefulWidget {
  const _TitleLayoutToggle({
    required this.mode,
    required this.onChanged,
    required this.defaultMode,
    required this.onSetDefault,
  });

  final ValueListenable<DesktopLayoutMode> mode;
  final ValueChanged<DesktopLayoutMode> onChanged;
  final ValueListenable<DesktopLayoutMode?> defaultMode;
  final ValueChanged<DesktopLayoutMode?> onSetDefault;

  @override
  State<_TitleLayoutToggle> createState() => _TitleLayoutToggleState();
}

class _TitleLayoutToggleState extends State<_TitleLayoutToggle> {
  static const _h = 28.0;
  static const _pad = 2.0;
  static const _segPadX = 10.0;
  static const _iconSize = 14.0;
  static const _iconGap = 6.0;

  static final _items =
      <(DesktopLayoutMode, IconData, IconData, String, String)>[
    (
      DesktopLayoutMode.captioning,
      PhosphorIconsRegular.squaresFour,
      PhosphorIconsFill.squaresFour,
      'Info',
      'Roster & caption details',
    ),
    (
      DesktopLayoutMode.bigPicture,
      PhosphorIconsRegular.image,
      PhosphorIconsFill.image,
      'Visual',
      'Big picture',
    ),
    // The Firebar and Voice Bar layouts are still in the app (their code
    // and DesktopLayoutMode values stay) but are no longer offered: the
    // Superbar is both in one.
    (
      DesktopLayoutMode.superbar,
      PhosphorIconsRegular.fire,
      PhosphorIconsFill.fire,
      'Firebar',
      'Firebar — type or talk  ⌘K',
    ),
  ];

  int? _hover;

  /// Picked but not yet applied (the layout is still fading out).
  DesktopLayoutMode? _pending;

  void _pick(DesktopLayoutMode value) {
    setState(() => _pending = value);
    widget.onChanged(value);
  }

  TextStyle _labelStyle(bool selected) => TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        height: 1,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        letterSpacing: 0.15,
      );

  /// Widths sized to the semibold label so the pill never jumps when a
  /// segment's weight changes.
  List<double> _widths(BuildContext context) => [
        for (final item in _items)
          (TextPainter(
                text: TextSpan(text: item.$4, style: _labelStyle(true)),
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout())
                  .width
                  .ceilToDouble() +
              _segPadX * 2 +
              _iconSize +
              _iconGap,
      ];

  Future<void> _showMenu(int i, Offset globalPosition) async {
    final value = _items[i].$1;
    final label = _items[i].$4;
    final isDefault = widget.defaultMode.value == value;
    final picked = await showFfMenu<String>(
      context: context,
      anchorGlobal: Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
      width: 230,
      scrollable: false,
      choices: [
        FfMenuChoice<String>(
          value: 'default',
          enabled: !isDefault,
          child: Row(
            children: [
              PhosphorIcon(
                isDefault
                    ? PhosphorIconsFill.pushPin
                    : PhosphorIconsRegular.pushPin,
                color: isDefault ? FfTokens.gold : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isDefault ? '$label is the Default' : 'Use $label as Default',
                ),
              ),
            ],
          ),
        ),
        if (widget.defaultMode.value != null) ...[
          const FfMenuChoice<String>.divider(),
          const FfMenuChoice<String>(
            value: 'clear',
            child: Row(
              children: [
                PhosphorIcon(PhosphorIconsRegular.arrowCounterClockwise),
                SizedBox(width: 10),
                Text('Open in Last-Used Mode'),
              ],
            ),
          ),
        ],
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked.value) {
      case 'default':
        widget.onSetDefault(value);
      case 'clear':
        widget.onSetDefault(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final widths = _widths(context);
    return ValueListenableBuilder<DesktopLayoutMode?>(
      valueListenable: widget.defaultMode,
      builder: (context, defaultMode, _) =>
          ValueListenableBuilder<DesktopLayoutMode>(
        valueListenable: widget.mode,
        builder: (context, applied, _) {
          if (_pending == applied) _pending = null;
          final mode = _pending ?? applied;
          final index = _items
              .indexWhere((e) => e.$1 == mode)
              .clamp(0, _items.length - 1);
          return _track(index, widths, defaultMode);
        },
      ),
    );
  }

  Widget _track(int index, List<double> widths, DesktopLayoutMode? def) {
    var left = 0.0;
    for (var i = 0; i < index; i++) {
      left += widths[i];
    }
    final total = widths.fold<double>(0, (a, b) => a + b);
    return Container(
      height: _h,
      padding: const EdgeInsets.all(_pad),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: FfTokens.flatFill,
        border: Border.all(color: FfTokens.flatEdge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 6),
            child: Text(
              'Mode:',
              maxLines: 1,
              style: _labelStyle(false).copyWith(color: FfTokens.nocturneT2),
            ),
          ),
          SizedBox(
            width: total,
            child: Stack(
              children: [
                // Gliding lit pill under the active view.
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: left,
                  top: 0,
                  bottom: 0,
                  width: widths[index],
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      color: FfTokens.flatHover,
                      border: Border.all(color: FfTokens.flatEdge),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < _items.length; i++)
                      _segment(
                        i,
                        width: widths[i],
                        selected: i == index,
                        isDefault: _items[i].$1 == def,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _segment(
    int i, {
    required double width,
    required bool selected,
    required bool isDefault,
  }) {
    final (value, icon, iconOn, label, tip) = _items[i];
    final hovered = _hover == i && !selected;
    final color = selected
        ? FfTokens.nocturneTx
        : hovered
            ? FfTokens.nocturneTx.withValues(alpha: 0.85)
            : FfTokens.nocturneT2;
    return Tooltip(
      message: isDefault
          ? '$tip · Default\nRight-click for options'
          : '$tip\nRight-click to use as default',
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = i),
        onExit: (_) => setState(() => _hover = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: selected ? null : () => _pick(value),
          onSecondaryTapUp: (d) => unawaited(_showMenu(i, d.globalPosition)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: width,
            decoration: BoxDecoration(
              color: hovered ? FfTokens.nocturneHairline : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            selected ? iconOn : icon,
                            size: _iconSize,
                            color: color,
                          ),
                          // Firebar (the Superbar layout): a little mic on
                          // the flame, since it listens as well as types.
                          if (_items[i].$1 == DesktopLayoutMode.superbar)
                            Positioned(
                              right: -4,
                              bottom: -3,
                              child: FireMicBadge(color: color),
                            ),
                        ],
                      ),
                      const SizedBox(width: _iconGap),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 140),
                        style: _labelStyle(selected).copyWith(color: color),
                        child: Text(label, maxLines: 1),
                      ),
                    ],
                  ),
                ),
                // Default marker: a small gold jewel in the corner.
                Positioned(
                  top: 3,
                  right: 4,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: isDefault ? 1 : 0,
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: FfTokens.gold,
                        boxShadow: [
                          BoxShadow(
                            color: FfTokens.gold.withValues(alpha: 0.55),
                            blurRadius: 4,
                          ),
                        ],
                      ),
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
}

/// Avatar + gear pill — opens account / settings menu.
class _TitleAccountChip extends StatefulWidget {
  const _TitleAccountChip({
    required this.tokens,
    required this.onOpenSettings,
    required this.onAdminClosed,
    this.controller,
    this.desktopLayoutMode,
    this.onDesktopLayoutModeChanged,
    this.onToggleMobileLayout,
    this.onNewSession,
  });

  final FfTokens tokens;
  final CaptionV2Controller? controller;
  final VoidCallback onOpenSettings;
  final Future<void> Function() onAdminClosed;
  final ValueListenable<DesktopLayoutMode>? desktopLayoutMode;
  final ValueChanged<DesktopLayoutMode>? onDesktopLayoutModeChanged;
  final VoidCallback? onToggleMobileLayout;
  final VoidCallback? onNewSession;

  @override
  State<_TitleAccountChip> createState() => _TitleAccountChipState();
}

class _TitleAccountChipState extends State<_TitleAccountChip> {
  final MenuController _menu = MenuController();
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    widget.desktopLayoutMode?.addListener(_onMenuStateChanged);
    AdminService.previewAsNonAdmin.addListener(_onMenuStateChanged);
    captionV2ForceMobilePreview.addListener(_onMenuStateChanged);
  }

  @override
  void didUpdateWidget(covariant _TitleAccountChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.desktopLayoutMode != widget.desktopLayoutMode) {
      oldWidget.desktopLayoutMode?.removeListener(_onMenuStateChanged);
      widget.desktopLayoutMode?.addListener(_onMenuStateChanged);
    }
  }

  @override
  void dispose() {
    widget.desktopLayoutMode?.removeListener(_onMenuStateChanged);
    AdminService.previewAsNonAdmin.removeListener(_onMenuStateChanged);
    captionV2ForceMobilePreview.removeListener(_onMenuStateChanged);
    super.dispose();
  }

  void _onMenuStateChanged() {
    if (mounted) setState(() {});
  }

  String _initials(User? user) => accountInitials(
        displayName: user?.displayName,
        email: user?.email,
      );

  String _displayName(User? user) {
    final name = user?.displayName?.trim() ?? '';
    if (name.isNotEmpty) {
      final parts =
          name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 2) {
        return '${parts.first} ${parts.last[0]}.';
      }
      return name;
    }
    final email = user?.email?.trim() ?? '';
    if (email.contains('@')) return email.split('@').first;
    return email.isNotEmpty ? email : 'Account';
  }

  Future<void> _switchAccount() async {
    try {
      await AuthService.instance.signOut();
      await AuthService.instance.signInWithGoogle();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final signedIn = AuthService.instance.isSignedIn && user != null;
    final open = _menu.isOpen;
    final active = _hover || open;
    final ftpMode = widget.controller?.ftpModeEnabled ?? false;
    final mod = Platform.isMacOS ? '⌘' : 'Ctrl';
    final actuallyAdmin = AdminService.isActuallyAdminSync();
    final mobileOn = captionV2ForceMobilePreview.value;
    final sizeLabel = _windowSizeLabel(MediaQuery.sizeOf(context));

    Widget avatar({double size = 22, double fontSize = 9.5}) {
      return SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: FfTokens.nocturneAccentDeep,
                shape: BoxShape.circle,
                border: Border.all(color: FfTokens.nocturneAccentEdge),
              ),
              child: Text(
                signedIn ? _initials(user) : '?',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  height: 1,
                  color: ffAdapt(const Color(0xFFCFE7F3)),
                ),
              ),
            ),
            if (signedIn)
              Positioned(
                right: -1,
                bottom: -1,
                child: AdminBadgeButton(
                  onClosed: widget.onAdminClosed,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: FfTokens.accentHover,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: FfTokens.nocturneBg,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    Widget menuItem({
      required String label,
      IconData? icon,
      String? shortcut,
      Color? color,
      Color? iconColor,
      bool closeOnActivate = true,
      Widget? trailing,
      Widget? leading,
      FontWeight fontWeight = FontWeight.w500,
      double height = 32,
      double fontSize = 13,
      required VoidCallback onTap,
    }) {
      final fg = color ?? FfTokens.nocturneTx;
      final ic = iconColor ?? (color ?? FfTokens.nocturneT2);
      return MenuItemButton(
        onPressed: onTap,
        closeOnActivate: closeOnActivate,
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(0, height)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 10),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          // MenuItemButton grabs focus on hover; a constant overlay would
          // keep the last-hovered row lit after the pointer leaves it.
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.pressed)
                ? ffAdapt(Colors.white).withValues(alpha: 0.07)
                : Colors.transparent,
          ),
        ),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              if (leading != null || icon != null) ...[
                leading ?? Icon(icon, size: 16, color: ic),
                // Leading tiles are 22px wide (16px slot + 6px of the gap).
                SizedBox(width: leading != null ? 4 : 10),
              ],
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: fontSize,
                    fontWeight: fontWeight,
                    color: fg,
                  ),
                ),
              ),
              if (shortcut != null) _AccountMenuKeycap(shortcut),
              if (trailing != null) trailing,
            ],
          ),
        ),
      );
    }

    return MenuAnchor(
      controller: _menu,
      // Right edge lines up with the gear (28px), so the menu reaches to the
      // window edge instead of hanging to the left of it.
      alignmentOffset: const Offset(28 - 360 - 2, 6),
      consumeOutsideTap: true,
      // Frosted glass: the menu is clear; [_AccountMenuGlass] blurs the app
      // behind it and tints it.
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(22),
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(360, 0)),
        maximumSize: WidgetStatePropertyAll(Size(360, double.infinity)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
          ),
        ),
        shadowColor: WidgetStatePropertyAll(FfTokens.sessionMenuShadow),
      ),
      builder: (context, controller, child) {
        return Tooltip(
          message: 'Account & settings',
          waitDuration: const Duration(milliseconds: 350),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                  setState(() {});
                },
                borderRadius: BorderRadius.circular(8),
                hoverColor: Colors.transparent,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? FfTokens.flatHover : FfTokens.flatFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: FfTokens.flatEdge),
                  ),
                  child: Icon(
                    PhosphorIconsRegular.gearSix,
                    size: 16,
                    color: active ? FfTokens.nocturneTx : FfTokens.nocturneT2,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      menuChildren: [
        _AccountMenuGlass(
          children: [
            if (signedIn)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                child: Row(
                  children: [
                    avatar(size: 34, fontSize: 11.5),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _displayName(user),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: FfTokens.nocturneTx,
                            ),
                          ),
                          Text(
                            user.email?.trim() ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: FfTokens.nocturneT2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
                      decoration: BoxDecoration(
                        color: FfTokens.sessionOk.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 6,
                            height: 6,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: FfTokens.sessionOk,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Synced',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              height: 1,
                              color: FfTokens.sessionOk,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const _AccountMenuGroupLabel('App'),
            menuItem(
              label: 'Settings…',
              icon: PhosphorIconsRegular.gearSix,
              shortcut: '$mod,',
              onTap: widget.onOpenSettings,
            ),
            menuItem(
              label: 'Keyboard shortcuts',
              icon: PhosphorIconsRegular.keyboard,
              shortcut: '?',
              onTap: () => unawaited(
                showCaptionV2ShortcutsDialog(context, ftpMode: ftpMode),
              ),
            ),
            menuItem(
              label: 'Report a problem…',
              icon: PhosphorIconsRegular.bug,
              onTap: () => unawaited(
                showBugReportDialog(context, screen: 'caption_v2'),
              ),
            ),
            if (actuallyAdmin) ...[
              // Only admins see this section; regular users get the short list.
              const _AccountMenuGroupLabel('Admin'),
              menuItem(
                label: 'Admin tools…',
                icon: PhosphorIconsRegular.wrench,
                onTap: () => unawaited(
                  AdminScreen.open(context, onClosed: widget.onAdminClosed),
                ),
              ),
              // Temporary face ID test — admins only, Mac only.
              if (faceIdTestAvailable && widget.controller != null)
                menuItem(
                  label: 'Face ID test…',
                  icon: PhosphorIconsRegular.smiley,
                  onTap: () => unawaited(
                    showAdminFaceIdDialog(context, widget.controller!),
                  ),
                ),
              // Testing: reset the whole set to uncaptioned.
              if (widget.controller != null &&
                  widget.controller!.imagePaths.isNotEmpty)
                menuItem(
                  label: 'Wipe all captions in this set…',
                  icon: PhosphorIconsRegular.eraser,
                  onTap: () => unawaited(
                    _confirmAdminWipe(context, widget.controller!),
                  ),
                ),
              // Developer detection test — debug builds only.
              if (kDebugMode && detectionTestAvailable) ...[
                menuItem(
                  label: 'Run detection test…',
                  icon: PhosphorIconsRegular.target,
                  onTap: () => unawaited(showDetectionTestDialog(context)),
                ),
                if (widget.controller != null)
                  menuItem(
                    label: 'Export roster for testing',
                    icon: PhosphorIconsRegular.export,
                    onTap: () => unawaited(
                      exportRosterForTesting(context, widget.controller!),
                    ),
                  ),
              ],
              _AccountMenuControlRow(
                icon: PhosphorIconsRegular.deviceMobile,
                label: 'Preview',
                control: _AccountMenuSegSwitch(
                  denseWell: true,
                  width: _kAccountMenuSegWidth,
                  segments: [
                    _AccountMenuSeg(
                      label: 'Desktop',
                      selected: !mobileOn,
                      onTap: () {
                        if (mobileOn) widget.onToggleMobileLayout?.call();
                      },
                    ),
                    _AccountMenuSeg(
                      label: 'Mobile',
                      selected: mobileOn,
                      onTap: () {
                        if (!mobileOn) widget.onToggleMobileLayout?.call();
                      },
                    ),
                  ],
                ),
              ),
              if (defaultTargetPlatform == TargetPlatform.macOS)
                _AccountMenuControlRow(
                  icon: PhosphorIconsRegular.frameCorners,
                  label: 'Window',
                  control: _AccountMenuSegSwitch(
                    denseWell: true,
                    width: _kAccountMenuSegWidth,
                    segments: [
                      for (final option in _windowSizeOptions)
                        _AccountMenuSeg(
                          label: option.$1.split('x').first,
                          selected: option.$2 == sizeLabel,
                          onTap: () =>
                              unawaited(_resizeWindow(context, option.$1)),
                        ),
                    ],
                  ),
                ),
            ],
            const _AccountMenuGroupLabel('Account'),
            menuItem(
              label: 'Account & billing…',
              icon: PhosphorIconsRegular.creditCard,
              onTap: () => unawaited(
                _TopChrome._openPreferences(
                  context,
                  widget.controller,
                  openAccount: true,
                ),
              ),
            ),
            if (signedIn) ...[
              menuItem(
                label: 'Switch account',
                icon: PhosphorIconsRegular.arrowsLeftRight,
                onTap: () => unawaited(_switchAccount()),
              ),
              menuItem(
                label: 'Sign out',
                icon: PhosphorIconsRegular.signOut,
                color: FfTokens.danger,
                onTap: () => unawaited(AuthService.instance.signOut()),
              ),
            ] else
              menuItem(
                label: 'Sign in',
                icon: PhosphorIconsRegular.signIn,
                onTap: () => unawaited(AuthService.instance.signInWithGoogle()),
              ),
            if (widget.onNewSession != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                child: Container(height: 1, color: FfTokens.nocturneLn),
              ),
              menuItem(
                label: 'New session…',
                fontWeight: FontWeight.w600,
                shortcut: '${mod}N',
                height: 36,
                onTap: widget.onNewSession!,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Frosted-glass body for the account menu: blurs what's behind and tints it.
class _AccountMenuGlass extends StatelessWidget {
  const _AccountMenuGlass({required this.children});

  final List<Widget> children;

  /// Matches the menu's min/max width so the glass fills it.
  static const width = 360.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: ffAdapt(const Color(0xFF161C25)).withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: ffAdapt(Colors.white).withValues(alpha: 0.08)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountMenuGroupLabel extends StatelessWidget {
  const _AccountMenuGroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          height: 1,
          color: FfTokens.nocturneT3,
        ),
      ),
    );
  }
}

const _windowSizeOptions = <(String, String)>[
  ('1280x800', '1280 × 800'),
  ('1400x900', '1400 × 900'),
  ('1600x1000', '1600 × 1000'),
];

String _windowSizeLabel(Size size) {
  if (size.width >= 1500 && size.height >= 950) return '1600 × 1000';
  if (floWindowIsCompact(size)) return '1280 × 800';
  return '1400 × 900';
}

Future<void> _resizeWindow(BuildContext context, String value) async {
  final parts = value.split('x');
  if (parts.length != 2) return;
  try {
    await const MethodChannel('window_control').invokeMethod<void>(
      'setContentSize',
      {
        'width': int.parse(parts[0]),
        'height': int.parse(parts[1]),
      },
    );
  } on PlatformException catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showTopSnackBar(
      SnackBar(content: Text('Could not resize window: ${error.message}')),
    );
  }
}

class _DesktopBody extends StatefulWidget {
  const _DesktopBody({
    required this.controller,
    required this.gap,
    required this.onEditRosters,
    this.verbHeaderAccessory,
  });

  final CaptionV2Controller controller;
  final double gap;
  final VoidCallback onEditRosters;

  /// Game-time row shown under the Verbs header.
  final Widget? verbHeaderAccessory;

  @override
  State<_DesktopBody> createState() => _DesktopBodyState();
}

class _DesktopBodyState extends State<_DesktopBody> {
  /// Default picker view (scroll list of number tiles). Null returns to the
  /// classic name columns.
  DrumPickerMode? _drumMode = DrumPickerMode.scroll;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (_drumMode != null && !controller.searchOpen) {
      return DrumPicker(
        controller: controller,
        layout: DrumLayout.sideBySide,
        mode: _drumMode!,
        onModeChanged: (mode) => setState(() => _drumMode = mode),
        onExit: () => setState(() => _drumMode = null),
        onEditRosters: widget.onEditRosters,
        verbHeaderAccessory: widget.verbHeaderAccessory,
      );
    }

    final narrow = MediaQuery.sizeOf(context).width < 1100;
    final home = RosterColumn(
      controller: controller,
      isHome: true,
      focused: controller.columnFocus == 0,
      onEditRosters: widget.onEditRosters,
      onDrumRequested: () => setState(() => _drumMode = DrumPickerMode.scroll),
      onInfiniteRequested: () =>
          setState(() => _drumMode = DrumPickerMode.infinite),
    );
    final verbs = VerbsColumn(
      controller: controller,
      focused: controller.columnFocus == 1,
      onDrumRequested: () => setState(() => _drumMode = DrumPickerMode.scroll),
      onInfiniteRequested: () =>
          setState(() => _drumMode = DrumPickerMode.infinite),
    );
    final away = RosterColumn(
      controller: controller,
      isHome: false,
      focused: controller.columnFocus == 2,
      onEditRosters: widget.onEditRosters,
      onDrumRequested: () => setState(() => _drumMode = DrumPickerMode.scroll),
      onInfiniteRequested: () =>
          setState(() => _drumMode = DrumPickerMode.infinite),
    );

    final Widget laneRow;
    if (narrow && !controller.singleTeamMode && !controller.searchOpen) {
      laneRow = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: home),
                SizedBox(width: widget.gap),
                Expanded(child: away),
              ],
            ),
          ),
          SizedBox(height: widget.gap),
          SizedBox(height: 280, child: verbs),
        ],
      );
    } else {
      laneRow = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: controller.searchOpen ? 4 : 5,
            child: home,
          ),
          SizedBox(width: widget.gap),
          Expanded(
            flex: controller.searchOpen ? 5 : 4,
            child: verbs,
          ),
          if (!controller.singleTeamMode) ...[
            SizedBox(width: widget.gap),
            Expanded(
              flex: controller.searchOpen ? 4 : 5,
              child: away,
            ),
          ],
        ],
      );
    }
    // Prototype keeps the match footer always visible (idle ⌘K + active hints).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: laneRow),
        _FirebarMatchFooter(controller: controller),
      ],
    );
  }
}

/// Dimmed overlay with the frame filmstrip. Tap outside or pick a frame to close.
class _MobileThumbsOverlay extends StatefulWidget {
  const _MobileThumbsOverlay({
    required this.controller,
    required this.tokens,
    required this.onClose,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final VoidCallback onClose;

  @override
  State<_MobileThumbsOverlay> createState() => _MobileThumbsOverlayState();
}

class _MobileThumbsOverlayState extends State<_MobileThumbsOverlay> {
  late int _openedAtIndex;

  @override
  void initState() {
    super.initState();
    _openedAtIndex = widget.controller.currentIndex;
    widget.controller.addListener(_onController);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    super.dispose();
  }

  void _onController() {
    if (widget.controller.currentIndex != _openedAtIndex) {
      widget.onClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onClose,
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.5),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Material(
            color: t.surface,
            elevation: 10,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      PhosphorIcon(
                        PhosphorIconsRegular.images,
                        size: 16,
                        color: t.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Frames',
                          style: t.labelStyle.copyWith(color: t.text),
                        ),
                      ),
                      Text(
                        '${widget.controller.currentIndex + 1}'
                        '/${widget.controller.imagePaths.length}',
                        style: t.metaStyle,
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onClose,
                        icon: PhosphorIcon(
                          PhosphorIconsRegular.x,
                          size: 18,
                          color: t.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 88,
                    child: MobilePhotoFilmstrip(
                      controller: widget.controller,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BigPictureWorkspace extends StatefulWidget {
  const _BigPictureWorkspace({
    required this.controller,
    required this.tokens,
    required this.editSession,
    required this.scope,
    required this.sort,
    required this.onScopeChanged,
    required this.onSortChanged,
    required this.onSavePrevious,
    required this.onSaveNext,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onClear,
    required this.onBrowsePrevious,
    required this.onBrowseNext,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onEditCaptionStyle,
    this.onEditRosters,
    this.onEditVerbs,
    this.onFtp,
    this.ftpLabel = 'FTP',
    this.onPrevious,
    this.onNext,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final PhotoEditSession editSession;
  final _BigPictureBrowseScope scope;
  final _BigPictureBrowseSort sort;
  final ValueChanged<_BigPictureBrowseScope> onScopeChanged;
  final ValueChanged<_BigPictureBrowseSort> onSortChanged;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onSavePrevious;
  final VoidCallback onSaveNext;
  final VoidCallback? onFtp;
  final String ftpLabel;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onClear;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback onBrowsePrevious;
  final VoidCallback onBrowseNext;
  final VoidCallback? onEditCaptionStyle;
  final VoidCallback? onEditRosters;
  final VoidCallback? onEditVerbs;

  @override
  State<_BigPictureWorkspace> createState() => _BigPictureWorkspaceState();
}

class _BigPictureWorkspaceState extends State<_BigPictureWorkspace> {
  /// Fixed remote panel width as a fraction of the row (picture gets the rest).
  static const _remoteFrac = 0.45;

  final ScrollController _thumbScroll = ScrollController();
  final ValueNotifier<JerseyOcrSuggestion?> _ocrHover =
      ValueNotifier<JerseyOcrSuggestion?>(null);
  String _scrollSignature = '';
  bool _canScrollThumbsBack = false;
  bool _canScrollThumbsForward = false;

  /// Stepping backward onto a filtered-out frame keeps it visible until the
  /// selection moves on (same as the captioning photo column).
  String? _filterHoldPath;
  int? _trackedIndex;
  bool _repairScheduled = false;

  /// Rows of thumbnails in the bottom strip; drag the strip's top edge to
  /// add or remove rows. One row scrolls sideways, more rows scroll down.
  static const _thumbH = 86.0;
  static const _thumbGap = 8.0;
  static const _rowPitch = _thumbH + _thumbGap;
  static const _stripPadV = 16.0;
  static const _maxThumbRows = 8;
  static const _thumbRowsPrefKey = 'bigPicture.thumbRows';
  int _thumbRows = 1;
  int _maxRowsForLayout = _maxThumbRows;
  int _dragStartRows = 1;
  double _dragDelta = 0;
  final ScrollController _gridScroll = ScrollController();
  String _gridScrollSignature = '';

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _thumbScroll.addListener(_syncThumbScrollArrows);
    unawaited(_loadThumbRows());
  }

  Future<void> _loadThumbRows() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt(_thumbRowsPrefKey);
    if (saved == null || !mounted) return;
    setState(() => _thumbRows = saved.clamp(1, _maxThumbRows));
  }

  Future<void> _saveThumbRows() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_thumbRowsPrefKey, _thumbRows);
  }

  void _onStripDragStart() {
    _dragStartRows = math.min(_thumbRows, _maxRowsForLayout);
    _dragDelta = 0;
  }

  void _onStripDrag(double dy) {
    _dragDelta -= dy;
    final next = (_dragStartRows + (_dragDelta / _rowPitch).round())
        .clamp(1, _maxRowsForLayout);
    if (next == _thumbRows) return;
    setState(() {
      _thumbRows = next;
      _scrollSignature = '';
      _gridScrollSignature = '';
    });
  }

  void _setThumbRows(int rows) {
    setState(() {
      _thumbRows = rows;
      _scrollSignature = '';
      _gridScrollSignature = '';
    });
    unawaited(_saveThumbRows());
  }

  /// Greedy-packs thumbs into rows that fit [width] (portrait 62, landscape
  /// 128, same as the single-row strip).
  List<List<String>> _packThumbRows(List<String> paths, double width) {
    final rows = <List<String>>[];
    var row = <String>[];
    var used = 0.0;
    for (final path in paths) {
      final w = _isVertical(path) ? 62.0 : 128.0;
      final needed = row.isEmpty ? w : used + _thumbGap + w;
      if (row.isNotEmpty && needed > width) {
        rows.add(row);
        row = <String>[path];
        used = w;
      } else {
        row.add(path);
        used = needed;
      }
    }
    if (row.isNotEmpty) rows.add(row);
    return rows;
  }

  void _keepCurrentRowVisible(List<List<String>> rows) {
    final current = c.currentPath;
    if (current == null) return;
    final rowIndex = rows.indexWhere((r) => r.contains(current));
    if (rowIndex < 0) return;
    final signature = '$current:$rowIndex:${rows.length}:$_thumbRows';
    if (_gridScrollSignature == signature) return;
    _gridScrollSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_gridScroll.hasClients) return;
      final pos = _gridScroll.position;
      final top = _stripPadV + rowIndex * _rowPitch;
      final bottom = top + _thumbH;
      double? target;
      if (top < pos.pixels + _stripPadV) {
        target = top - _stripPadV;
      } else if (bottom > pos.pixels + pos.viewportDimension - _stripPadV) {
        target = bottom - pos.viewportDimension + _stripPadV;
      }
      if (target == null) return;
      unawaited(
        _gridScroll.animateTo(
          target.clamp(0.0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  Widget _buildThumbGrid(List<String> paths, String? currentPath) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rows = _packThumbRows(paths, constraints.maxWidth - 8);
        _keepCurrentRowVisible(rows);
        return ListView.builder(
          controller: _gridScroll,
          padding: const EdgeInsets.fromLTRB(4, _stripPadV, 4, _stripPadV),
          itemExtent: _rowPitch,
          itemCount: rows.length,
          itemBuilder: (context, rowIndex) {
            return Align(
              alignment: Alignment.topLeft,
              child: Row(
                children: [
                  for (final itemPath in rows[rowIndex]) ...[
                    _BigPictureThumb(
                      path: itemPath,
                      height: _thumbH,
                      controller: c,
                      vertical: _isVertical(itemPath),
                      selected: itemPath == currentPath,
                      onTap: () {
                        final i = c.imagePaths.indexOf(itemPath);
                        if (i >= 0) c.goToIndex(i);
                      },
                    ),
                    const SizedBox(width: _thumbGap),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _thumbScroll.removeListener(_syncThumbScrollArrows);
    _thumbScroll.dispose();
    _gridScroll.dispose();
    _ocrHover.dispose();
    super.dispose();
  }

  void _syncThumbScrollArrows() {
    if (!_thumbScroll.hasClients) return;
    final pos = _thumbScroll.position;
    final back = pos.pixels > 1;
    final forward = pos.pixels < pos.maxScrollExtent - 1;
    if (back == _canScrollThumbsBack && forward == _canScrollThumbsForward) {
      return;
    }
    setState(() {
      _canScrollThumbsBack = back;
      _canScrollThumbsForward = forward;
    });
  }

  void _scrollThumbs(double direction) {
    if (!_thumbScroll.hasClients) return;
    final pos = _thumbScroll.position;
    final step = math.min(300.0, pos.viewportDimension * 0.8);
    final target =
        (pos.pixels + direction * step).clamp(0.0, pos.maxScrollExtent);
    unawaited(
      _thumbScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  bool _matchesScope(String path) {
    switch (widget.scope) {
      case _BigPictureBrowseScope.all:
        return true;
      case _BigPictureBrowseScope.toCaption:
      case _BigPictureBrowseScope.ready:
      case _BigPictureBrowseScope.sent:
        return _stageOf(path) == widget.scope;
    }
  }

  _BigPictureBrowseScope _stageOf(String path) {
    if (c.sentImages.contains(path)) return _BigPictureBrowseScope.sent;
    if (c.isFloCaptioned(path)) return _BigPictureBrowseScope.ready;
    return _BigPictureBrowseScope.toCaption;
  }

  Map<_BigPictureBrowseScope, int> get _stageCounts {
    final counts = <_BigPictureBrowseScope, int>{
      _BigPictureBrowseScope.toCaption: 0,
      _BigPictureBrowseScope.ready: 0,
      _BigPictureBrowseScope.sent: 0,
    };
    for (final path in c.imagePaths) {
      final stage = _stageOf(path);
      counts[stage] = counts[stage]! + 1;
    }
    return counts;
  }

  int _comparePaths(String a, String b) {
    final filenameComparison =
        p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase());
    switch (widget.sort) {
      case _BigPictureBrowseSort.filenameAscending:
        return filenameComparison;
      case _BigPictureBrowseSort.filenameDescending:
        return -filenameComparison;
      case _BigPictureBrowseSort.captureAscending:
      case _BigPictureBrowseSort.captureDescending:
        final aCapture = c.captureByPath[a];
        final bCapture = c.captureByPath[b];
        if (aCapture == null && bCapture == null) return filenameComparison;
        if (aCapture == null) return 1;
        if (bCapture == null) return -1;
        final comparison = aCapture.compareTo(bCapture);
        if (comparison == 0) return filenameComparison;
        return widget.sort == _BigPictureBrowseSort.captureAscending
            ? comparison
            : -comparison;
    }
  }

  void _updateFilterHold() {
    final index = c.currentIndex;
    final current = c.currentPath;
    final previousIndex = _trackedIndex;
    _trackedIndex = index;
    if (current == null || widget.scope == _BigPictureBrowseScope.all) {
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
    final paths = c.imagePaths.where((path) {
      if (path == _filterHoldPath) return true;
      return _matchesScope(path);
    }).toList();
    paths.sort(_comparePaths);
    return paths;
  }

  void _repairSelectionIfHidden() {
    final current = c.currentPath;
    final visible = _visiblePaths;
    if (current == null || visible.isEmpty || visible.contains(current)) {
      return;
    }
    final oldIndex = c.currentIndex;
    for (var i = oldIndex + 1; i < c.imagePaths.length; i++) {
      final path = c.imagePaths[i];
      if (!visible.contains(path)) continue;
      c.goToIndex(i);
      return;
    }
    for (var i = oldIndex - 1; i >= 0; i--) {
      final path = c.imagePaths[i];
      if (!visible.contains(path)) continue;
      c.goToIndex(i);
      return;
    }
  }

  void _scheduleRepairIfNeeded(List<String> visible) {
    final current = c.currentPath;
    if (_repairScheduled ||
        current == null ||
        visible.isEmpty ||
        visible.contains(current)) {
      return;
    }
    _repairScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _repairScheduled = false;
      if (!mounted) return;
      _repairSelectionIfHidden();
    });
  }

  @override
  void didUpdateWidget(covariant _BigPictureWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _filterHoldPath = null;
      _scrollSignature = '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_thumbScroll.hasClients) _thumbScroll.jumpTo(0);
        _repairSelectionIfHidden();
      });
    }
  }

  String get _emptyFilterLabel {
    switch (widget.scope) {
      case _BigPictureBrowseScope.all:
        return 'No photos';
      case _BigPictureBrowseScope.toCaption:
        return 'Nothing needs a caption';
      case _BigPictureBrowseScope.ready:
        return 'No captioned photos waiting';
      case _BigPictureBrowseScope.sent:
        return 'No sent photos';
    }
  }

  String _shotInfo() {
    final meta = c.currentIptcMeta;
    String metaValue(List<String> keys) {
      for (final key in keys) {
        final value = meta[key]?.trim();
        if (value != null && value.isNotEmpty) return value;
      }
      return '';
    }

    final parts = <String>[];
    final capture = c.captureByPath[c.currentPath];
    if (capture != null) {
      final hour = capture.hour % 12 == 0 ? 12 : capture.hour % 12;
      final minute = capture.minute.toString().padLeft(2, '0');
      final second = capture.second.toString().padLeft(2, '0');
      final suffix = capture.hour >= 12 ? 'PM' : 'AM';
      parts.add('$hour:$minute:$second $suffix');
    }
    final iso = metaValue(const ['ISO']);
    final shutter = metaValue(const ['ShutterSpeed', 'ExposureTime']);
    final fNumberRaw = metaValue(const ['FNumber']);
    final focalRaw =
        metaValue(const ['FocalLength']).replaceAll(RegExp(r'm+$'), '').trim();
    final fNumber = double.tryParse(fNumberRaw);
    final focal = double.tryParse(focalRaw);
    if (iso.isNotEmpty) parts.add('ISO $iso');
    if (shutter.isNotEmpty) parts.add(shutter);
    if (fNumber != null) parts.add('f/${fNumber.toStringAsFixed(1)}');
    if (focalRaw.isNotEmpty) {
      parts.add(focal == null ? '${focalRaw}mm' : '${focal.toInt()}mm');
    }
    return parts.join(' · ');
  }

  void _keepCurrentThumbVisible(List<String> paths) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncThumbScrollArrows();
    });
    if (!_thumbScroll.hasClients) return;
    final current = c.currentPath;
    if (current == null) return;
    final index = paths.indexOf(current);
    if (index < 0) return;
    final signature =
        '${current}:${index}:${paths.length}:${widget.scope}:${widget.sort}';
    if (_scrollSignature == signature) return;
    _scrollSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_thumbScroll.hasClients) return;
      var offset = 0.0;
      for (var i = 0; i < index; i++) {
        offset += _isVertical(paths[i]) ? 70.0 : 136.0;
      }
      final itemWidth = _isVertical(paths[index]) ? 62.0 : 128.0;
      final target =
          (offset - (_thumbScroll.position.viewportDimension - itemWidth) / 2)
              .clamp(0.0, _thumbScroll.position.maxScrollExtent);
      unawaited(
        _thumbScroll
            .animateTo(
              target,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(_syncThumbScrollArrows),
      );
    });
  }

  bool _isVertical(String path) {
    final aspect = widget.editSession.imageAspectFor(path);
    if (aspect == null) return false;
    return aspect < 1;
  }

  @override
  Widget build(BuildContext context) {
    final path = c.currentPath;
    final paths = _visiblePaths;
    _scheduleRepairIfNeeded(paths);
    _keepCurrentThumbVisible(paths);
    final current = path == null ? -1 : c.imagePaths.indexOf(path);
    return LayoutBuilder(
      builder: (context, constraints) {
        final remoteW = constraints.maxWidth * _remoteFrac;
        // Leave the photo at least ~40% of the height.
        _maxRowsForLayout = (((constraints.maxHeight * 0.6) -
                    40 -
                    10 -
                    _stripPadV * 2 +
                    _thumbGap) ~/
                _rowPitch)
            .clamp(1, _maxThumbRows);
        final rowsShown = math.min(_thumbRows, _maxRowsForLayout);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                      // Glass stage, with the photo's own glow inside it.
                      child: FfPanel(
                        color: FfTokens.nocturneStage,
                        radius: 14,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (path != null)
                              AmbientPhotoGlow(
                                path: path,
                                version: c.imageContentStamp(path),
                              ),
                            Container(
                              padding:
                                  const EdgeInsets.fromLTRB(48, 14, 24, 12),
                              // Clear: the photo floats on the gradient ground.
                              decoration: const BoxDecoration(
                                color: Colors.transparent,
                              ),
                              child: Stack(
                                children: [
                                  // Photo first so its MouseRegion owns hover (captioning
                                  // path). Chrome above uses IgnorePointer / tight targets.
                                  Positioned.fill(
                                    child: path == null
                                        ? Center(
                                            child: Icon(
                                              PhosphorIconsRegular.image,
                                              size: 52,
                                              color: FfTokens.nocturneT3,
                                            ),
                                          )
                                        : ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(3),
                                            child: PhotoLoupePreview(
                                              key:
                                                  ValueKey('big-picture-$path'),
                                              path: path,
                                              version:
                                                  c.imageContentStamp(path),
                                              tokens: widget.tokens,
                                              controller: c,
                                              editSession: widget.editSession,
                                              ocrHover: _ocrHover,
                                              onOpenZoom: () =>
                                                  showCaptionV2Zoom(
                                                      context, path),
                                              onSecondaryTapDown: (details) =>
                                                  showCaptionV2PhotoMenu(
                                                context: context,
                                                controller: c,
                                                imagePath: path,
                                                position:
                                                    details.globalPosition,
                                              ),
                                            ),
                                          ),
                                  ),
                                  if (_shotInfo().isNotEmpty)
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      child: IgnorePointer(
                                        child: _BigPicturePill(
                                          icon: PhosphorIconsRegular.clock,
                                          label: _shotInfo(),
                                          mutedIcon: true,
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: IgnorePointer(
                                      child: _BigPicturePill(
                                        label: current >= 0
                                            ? '${current + 1} / ${c.imagePaths.length}'
                                            : '0 / 0',
                                      ),
                                    ),
                                  ),
                                  if (widget.onPrevious != null)
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 44,
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: _BigPictureNavButton(
                                          icon: PhosphorIconsRegular.caretLeft,
                                          onTap: widget.onPrevious!,
                                        ),
                                      ),
                                    ),
                                  if (widget.onNext != null)
                                    Positioned(
                                      right: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 44,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: _BigPictureNavButton(
                                          icon: PhosphorIconsRegular.caretRight,
                                          onTap: widget.onNext!,
                                        ),
                                      ),
                                    ),
                                  if (path != null)
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: Row(
                                        children: [
                                          _BigPictureActionButton(
                                            icon: PhosphorIconsRegular.tag,
                                            label: 'IPTC',
                                            onTap: () =>
                                                showCaptionV2MetadataEditor(
                                              context,
                                              c,
                                              path,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          _BigPictureActionButton(
                                            icon: PhosphorIconsRegular
                                                .slidersHorizontal,
                                            label: 'Edit',
                                            onTap: widget
                                                .editSession.toggleEditing,
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Filmstrip: its own glass panel, inset like the stage
                  // so its foot lines up with the remote's.
                  Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      child: FfPanel(
                          color: FfTokens.nocturneDeep,
                          radius: 14,
                          child: SizedBox(
                            width: double.infinity,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _BigPictureStripResizeHandle(
                                  onDragStart: _onStripDragStart,
                                  onDrag: _onStripDrag,
                                  onDragEnd: () => unawaited(_saveThumbRows()),
                                  onReset: () => _setThumbRows(1),
                                ),
                                _BigPictureFilterBar(
                                  scope: widget.scope,
                                  sort: widget.sort,
                                  counts: _stageCounts,
                                  total: c.imagePaths.length,
                                  onScopeChanged: widget.onScopeChanged,
                                  onSortChanged: widget.onSortChanged,
                                ),
                                SizedBox(
                                  height: rowsShown * _rowPitch -
                                      _thumbGap +
                                      _stripPadV * 2,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10),
                                    child: paths.isEmpty
                                        ? Center(
                                            child: TextButton(
                                              onPressed: () =>
                                                  widget.onScopeChanged(
                                                _BigPictureBrowseScope.all,
                                              ),
                                              child: Text(
                                                widget.scope ==
                                                        _BigPictureBrowseScope
                                                            .all
                                                    ? _emptyFilterLabel
                                                    : '$_emptyFilterLabel — show all',
                                                style: TextStyle(
                                                  fontFamily:
                                                      FfTokens.fontFamily,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: FfTokens.nocturneT2,
                                                ),
                                              ),
                                            ),
                                          )
                                        : rowsShown > 1
                                            ? _buildThumbGrid(paths, path)
                                            : Row(
                                                children: [
                                                  _BigPictureStripArrow(
                                                    icon: PhosphorIconsRegular
                                                        .caretLeft,
                                                    enabled:
                                                        _canScrollThumbsBack,
                                                    onTap: () =>
                                                        _scrollThumbs(-1),
                                                  ),
                                                  Expanded(
                                                    child: ShaderMask(
                                                      shaderCallback: (rect) {
                                                        return LinearGradient(
                                                          begin: Alignment
                                                              .centerLeft,
                                                          end: Alignment
                                                              .centerRight,
                                                          colors: [
                                                            Colors.transparent,
                                                            ffAdapt(
                                                                Colors.white),
                                                            ffAdapt(
                                                                Colors.white),
                                                            Colors.transparent,
                                                          ],
                                                          stops: [
                                                            0,
                                                            0.04,
                                                            0.96,
                                                            1
                                                          ],
                                                        ).createShader(rect);
                                                      },
                                                      blendMode:
                                                          BlendMode.dstIn,
                                                      child: ListView.separated(
                                                        controller:
                                                            _thumbScroll,
                                                        scrollDirection:
                                                            Axis.horizontal,
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          vertical: 16,
                                                          horizontal: 4,
                                                        ),
                                                        itemCount: paths.length,
                                                        separatorBuilder: (_,
                                                                __) =>
                                                            const SizedBox(
                                                                width: 8),
                                                        itemBuilder:
                                                            (context, index) {
                                                          final itemPath =
                                                              paths[index];
                                                          final vertical =
                                                              _isVertical(
                                                                  itemPath);
                                                          final selected =
                                                              itemPath == path;
                                                          final absoluteIndex =
                                                              c.imagePaths
                                                                  .indexOf(
                                                                      itemPath);
                                                          return _BigPictureThumb(
                                                            path: itemPath,
                                                            height: _thumbH,
                                                            controller: c,
                                                            vertical: vertical,
                                                            selected: selected,
                                                            onTap: () =>
                                                                c.goToIndex(
                                                              absoluteIndex >= 0
                                                                  ? absoluteIndex
                                                                  : index,
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                  _BigPictureStripArrow(
                                                    icon: PhosphorIconsRegular
                                                        .caretRight,
                                                    enabled:
                                                        _canScrollThumbsForward,
                                                    onTap: () =>
                                                        _scrollThumbs(1),
                                                  ),
                                                ],
                                              ),
                                  ),
                                ),
                              ],
                            ),
                          ))),
                ],
              ),
            ),
            SizedBox(
              width: remoteW,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
                // One glass pane behind the remote cards.
                child: FfPanel(
                  color: FfTokens.nocturneDeep,
                  radius: 14,
                  child: ScrollConfiguration(
                    behavior: const MobileDragScrollBehavior(),
                    child: MobileBluetoothRemotePage(
                      localController: c,
                      onEditCaptionStyle: widget.onEditCaptionStyle,
                      onEditRosters: widget.onEditRosters,
                      onEditVerbs: widget.onEditVerbs,
                      onCopy: widget.onCopy,
                      onPaste: widget.onPaste,
                      onPasteLast: widget.onPasteLast,
                      onRefresh: widget.onClear,
                      captionHistory: widget.captionHistory,
                      onCaptionHistorySelect: widget.onCaptionHistorySelect,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BigPictureFilterBar extends StatelessWidget {
  const _BigPictureFilterBar({
    required this.scope,
    required this.sort,
    required this.counts,
    required this.total,
    required this.onScopeChanged,
    required this.onSortChanged,
  });

  final _BigPictureBrowseScope scope;
  final _BigPictureBrowseSort sort;
  final Map<_BigPictureBrowseScope, int> counts;
  final int total;
  final ValueChanged<_BigPictureBrowseScope> onScopeChanged;
  final ValueChanged<_BigPictureBrowseSort> onSortChanged;

  static String _scopeLabel(_BigPictureBrowseScope s) => switch (s) {
        _BigPictureBrowseScope.all => 'All',
        _BigPictureBrowseScope.toCaption => 'Needs caption',
        _BigPictureBrowseScope.ready => 'Captioned',
        _BigPictureBrowseScope.sent => 'Sent',
      };

  static String _sortLabel(_BigPictureBrowseSort s) => switch (s) {
        _BigPictureBrowseSort.captureAscending => 'Earliest',
        _BigPictureBrowseSort.captureDescending => 'Latest',
        _BigPictureBrowseSort.filenameAscending => 'A–Z',
        _BigPictureBrowseSort.filenameDescending => 'Z–A',
      };

  static String _sortMenuLabel(_BigPictureBrowseSort s) => switch (s) {
        _BigPictureBrowseSort.captureAscending => 'Earliest first',
        _BigPictureBrowseSort.captureDescending => 'Latest first',
        _BigPictureBrowseSort.filenameAscending => 'Filename · A–Z',
        _BigPictureBrowseSort.filenameDescending => 'Filename · Z–A',
      };

  @override
  Widget build(BuildContext context) {
    // Same sort / filter dropdowns as the thumbnail panel.
    return Container(
      height: 40,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: FfTokens.nocturneLn)),
      ),
      child: BrowseWell(
        children: [
          BrowseDropdown<_BigPictureBrowseSort>(
            value: sort,
            options: _BigPictureBrowseSort.values,
            icon: switch (sort) {
              _BigPictureBrowseSort.captureAscending =>
                PhosphorIconsRegular.sortAscending,
              _BigPictureBrowseSort.captureDescending =>
                PhosphorIconsRegular.sortDescending,
              _ => PhosphorIconsRegular.textAa,
            },
            label: _sortLabel,
            menuLabel: _sortMenuLabel,
            menuWidth: 200,
            onChanged: onSortChanged,
          ),
          const BrowseWellDivider(),
          BrowseDropdown<_BigPictureBrowseScope>(
            value: scope,
            options: _BigPictureBrowseScope.values,
            icon: PhosphorIconsRegular.funnelSimple,
            label: _scopeLabel,
            count: (s) =>
                s == _BigPictureBrowseScope.all ? total : counts[s] ?? 0,
            active: scope != _BigPictureBrowseScope.all,
            onChanged: onScopeChanged,
          ),
        ],
      ),
    );
  }
}

class _BigPictureStripArrow extends StatelessWidget {
  const _BigPictureStripArrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 30,
            height: 54,
            child: Icon(
              icon,
              size: 18,
              color: enabled ? FfTokens.nocturneTx : FfTokens.nocturneT3,
            ),
          ),
        ),
      ),
    );
  }
}

class _BigPicturePill extends StatelessWidget {
  const _BigPicturePill(
      {this.icon, required this.label, this.mutedIcon = false});

  final IconData? icon;
  final String label;
  final bool mutedIcon;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: ffAdapt(const Color(0xB8101315)),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: ffAdapt(const Color(0x1AE8EEF4))),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13,
                  color: mutedIcon ? FfTokens.nocturneT2 : FfTokens.nocturneTx,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.nocturneTx,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigPictureNavButton extends StatelessWidget {
  const _BigPictureNavButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: ffAdapt(const Color(0xB3181D22)),
            shape: BoxShape.circle,
            border: Border.all(color: ffAdapt(const Color(0x1AE8EEF4))),
          ),
          child: Icon(icon, size: 18, color: FfTokens.nocturneT2),
        ),
      ),
    );
  }
}

class _BigPictureActionButton extends StatelessWidget {
  const _BigPictureActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Ink(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: ffAdapt(const Color(0xC7181D22)),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: ffAdapt(const Color(0x1AE8EEF4))),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: FfTokens.nocturneT2),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.nocturneTx,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigPictureToolsRow extends StatelessWidget {
  const _BigPictureToolsRow({
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onClear,
  });

  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    Widget tool({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      Color iconColor = const Color(0xFF5A8EAB),
    }) {
      return Expanded(
        child: Tooltip(
          message: label,
          child: Material(
            color: FfTokens.nocturneSf,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(9),
              child: Container(
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: ffAdapt(const Color(0x12E8EEF4))),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 14, color: iconColor),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: FfTokens.nocturneT2,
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

    return Row(
      children: [
        tool(
          icon: PhosphorIconsRegular.copy,
          label: 'Copy',
          onTap: onCopy,
        ),
        const SizedBox(width: 5),
        tool(
          icon: PhosphorIconsRegular.clipboardText,
          label: 'Paste',
          onTap: onPaste,
        ),
        const SizedBox(width: 5),
        tool(
          icon: PhosphorIconsRegular.arrowBendDownLeft,
          label: 'Paste last',
          onTap: onPasteLast,
        ),
        const SizedBox(width: 5),
        tool(
          icon: PhosphorIconsRegular.eraser,
          label: 'Clear',
          iconColor: FfTokens.nocturneT2,
          onTap: onClear,
        ),
      ],
    );
  }
}

class _BigPictureDockRow extends StatelessWidget {
  const _BigPictureDockRow({
    required this.onSavePrevious,
    required this.onSaveNext,
    required this.onBrowsePrevious,
    required this.onBrowseNext,
    this.onFtp,
    this.ftpLabel = 'FTP',
  });

  final VoidCallback onSavePrevious;
  final VoidCallback onSaveNext;
  final VoidCallback onBrowsePrevious;
  final VoidCallback onBrowseNext;
  final VoidCallback? onFtp;
  final String ftpLabel;

  static final _primary = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      ffAdapt(const Color(0xFF243848)),
      ffAdapt(const Color(0xFF15242E)),
      ffAdapt(const Color(0xFF0E181F))
    ],
    stops: [0.0, 0.6, 1.0],
  );

  @override
  Widget build(BuildContext context) {
    final showFtp = onFtp != null;
    Widget chip({
      required String label,
      required VoidCallback onTap,
      bool primary = false,
    }) {
      return Expanded(
        child: Material(
          color: primary ? null : FfTokens.nocturneSf,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Ink(
              height: 44,
              decoration: BoxDecoration(
                gradient: primary ? _primary : null,
                color: primary ? null : FfTokens.nocturneSf,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: primary
                      ? ffAdapt(const Color(0xFF4A7A96))
                      : FfTokens.nocturneLn,
                ),
              ),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: primary ? 15 : 14,
                    fontWeight: FontWeight.w700,
                    color: primary ? FfTokens.nocturneTx : FfTokens.nocturneT2,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget square({
      required IconData icon,
      required VoidCallback onTap,
      required String tooltip,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: FfTokens.nocturneSf,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(icon, size: 18, color: FfTokens.nocturneT2),
            ),
          ),
        ),
      );
    }

    if (showFtp) {
      return Row(
        children: [
          chip(label: '‹ Save', onTap: onSavePrevious),
          const SizedBox(width: 6),
          chip(label: ftpLabel, onTap: onFtp!, primary: true),
          const SizedBox(width: 6),
          chip(label: 'Save ›', onTap: onSaveNext),
        ],
      );
    }

    return Row(
      children: [
        square(
          icon: PhosphorIconsRegular.caretLeft,
          onTap: onBrowsePrevious,
          tooltip: 'Previous frame',
        ),
        const SizedBox(width: 6),
        chip(label: 'Save ›', onTap: onSaveNext, primary: true),
        const SizedBox(width: 6),
        square(
          icon: PhosphorIconsRegular.caretRight,
          onTap: onBrowseNext,
          tooltip: 'Next frame',
        ),
      ],
    );
  }
}

class _BigPicturePeriodRow extends StatelessWidget {
  const _BigPicturePeriodRow({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final entries = <Widget>[
      _periodChip(
        label: 'Pre',
        selected: controller.preGame,
        onTap: () => controller.setPre(true),
      ),
    ];
    if (controller.supportsTimingHalves) {
      entries.addAll([
        _periodChip(
          label: '1',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.pickedInning == 1,
          onTap: () => controller.pickInning(1),
        ),
        _periodChip(
          label: '2',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.pickedInning == 2,
          onTap: () => controller.pickInning(2),
        ),
      ]);
    } else {
      for (var i = 1; i <= controller.timingRegulationCount.clamp(1, 4); i++) {
        entries.add(
          _periodChip(
            label: '$i',
            selected: !controller.preGame &&
                !controller.postGame &&
                controller.pickedInning == i,
            onTap: () => controller.pickInning(i),
          ),
        );
      }
      entries.add(
        _periodChip(
          label: controller.sport.toLowerCase() == 'soccer' ? 'ET' : 'OT',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.pickedInning > controller.timingRegulationCount,
          onTap: () =>
              controller.pickInning(controller.timingRegulationCount + 1),
        ),
      );
    }
    entries.add(
      _periodChip(
        label: 'Post',
        selected: controller.postGame,
        onTap: () => controller.setPost(true),
      ),
    );
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FfTokens.nocturneLn),
      ),
      child:
          Row(children: entries.expand((w) => [Expanded(child: w)]).toList()),
    );
  }

  Widget _periodChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  selected ? FfTokens.nocturneAccentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: selected
                  ? Border.all(color: FfTokens.nocturneAccentEdge)
                  : null,
            ),
            child: Text(
              label,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? FfTokens.nocturneTx : FfTokens.nocturneT2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BigPictureStripResizeHandle extends StatefulWidget {
  const _BigPictureStripResizeHandle({
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onReset,
  });

  final VoidCallback onDragStart;
  final ValueChanged<double> onDrag;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<_BigPictureStripResizeHandle> createState() =>
      _BigPictureStripResizeHandleState();
}

class _BigPictureStripResizeHandleState
    extends State<_BigPictureStripResizeHandle> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final active = _hover || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: 'Drag for more rows of thumbnails · double-click for one row',
        waitDuration: const Duration(milliseconds: 800),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) {
            setState(() => _dragging = true);
            widget.onDragStart();
          },
          onVerticalDragUpdate: (d) => widget.onDrag(d.delta.dy),
          onVerticalDragEnd: (_) {
            setState(() => _dragging = false);
            widget.onDragEnd();
          },
          onDoubleTap: widget.onReset,
          child: SizedBox(
            height: 10,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: active ? 44 : 32,
                height: 3,
                decoration: BoxDecoration(
                  color: active ? FfTokens.nocturneT2 : FfTokens.nocturneLn,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BigPictureThumb extends StatelessWidget {
  const _BigPictureThumb({
    required this.path,
    required this.height,
    required this.controller,
    required this.vertical,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final double height;
  final CaptionV2Controller controller;
  final bool vertical;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Same proportions as the original 62/128 × 86 thumbs.
    final width = height * (vertical ? 62 / 86 : 128 / 86);
    final state = controller.frameStateFor(path);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: FfTokens.nocturneStage,
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? Border.all(color: FfTokens.nocturneAc, width: 2)
                : Border.all(color: FfTokens.nocturneLn),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: ffAdapt(const Color(0x595A8EAB)),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              fit: StackFit.expand,
              children: [
                OrientedFilePreview(
                  path: path,
                  version: controller.imageContentStamp(path),
                  fit: BoxFit.cover,
                  // Stay in the thumb LRU (≤400). 420 was spilling into the
                  // preview cache and fighting main-frame warm.
                  cacheWidth: OrientedImageBytes.thumbMaxWidth,
                  filterQuality: FilterQuality.medium,
                ),
                Positioned(
                  right: 5,
                  top: 5,
                  child: Container(
                    width: 16,
                    height: 16,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: FfTokens.thumbStatusChrome,
                      shape: BoxShape.circle,
                    ),
                    child: FrameStatusDot(state: state, size: 9),
                  ),
                ),
                if (kClaudeConnectorAvailable &&
                    controller.captionNeedsReview(path))
                  const Positioned(
                    left: 5,
                    top: 5,
                    child: AiCaptionBadge(size: 15),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileBody extends StatefulWidget {
  const _MobileBody({
    required this.controller,
    required this.pageController,
    required this.onPageChanged,
    required this.onEditRosters,
  });

  final CaptionV2Controller controller;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onEditRosters;

  @override
  State<_MobileBody> createState() => _MobileBodyState();
}

class _MobileBodyState extends State<_MobileBody> {
  double _tabProgress = 1;
  int _scrollLock = -1;
  Timer? _unlock;

  CaptionV2Controller get controller => widget.controller;
  PageController get pageController => widget.pageController;

  @override
  void initState() {
    super.initState();
    _tabProgress = controller.columnFocus.clamp(0, 2).toDouble();
    pageController.addListener(_onPageScroll);
  }

  @override
  void dispose() {
    pageController.removeListener(_onPageScroll);
    _unlock?.cancel();
    super.dispose();
  }

  void _onPageScroll() {
    if (!pageController.hasClients) return;
    final page = pageController.page ?? _tabProgress;
    if (_scrollLock >= 0) return;
    if ((page - _tabProgress).abs() > 0.001) {
      setState(() => _tabProgress = page);
    }
  }

  void _go(int i) {
    _scrollLock = i;
    setState(() => _tabProgress = i.toDouble());
    widget.onPageChanged(i);
    pageController.animateToPage(
      i,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    _unlock?.cancel();
    _unlock = Timer(const Duration(milliseconds: 320), () {
      if (mounted) setState(() => _scrollLock = -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final single = controller.singleTeamMode;
    final pageCount = single ? 2 : 3;
    final focus = _tabProgress.round().clamp(0, pageCount - 1);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tabW =
                  (constraints.maxWidth - 6 - (pageCount - 1) * 2) / pageCount;
              return Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: t.bg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      duration: _scrollLock >= 0
                          ? const Duration(milliseconds: 250)
                          : Duration.zero,
                      curve: const Cubic(0.3, 0.7, 0.2, 1),
                      left: 3 + _tabProgress * (tabW + 2),
                      top: 3,
                      bottom: 3,
                      width: tabW,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: t.hover,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: t.divider),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        _MobileSegTab(
                          label: controller.homeAbbr,
                          sub: 'Home',
                          selected: focus == 0,
                          tokens: t,
                          onTap: () => _go(0),
                        ),
                        _MobileSegTab(
                          label: 'Verbs',
                          selected: focus == 1,
                          tokens: t,
                          onTap: () => _go(1),
                        ),
                        if (!single)
                          _MobileSegTab(
                            label: controller.awayAbbr,
                            sub: 'Away',
                            selected: focus == 2,
                            tokens: t,
                            onTap: () => _go(2),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        Expanded(
          child: DrumPicker(
            controller: controller,
            layout: DrumLayout.paged,
            mode: DrumPickerMode.infinite,
            pageController: pageController,
            onPageChanged: (i) {
              if (_scrollLock < 0) {
                setState(() => _tabProgress = i.toDouble());
              }
              widget.onPageChanged(i);
            },
            onEditRosters: widget.onEditRosters,
            compactMobile: true,
            numberColumns: 5,
          ),
        ),
      ],
    );
  }
}

class _MobileSegTab extends StatelessWidget {
  const _MobileSegTab({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
    this.sub,
  });

  final String label;
  final String? sub;
  final bool selected;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected ? tokens.text : tokens.textTertiary,
                ),
              ),
              if (sub != null) ...[
                const SizedBox(width: 6),
                Text(
                  sub!,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: tokens.textTertiary,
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

class _FirebarMatchFooter extends StatelessWidget {
  const _FirebarMatchFooter({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = controller.searchOpen;
    final chips = controller.firebarCommitted;
    final names = [
      for (final chip in chips)
        if (chip.kind == FirebarResultKind.player)
          chip.player?.fullName ?? ''
        else
          controller.verbDefinition(chip.verbKey ?? '')?.label ??
              chip.verbKey ??
              '',
    ].where((s) => s.isNotEmpty).join(' ');
    final query = controller.searchQuery.trim();
    final matching = names.isNotEmpty ? names : (query.isNotEmpty ? query : '');

    Widget body;
    if (!active) {
      body = Text.rich(
        TextSpan(
          style: tokens.metaStyle.copyWith(
            color: ffAdapt(const Color(0xFF959AA0)),
            fontSize: 12,
          ),
          children: const [
            TextSpan(text: 'Press '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _FooterKbd('⌘K'),
            ),
            TextSpan(text: ' to caption by typing'),
          ],
        ),
      );
    } else if (matching.isNotEmpty) {
      body = Text.rich(
        TextSpan(
          style: tokens.metaStyle.copyWith(
            color: ffAdapt(const Color(0xFF959AA0)),
            fontSize: 12,
          ),
          children: [
            const TextSpan(text: 'Matching '),
            TextSpan(
              text: matching,
              style: TextStyle(
                color: ffAdapt(const Color(0xFFE8EEF4)),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    } else {
      body = Text.rich(
        TextSpan(
          style: tokens.metaStyle.copyWith(
            color: ffAdapt(const Color(0xFF959AA0)),
            fontSize: 12,
          ),
          children: const [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _FooterKbd('↑↓'),
            ),
            TextSpan(text: ' choose '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _FooterKbd('Tab'),
            ),
            TextSpan(text: ' or '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _FooterKbd('Space'),
            ),
            TextSpan(text: ' accept '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _FooterKbd('⌫'),
            ),
            TextSpan(text: ' remove last'),
          ],
        ),
      );
    }

    return Container(
      height: 28,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.divider)),
      ),
      child: Row(
        children: [
          Flexible(child: body),
          const Spacer(),
        ],
      ),
    );
  }
}

class _FooterKbd extends StatelessWidget {
  const _FooterKbd(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: ffAdapt(const Color(0xFF222C39)),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: ffAdapt(const Color(0xFF959AA0)),
        ),
      ),
    );
  }
}

class _MobileTab extends StatelessWidget {
  const _MobileTab({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? tokens.accent : tokens.divider,
                width: selected ? 2 : 1,
              ),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: tokens.labelStyle.copyWith(
              color: selected ? tokens.text : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-session gate while rosters, folder scan, saved/uploaded marks, and
/// preview EXIF finish — so the photo card never flashes empty chrome.
/// "Loading your game between the Panthers and the Maple Leafs."
/// Visiting team first. Short codes (FLA, TOR) take no article.
String _loadingCaption(String away, String home) {
  String team(String raw) {
    final n = raw.trim();
    final code = n == n.toUpperCase() && !n.contains(' ');
    return code || n.toLowerCase().startsWith('the ') ? n : 'the $n';
  }

  final a = away.trim();
  final h = home.trim();
  if (a.isEmpty && h.isEmpty) return 'Loading your game.';
  if (a.isEmpty || h.isEmpty) {
    return 'Loading your game with ${team(a.isEmpty ? h : a)}.';
  }
  return 'Loading your game between ${team(a)} and ${team(h)}.';
}

class _SessionLoadingPane extends StatefulWidget {
  const _SessionLoadingPane({
    required this.tokens,
    required this.label,
    this.caption,
    this.progress,
    this.depart = false,
    this.useSharedRocket = false,
    this.onDeparted,
    this.onStop,
  });

  final FfTokens tokens;
  final String label;

  /// The line the loader types, e.g. "Loading your game between …".
  final String? caption;
  final double? progress;
  final bool depart;

  /// True when [FloLaunchRoot]'s continuous rocket owns the animation.
  final bool useSharedRocket;
  final VoidCallback? onDeparted;
  final VoidCallback? onStop;

  @override
  State<_SessionLoadingPane> createState() => _SessionLoadingPaneState();
}

class _SessionLoadingPaneState extends State<_SessionLoadingPane> {
  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final stopButton = widget.onStop == null
        ? null
        : TextButton(
            onPressed: widget.onStop,
            style: TextButton.styleFrom(
              foregroundColor: FfTokens.nocturneTx,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
            ),
            child: Text(
              'Stop',
              style: tokens.metaStyle.copyWith(
                color: FfTokens.nocturneTx,
                fontWeight: FontWeight.w600,
              ),
            ),
          );
    // Dark: Earth's limb from orbit with a little ship breaking through.
    if (!ffLightMode.value) {
      return Stack(
        fit: StackFit.expand,
        children: [
          FloOrbitBreach(
            progress: widget.progress,
            depart: widget.depart,
            onDeparted: widget.onDeparted,
          ),
          // Bottom-left corner, clear of the rocket's climb up the middle.
          Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: EdgeInsets.fromLTRB(40, 24, 24, 40 + bottomPad),
              child: AnimatedOpacity(
                opacity: widget.depart ? 0 : 1,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                child: SizedBox(
                  // At most the left 30% of the window, well clear of the rocket.
                  width: (MediaQuery.sizeOf(context).width * 0.30)
                      .clamp(280.0, 480.0),
                  child: FittedBox(
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomLeft,
                    child: FloCaptionTypingLoader(
                      title: 'Getting your game ready',
                      caption: widget.caption,
                      captionSize: 15,
                      width: 400,
                      status: widget.label,
                      progress: widget.progress,
                      action: stopButton,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    // Light + Caption loader: a caption typing over a progress bar, no card.
    if (ffLightMode.value && ffLightLoader.value == FfLightLoader.caption) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (!widget.useSharedRocket)
            FloLoadingRocket(
              claimActive: false,
              cruiseOnly: true,
              progress: widget.progress,
              depart: widget.depart,
              onDeparted: widget.onDeparted,
            ),
          Center(
            child: AnimatedOpacity(
              opacity: widget.depart ? 0 : 1,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: FloCaptionTypingLoader(
                title: 'Getting your game ready',
                caption: widget.caption,
                status: widget.label,
                progress: widget.progress,
                action: stopButton,
              ),
            ),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!widget.useSharedRocket)
          FloLoadingRocket(
            claimActive: false,
            cruiseOnly: true,
            progress: widget.progress,
            depart: widget.depart,
            onDeparted: widget.onDeparted,
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 32 + bottomPad),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: AnimatedOpacity(
                opacity: widget.depart ? 0 : 1,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                child: FloLoadingCaption(
                  title: 'Getting your game ready',
                  status: widget.label,
                  progress: widget.progress,
                  action: widget.onStop == null
                      ? null
                      : TextButton(
                          onPressed: widget.onStop,
                          style: TextButton.styleFrom(
                            foregroundColor: FfTokens.nocturneTx,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: Text(
                            'Stop',
                            style: tokens.metaStyle.copyWith(
                              color: FfTokens.nocturneTx,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Fades the session workspace in once when it first mounts after the
/// moon-land finale (after the dive into black space).
class _LandReveal extends StatefulWidget {
  const _LandReveal({required this.fadeIn, required this.child});

  final bool fadeIn;
  final Widget child;

  @override
  State<_LandReveal> createState() => _LandRevealState();
}

class _LandRevealState extends State<_LandReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
    value: widget.fadeIn ? 0 : 1,
  );
  late final Animation<double> _opacity =
      CurvedAnimation(parent: _fade, curve: Curves.easeInOut);

  @override
  void initState() {
    super.initState();
    if (widget.fadeIn) {
      // Let the workspace's heavy first frames (thumbnails, rosters) land
      // while still invisible, then fade up smoothly.
      Future<void>.delayed(const Duration(milliseconds: 220), () {
        if (mounted) _fade.forward();
      });
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}

/// "Visual mode launched for remote use on phone" — fades in, holds, fades out.
class _RemoteVisualNotice extends StatefulWidget {
  const _RemoteVisualNotice({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_RemoteVisualNotice> createState() => _RemoteVisualNoticeState();
}

class _RemoteVisualNoticeState extends State<_RemoteVisualNotice>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..forward().whenComplete(widget.onDone);

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 0–8% fade in, hold, last 15% fade out.
    final opacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 8),
      TweenSequenceItem(tween: ConstantTween(1), weight: 77),
      TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 15),
    ]).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    return IgnorePointer(
      child: Center(
        child: FadeTransition(
          opacity: opacity,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(
              CurvedAnimation(
                parent: _anim,
                curve: const Interval(0, 0.1, curve: Curves.easeOutCubic),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                decoration: BoxDecoration(
                  color: ffAdapt(const Color(0xF2141A20)),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: FfTokens.nocturneAccentEdge),
                  boxShadow: [
                    BoxShadow(
                      color: ffAdapt(const Color(0x99000000)),
                      blurRadius: 40,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      PhosphorIconsRegular.deviceMobile,
                      size: 28,
                      color: FfTokens.nocturneAc,
                    ),
                    const SizedBox(width: 14),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Visual mode launched',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: FfTokens.nocturneTx,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'For remote use on your phone',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: FfTokens.nocturneT2,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimal Firebar: the caption as a quiet line, Firebar words in white,
/// with faint period chips at the end. A chip only lights once your own
/// caption carries a timing phrase.
class _MinimalCaptionLine extends StatefulWidget {
  const _MinimalCaptionLine({
    required this.controller,
    this.stacked = false,
    this.showChips = true,
    this.minLines,
    this.colorPicks = false,
  });

  /// Room for at least this many lines (compact form).
  final int? minLines;

  /// Players and the verb in their own colours (else Firebar picks in bold).
  final bool colorPicks;

  /// Player names in the caption (bright white).
  static const playerColor = Color(0xFFF7F8FA);

  /// Team names in the caption (white, like players).
  static const teamColor = playerColor;

  /// The verb / action phrase in the caption (Voice Bar purple).
  static const verbColor = Color(0xFFB08CFF);

  final CaptionV2Controller controller;

  /// Off when the period picker has its own card beside the caption.
  final bool showChips;

  /// Card form: bigger text that fills the card, chips along the bottom.
  final bool stacked;

  @override
  State<_MinimalCaptionLine> createState() => _MinimalCaptionLineState();
}

/// Types in the words a pick adds (Preferences → Appearance → Typewriter
/// effect), like the Info caption.
class _MinimalCaptionLineState extends State<_MinimalCaptionLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _type = AnimationController(vsync: this);
  String _caption = '';
  String? _path;
  ({int start, int end})? _typing;

  /// Letters still fading in behind the typing point.
  static const _fadeChars = 4.0;

  @override
  void initState() {
    super.initState();
    _caption = widget.controller.displayedCaption.trim();
    _path = widget.controller.currentPath;
  }

  @override
  void dispose() {
    _type.dispose();
    super.dispose();
  }

  /// Start typing when this photo's caption grew from a pick.
  void _track(String caption) {
    final path = widget.controller.currentPath;
    if (caption == _caption && path == _path) return;
    final samePhoto = path == _path;
    final before = _caption;
    _caption = caption;
    _path = path;
    final range = samePhoto && ffCaptionTypewriter.value
        ? captionTypedRange(before, caption)
        : null;
    _typing = range;
    if (range == null) {
      _type.stop();
      return;
    }
    final ms = ((range.end - range.start) * 12).clamp(100, 450);
    _type
      ..duration = Duration(milliseconds: ms)
      ..forward(from: 0);
  }

  /// Hides letters the typewriter hasn't reached yet (kept in the layout,
  /// so lines don't jump), fading in the newest few.
  List<InlineSpan> _typed(List<TextSpan> spans, Color baseColor) {
    final typing = _typing;
    if (typing == null || !_type.isAnimating) return spans;
    final at =
        typing.start + _type.value * (typing.end - typing.start + _fadeChars);
    final out = <InlineSpan>[];
    var offset = 0;
    for (final span in spans) {
      final text = span.text ?? '';
      final color = span.style?.color ?? baseColor;
      var i = 0;
      while (i < text.length) {
        final abs = offset + i;
        if (abs < typing.start || abs >= typing.end) {
          // Run up to the next boundary untouched.
          final stop = abs < typing.start
              ? math.min(text.length, typing.start - offset)
              : text.length;
          out.add(TextSpan(text: text.substring(i, stop), style: span.style));
          i = stop;
          continue;
        }
        final alpha = ((at - abs) / _fadeChars).clamp(0.0, 1.0);
        out.add(TextSpan(
          text: text[i],
          style: (span.style ?? const TextStyle()).copyWith(
            color: color.withValues(alpha: color.a * alpha),
          ),
        ));
        i++;
      }
      offset += text.length;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final caption = c.displayedCaption.trim();
    _track(caption);
    return AnimatedBuilder(
      animation: _type,
      builder: (context, _) => _buildLine(c, caption),
    );
  }

  Widget _buildLine(CaptionV2Controller c, String caption) {
    final showChips = widget.showChips;
    final stacked = widget.stacked;
    final base = TextStyle(
      fontSize: 15,
      height: 1.4,
      color: ffAdapt(const Color(0xFF8B939B)),
    );
    final spans = <TextSpan>[];
    if (caption.isEmpty) {
      spans.add(TextSpan(
        text: 'Type a player and a verb in the Firebar…',
        style: TextStyle(color: ffAdapt(const Color(0xFF5C636A))),
      ));
    } else {
      // (phrase, colour): players and verb in their own colours, or the
      // Firebar's picks in bright white.
      final marks = <(String, Color)>[
        if (widget.colorPicks) ...[
          for (final p in c.captionPlayerPhrases)
            (p, _MinimalCaptionLine.playerColor),
          for (final team in [c.homeTeam, if (!c.singleTeamMode) c.awayTeam])
            if (team.trim().isNotEmpty && caption.contains(team.trim()))
              (team.trim(), _MinimalCaptionLine.teamColor),
          for (final v in c.captionVerbPhrases)
            (v, _MinimalCaptionLine.verbColor),
        ] else
          for (final p in c.firebarInsertedHighlights)
            (p, ffAdapt(const Color(0xFFF2F5F8))),
      ].where((m) => m.$1.trim().isNotEmpty).toList();
      var i = 0;
      while (i < caption.length) {
        var hit = -1;
        var len = 0;
        Color? color;
        for (final (phrase, c) in marks) {
          final at = caption.indexOf(phrase, i);
          // Earliest match; the longer phrase wins a tie.
          if (at >= 0 &&
              (hit < 0 || at < hit || (at == hit && phrase.length > len))) {
            hit = at;
            len = phrase.length;
            color = c;
          }
        }
        if (hit < 0) {
          spans.add(TextSpan(text: caption.substring(i)));
          break;
        }
        if (widget.colorPicks && color == _MinimalCaptionLine.playerColor) {
          // "Jake McCabe #22 of the …": the number and "of the" go with
          // the name.
          final tail = RegExp(r'(\s*#\d+)?(\s+of\s+the)?')
              .matchAsPrefix(caption, hit + len);
          if (tail != null) len += tail.group(0)!.length;
        }
        if (hit > i) spans.add(TextSpan(text: caption.substring(i, hit)));
        spans.add(TextSpan(
          text: caption.substring(hit, hit + len),
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ));
        i = hit + len;
      }
    }
    final chips = Row(
      mainAxisSize: MainAxisSize.min,
      children: _minimalPeriodChips(c),
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Text.rich(
                TextSpan(
                  style: base.copyWith(
                    fontSize: 16.5,
                    height: 1.5,
                    color: ffAdapt(const Color(0xFFB4BBC2)),
                  ),
                  children: _typed(spans, ffAdapt(const Color(0xFFB4BBC2))),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(height: 1, color: ffAdapt(const Color(0x10E8EEF4))),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'PERIOD',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: ffAdapt(const Color(0xFF4A5057)),
                ),
              ),
              const Spacer(),
              chips,
            ],
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ConstrainedBox(
            // Room for [minLines] from the start, so it doesn't jump.
            constraints: BoxConstraints(
              minHeight: (widget.minLines ?? 0) *
                  (base.fontSize ?? 15) *
                  (base.height ?? 1.4),
            ),
            child: Text.rich(
              TextSpan(
                style: base,
                children: _typed(spans, base.color ?? Colors.white),
              ),
              maxLines: widget.minLines == null ? 3 : 6,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (showChips) ...[
          const SizedBox(width: 14),
          Padding(padding: const EdgeInsets.only(top: 1), child: chips),
        ],
      ],
    );
  }
}

/// Pre · 1…n · extra · Post chips, lit from the current game timing.
List<Widget> _minimalPeriodChips(
  CaptionV2Controller c, {
  bool fill = false,
  bool onMetal = false,
}) {
  // Lit from the game timing, like Info's period row, so a click shows.
  final reg = c.timingRegulationCount;
  final between = !c.preGame && !c.postGame;
  return [
    _MinimalPeriodChip(
      fill: fill,
      onMetal: onMetal,
      tight: reg > 5,
      label: 'Pre',
      on: c.preGame,
      onTap: () => c.setPre(!c.preGame),
    ),
    for (var p = 1; p <= reg; p++)
      _MinimalPeriodChip(
        fill: fill,
        onMetal: onMetal,
        tight: reg > 5,
        label: '$p',
        on: between && c.pickedInning == p,
        onTap: () => c.pickInning(p),
      ),
    _MinimalPeriodChip(
      fill: fill,
      onMetal: onMetal,
      tight: reg > 5,
      label: c.timingExtraLabel,
      on: between && c.pickedInning > reg,
      onTap: () => c.pickInning(reg + 1),
    ),
    _MinimalPeriodChip(
      fill: fill,
      onMetal: onMetal,
      tight: reg > 5,
      label: 'Post',
      on: c.postGame,
      onTap: () => c.setPost(!c.postGame),
    ),
  ];
}

class _MinimalPeriodChip extends StatefulWidget {
  const _MinimalPeriodChip({
    this.fill = false,
    this.onMetal = false,
    this.tight = false,
    required this.label,
    required this.on,
    required this.onTap,
  });

  /// Period card: taller, bigger, centred in its share of the row.
  final bool fill;

  /// On the Firebar's magenta top bar: light pink ink, white when lit.
  final bool onMetal;

  /// Many periods (baseball): less side room in the phone's strip, so the
  /// row doesn't have to shrink its numbers to fit.
  final bool tight;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_MinimalPeriodChip> createState() => _MinimalPeriodChipState();
}

class _MinimalPeriodChipState extends State<_MinimalPeriodChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.on;
    if (widget.onMetal) return _metal(on);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: widget.fill
              ? const EdgeInsets.symmetric(horizontal: 2)
              : const EdgeInsets.only(left: 4),
          height: widget.fill ? 32 : null,
          alignment: widget.fill ? Alignment.center : null,
          padding: EdgeInsets.symmetric(
            horizontal: widget.fill ? 2 : 7,
            vertical: widget.fill ? 0 : 3,
          ),
          decoration: BoxDecoration(
            color: widget.onMetal
                ? (on
                    ? const Color(0x40FFFFFF)
                    : (_hover ? const Color(0x1FFFFFFF) : Colors.transparent))
                : on
                    ? ffAdapt(const Color(0x26E8EEF4))
                    : (_hover
                        ? ffAdapt(const Color(0x14E8EEF4))
                        : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              fontSize: widget.fill ? 13.5 : 11.5,
              fontWeight: on ? FontWeight.w600 : FontWeight.w500,
              color: widget.onMetal
                  ? (on
                      ? Colors.white
                      : (_hover
                          ? const Color(0xF2FFE6F4)
                          : const Color(0xB3FFD6EC)))
                  : on
                      ? ffAdapt(const Color(0xFFE8EEF4))
                      : (_hover
                          ? ffAdapt(const Color(0xFFA9B1B9))
                          : ffAdapt(const Color(0xFF5C636A))),
            ),
          ),
        ),
      ),
    );
  }

  /// Firebar title bar: the game time decides which verbs are up, so it
  /// reads loud. Big bold numbers; the lit one is a white pill with magenta
  /// ink and a glow.
  Widget _metal(bool on) {
    // Phone strip at rest: blue instead of magenta.
    final rest = FirebarStripTone.restOf(context);
    // Phone strip: finger-sized.
    final phone = FirebarStripTone.isIn(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: phone ? 34 : 26,
          constraints: BoxConstraints(
            minWidth: !phone ? 36 : (widget.tight ? 25 : 42),
          ),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(
            horizontal: !phone ? 11 : (widget.tight ? 6 : 15),
          ),
          // Segment in the title bar's track: no outline of its own; the lit
          // one is a white tab with a soft magenta glow.
          decoration: BoxDecoration(
            color: on
                ? Colors.white
                : (_hover ? const Color(0x24FFFFFF) : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            boxShadow: on
                ? [
                    BoxShadow(
                      color: rest
                          ? const Color(0x8C5A9BD8)
                          : const Color(0x8CFF4F9A),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: phone ? 17 : 15,
              height: 1,
              fontWeight: on ? FontWeight.w800 : FontWeight.w700,
              color: on
                  ? (rest ? const Color(0xFF1F4E7A) : const Color(0xFF8A1A66))
                  : (_hover
                      ? Colors.white
                      : (rest
                          ? const Color(0xE6E3EEF9)
                          : const Color(0xE6FFE6F4))),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quiet button for the ends of the minimal Firebar.
class _MinimalBarButton extends StatefulWidget {
  const _MinimalBarButton({
    this.label,
    this.icon,
    required this.tooltip,
    required this.onTap,
    this.primary = false,
    this.small = false,
    this.on = false,
    this.accent = false,
    this.height = 44,
  });

  final String? label;
  final IconData? icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool primary;

  /// Secondary tool: smaller, quieter label and icon.
  final bool small;

  /// Toggle that is on (its list is showing): Firebar orange.
  final bool on;

  /// Firebar-orange toggle (Verbs, Teams); brighter while [on].
  final bool accent;

  /// Null: fill the height the parent gives (tall tiles beside the caption).
  final double? height;

  @override
  State<_MinimalBarButton> createState() => _MinimalBarButtonState();
}

class _MinimalBarButtonState extends State<_MinimalBarButton> {
  bool _hover = false;

  Widget _label(Color fg, bool small) => Text(
        widget.label!,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: small ? 11.5 : 13,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final primary = widget.primary;
    final small = widget.small;
    final on = widget.on;
    final accent = widget.accent;
    final fg = primary
        ? ffAdapt(const Color(0xFF0E1114))
        : on || accent
            ? FfTokens.firebar
            : (_hover
                ? ffAdapt(const Color(0xFFE8EEF4))
                : (small
                    ? ffAdapt(const Color(0xFF858D95))
                    : ffAdapt(const Color(0xFFA9B1B9))));
    return LayoutBuilder(builder: (context, box) {
      // Unbounded (hugging its word): the label can't flex, so it's plain.
      return _buildButton(primary, small, on, fg, !box.maxWidth.isFinite);
    });
  }

  Widget _buildButton(
    bool primary,
    bool small,
    bool on,
    Color fg,
    bool hug,
  ) {
    // Accent (Verbs / Teams): only the word is orange; the icon stays quiet
    // unless the list is open.
    final iconFg = widget.accent && !on
        ? (_hover
            ? ffAdapt(const Color(0xFFE8EEF4))
            : ffAdapt(const Color(0xFF858D95)))
        : fg;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          // Frosted glass behind the tile (skipped for primary).
          child: _GlassClip(
            enabled: !primary,
            radius: (widget.height ?? 54) < 44 ? 12 : 14,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: widget.height,
              padding: EdgeInsets.symmetric(
                horizontal: widget.label == null ? 0 : (small ? 11 : 8),
              ),
              width: widget.label != null ? null : 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: primary
                    ? (_hover
                        ? ffAdapt(const Color(0xFFFFFFFF))
                        : ffAdapt(const Color(0xFFE8EEF4)))
                    : on
                        ? FfTokens.firebar
                            .withValues(alpha: widget.accent ? 0.2 : 0.12)
                        : (_hover
                            ? ffAdapt(const Color(0xFF1E2429))
                                .withValues(alpha: 0.7)
                            : (small
                                ? ffAdapt(const Color(0xFF121619))
                                    .withValues(alpha: 0.5)
                                : ffAdapt(const Color(0xFF171E27))
                                    .withValues(alpha: 0.55))),
                borderRadius:
                    BorderRadius.circular((widget.height ?? 54) < 44 ? 12 : 14),
                border: Border.all(
                  color: primary
                      ? Colors.transparent
                      : on
                          ? FfTokens.firebar
                              .withValues(alpha: widget.accent ? 0.7 : 0.45)
                          : FfTokens.nocturneLn2,
                ),
              ),
              child: widget.label != null
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.icon != null) ...[
                          Icon(widget.icon,
                              size: small ? 13 : 15, color: iconFg),
                          SizedBox(width: small ? 4 : 5),
                        ],
                        if (hug)
                          _label(fg, small)
                        else
                          Flexible(child: _label(fg, small)),
                      ],
                    )
                  : Icon(widget.icon, size: small ? 15 : 18, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clips [child] to a rounded rect and blurs what's behind it.
class _GlassClip extends StatelessWidget {
  const _GlassClip({
    required this.child,
    required this.radius,
    this.enabled = true,
  });

  final Widget child;
  final double radius;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: child,
      ),
    );
  }
}

AutoCaptionCheck? _autoCaptionCheck(CaptionV2Controller c) =>
    c.autoCaptionNeedsCheck
        ? AutoCaptionCheck(
            evidence: c.autoCaptionEvidence,
            onVerified: c.verifyAutoCaption,
            onUndo: c.undoAutoCaption,
          )
        : null;

/// Minimal Firebar: a simple card for the caption, period chips at the foot.
class _MinimalCaptionCard extends StatelessWidget {
  const _MinimalCaptionCard({
    required this.controller,
    this.compact = false,
    this.showChips = true,
    this.minLines,
    this.colorPicks = false,
  });

  final CaptionV2Controller controller;
  final bool showChips;

  /// Compact: room for at least this many lines, even when short.
  final int? minLines;

  /// Players and the verb in their own colours.
  final bool colorPicks;

  /// Sizes to the caption (no fixed height); chips beside the text.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final auto = _autoCaptionCheck(controller);
    final color = ffAdapt(const Color(0xFF13171A));
    return FfPanel(
      color: auto == null
          ? color
          : Color.alphaBlend(kAutoCaptionAmber.withValues(alpha: 0.10), color),
      rimColor: auto == null ? null : kAutoCaptionAmber.withValues(alpha: 0.85),
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (auto != null) ...[
              AutoCaptionNotice(check: auto),
              const SizedBox(height: 8),
            ],
            if (controller.showPersonalityField) ...[
              _MinimalPersonality(value: controller.personality),
              SizedBox(height: compact ? 8 : 10),
            ],
            if (compact)
              _MinimalCaptionLine(
                controller: controller,
                showChips: showChips,
                minLines: minLines,
                colorPicks: colorPicks,
              )
            else
              Expanded(
                child:
                    _MinimalCaptionLine(controller: controller, stacked: true),
              ),
          ],
        ),
      ),
    );
  }
}

/// Voice Bar verbs as an old-school drum: centred names on a wheel that
/// spins to the verb you say (or click), which sits big and violet in the
/// middle band.
class _VoiceVerbWheel extends StatefulWidget {
  const _VoiceVerbWheel({
    required this.controller,
    this.showTimingTabs = true,
    this.onPick,
  });

  final CaptionV2Controller controller;

  /// Pre-game / Game action / Post-game tabs over the list (Voice Bar).
  /// The Superbar has its period panel instead.
  final bool showTimingTabs;

  /// Picks a verb (Superbar: into the bar's chips). Defaults to selectVerb.
  final ValueChanged<String>? onPick;

  @override
  State<_VoiceVerbWheel> createState() => _VoiceVerbWheelState();
}

class _VoiceVerbWheelState extends State<_VoiceVerbWheel> {
  static const _violet = Color(0xFFB08CFF);

  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _rowKeys = {};
  String? _lastVerb;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Bring the picked verb into view if the list is longer than the rail.
  void _spinTo(String? verb) {
    final ctx = verb == null ? null : _rowKeys[verb]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final seen = <String>{};
    final verbs = [
      for (final v in (c.verbCatalog.byKey.values.toList()
        ..sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        )))
        // Verbs that don't fit the game timing (Pre / During / Post) hide.
        if (c.verbFitsTiming(v.key) && seen.add(v.label.toLowerCase())) v,
    ];
    final selected = c.selectedVerb;
    if (selected != _lastVerb) {
      _lastVerb = selected;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _spinTo(selected);
      });
    }
    // Which verb set is showing; click one to switch the game timing.
    Widget tab(String label, bool on, VoidCallback onTap) => Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: on ? _violet.withValues(alpha: 0.18) : null,
                border: Border.all(
                  color:
                      on ? _violet.withValues(alpha: 0.45) : Colors.transparent,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11.5,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  color: on ? _violet : const Color(0xFF7D858D),
                ),
              ),
            ),
          ),
        );
    final tabs = Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 6),
      child: Row(
        children: [
          tab('Pre-game', c.preGame, () => c.setPre(true)),
          const SizedBox(width: 4),
          tab('Game action', !c.preGame && !c.postGame, c.activateInning),
          const SizedBox(width: 4),
          tab('Post-game', c.postGame, () => c.setPost(true)),
        ],
      ),
    );
    final custom = c.customVerbPhrase.trim();
    // Custom: spoken words used as the action, exactly as said.
    final customRow = Tooltip(
      message: custom.isEmpty
          ? 'Say “custom” and then your own words'
          : 'Click to take the custom words out',
      child: InkWell(
        onTap: custom.isEmpty ? null : () => c.setCustomVerbPhrase(''),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: custom.isEmpty ? null : _violet.withValues(alpha: 0.16),
            border: Border.all(
              color: custom.isEmpty
                  ? const Color(0x22F1ECFA)
                  : _violet.withValues(alpha: 0.5),
            ),
          ),
          child: Text(
            custom.isEmpty ? 'Custom · say “custom …”' : 'Custom · $custom',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: custom.isEmpty ? FontWeight.w500 : FontWeight.w700,
              color: custom.isEmpty ? const Color(0xFF7D858D) : _violet,
            ),
          ),
        ),
      ),
    );
    if (verbs.isEmpty) return Column(children: [tabs, customRow]);
    return Column(children: [
      if (widget.showTimingTabs) tabs,
      customRow,
      Expanded(child: _listBody(c, verbs, selected)),
    ]);
  }

  /// Every verb in one flat list, sized to fit the rail when it can.
  Widget _listBody(
    CaptionV2Controller c,
    List<EffectiveVerb> verbs,
    String? selected,
  ) {
    return LayoutBuilder(builder: (context, box) {
      // Shrink rows (down to a readable floor) so the whole list shows.
      final rowH = (box.maxHeight / verbs.length).clamp(24.0, 40.0);
      final font = (rowH * 0.5).clamp(14.0, 19.0);
      final total = rowH * verbs.length;
      String letter(int k) =>
          verbs[k].label.isEmpty ? '' : verbs[k].label[0].toUpperCase();
      Widget rule() =>
          Container(width: 14, height: 1, color: const Color(0x33F1ECFA));
      final list = ListView.builder(
        controller: _scroll,
        itemCount: verbs.length,
        itemExtent: rowH,
        itemBuilder: (context, i) {
          final v = verbs[i];
          final on = v.key == selected;
          final pinned = v.key == c.pinnedVerb;
          // First verb of each letter carries the index mark.
          final starts = i == 0 || letter(i) != letter(i - 1);
          return GestureDetector(
            key: _rowKeys.putIfAbsent(v.key, GlobalKey.new),
            behavior: HitTestBehavior.opaque,
            // ⌘-click pins (or unpins) instead of just picking.
            onTap: () => HardwareKeyboard.instance.isMetaPressed
                ? c.toggleVerbPin(v.key, fromMenu: true)
                : (widget.onPick ?? c.selectVerb)(v.key),
            // Right-click pins (or unpins) too.
            onSecondaryTap: () => c.toggleVerbPin(v.key, fromMenu: true),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (on)
                  Positioned.fill(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 1),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        color: _violet.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                if (starts) ...[
                  Positioned(
                    left: 6,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          letter(i),
                          style: const TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0x99F1ECFA),
                          ),
                        ),
                        const SizedBox(width: 5),
                        rule(),
                      ],
                    ),
                  ),
                  Positioned(right: 6, child: rule()),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 34),
                  child: AnimatedScale(
                    scale: on ? 1.12 : 1,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutBack,
                    child: Text(
                      pinned ? '📌 ${v.label}' : v.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: font,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        color: on ? _violet : const Color(0xFFC9CED3),
                        shadows: on
                            ? [
                                Shadow(
                                  color: _violet.withValues(alpha: 0.8),
                                  blurRadius: 12,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
      // A short list sits in the middle of the column, not at its top.
      if (total >= box.maxHeight) return list;
      return Center(child: SizedBox(height: total, child: list));
    });
  }
}

/// The picked players and verb as chips; × takes one out of the caption.
class _PickChips extends StatelessWidget {
  const _PickChips({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final verb = c.customVerbPhrase.trim().isNotEmpty
        ? c.customVerbPhrase.trim()
        : (c.selectedVerb == null
            ? null
            : (c.verbDefinition(c.selectedVerb!)?.label ?? c.selectedVerb!));
    final players = List<RosterHit>.of(c.selectedPlayers);
    if (players.isEmpty && verb == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Just keep talking to build the caption — only players and verbs '
          'are picked up, other words are ignored',
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 11.5,
            color: ffAdapt(const Color(0xFF5C636A)),
          ),
        ),
      );
    }
    return ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final row in players) ...[
          _PickChip(
            label: [
              if ((row.player.jerseyNumber ?? '').trim().isNotEmpty)
                '#${row.player.jerseyNumber!.trim()}',
              row.player.fullName,
            ].join(' '),
            color: const Color(0xFFF7F8FA),
            tooltip: 'Take ${row.player.fullName} out',
            onRemove: () => c.setSelectedPlayers(
              c.selectedPlayers.where((r) => !identical(r, row)).toList(),
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (verb != null) ...[
          _PickChip(
            label: verb,
            color: _MinimalCaptionLine.verbColor,
            tooltip: 'Take the verb out',
            onRemove: c.clearSelectedVerb,
          ),
          const SizedBox(width: 6),
        ],
        // Start this caption over (same as saying "clear caption").
        Tooltip(
          message: 'Clear the caption and start over — or say “clear caption”',
          child: Center(
            child: InkWell(
              onTap: c.resetCurrentCaption,
              borderRadius: BorderRadius.circular(13),
              child: Container(
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0x33F1ECFA)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 13,
                      color: Color(0x99F1ECFA),
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Clear',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0x99F1ECFA),
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({
    required this.label,
    required this.color,
    required this.tooltip,
    required this.onRemove,
  });

  final String label;
  final Color color;
  final String tooltip;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.only(left: 10, right: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.1,
            ),
          ),
          const SizedBox(width: 2),
          Tooltip(
            message: tooltip,
            child: InkResponse(
              onTap: onRemove,
              radius: 12,
              child: SizedBox(
                width: 20,
                height: 20,
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: color.withValues(alpha: 0.75),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Minimal Firebar: a slim strip of thumbnails under the photo, the current
/// frame kept in the middle.
class _MinimalFilmstrip extends StatefulWidget {
  const _MinimalFilmstrip({
    required this.controller,
    this.vertical = false,
    this.width,
  });

  final CaptionV2Controller controller;

  /// Vertical only: panel width. Wide enough for more than one thumb a row,
  /// the thumbs fill it as a grid (rows of 2, 3…), biggest that fit.
  final double? width;

  /// A column of thumbs (beside the photo) instead of a row under it.
  final bool vertical;

  @override
  State<_MinimalFilmstrip> createState() => _MinimalFilmstripState();
}

class _MinimalFilmstripState extends State<_MinimalFilmstrip> {
  static const double _h = 58;
  static const double _gap = 6;

  /// Thumb height in the vertical column (width follows, 128:86).
  static const double _vh = 64;
  static const double vWidth = _vh * 128 / 86;

  /// Thumbs per row in the vertical panel.
  int get _cols {
    final w = widget.width;
    if (!widget.vertical || w == null) return 1;
    return math.max(1, ((w + _gap) / (150 + _gap)).floor());
  }

  /// Thumb height in the vertical panel (fills the width, 128:86).
  double get _thumbH {
    final w = widget.width;
    if (!widget.vertical || w == null) return widget.vertical ? _vh : _h;
    final cols = _cols;
    final tw = (w - _gap * (cols - 1)) / cols;
    return tw * 86 / 128;
  }

  double get _extent => widget.vertical ? _thumbH + _gap : _h * 128 / 86 + _gap;

  ScrollController? _scroll;
  int? _centred;

  ScrollController get _ctrl => _scroll ??= ScrollController();

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _MinimalFilmstrip old) {
    super.didUpdateWidget(old);
    if (old.vertical != widget.vertical || old.width != widget.width) {
      _centred = null;
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    _centred = null;
  }

  void _centre(int index, double viewport, {bool animate = true}) {
    if (_centred == index) return;
    _centred = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_ctrl.hasClients) {
        // Not laid out yet: try again on the next build.
        _centred = null;
        return;
      }
      final pos = _ctrl.position;
      final target = (index * _extent - (viewport - _extent) / 2)
          .clamp(0.0, pos.maxScrollExtent);
      if (animate) {
        _ctrl.animateTo(
          target,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      } else {
        _ctrl.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final paths = c.imagePaths;
    final current = c.currentIndex;
    final vertical = widget.vertical;
    final cols = _cols;
    final th = _thumbH;
    final rows = (paths.length / cols).ceil();
    Widget thumb(int i) {
      final selected = i == current;
      return AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: selected ? 1 : 0.6,
        child: _BigPictureThumb(
          path: paths[i],
          height: th,
          controller: c,
          vertical: false,
          selected: selected,
          onTap: () {
            if (selected) return;
            c.clearSelectedImagePaths();
            c.goToIndex(i);
          },
        ),
      );
    }

    return SizedBox(
      height: vertical ? null : _h,
      width: vertical ? (widget.width ?? vWidth) : null,
      child: LayoutBuilder(builder: (context, box) {
        _centre(
          vertical ? current ~/ cols : current,
          vertical ? box.maxHeight : box.maxWidth,
          animate: _centred != null,
        );
        return ShaderMask(
          // Soft fade at both ends.
          shaderCallback: (rect) => LinearGradient(
            begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
            end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
            colors: [
              ffAdapt(const Color(0x00000000)),
              ffAdapt(const Color(0xFF000000)),
              ffAdapt(const Color(0xFF000000)),
              ffAdapt(const Color(0x00000000)),
            ],
            stops: [0, 0.04, 0.96, 1],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: ScrollConfiguration(
            behavior:
                ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: ListView.builder(
              controller: _ctrl,
              scrollDirection: vertical ? Axis.vertical : Axis.horizontal,
              itemExtent: _extent,
              itemCount: vertical ? rows : paths.length,
              itemBuilder: (context, i) {
                if (vertical) {
                  // One row of [cols] thumbs.
                  return Padding(
                    padding: const EdgeInsets.only(bottom: _gap),
                    child: Row(
                      children: [
                        for (var k = 0; k < cols; k++) ...[
                          if (k > 0) const SizedBox(width: _gap),
                          Expanded(
                            child: i * cols + k < paths.length
                                ? thumb(i * cols + k)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  );
                }
                final selected = i == current;
                return Padding(
                  padding: vertical
                      ? const EdgeInsets.only(bottom: _gap)
                      : const EdgeInsets.only(right: _gap),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: selected ? 1 : 0.55,
                    child: _BigPictureThumb(
                      path: paths[i],
                      height: vertical ? _vh : _h,
                      controller: c,
                      vertical: false,
                      selected: selected,
                      onTap: () {
                        if (selected) return;
                        c.clearSelectedImagePaths();
                        c.goToIndex(i);
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
      }),
    );
  }
}

/// Personality (the people in the photo) at the top of the caption card.
class _MinimalPersonality extends StatelessWidget {
  const _MinimalPersonality({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    final names = value
        .split(RegExp(r'[;,]'))
        .map((n) => n.trim())
        .where((n) => n.isNotEmpty)
        // Semicolons, as Getty's Personality field stores them.
        .join(';');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          'PERSONALITY',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: ffAdapt(const Color(0xFF4A5057)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Tooltip(
            message: names,
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              names.isEmpty ? '—' : names,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: names.isEmpty
                    ? ffAdapt(const Color(0xFF4A5057))
                    : ffAdapt(const Color(0xFFDCE1E6)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Admin: confirm, then wipe Caption / Personality / Keywords from every
/// photo in the set (for testing).
Future<void> _confirmAdminWipe(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  final count = controller.imagePaths.length;
  final ok = await showAppConfirmDialog(
    context: context,
    title: 'Wipe all captions?',
    message: 'Removes the caption, personality and keywords from all $count '
        'photos in this set — written to the files on disk — and marks them '
        'Needs caption. This can’t be undone.',
    confirmLabel: 'Wipe $count photos',
  );
  if (ok != true || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (_) => _AdminWipeProgressDialog(controller: controller),
  );
}

/// Progress bar while the wipe runs, then "Done" with the count.
class _AdminWipeProgressDialog extends StatefulWidget {
  const _AdminWipeProgressDialog({required this.controller});

  final CaptionV2Controller controller;

  @override
  State<_AdminWipeProgressDialog> createState() =>
      _AdminWipeProgressDialogState();
}

class _AdminWipeProgressDialogState extends State<_AdminWipeProgressDialog> {
  late final int _total = widget.controller.imagePaths.length;
  int _done = 0;
  int? _wiped;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final wiped = await widget.controller.adminWipeAllCaptions(
      onProgress: (done, total) {
        if (mounted) setState(() => _done = done);
      },
    );
    if (mounted) setState(() => _wiped = wiped);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final finished = _wiped != null;
    final failed = finished ? _total - _wiped! : 0;
    final progress = _total == 0 ? 1.0 : _done / _total;
    TextStyle style(double size, Color color,
            [FontWeight w = FontWeight.w500]) =>
        TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: size,
          fontWeight: w,
          color: color,
          height: 1.35,
        );
    return PopScope(
      canPop: finished,
      // Frosted glass — same recipe as the confirm dialog before it.
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: _wipeGlass(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      finished
                          ? (failed == 0
                              ? Icons.check_circle_rounded
                              : Icons.error_outline_rounded)
                          : PhosphorIconsRegular.eraser,
                      size: 20,
                      color: finished
                          ? (failed == 0
                              ? FfTokens.sessionOk
                              : const Color(0xFFF5A524))
                          : t.text,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      finished ? 'Wipe done' : 'Wiping captions…',
                      style: style(16, t.text, FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: progress),
                    duration: const Duration(milliseconds: 200),
                    builder: (context, v, _) => LinearProgressIndicator(
                      value: v,
                      minHeight: 8,
                      backgroundColor: t.text.withValues(alpha: 0.08),
                      color: finished && failed == 0
                          ? FfTokens.sessionOk
                          : t.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  finished
                      ? (failed == 0
                          ? 'Caption, personality and keywords wiped on all '
                              '$_wiped photos. They’re marked Needs caption.'
                          : 'Wiped $_wiped of $_total photos. $failed '
                              'couldn’t be written (locked or missing).')
                      : '$_done of $_total photos',
                  style: style(13, t.textSecondary),
                ),
                if (finished) ...[
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: AppDialogFfStyle(
                      enabled: true,
                      child: ElevatedGreyButton(
                        label: 'OK',
                        fontSize: 11,
                        isPrimary: true,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _wipeGlass({required EdgeInsets padding, required Widget child}) {
    final radius = BorderRadius.circular(16);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: ffAdapt(const Color(0xFF161C25)).withValues(alpha: 0.62),
              borderRadius: radius,
              border: Border.all(
                color: ffAdapt(Colors.white).withValues(alpha: 0.08),
              ),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}
