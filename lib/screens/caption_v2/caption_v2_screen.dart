import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../photo_edit/photo_edit_panel.dart';
import '../../photo_edit/photo_edit_session.dart';
import '../../services/admin_service.dart';
import '../../services/incoming_files_service.dart';
import '../../services/verb_admin_choice.dart';
import '../../services/auth_service.dart';
import '../../services/mlb_api_service.dart';
import '../../flo_layout_constants.dart';
import '../../theme/ff_tokens.dart';
import '../../widgets/admin_screen.dart';
import '../../widgets/app_styled_dialogs.dart';
import '../../widgets/caption_layout_builder_dialog.dart';
import '../../widgets/oriented_file_preview.dart';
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
import 'player_code_key_handler.dart';
import '../../services/mac_menu_bridge.dart';
import '../../services/mac_spell_check_service.dart';
import '../../services/preferences_service.dart';
import '../../services/flofile_storage_service.dart';
import '../../services/bluetooth_remote/bluetooth_remote_client.dart';
import '../../services/bluetooth_remote/bluetooth_remote_host.dart';
import '../../services/bluetooth_remote/remote_protocol.dart';
import 'mobile/mobile_bluetooth_remote.dart';
import 'mobile/mobile_caption_workspace.dart';
import 'mobile/mobile_card_ingest_page.dart';
import 'mobile/mobile_edit_photo.dart';
import 'mobile/mobile_phone_frame.dart';
import 'mobile/mobile_settings.dart';
import 'mobile/mobile_start_screen.dart';
import 'mobile/mobile_design.dart';
import 'widgets/caption_strip.dart';
import 'widgets/frame_status_dot.dart';
import 'widgets/freeform_pill.dart';
import 'widgets/ftp_active_dialog.dart';
import 'widgets/ftp_history_dialog.dart';
import 'widgets/mobile_photo_filmstrip.dart';
import 'widgets/shortcuts_menu.dart';
import 'widgets/transmit_dock.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import '../../widgets/top_toast.dart';

/// Caption V2 screen — full layout + behaviour behind `CAPTION_V2`.
class CaptionV2Screen extends StatefulWidget {
  const CaptionV2Screen({super.key});

  @override
  State<CaptionV2Screen> createState() => _CaptionV2ScreenState();
}

enum DesktopLayoutMode { captioning, bigPicture }

enum _BigPictureBrowseScope { all, toCaption, captioned, toFtp, ftp }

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
  static const _jerseyShortcutChannel =
      MethodChannel('caption_writer/jersey_shortcuts');
  PageController? _pageController;
  String? _lastObservedStatus;
  int _lastShownTipId = 0;
  double? _photoWidth;
  double? _captionBoxHeight;
  final _captionMeasureKey = GlobalKey();
  Timer? _jerseyBufferTimer;
  String _jerseyBuffer = '';
  bool? _jerseyBufferIsHome;
  late final PlayerCodeKeyHandler _playerCodes = PlayerCodeKeyHandler(
    controller: _controller,
    onSelected: ({required bool isHome}) => _setColumnFocus(isHome ? 0 : 2),
    onBufferChanged: (_) {
      if (mounted) setState(() {});
    },
    onErrorChanged: (_) {
      if (mounted) setState(() {});
    },
  );
  bool _burstSaveDialogOpen = false;
  StreamSubscription<List<String>>? _incomingFilesSub;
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

  /// Set when the moon-land finale hands off; the workspace fades in once.
  bool _revealFromLand = false;
  final ValueNotifier<DesktopLayoutMode> _desktopLayoutMode =
      ValueNotifier(DesktopLayoutMode.captioning);
  _BigPictureBrowseScope _bigPictureScope = _BigPictureBrowseScope.all;
  _BigPictureBrowseSort _bigPictureSort =
      _BigPictureBrowseSort.captureAscending;
  int _captionFocusRequest = 0;
  bool? _lastRemoteConnected;

  /// Enter Big Picture once the session is ready after a remote open.
  bool _pendingBigPictureForRemote = false;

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
    FocusManager.instance.addListener(_syncNativeJerseyShortcuts);
    _jerseyShortcutChannel.setMethodCallHandler(_handleNativeShortcut);
    _syncNativeJerseyShortcuts();
    _installMacMenuHandlers();
    _installIncomingFilesListener();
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
    MacMenuBridge.onCloseSession = () => unawaited(_menuNewSession());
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

  Future<void> _menuNewSession() async {
    if (!mounted) return;
    if (!_controller.sessionReady) return;
    final startNew = await showAppConfirmDialog(
      context: context,
      title: 'New session',
      message: 'Leave this caption session and start a new one?',
      cancelLabel: 'Cancel',
      confirmLabel: 'New session',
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

  void _onController() {
    if (!mounted) return;
    final sessionReady = _controller.sessionReady;
    final sessionLoading = _controller.sessionLoading;
    if (sessionLoading && !_controller.awaitingJerseyColors) {
      // Continuous boot rocket: leave the corner and cruise while we load.
      if (!_sessionHadRocket) {
        FloLoadingRocket.beginSessionCruise();
      }
      _sessionHadRocket = true;
    }
    if (_wasSessionLoading &&
        !sessionLoading &&
        _sessionHadRocket &&
        !_sessionRocketDeparting) {
      _sessionRocketDeparting = true;
      if (FloLoadingRocket.hasActive) {
        FloLoadingRocket.beginSessionLand(onDone: () {
          if (!mounted) return;
          setState(() {
            _revealFromLand = true;
            _sessionRocketDeparting = false;
            _sessionHadRocket = false;
          });
        });
      }
    }
    if (!sessionLoading && !_sessionRocketDeparting) {
      _sessionHadRocket = false;
    }
    _wasSessionLoading = sessionLoading;
    if (_wasSessionReady && !sessionReady) {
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
      if (BluetoothRemoteHost.instance.isConnected ||
          _pendingBigPictureForRemote) {
        unawaited(_enterBigPictureForRemote());
      } else {
        _desktopLayoutMode.value = DesktopLayoutMode.captioning;
      }
    }
    _wasSessionReady = sessionReady;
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
    _jerseyBufferTimer?.cancel();
    _playerCodes.dispose();
    unawaited(_incomingFilesSub?.cancel());
    _incomingFilesSub = null;
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    GestureBinding.instance.pointerRouter
        .removeGlobalRoute(_onGlobalPointerEvent);
    FocusManager.instance.removeListener(_syncNativeJerseyShortcuts);
    _jerseyShortcutChannel.setMethodCallHandler(null);
    MacMenuBridge.clearSessionHandlers();
    unawaited(_setNativeJerseyShortcutsEnabled(true));
    unawaited(PreferencesService.getInstance().then((prefs) {
      prefs.applicationModesRevision.removeListener(_syncBluetoothRemoteHost);
    }));
    BluetoothRemoteHost.instance.removeListener(_onBluetoothRemoteHostChanged);
    FloLaunchRoot.hubStarfield.removeListener(_onHubStarfieldChanged);
    unawaited(_stopHubRemoteProbe());
    unawaited(BluetoothRemoteClient.instance.shutdown());
    _desktopLayoutMode.dispose();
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

  Future<void> _loadDesktopLayoutPreference() async {
    if (_phoneUi) return;
    final prefs = await PreferencesService.getInstance();
    final saved = await prefs.getDesktopCaptionLayoutMode();
    if (!mounted) return;
    _desktopLayoutMode.value = saved == DesktopLayoutMode.bigPicture.name
        ? DesktopLayoutMode.bigPicture
        : DesktopLayoutMode.captioning;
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
    // Big Picture Save/FTP follow selection — never carry a sticky select-all.
    if (mode == DesktopLayoutMode.bigPicture) {
      _controller.clearSelectedImagePaths();
      unawaited(_controller.reclassifyAllFolderCaptions());
    }
    _desktopLayoutMode.value = mode;
    if (persist) {
      final prefs = await PreferencesService.getInstance();
      await prefs.saveDesktopCaptionLayoutMode(mode.name);
    }
    if (mounted) setState(() {});
  }

  void _onRemoteOpenedFromPhone() {
    debugPrint('REMOTE: phone opened remote (phoneUi=$_phoneUi)');
    if (_phoneUi) return;
    unawaited(_enterBigPictureForRemote());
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
    if (!wasVisual && mounted) _showRemoteVisualNotice();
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
    // previous == null is the first pair this launch — still enter Big Picture.
    final becameConnected = connected && previous != true;
    final becameDisconnected = !connected && previous == true;
    if (!becameConnected && !becameDisconnected) return;
    if (becameDisconnected) {
      _pendingBigPictureForRemote = false;
      host.remoteView.value = null;
      unawaited(() async {
        final prefs = await PreferencesService.getInstance();
        if (!await prefs.getBigPictureOnRemoteConnect()) return;
        await _setDesktopLayoutMode(DesktopLayoutMode.captioning);
      }());
      return;
    }
    unawaited(_enterBigPictureForRemote());
  }

  Future<void> _setNativeJerseyShortcutsEnabled(bool enabled) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _jerseyShortcutChannel.invokeMethod<void>('setEnabled', enabled);
    } on MissingPluginException {
      // Widget tests and non-native embedders do not install this channel.
    } on PlatformException {
      // Keyboard shortcuts continue through Flutter's shortcut manager.
    }
  }

  void _syncNativeJerseyShortcuts() {
    unawaited(
      _setNativeJerseyShortcutsEnabled(!captionV2FocusIsEditable()),
    );
  }

  Future<void> _handleNativeShortcut(MethodCall call) async {
    if (!mounted || captionV2FocusIsEditable()) return;
    final args = call.arguments;
    if (args is! Map) return;
    final digit = int.tryParse(args['digit']?.toString() ?? '');
    if (digit == null || digit < 0 || digit > 9) return;
    if (call.method == 'verbDigit') {
      _applyShiftNumber(digit == 0 ? 10 : digit);
    } else if (call.method == 'jerseyDigit') {
      _queueJerseyDigit(digit, isHome: args['isHome'] == true);
    }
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
    if (_handlePlayerCodeKey(event)) return true;
    // Tab / Space outside the Shortcuts focus tree (same pattern as save).
    if (_handleTeamColumnHardwareKey(event)) return true;

    if (_controller.searchOpen) return false;
    if (event is! KeyUpEvent || _jerseyBuffer.isEmpty) return false;
    final key = event.logicalKey;
    final modifierReleased = key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.altGraph;
    if (modifierReleased) _flushJerseyBuffer();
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
      _controller.backspaceFirebarChip();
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

  /// Global ⌘↵ / ⌘S / Shift+Enter / ⌘⇧Enter / ⌘E / ⌘U / ⌘B.
  ///
  /// ⌘Enter, ⌘S, and Shift+Enter save & next. ⌘⇧Enter saves & previous.
  /// With FTP on, ⌘E (or ⌘U) saves and FTPs. Plain Enter applies the Firebar line.
  /// Flutter [Shortcuts] only fire when focus is inside that subtree; this
  /// handler still works when focus is in a text field, drum lane, or lost.
  /// Save buttons / photo arrows: same as the shortcut, plus a title-bar
  /// hint naming the shortcut (see CaptionV2Controller.noteMouseAction).
  Future<void> _mouseSaveNext() {
    _controller.noteMouseAction(ShortcutTip.saveNext);
    return _saveAndNext();
  }

  Future<void> _mouseSavePrevious() {
    _controller.noteMouseAction(ShortcutTip.savePrevious);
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

    // ⌘↵ / ⌘S / ⇧↵ → save; ⌘⇧↵ → save & prev; ⌘E / ⌘U → FTP; ⌘B → burst.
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

  void _queueJerseyDigit(int digit, {required bool isHome}) {
    _playerCodes.clear();
    if (_jerseyBufferIsHome != null && _jerseyBufferIsHome != isHome) {
      _flushJerseyBuffer();
    }
    _jerseyBufferIsHome = isHome;
    _jerseyBuffer += '$digit';
    _jerseyBufferTimer?.cancel();
    _jerseyBufferTimer = Timer(
      const Duration(milliseconds: 650),
      _flushJerseyBuffer,
    );
  }

  void _flushJerseyBuffer() {
    _jerseyBufferTimer?.cancel();
    final jersey = _jerseyBuffer;
    final isHome = _jerseyBufferIsHome;
    _jerseyBuffer = '';
    _jerseyBufferIsHome = null;
    if (!mounted || jersey.isEmpty || isHome == null) return;
    final prefix = isHome ? 'h' : 'v';
    if (_controller.selectPlayerByCode('$prefix$jersey')) {
      _setColumnFocus(isHome ? 0 : 2);
    }
  }

  /// Type `h`/`v` then digits (e.g. h34) anywhere on the caption screen.
  /// Works with Firebar focused when its query is empty.
  bool _handlePlayerCodeKey(KeyEvent event) {
    final handled = _playerCodes.handle(
      event,
      sessionReady: _controller.sessionReady,
      sessionLoading: _controller.sessionLoading,
      searchFocused: _searchFocus.hasFocus,
      searchQuery: _controller.searchQuery,
      editableFocused: captionV2FocusIsEditable(),
      photoEditing: _photoEdit.editing || _photoEdit.cropping,
    );
    if (handled) {
      _jerseyBufferTimer?.cancel();
      _jerseyBuffer = '';
      _jerseyBufferIsHome = null;
    }
    return handled;
  }

  void _applyShiftNumber(int number) {
    final selected = _controller.selectedVerb;
    if (selected == 'Home Run' && number >= 1 && number <= 4) {
      if (number == 4 && _controller.verbDefinition('Grand Slam') != null) {
        _controller.selectVerb('Grand Slam');
      } else {
        _controller.setRbi(number);
      }
      return;
    }
    if (selected != null &&
        _controller.verbNeedsRbi(selected) &&
        number >= 1 &&
        number <= 3) {
      _controller.setRbi(number);
      return;
    }
    if (selected != null &&
        _controller.verbNeedsBase(selected) &&
        number >= 1 &&
        number <= 4) {
      _controller.setSelectedBase(
        const {1: '1B', 2: '2B', 3: '3B', 4: 'Home'}[number],
      );
      return;
    }
    final verbs = _controller.verbsInCategory;
    if (number >= 1 && number <= verbs.length) {
      _controller.selectVerb(verbs[number - 1]);
    }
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
    _searchText.clear();
    _controller.setSearchQuery('');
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
                  foregroundColor: Colors.white,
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
          _controller.goToFrameAfter(path, keepSearchOpen: keepFirebar);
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

  Future<void> _openMobileIngestFromHub(BuildContext context) async {
    final folder = _controller.sessionFolderPath;
    if (folder == null || folder.isEmpty) {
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
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileCardIngestPage(controller: _controller),
      ),
    );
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
                unawaited(_setDesktopLayoutMode(mode)),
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
      final showJersey = c.sessionLoading && !landing && c.awaitingJerseyColors;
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
              showJersey
                  ? _JerseyColorGate(controller: c, tokens: t)
                  : _SessionLoadingPane(
                      tokens: t,
                      label: c.sessionLoadingLabel ?? 'Loading…',
                      progress: c.sessionLoadProgress,
                      depart: landing,
                      useSharedRocket: sharedRocket,
                      onDeparted: () {
                        if (!mounted) return;
                        setState(() {
                          _sessionRocketDeparting = false;
                          _sessionHadRocket = false;
                        });
                      },
                      onStop: landing
                          ? null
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
              return ColoredBox(
                color: clearBg ? Colors.transparent : FfTokens.nocturneBg,
                child: loading,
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
                final clearBg = overStarfield && (phoneHub || desktopHub);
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
                    setup = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ColoredBox(
                          color: FfTokens.sessionBg,
                          child: SizedBox(
                            height: 40,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: TextButton.icon(
                                  onPressed: () {
                                    setState(
                                      () => _desktopCaptionSetup = false,
                                    );
                                  },
                                  icon: const Icon(
                                    PhosphorIconsRegular.caretLeft,
                                    size: 18,
                                    color: FfTokens.sessionTx,
                                  ),
                                  label: const Text(
                                    'Past games',
                                    style: TextStyle(
                                      fontFamily: FfTokens.fontFamily,
                                      fontWeight: FontWeight.w600,
                                      color: FfTokens.sessionTx,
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
          ApplyLastComboIntent: CaptionV2GuardedAction<ApplyLastComboIntent>(
            onInvoke: (_) {
              c.applyLastUsed();
              unawaited(_saveAndNext());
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
          FocusVerbsIntent: CallbackAction<FocusVerbsIntent>(
            onInvoke: (intent) {
              if (captionV2FocusIsEditable()) return null;
              if (_phoneUi || _desktopBigPicture) return null;
              _focusVerbsColumn();
              return null;
            },
          ),
          ShiftNumberIntent: CaptionV2GuardedAction<ShiftNumberIntent>(
            onInvoke: (intent) {
              _applyShiftNumber(intent.number);
              return null;
            },
          ),
          JerseyDigitIntent: CaptionV2GuardedAction<JerseyDigitIntent>(
            onInvoke: (intent) {
              if (c.singleTeamMode && !intent.isHome) return null;
              _queueJerseyDigit(intent.digit, isHome: intent.isHome);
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
                          buildDesktop: (width) =>
                              _buildDesktopWorkspace(c, t, width),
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
    return ColoredBox(color: t.bg, child: child);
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
    const pad = 4.0;
    const bottomPad = 2.0;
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
    // Near-black ground behind grey cards — same as Big Picture / remote.
    return ColoredBox(
      color: FfTokens.nocturneDeep,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(pad, 0, pad, bottomPad),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: photoWidth,
              child: Stack(
                children: [
                  PhotoColumn(
                    key: const ValueKey('photo-column-preview-60'),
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
                _photoWidth =
                    (photoWidth + delta).clamp(minPhotoWidth, maxPhotoWidth);
              }),
              onReset: () => setState(() => _photoWidth = null),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      _resizableCaption(c),
                      if (_playerCodes.buffer.isNotEmpty ||
                          _playerCodes.errorMessage != null)
                        Positioned(
                          right: 8,
                          bottom: 18,
                          child: _PlayerCodeBox(
                            code: _playerCodes.buffer,
                            error: _playerCodes.errorMessage,
                          ),
                        ),
                    ],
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
                  _buildSearchBlock(c),
                  const SizedBox(height: 6),
                  Expanded(
                    child: _DesktopBody(
                      controller: c,
                      gap: _gap,
                      onEditRosters: _editRosters,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileWorkspace(CaptionV2Controller c) {
    final pageController = _pageController;
    if (pageController == null) return const SizedBox.shrink();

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
  }) {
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
            )
          : SizedBox(
              height: height + absorbedGrip,
              child: _buildCaptionStrip(
                c,
                inningStepperOnly: inningStepperOnly,
                fillHeight: true,
                resizeGrip: grip,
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

    return CaptionStrip(
      leading: '',
      chips: const [],
      trailing: '',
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
      headerActions: FreeformPill(
        on: c.freeformMode,
        onTap: toggleFreeform,
        height: 24,
      ),
      fullCaption: captionText,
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
      inning: c.inning,
      regulationCount: c.timingRegulationCount,
      maxInning: c.timingMaxInning,
      segmentPrefix: c.supportsTimingHalves ? 'Q' : null,
      selectedHalf: c.timingHalf,
      quarterMode: c.timingByQuarter,
      onQuarterModeChanged: inningStepperOnly || !c.supportsTimingHalves
          ? null
          : c.setTimingByQuarter,
      onHalfSelected:
          inningStepperOnly || !c.supportsTimingHalves ? null : c.setTimingHalf,
      extraLabel: c.sport.toLowerCase() == 'soccer'
          ? 'ET'
          : (c.sport.toLowerCase() == 'baseball' ? 'X' : 'OT'),
      onInningSelected: inningStepperOnly ? null : c.setInning,
      preSelected: c.preGame,
      postSelected: c.postGame,
      onInningDecrement: () => c.bumpInning(-1),
      onInningIncrement: () => c.bumpInning(1),
      inningDisabled: c.preGame || c.postGame,
      onInningActivate: c.activateInning,
      timingPhraseEnabled: c.includeTimingPhrase,
      onTimingPhraseEnabledChanged: c.setIncludeTimingPhrase,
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

/// Floating buffer while typing `h34` / `v88`, or a brief unknown-code error.
class _PlayerCodeBox extends StatelessWidget {
  const _PlayerCodeBox({required this.code, this.error});

  final String code;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final isError = error != null && error!.isNotEmpty;
    final label = isError ? error! : code;
    return Material(
      elevation: 4,
      color: isError ? FfTokens.danger : FfTokens.firebar,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            letterSpacing: 0.5,
          ),
        ),
      ),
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
              const PhosphorIcon(
                PhosphorIconsRegular.warning,
                size: 14,
                color: FfTokens.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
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
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
        onDoubleTap: onReset,
        child: Tooltip(
          message: 'Drag to resize the preview. Double-click to reset.',
          waitDuration: const Duration(milliseconds: 400),
          child: SizedBox(
            width: 22,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: 10),
                const SizedBox(
                  width: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: FfTokens.sessionLn2,
                      borderRadius: BorderRadius.all(Radius.circular(1)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Flutter controls drawn into the macOS unified title bar.
class _UnifiedTitleBar extends StatelessWidget {
  const _UnifiedTitleBar({
    required this.controller,
    required this.onResetSession,
    required this.desktopLayoutMode,
    required this.onDesktopLayoutModeChanged,
    this.onToggleMobileLayout,
  });

  final CaptionV2Controller controller;
  final VoidCallback onResetSession;
  final ValueNotifier<DesktopLayoutMode> desktopLayoutMode;
  final ValueChanged<DesktopLayoutMode> onDesktopLayoutModeChanged;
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
          color: FfTokens.nocturneBg,
          child: Container(
            height: kFloUnifiedTitleBarHeight + topInset,
            padding: EdgeInsets.only(top: topInset),
            decoration: BoxDecoration(
              color: FfTokens.nocturneBg,
              border: Border(
                bottom: BorderSide(
                  color: FfTokens.nocturneTx.withValues(alpha: 0.08),
                ),
              ),
            ),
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
                _TitleRemoteReadyButton(controller: controller),
                const SizedBox(width: 12),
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
    const style = TextStyle(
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
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF323A43), Color(0xFF262D35)],
            ),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: FfTokens.nocturneLn2),
            // Raised keycap: a hard 2px "key side" under the cap.
            boxShadow: const [
              BoxShadow(color: Color(0xFF0B0E10), offset: Offset(0, 2)),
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
            : (warn ? const Color(0xFF2A2716) : const Color(0xFF17271F)),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: !phone
              ? FfTokens.nocturneAccentEdge
              : (warn ? FfTokens.sessionWarnRing : const Color(0x4D7FD6A0)),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x59000000),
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
            const Text(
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
      decoration: BoxDecoration(
        color: FfTokens.nocturneBg,
        border: Border(
          bottom: BorderSide(
            color: FfTokens.nocturneTx.withValues(alpha: 0.08),
          ),
        ),
      ),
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
      decoration: BoxDecoration(
        color: FfTokens.nocturneBg,
        border: Border(
          bottom: BorderSide(
            color: FfTokens.nocturneTx.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              headerTitle ?? 'New session',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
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

    Widget teamStack(String micro, String code) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            micro,
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 8,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              height: 1,
              color: FfTokens.nocturneT3,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            code,
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              height: 1,
              color: FfTokens.nocturneTx,
            ),
          ),
        ],
      );
    }

    return Tooltip(
      message: enabled
          ? 'Search this game on Google'
          : 'Pick teams to search for game info',
      waitDuration: const Duration(milliseconds: 350),
      child: _TitleHoverChip(
        height: 28,
        padding: const EdgeInsets.fromLTRB(4, 2, 6, 2),
        onTap: enabled
            ? () => unawaited(_openGameGoogleSearch(controller))
            : () {},
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            teamStack('AWAY', awayLabel),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '@',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  color: FfTokens.nocturneT3,
                ),
              ),
            ),
            teamStack('HOME', homeLabel),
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
  }
}

/// Single desktop title-bar control for the phone remote.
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

  static const _accentBright = Color(0xFF5A8EAB);
  static const _connectedIcon = Color(0xFFCFE7F3);
  static const _waitingText = Color(0xFF8EC8E6);
  static const _offDot = Color(0xFF5A636B);
  static const _spinnerTrack = Color(0xFF3A434B);
  static const _connectedTop = Color(0xFF1B2A33);
  static const _connectedBottom = Color(0xFF152027);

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
            ? (_hover ? const Color(0xFF332F1A) : const Color(0xFF2A2716))
            : (_hover ? FfTokens.nocturneHv : FfTokens.nocturneEl);
    final borderColor = connected
        ? FfTokens.nocturneAccentEdge
        : (dropped ? FfTokens.sessionWarnRing : FfTokens.nocturneLn);
    final pillRingColor =
        connected ? _connectedBottom : (pillFill ?? FfTokens.nocturneEl);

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
                    ? const LinearGradient(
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
                        ? const Center(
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
                  const Text(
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
                    const SizedBox(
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
                    const Text(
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

/// Account-menu hairline between item groups.
class _AccountMenuDivider extends StatelessWidget {
  const _AccountMenuDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      child: SizedBox(
        height: 1,
        width: double.infinity,
        child: ColoredBox(color: FfTokens.nocturneLn),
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
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: const TextStyle(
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

class _AccountMenuSegSwitch extends StatelessWidget {
  const _AccountMenuSegSwitch({
    required this.segments,
    this.denseWell = false,
  });

  final List<_AccountMenuSeg> segments;
  final bool denseWell;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: denseWell ? const Color(0xFF0F1316) : const Color(0xFF13171B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FfTokens.nocturneLn),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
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

class _AccountMenuNewSessionButton extends StatefulWidget {
  const _AccountMenuNewSessionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_AccountMenuNewSessionButton> createState() =>
      _AccountMenuNewSessionButtonState();
}

class _AccountMenuNewSessionButtonState
    extends State<_AccountMenuNewSessionButton> {
  bool _hover = false;
  bool _pressed = false;

  static const _rest = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF22343F), Color(0xFF16222A)],
  );

  static const _hoverGrad = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF2A4050), Color(0xFF1A2A34)],
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: _pressed || _hover ? _hoverGrad : _rest,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: FfTokens.nocturneAc),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  PhosphorIconsBold.plus,
                  size: 14,
                  color: Color(0xFF9FC7DB),
                ),
                SizedBox(width: 8),
                Text(
                  'New session…',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1,
                    color: FfTokens.nocturneTx,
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
              color: _hover ? FfTokens.nocturneHv : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: _hover ? FfTokens.nocturneLn : Colors.transparent,
              ),
            ),
            child: widget.child,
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
  final MenuController _adminMenu = MenuController();
  bool _adminMenuOpen = false;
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

  String _initials(User? user) {
    final name = user?.displayName?.trim() ?? '';
    if (name.isNotEmpty) {
      final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
      final letters = parts.map((p) => p[0]).take(2).join();
      if (letters.isNotEmpty) return letters.toUpperCase();
    }
    final local = (user?.email ?? '').split('@').first.trim();
    if (local.length >= 2) return local.substring(0, 2).toUpperCase();
    if (local.isNotEmpty) return local.toUpperCase();
    return '?';
  }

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
                  color: const Color(0xFFCFE7F3),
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
      required IconData icon,
      String? shortcut,
      Color? color,
      Color? iconColor,
      bool closeOnActivate = true,
      Widget? trailing,
      double height = 32,
      double fontSize = 13.5,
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
            EdgeInsets.symmetric(horizontal: 8),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          overlayColor: const WidgetStatePropertyAll(FfTokens.nocturneHv),
        ),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              Icon(icon, size: 16, color: ic),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w500,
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

    final showLayout = widget.desktopLayoutMode != null &&
        widget.onDesktopLayoutModeChanged != null;
    final layoutMode = widget.desktopLayoutMode?.value;
    final isVisual = layoutMode == DesktopLayoutMode.bigPicture;

    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 6),
      consumeOutsideTap: true,
      style: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(FfTokens.nocturneSf),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(18),
        padding: WidgetStatePropertyAll(EdgeInsets.all(6)),
        minimumSize: WidgetStatePropertyAll(Size(296, 0)),
        maximumSize: WidgetStatePropertyAll(Size(296, double.infinity)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
            side: BorderSide(color: FfTokens.nocturneLn2),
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
                    color: active ? FfTokens.nocturneHv : FfTokens.nocturneEl,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color:
                          active ? FfTokens.nocturneLn2 : FfTokens.nocturneLn,
                    ),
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
                        style: const TextStyle(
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
                        style: const TextStyle(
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
                  child: const Row(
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
        if (widget.onNewSession != null)
          _AccountMenuNewSessionButton(
            onTap: () {
              _menu.close();
              widget.onNewSession!();
            },
          ),
        if (signedIn || widget.onNewSession != null)
          const _AccountMenuDivider(),
        menuItem(
          label: 'Settings…',
          icon: PhosphorIconsRegular.gearSix,
          shortcut: '$mod,',
          onTap: widget.onOpenSettings,
        ),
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
        if (showLayout) ...[
          const _AccountMenuDivider(),
          // Not a menu item, so hovering it doesn't close an open sibling
          // submenu on its own — close the Admin submenu explicitly.
          MouseRegion(
            onEnter: (_) => _adminMenu.close(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: Row(
                children: [
                  const Icon(
                    PhosphorIconsRegular.layout,
                    size: 16,
                    color: FfTokens.nocturneT2,
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Layout',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.nocturneTx,
                    ),
                  ),
                  const Spacer(),
                  _AccountMenuSegSwitch(
                    segments: [
                      _AccountMenuSeg(
                        label: 'Info',
                        selected: !isVisual,
                        onTap: () => widget.onDesktopLayoutModeChanged!(
                          DesktopLayoutMode.captioning,
                        ),
                      ),
                      _AccountMenuSeg(
                        label: 'Visual',
                        selected: isVisual,
                        onTap: () => widget.onDesktopLayoutModeChanged!(
                          DesktopLayoutMode.bigPicture,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (actuallyAdmin) ...[
          const _AccountMenuDivider(),
          // Admin / dev controls live one level down so the main menu stays
          // the same short list regular users see.
          SubmenuButton(
            controller: _adminMenu,
            onOpen: () => setState(() => _adminMenuOpen = true),
            onClose: () {
              if (mounted) setState(() => _adminMenuOpen = false);
            },
            menuStyle: const MenuStyle(
              backgroundColor: WidgetStatePropertyAll(FfTokens.nocturneSf),
              surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
              elevation: WidgetStatePropertyAll(18),
              padding: WidgetStatePropertyAll(EdgeInsets.all(6)),
              minimumSize: WidgetStatePropertyAll(Size(296, 0)),
              maximumSize: WidgetStatePropertyAll(Size(296, double.infinity)),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(14)),
                  side: BorderSide(color: FfTokens.nocturneLn2),
                ),
              ),
              shadowColor: WidgetStatePropertyAll(FfTokens.sessionMenuShadow),
            ),
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 8),
              ),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              // Highlight only while hovered or while the submenu is open —
              // not on lingering focus after the pointer moves elsewhere.
              overlayColor: WidgetStateProperty.resolveWith(
                (states) => _adminMenuOpen ||
                        states.contains(WidgetState.hovered) ||
                        states.contains(WidgetState.pressed)
                    ? FfTokens.nocturneHv
                    : Colors.transparent,
              ),
              iconColor: const WidgetStatePropertyAll(FfTokens.nocturneT2),
            ),
            menuChildren: [
              menuItem(
                label: 'Admin tools…',
                icon: PhosphorIconsRegular.wrench,
                onTap: () => unawaited(
                  AdminScreen.open(
                    context,
                    onClosed: widget.onAdminClosed,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 58,
                      child: Text(
                        'PREVIEW',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.13 * 10.5,
                          color: FfTokens.nocturneT3,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _AccountMenuSegSwitch(
                          denseWell: true,
                          segments: [
                            _AccountMenuSeg(
                              label: 'Desktop',
                              icon: PhosphorIconsRegular.desktop,
                              selected: !mobileOn,
                              onTap: () {
                                if (mobileOn) {
                                  widget.onToggleMobileLayout?.call();
                                }
                              },
                            ),
                            _AccountMenuSeg(
                              label: 'Mobile',
                              icon: PhosphorIconsRegular.deviceMobile,
                              selected: mobileOn,
                              onTap: () {
                                if (!mobileOn) {
                                  widget.onToggleMobileLayout?.call();
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (defaultTargetPlatform == TargetPlatform.macOS)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 58,
                        child: Text(
                          'WINDOW',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.13 * 10.5,
                            color: FfTokens.nocturneT3,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _AccountMenuSegSwitch(
                            denseWell: true,
                            segments: [
                              for (final option in _windowSizeOptions)
                                _AccountMenuSeg(
                                  label: option.$1.split('x').first,
                                  selected: option.$2 == sizeLabel,
                                  onTap: () => unawaited(
                                    _resizeWindow(
                                      context,
                                      option.$1,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: const SizedBox(
              height: 32,
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.wrench,
                    size: 16,
                    color: FfTokens.nocturneT2,
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Admin',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.nocturneTx,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const _AccountMenuDivider(),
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
      ],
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
  });

  final CaptionV2Controller controller;
  final double gap;
  final VoidCallback onEditRosters;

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

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _thumbScroll.addListener(_syncThumbScrollArrows);
  }

  @override
  void dispose() {
    _thumbScroll.removeListener(_syncThumbScrollArrows);
    _thumbScroll.dispose();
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
        return !c.isFloCaptioned(path);
      case _BigPictureBrowseScope.captioned:
        return c.isFloCaptioned(path);
      case _BigPictureBrowseScope.toFtp:
        return !c.sentImages.contains(path);
      case _BigPictureBrowseScope.ftp:
        return c.sentImages.contains(path);
    }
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
      case _BigPictureBrowseScope.captioned:
        return 'No captioned photos';
      case _BigPictureBrowseScope.toFtp:
        return 'Nothing needs FTP';
      case _BigPictureBrowseScope.ftp:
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
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(48, 14, 24, 12),
                      decoration: const BoxDecoration(
                        color: FfTokens.nocturneStage,
                      ),
                      child: Stack(
                        children: [
                          // Photo first so its MouseRegion owns hover (captioning
                          // path). Chrome above uses IgnorePointer / tight targets.
                          Positioned.fill(
                            child: path == null
                                ? const Center(
                                    child: Icon(
                                      PhosphorIconsRegular.image,
                                      size: 52,
                                      color: FfTokens.nocturneT3,
                                    ),
                                  )
                                : ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: PhotoLoupePreview(
                                      key: ValueKey('big-picture-$path'),
                                      path: path,
                                      version: c.imageContentStamp(path),
                                      tokens: widget.tokens,
                                      controller: c,
                                      editSession: widget.editSession,
                                      ocrHover: _ocrHover,
                                      onOpenZoom: () =>
                                          showCaptionV2Zoom(context, path),
                                      onSecondaryTapDown: (details) =>
                                          showCaptionV2PhotoMenu(
                                        context: context,
                                        controller: c,
                                        imagePath: path,
                                        position: details.globalPosition,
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
                                    onTap: () => showCaptionV2MetadataEditor(
                                      context,
                                      c,
                                      path,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _BigPictureActionButton(
                                    icon:
                                        PhosphorIconsRegular.slidersHorizontal,
                                    label: 'Edit',
                                    onTap: widget.editSession.toggleEditing,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      color: FfTokens.nocturneBg,
                      border:
                          Border(top: BorderSide(color: FfTokens.nocturneLn)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _BigPictureFilterBar(
                          scope: widget.scope,
                          sort: widget.sort,
                          onScopeChanged: widget.onScopeChanged,
                          onSortChanged: widget.onSortChanged,
                        ),
                        SizedBox(
                          height: 118,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: paths.isEmpty
                                ? Center(
                                    child: TextButton(
                                      onPressed: () => widget.onScopeChanged(
                                        _BigPictureBrowseScope.all,
                                      ),
                                      child: Text(
                                        widget.scope ==
                                                _BigPictureBrowseScope.all
                                            ? _emptyFilterLabel
                                            : '$_emptyFilterLabel — show all',
                                        style: const TextStyle(
                                          fontFamily: FfTokens.fontFamily,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: FfTokens.nocturneT2,
                                        ),
                                      ),
                                    ),
                                  )
                                : Row(
                                    children: [
                                      _BigPictureStripArrow(
                                        icon: PhosphorIconsRegular.caretLeft,
                                        enabled: _canScrollThumbsBack,
                                        onTap: () => _scrollThumbs(-1),
                                      ),
                                      Expanded(
                                        child: ShaderMask(
                                          shaderCallback: (rect) {
                                            return const LinearGradient(
                                              begin: Alignment.centerLeft,
                                              end: Alignment.centerRight,
                                              colors: [
                                                Colors.transparent,
                                                Colors.white,
                                                Colors.white,
                                                Colors.transparent,
                                              ],
                                              stops: [0, 0.04, 0.96, 1],
                                            ).createShader(rect);
                                          },
                                          blendMode: BlendMode.dstIn,
                                          child: ListView.separated(
                                            controller: _thumbScroll,
                                            scrollDirection: Axis.horizontal,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 16,
                                              horizontal: 4,
                                            ),
                                            itemCount: paths.length,
                                            separatorBuilder: (_, __) =>
                                                const SizedBox(width: 8),
                                            itemBuilder: (context, index) {
                                              final itemPath = paths[index];
                                              final vertical =
                                                  _isVertical(itemPath);
                                              final selected = itemPath == path;
                                              final absoluteIndex = c.imagePaths
                                                  .indexOf(itemPath);
                                              return _BigPictureThumb(
                                                path: itemPath,
                                                controller: c,
                                                vertical: vertical,
                                                selected: selected,
                                                onTap: () => c.goToIndex(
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
                                        icon: PhosphorIconsRegular.caretRight,
                                        enabled: _canScrollThumbsForward,
                                        onTap: () => _scrollThumbs(1),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: remoteW,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  // Near-black behind the grey Big Picture remote cards.
                  color: FfTokens.nocturneDeep,
                ),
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
    required this.onScopeChanged,
    required this.onSortChanged,
  });

  final _BigPictureBrowseScope scope;
  final _BigPictureBrowseSort sort;
  final ValueChanged<_BigPictureBrowseScope> onScopeChanged;
  final ValueChanged<_BigPictureBrowseSort> onSortChanged;

  static const _scopes = <(_BigPictureBrowseScope, String)>[
    (_BigPictureBrowseScope.all, 'All'),
    (_BigPictureBrowseScope.toCaption, 'Needs caption'),
    (_BigPictureBrowseScope.captioned, 'Captioned'),
    (_BigPictureBrowseScope.toFtp, 'Needs FTP'),
    (_BigPictureBrowseScope.ftp, 'Sent'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: FfTokens.nocturneLn)),
      ),
      child: Row(
        children: [
          const Text(
            'FILTER',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: FfTokens.nocturneT3,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in _scopes) ...[
                    _BigPictureFilterChip(
                      label: item.$2,
                      selected: scope == item.$1,
                      onTap: () => onScopeChanged(item.$1),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _BigPictureMenuButton<_BigPictureBrowseSort>(
            icon: PhosphorIconsRegular.sortAscending,
            tooltip: 'Sort',
            value: sort,
            onSelected: onSortChanged,
            items: const [
              (_BigPictureBrowseSort.captureAscending, 'Capture ↑'),
              (_BigPictureBrowseSort.captureDescending, 'Capture ↓'),
              (_BigPictureBrowseSort.filenameAscending, 'Filename A-Z'),
              (_BigPictureBrowseSort.filenameDescending, 'Filename Z-A'),
            ],
          ),
        ],
      ),
    );
  }
}

class _BigPictureFilterChip extends StatelessWidget {
  const _BigPictureFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? FfTokens.nocturneAccentSoft : FfTokens.nocturneEl,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color:
                  selected ? FfTokens.nocturneAccentEdge : FfTokens.nocturneLn,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? FfTokens.nocturneTx : FfTokens.nocturneT2,
            ),
          ),
        ),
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

class _BigPictureMenuButton<T> extends StatelessWidget {
  const _BigPictureMenuButton({
    required this.icon,
    required this.tooltip,
    required this.value,
    required this.onSelected,
    required this.items,
  });

  final IconData icon;
  final String tooltip;
  final T value;
  final ValueChanged<T> onSelected;
  final List<(T, String)> items;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        for (final item in items)
          MenuItemButton(
            onPressed: () => onSelected(item.$1),
            child: Text(item.$2),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 350),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            borderRadius: BorderRadius.circular(7),
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: FfTokens.nocturneEl,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: FfTokens.nocturneLn),
              ),
              child: Icon(icon, size: 14, color: FfTokens.nocturneT2),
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
            color: const Color(0xB8101315),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: const Color(0x1AE8EEF4)),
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
                style: const TextStyle(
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
            color: const Color(0xB3181D22),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x1AE8EEF4)),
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
            color: const Color(0xC7181D22),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: const Color(0x1AE8EEF4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: FfTokens.nocturneT2),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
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
                  border: Border.all(color: const Color(0x12E8EEF4)),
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
                      style: const TextStyle(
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

  static const _primary = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF243848), Color(0xFF15242E), Color(0xFF0E181F)],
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
                  color:
                      primary ? const Color(0xFF4A7A96) : FfTokens.nocturneLn,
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
              controller.inning == 1,
          onTap: () => controller.setInning(1),
        ),
        _periodChip(
          label: '2',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.inning == 2,
          onTap: () => controller.setInning(2),
        ),
      ]);
    } else {
      for (var i = 1; i <= controller.timingRegulationCount.clamp(1, 4); i++) {
        entries.add(
          _periodChip(
            label: '$i',
            selected: !controller.preGame &&
                !controller.postGame &&
                controller.inning == i,
            onTap: () => controller.setInning(i),
          ),
        );
      }
      entries.add(
        _periodChip(
          label: controller.sport.toLowerCase() == 'soccer' ? 'ET' : 'OT',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.inning > controller.timingRegulationCount,
          onTap: () =>
              controller.setInning(controller.timingRegulationCount + 1),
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

class _BigPictureThumb extends StatelessWidget {
  const _BigPictureThumb({
    required this.path,
    required this.controller,
    required this.vertical,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final CaptionV2Controller controller;
  final bool vertical;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final width = vertical ? 62.0 : 128.0;
    final state = controller.frameStateFor(path);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: width,
          height: 86,
          decoration: BoxDecoration(
            color: FfTokens.nocturneStage,
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? Border.all(color: FfTokens.nocturneAc, width: 2)
                : Border.all(color: FfTokens.nocturneLn),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x595A8EAB),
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
                    decoration: const BoxDecoration(
                      color: FfTokens.thumbStatusChrome,
                      shape: BoxShape.circle,
                    ),
                    child: FrameStatusDot(state: state, size: 9),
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
            color: const Color(0xFF959AA0),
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
            color: const Color(0xFF959AA0),
            fontSize: 12,
          ),
          children: [
            const TextSpan(text: 'Matching '),
            TextSpan(
              text: matching,
              style: const TextStyle(
                color: Color(0xFFE8EEF4),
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
            color: const Color(0xFF959AA0),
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
        color: const Color(0xFF262D35),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Color(0xFF959AA0),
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
class _SessionLoadingPane extends StatefulWidget {
  const _SessionLoadingPane({
    required this.tokens,
    required this.label,
    this.progress,
    this.depart = false,
    this.useSharedRocket = false,
    this.onDeparted,
    this.onStop,
  });

  final FfTokens tokens;
  final String label;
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

/// Loading-screen colour pick: choose a photo, then sample Home and Away.
class _JerseyColorGate extends StatefulWidget {
  const _JerseyColorGate({required this.controller, required this.tokens});

  final CaptionV2Controller controller;
  final FfTokens tokens;

  @override
  State<_JerseyColorGate> createState() => _JerseyColorGateState();
}

class _JerseyColorGateState extends State<_JerseyColorGate> {
  Uint8List? _bytes;
  Size? _imageSize;
  int _token = 0;
  bool _pickingHome = true;
  String? _path;
  Offset? _dropper;
  final ScrollController _thumbs = ScrollController();

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _thumbs.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _JerseyColorGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (c.currentPath != _path) _load();
  }

  Future<void> _load() async {
    final path = c.currentPath;
    final token = ++_token;
    _path = path;
    if (path == null) return;
    final bytes = await OrientedImageBytes.load(
      path,
      maxWidth: OrientedImageBytes.previewMaxWidth,
      priority: true,
    );
    if (!mounted || token != _token) return;
    Size? size;
    if (bytes != null) {
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        size = Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
        frame.image.dispose();
        codec.dispose();
      } catch (_) {}
    }
    if (!mounted || token != _token) return;
    setState(() {
      _bytes = bytes;
      _imageSize = size;
    });
  }

  Future<void> _onTap(TapUpDetails details, Size box) async {
    final bytes = _bytes;
    final imageSize = _imageSize;
    if (bytes == null || imageSize == null) return;
    final rect = _contain(box, imageSize);
    final local = details.localPosition;
    if (!rect.contains(local)) return;
    final nx = ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0);
    final ny = ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0);
    final color = await _samplePatch(bytes, nx, ny);
    if (!mounted || color == null) return;
    c.setJerseySwatch(isHome: _pickingHome, color: color);
    // After the first sample, offer the other bench. Stay put if both are set.
    if (_pickingHome && c.awayJerseySwatch == null) {
      setState(() => _pickingHome = false);
    } else if (!_pickingHome && c.homeJerseySwatch == null) {
      setState(() => _pickingHome = true);
    } else {
      setState(() {});
    }
  }

  Future<Color?> _samplePatch(Uint8List bytes, double nx, double ny) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        final w = image.width;
        final h = image.height;
        final cx = (nx * (w - 1)).round();
        final cy = (ny * (h - 1)).round();
        const radius = 10;
        var sr = 0, sg = 0, sb = 0, n = 0;
        for (var y = cy - radius; y <= cy + radius; y++) {
          if (y < 0 || y >= h) continue;
          for (var x = cx - radius; x <= cx + radius; x++) {
            if (x < 0 || x >= w) continue;
            final i = (y * w + x) * 4;
            sr += data.getUint8(i);
            sg += data.getUint8(i + 1);
            sb += data.getUint8(i + 2);
            n++;
          }
        }
        if (n == 0) return null;
        return Color.fromARGB(255, sr ~/ n, sg ~/ n, sb ~/ n);
      } finally {
        image.dispose();
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Rect _contain(Size box, Size image) {
    final scale = math.min(box.width / image.width, box.height / image.height);
    final w = image.width * scale;
    final h = image.height * scale;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  String _teamLabel(bool home) {
    final raw = (home ? c.homeTeam : c.awayTeam).trim();
    if (raw.isNotEmpty) return raw;
    return home ? 'Home' : 'Away';
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final paths = c.imagePaths;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pick jersey colours',
            textAlign: TextAlign.center,
            style:
                t.labelStyle.copyWith(fontSize: t.textSizeBody, color: t.text),
          ),
          const SizedBox(height: 4),
          Text(
            'Arm Home or Away, then click that jersey with the eyedropper.',
            textAlign: TextAlign.center,
            style: t.secondaryLabelStyle.copyWith(color: t.textSecondary),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _TeamPick(
                tokens: t,
                label: 'Home eyedropper',
                team: _teamLabel(true),
                swatch: c.homeJerseySwatch,
                selected: _pickingHome,
                onTap: () => setState(() => _pickingHome = true),
              ),
              const SizedBox(width: 8),
              _TeamPick(
                tokens: t,
                label: 'Away eyedropper',
                team: _teamLabel(false),
                swatch: c.awayJerseySwatch,
                selected: !_pickingHome,
                onTap: () => setState(() => _pickingHome = false),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final box = Size(constraints.maxWidth, constraints.maxHeight);
                final bytes = _bytes;
                return MouseRegion(
                  cursor: SystemMouseCursors.none,
                  onHover: (event) =>
                      setState(() => _dropper = event.localPosition),
                  onExit: (_) => setState(() => _dropper = null),
                  child: GestureDetector(
                    onTapUp: bytes == null ? null : (d) => _onTap(d, box),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: t.sunken,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: bytes == null
                          ? const Center(
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  bytes,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                ),
                                if (_dropper != null)
                                  Positioned(
                                    left: _dropper!.dx - 4,
                                    top: _dropper!.dy - 26,
                                    child: const IgnorePointer(
                                      child: Icon(
                                        Icons.colorize,
                                        size: 30,
                                        color: Colors.white,
                                        shadows: [
                                          Shadow(
                                            color: Colors.black,
                                            blurRadius: 3,
                                            offset: Offset(0, 1),
                                          ),
                                          Shadow(
                                            color: Colors.black87,
                                            blurRadius: 0,
                                            offset: Offset(1, 1),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 64,
            child: Listener(
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent || !_thumbs.hasClients) {
                  return;
                }
                // Horizontal trackpad scrolls the list itself. A vertical
                // mouse wheel does not, so map that onto the strip.
                final dx = event.scrollDelta.dx;
                final dy = event.scrollDelta.dy;
                if (dx.abs() >= dy.abs() || dy == 0) return;
                final position = _thumbs.position;
                final target = (position.pixels + dy).clamp(
                  position.minScrollExtent,
                  position.maxScrollExtent,
                );
                if (target != position.pixels) position.jumpTo(target);
              },
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.stylus,
                  },
                ),
                child: ListView.separated(
                  controller: _thumbs,
                  scrollDirection: Axis.horizontal,
                  itemCount: paths.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, index) {
                    final selected = index == c.currentIndex;
                    return GestureDetector(
                      onTap: () => c.showColorPickFrame(index),
                      child: Container(
                        width: 86,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected ? t.accent : t.divider,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: OrientedFilePreview(
                            path: paths[index],
                            fit: BoxFit.cover,
                            cacheWidth: OrientedImageBytes.thumbMaxWidth,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _GateButton(
                tokens: t,
                label: 'Skip',
                onPressed: c.finishJerseyColorGate,
              ),
              const SizedBox(width: 8),
              _GateButton(
                tokens: t,
                label: 'Continue',
                onPressed: c.finishJerseyColorGate,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TeamPick extends StatelessWidget {
  const _TeamPick({
    required this.tokens,
    required this.label,
    required this.team,
    required this.swatch,
    required this.selected,
    required this.onTap,
  });

  final FfTokens tokens;
  final String label;
  final String team;
  final Color? swatch;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? FfTokens.nocturneAccentSoft : tokens.sunken,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? tokens.accent : tokens.divider,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.colorize,
                size: 16,
                color: selected ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 8),
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: swatch ?? tokens.divider,
                  border: Border.all(color: tokens.textTertiary),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '$label · $team',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.metaStyle.copyWith(
                    color: tokens.text,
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

class _GateButton extends StatelessWidget {
  const _GateButton({
    required this.tokens,
    required this.label,
    required this.onPressed,
  });

  final FfTokens tokens;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return TextButton(
      onPressed: onPressed,
      child: Text(
        label,
        style: tokens.metaStyle.copyWith(
          color: enabled ? tokens.text : tokens.textTertiary,
          fontWeight: FontWeight.w600,
        ),
      ),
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
                  color: const Color(0xF2141A20),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: FfTokens.nocturneAccentEdge),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 40,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      PhosphorIconsRegular.deviceMobile,
                      size: 28,
                      color: FfTokens.nocturneAc,
                    ),
                    const SizedBox(width: 14),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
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
