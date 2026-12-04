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
import 'layout/frame_review_route.dart';
import 'layout/photo_column.dart';
import 'layout/roster_column.dart';
import 'layout/roster_import_dialog.dart';
import 'layout/verbs_column.dart';
import 'player_code_key_handler.dart';
import '../../services/mac_menu_bridge.dart';
import '../../services/preferences_service.dart';
import 'mobile/mobile_caption_workspace.dart';
import 'mobile/mobile_edit_photo.dart';
import 'mobile/mobile_phone_frame.dart';
import 'mobile/mobile_settings.dart';
import 'widgets/caption_strip.dart';
import 'widgets/ftp_active_dialog.dart';
import 'widgets/ftp_history_dialog.dart';
import 'widgets/mobile_photo_filmstrip.dart';
import 'widgets/shortcuts_menu.dart';
import 'widgets/transmit_dock.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

/// Caption V2 screen — full layout + behaviour behind `CAPTION_V2`.
class CaptionV2Screen extends StatefulWidget {
  const CaptionV2Screen({super.key});

  @override
  State<CaptionV2Screen> createState() => _CaptionV2ScreenState();
}

class _CaptionV2ScreenState extends State<CaptionV2Screen> {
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

  static const double _desktopBreakpoint = kCaptionV2MobileBreakpoint;
  static double get _gap => 6;

  @override
  void initState() {
    super.initState();
    CrashReportingService.updateSessionContext(screen: 'caption_v2');
    _pageController = PageController(initialPage: 0);
    _controller.addListener(_onController);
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
      final folder = remoteDir.trim().isEmpty ? '/' : remoteDir.trim();
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'Confirm FTP',
        message: 'Send to “$profileName”?\n\n$host\n$folder',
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
    FocusManager.instance.addListener(_syncNativeJerseyShortcuts);
    _jerseyShortcutChannel.setMethodCallHandler(_handleNativeShortcut);
    _syncNativeJerseyShortcuts();
    _installMacMenuHandlers();
    _installIncomingFilesListener();
    _controller.bootstrap();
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
        ScaffoldMessenger.of(context).showSnackBar(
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
      ScaffoldMessenger.of(context).showSnackBar(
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
      ScaffoldMessenger.of(context).showSnackBar(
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No photo folder open')),
      );
      return;
    }
    await Process.run('open', ['-R', path]);
  }

  void _onController() {
    if (!mounted) return;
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
            ?..hideCurrentSnackBar()
            ..showSnackBar(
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
        (_controller.hasVerbSelection &&
            !_controller.pinDefersCaptionUntilPlayer);
    final liveValues = live ? _controller.captionValues() : null;
    final caption = (liveValues?['IPTC:Caption-Abstract'] ??
            previous?.caption ??
            '')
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
    await _confirmLoadedDuplicateJerseys(result);
    if (!mounted) return;
    // Ready for jersey codes without an extra click into the workspace.
    _rootFocus.requestFocus();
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
    _jerseyBufferTimer?.cancel();
    _playerCodes.dispose();
    unawaited(_incomingFilesSub?.cancel());
    _incomingFilesSub = null;
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    FocusManager.instance.removeListener(_syncNativeJerseyShortcuts);
    _jerseyShortcutChannel.setMethodCallHandler(null);
    MacMenuBridge.clearSessionHandlers();
    unawaited(_setNativeJerseyShortcutsEnabled(true));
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
    if (_controller.firebarMenuOpen &&
        key == LogicalKeyboardKey.arrowUp) {
      _controller.moveFirebarMenu(-1);
      return true;
    }
    if (_controller.firebarMenuOpen &&
        key == LogicalKeyboardKey.arrowDown) {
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

  /// Global ⌘↵ / ⌘S / Shift+Enter / ⌘⇧Enter / ⌘U / ⌘B.
  ///
  /// ⌘Enter, ⌘S, and Shift+Enter save & next. ⌘⇧Enter saves & previous.
  /// With FTP on, ⌘U saves and FTPs. Plain Enter applies the Firebar line.
  /// Flutter [Shortcuts] only fire when focus is inside that subtree; this
  /// handler still works when focus is in a text field, drum lane, or lost.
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

    // ⌘↵ / ⌘S / ⇧↵ → save; ⌘⇧↵ → save & prev; ⌘U → FTP; ⌘B → burst.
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
            onSavePrevious: _saveAndPrevious,
            onSaveNext: _saveAndNext,
          ),
        ),
      ),
    );
  }

  bool get _phoneUi =>
      useIsMobile(context) ||
      captionV2ForceMobilePreview.value ||
      kCaptionV2MobileDefine;

  /// Phone: no bottom toast for routine caption feedback (saved / pasted / copied).
  void _toastIfDesktop(String message) {
    if (!mounted || _phoneUi) return;
    ScaffoldMessenger.of(context).showSnackBar(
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

  Future<void> _pasteSelection() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final payload = CaptionTransferPayload.decode(data?.text ?? '');
    if (!mounted) return;
    if (payload == null) {
      _toastIfDesktop('No caption found on clipboard');
      return;
    }
    await _controller.applyTransferredCaption(payload);
    if (!mounted) return;
    _toastIfDesktop('Caption pasted');
  }

  Future<void> _pastePreviousSelection() async {
    if (!await _controller.applyPreviousCaption()) {
      _toastIfDesktop('No previous caption available');
    }
  }

  Future<void> _applyCaptionHistoryEntry(CaptionHistoryEntry entry) async {
    var applyTiming = true;
    final clicks = entry.clicks;
    if (clicks != null &&
        _controller.captionClicksWouldChangeTiming(clicks)) {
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
      ScaffoldMessenger.of(context).showSnackBar(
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
                                                            ? PhosphorIconsRegular.check
                                                            : PhosphorIconsRegular.x,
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

  void _toggleMobileLayoutPreview() {
    final next = !captionV2ForceMobilePreview.value;
    if (next && _photoEdit.editing) {
      _photoEdit.toggleEditing();
    }
    captionV2ForceMobilePreview.value = next;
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
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = _controller;

    if (c.sessionLoading) {
      final startupChrome = !c.sessionReady;
      return Scaffold(
        backgroundColor: startupChrome ? FfTokens.nocturneBg : t.bg,
        body: ValueListenableBuilder<bool>(
          valueListenable: captionV2ForceMobilePreview,
          builder: (context, forceMobile, _) {
            final phone = forceMobile ||
                MediaQuery.sizeOf(context).width < kCaptionV2MobileBreakpoint;
            final loading = _withChrome(
              c.awaitingJerseyColors
                  ? _JerseyColorGate(controller: c, tokens: t)
                  : _SessionLoadingPane(
                      tokens: t,
                      label: c.sessionLoadingLabel ?? 'Loading…',
                      onStop: (c.sessionLoadingLabel ?? '')
                              .startsWith('Text recognition')
                          ? c.stopJerseyOcrPrescan
                          : null,
                    ),
              title: c.sessionReady ? 'Loading folder' : 'New session',
              sessionChrome: startupChrome,
              // Phone New Session owns its header (avatar menu).
              mobile: startupChrome && phone,
            );
            return startupChrome
                ? ColoredBox(color: FfTokens.nocturneBg, child: loading)
                : _onGround(t, loading);
          },
        ),
      );
    }

    if (!c.sessionReady) {
      return Scaffold(
        backgroundColor: FfTokens.nocturneBg,
        body: ColoredBox(
          color: FfTokens.nocturneBg,
          child: ValueListenableBuilder<bool>(
            valueListenable: captionV2ForceMobilePreview,
            builder: (context, forceMobile, _) {
              final phone = forceMobile ||
                  MediaQuery.sizeOf(context).width < kCaptionV2MobileBreakpoint;
              return _withChrome(
                CaptionV2StartupScreen(onComplete: _onStartupComplete),
                title: 'New session',
                sessionChrome: true,
                // Phone layout builds its own New session header.
                mobile: phone,
              );
            },
          ),
        ),
      );
    }

    return Shortcuts(
      shortcuts: buildCaptionV2Shortcuts(),
      child: Actions(
        actions: <Type, Action<Intent>>{
          OpenSearchIntent: CallbackAction<OpenSearchIntent>(
            onInvoke: (_) {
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
          CycleColumnIntent: CaptionV2GuardedAction<CycleColumnIntent>(
            onInvoke: (intent) {
              if (!c.singleTeamMode) {
                const columns = 4;
                _setColumnFocus(
                  (c.columnFocus + intent.delta + columns) % columns,
                );
                return null;
              }
              // Home → verbs → thumbnails (skip away).
              const order = [0, 1, 3];
              var i = order.indexOf(c.columnFocus);
              if (i < 0) i = 1;
              final next =
                  order[(i + intent.delta + order.length) % order.length];
              _setColumnFocus(next);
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
  }

  Widget _onGround(FfTokens t, Widget child) {
    return ColoredBox(color: t.bg, child: child);
  }

  Widget _buildDesktopWorkspace(
    CaptionV2Controller c,
    FfTokens t,
    double workspaceWidth,
  ) {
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
    return Padding(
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
                  onSavePrevious: _saveAndPrevious,
                  onSaveNext: _saveAndNext,
                  onEditMissing: () =>
                      unawaited(_openCaptionIptcEditor(force: true)),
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
      onSavePrevious: _saveAndPrevious,
      onCopy: () => unawaited(_copySelection()),
      onPaste: () => unawaited(_pasteSelection()),
      onPasteLast: () => unawaited(_pastePreviousSelection()),
      captionHistory: List<CaptionHistoryEntry>.from(c.captionHistory),
      onCaptionHistorySelect: (entry) =>
          unawaited(_applyCaptionHistoryEntry(entry)),
      onSaveNext: _saveAndNext,
      onFtp: c.ftpModeEnabled
          ? () => unawaited(_saveAndFtpCurrent())
          : null,
      ftpLabel: c.ftpMobileButtonLabel,
      showFtp: c.ftpModeEnabled,
      onEditRosters: _editRosters,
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
      onSavePrevious: _saveAndPrevious,
      onCopy: _copySelection,
      onPaste: _pasteSelection,
      onPastePrevious: _pastePreviousSelection,
      pasteEnabled: true,
      onSaveNext: _saveAndNext,
      onTransmit: () => unawaited(_saveAndFtpCurrent()),
      transmitLabel: c.ftpButtonLabel,
      transmitEnabled: c.savedNotSentCount > 0 || c.currentPath != null,
      showTransmit: c.ftpModeEnabled && !mobileDock,
      hideOrangeActions: false,
      burstPaths: burstDockPaths.length > 1 ? burstDockPaths : const [],
      // Advance/landing uses the dock list (uncaptioned only), not the full
      // coherent chain — so already-captioned frames are never landing targets.
      onSaveToBurst: burstDockPaths.length > 1
          ? (selected, dock) =>
              unawaited(_applyCaptionToBurst(selected, chain: dock))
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
      ftpProgress: c.ftpFileProgress,
      ftpThumbPath: c.ftpPreviewPath,
      onFtpCancel: c.transmitting ? c.cancelFtp : null,
      ftpQueued: c.transmitting ? c.queuedCount : 0,
      ftpBatchIndex: c.ftpBatchIndex,
      ftpBatchTotal: c.ftpBatchTotal,
      onFtpHistory: c.ftpModeEnabled
          ? () => showFtpHistoryDialog(context, c)
          : null,
      onFtpProgress: c.transmitting
          ? () => showFtpActiveDialog(context, c)
          : null,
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyedSubtree(
          key: _captionMeasureKey,
          child: height == null
              ? _buildCaptionStrip(c, inningStepperOnly: inningStepperOnly)
              : SizedBox(
                  height: height,
                  child: _buildCaptionStrip(
                    c,
                    inningStepperOnly: inningStepperOnly,
                    fillHeight: true,
                  ),
                ),
        ),
        _CaptionResizeHandle(
          onDrag: (delta) {
            final measured = _captionMeasureKey.currentContext?.size?.height ??
                _captionBoxHeight ??
                160;
            setState(() {
              _captionBoxHeight = (measured + delta).clamp(120.0, 640.0);
            });
          },
          onReset: () => setState(() => _captionBoxHeight = null),
        ),
      ],
    );
  }

  Widget _buildCaptionStrip(
    CaptionV2Controller c, {
    bool inningStepperOnly = false,
    bool fillHeight = false,
    bool compact = false,
    bool captionExpanded = false,
    ValueChanged<bool>? onCaptionExpandedChanged,
    VoidCallback? onClear,
    bool hideFirebarFooter = false,
  }) {
    final isBaseball = c.sport.toLowerCase() == 'baseball';
    final hasLiveCaption = c.manualCaptionOverride != null ||
        c.hasCaptionSubject ||
        (c.hasVerbSelection && !c.pinDefersCaptionUntilPlayer) ||
        c.originalCaption.trim().isNotEmpty;
    final captionText = c.displayedCaption;
    final multiWriteCount = c.orderedSelectedImagePaths.length;
    return CaptionStrip(
      leading: '',
      chips: const [],
      trailing: '',
      fillHeight: fillHeight,
      compact: compact,
      captionExpanded: captionExpanded,
      onCaptionExpandedChanged: onCaptionExpandedChanged,
      onClear: onClear,
      fullCaption: captionText,
      multiWriteCount: multiWriteCount,
      highlightPhrases: c.firebarInsertedHighlights,
      verbHighlightPhrases: c.firebarInsertedVerbHighlights,
      pinnedVerbPhrase: c.pinnedVerbDefinition?.label,
      provenanceSpans: c.captionProvenanceSpans,
      unmatchedTip: c.captionUnmatchedTip,
      captionHint: hasLiveCaption
          ? 'Caption will appear here as you add players and a verb.'
          : 'No caption embedded in image.',
      onCaptionChanged: (value) => c.setManualCaption(value, notify: false),
      onCaptionEditingComplete: c.commitManualCaptionEdits,
      personality: c.personality,
      onPersonalityChanged: c.showPersonalityField ? c.setPersonality : null,
      headline: compact
          ? null
          : c.headline,
      onHeadlineChanged:
          compact || !c.showHeadlineField ? null : c.setHeadline,
      keywords: compact ? null : c.keywords,
      onKeywordsChanged:
          compact || !c.showKeywordsField ? null : c.setKeywords,
      onEditTap: () => _openCaptionStyleEditor(c),
      firebarActive: c.searchOpen && !hideFirebarFooter && !c.hideFirebar,
      firebarShellKey: _firebarShellKey,
      footer: hideFirebarFooter || c.hideFirebar
          ? null
          : CaptionV2SearchBar(
          controller: c,
          focusNode: _searchFocus,
          textController: _searchText,
          onActivate: _openSearch,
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
      previewAwayTeam: c.singleTeamMode || c.awayTeam.trim().isEmpty
          ? null
          : c.awayTeam,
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
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) => onDrag(details.delta.dy),
        onDoubleTap: onReset,
        child: Tooltip(
          message: 'Drag to resize the caption. Double-click to reset.',
          waitDuration: const Duration(milliseconds: 400),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Center(
              child: Container(
                width: 56,
                height: 3,
                decoration: BoxDecoration(
                  color: FfTokens.sessionLn2,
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
    this.onToggleMobileLayout,
  });

  final CaptionV2Controller controller;
  final VoidCallback onResetSession;
  final VoidCallback? onToggleMobileLayout;

  static const _windowChannel = MethodChannel('window_control');

  Future<void> _startDrag() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _windowChannel.invokeMethod<void>('startWindowDrag');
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
    final trafficInset =
        defaultTargetPlatform == TargetPlatform.macOS ? kFloTrafficLightInset : 12.0;
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, previewAsNonAdmin, _) {
        final adminOn =
            AdminService.isActuallyAdminSync() && !previewAsNonAdmin;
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
                    const SizedBox(width: 14),
                    _TitleGameInfoButton(controller: controller),
                    const SizedBox(width: 12),
                    Container(
                      width: 1,
                      height: 18,
                      color: FfTokens.nocturneLn2,
                    ),
                    const SizedBox(width: 12),
                    _TitleNewSessionButton(
                      onTap: () => unawaited(_confirmNewSession(context)),
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (_) => unawaited(_startDrag()),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    if (AdminService.isActuallyAdminSync()) ...[
                      _TitleAdminToggle(adminOn: adminOn),
                      if (adminOn) ...[
                        const SizedBox(width: 12),
                        _TitleViewportGroup(
                          tokens: t,
                          onToggleMobileLayout: onToggleMobileLayout,
                        ),
                      ],
                      const SizedBox(width: 12),
                      Container(
                        width: 1,
                        height: 18,
                        color: FfTokens.nocturneLn2,
                      ),
                      const SizedBox(width: 12),
                    ],
                    _TitleAccountChip(
                      tokens: t,
                      controller: controller,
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
      },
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
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, _, __) => _buildChrome(context),
    );
  }

  Widget _buildChrome(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final c = controller;
    final headerTitle = title?.trim();
    final trafficInset =
        defaultTargetPlatform == TargetPlatform.macOS ? kFloTrafficLightInset : 10.0;

    if (sessionChrome) {
      return _buildSessionChrome(context, headerTitle);
    }

    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, previewAsNonAdmin, _) {
        final adminOn =
            AdminService.isActuallyAdminSync() && !previewAsNonAdmin;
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
                const SizedBox(width: 14),
                _TitleGameInfoButton(controller: c),
                const SizedBox(width: 12),
                Container(
                  width: 1,
                  height: 18,
                  color: FfTokens.nocturneLn2,
                ),
                if (onResetSession != null) ...[
                  const SizedBox(width: 12),
                  _TitleNewSessionButton(
                    onTap: () async {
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
                  ),
                ],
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
              const Spacer(),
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
              if (AdminService.isActuallyAdminSync()) ...[
                _TitleAdminToggle(adminOn: adminOn),
                if (adminOn) ...[
                  const SizedBox(width: 12),
                  _TitleViewportGroup(
                    tokens: t,
                    onToggleMobileLayout: onToggleMobileLayout,
                  ),
                ],
                const SizedBox(width: 12),
                Container(
                  width: 1,
                  height: 18,
                  color: FfTokens.nocturneLn2,
                ),
                const SizedBox(width: 12),
              ],
              if (c == null && onResetSession != null) ...[
                _TitleNewSessionButton(
                  onTap: () async {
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
                ),
                const SizedBox(width: 12),
              ],
              _TitleAccountChip(
                tokens: t,
                controller: c,
                onOpenSettings: () => _openPreferences(context, c),
                onAdminClosed: () async {
                  final sport = c?.sport;
                  if (sport != null &&
                      sport.trim().isNotEmpty &&
                      context.mounted) {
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
      },
    );
  }

  Widget _buildSessionChrome(BuildContext context, String? headerTitle) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final trafficInset =
        defaultTargetPlatform == TargetPlatform.macOS ? kFloTrafficLightInset : 12.0;
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, previewAsNonAdmin, _) {
        final adminOn =
            AdminService.isActuallyAdminSync() && !previewAsNonAdmin;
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
              if (AdminService.isActuallyAdminSync()) ...[
                _TitleAdminToggle(adminOn: adminOn),
                if (adminOn) ...[
                  const SizedBox(width: 12),
                  _TitleViewportGroup(
                    tokens: t,
                    onToggleMobileLayout: onToggleMobileLayout,
                  ),
                ],
                const SizedBox(width: 12),
                Container(
                  width: 1,
                  height: 18,
                  color: FfTokens.nocturneLn2,
                ),
                const SizedBox(width: 12),
              ],
              _TitleAccountChip(
                tokens: t,
                controller: null,
                onOpenSettings: () => _openPreferences(context, null),
                onAdminClosed: () async {},
              ),
            ],
          ),
        );
      },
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
  final date = controller.currentGameInfoForCaption().gameDate ?? DateTime.now();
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

/// Away / Home stacked matchup + date (variant A).
class _TitleMatchup extends StatelessWidget {
  const _TitleMatchup({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final away = mlbTeamAbbreviation(controller.awayTeam);
    final home = mlbTeamAbbreviation(controller.homeTeam);
    final awayLabel = away.isNotEmpty ? away : '—';
    final homeLabel = home.isNotEmpty ? home : '—';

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

    return Row(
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
      ],
    );
  }
}

/// Ghost "Game info" button — opens Google search in the browser.
class _TitleGameInfoButton extends StatelessWidget {
  const _TitleGameInfoButton({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final query = _gameGoogleSearchQuery(controller);
    final enabled = query.isNotEmpty;
    final fg = enabled ? FfTokens.nocturneTx : FfTokens.nocturneT3;

    return Tooltip(
      message: enabled
          ? 'Search this game on Google'
          : 'Pick teams to search for game info',
      waitDuration: const Duration(milliseconds: 350),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled
              ? () => unawaited(_openGameGoogleSearch(controller))
              : null,
          borderRadius: BorderRadius.circular(5),
          hoverColor: Colors.transparent,
          child: Container(
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: enabled ? FfTokens.nocturneHv : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: enabled ? FfTokens.nocturneLn : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  PhosphorIconsRegular.magnifyingGlass,
                  size: 12,
                  color: fg,
                ),
                const SizedBox(width: 5),
                Text(
                  'Game info',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    height: 1,
                    color: fg,
                  ),
                ),
                if (enabled)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Opacity(
                      opacity: 0.8,
                      child: PhosphorIcon(
                        PhosphorIconsRegular.arrowSquareOut,
                        size: 11,
                        color: fg,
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

/// Mini Admin switch — only shown to real admin accounts.
class _TitleAdminToggle extends StatelessWidget {
  const _TitleAdminToggle({required this.adminOn});

  final bool adminOn;

  @override
  Widget build(BuildContext context) {
    final tooltip = adminOn
        ? 'Admin mode on — turn off to preview as a regular user'
        : 'Admin mode off — turn on to restore admin tools';
    final labelColor = adminOn ? FfTokens.gold : FfTokens.nocturneT3;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: _TitleHoverChip(
        height: 22,
        padding: const EdgeInsets.fromLTRB(4, 0, 6, 0),
        onTap: () => AdminService.setPreviewAsNonAdmin(adminOn),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _TitleMiniSwitch(on: adminOn),
            const SizedBox(width: 5),
            Text(
              'ADMIN',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                height: 1,
                color: labelColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TitleMiniSwitch extends StatelessWidget {
  const _TitleMiniSwitch({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 22,
      height: 12,
      padding: const EdgeInsets.all(1),
      alignment: on ? Alignment.centerRight : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: on
            ? FfTokens.gold.withValues(alpha: 0.15)
            : FfTokens.nocturneSunken,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: on
              ? FfTokens.gold.withValues(alpha: 0.5)
              : FfTokens.nocturneLn2,
        ),
      ),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: on ? FfTokens.gold : FfTokens.nocturneT3,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Segmented Fit · Desktop · Mobile — visible only while Admin is on.
class _TitleViewportGroup extends StatelessWidget {
  const _TitleViewportGroup({
    required this.tokens,
    this.onToggleMobileLayout,
  });

  final FfTokens tokens;
  final VoidCallback? onToggleMobileLayout;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: captionV2ForceMobilePreview,
      builder: (context, mobileOn, _) {
        return Container(
          height: 24,
          padding: const EdgeInsets.all(1),
          decoration: BoxDecoration(
            color: FfTokens.nocturneEl,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: FfTokens.nocturneLn),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (defaultTargetPlatform == TargetPlatform.macOS) ...[
                _TitleFitSizeButton(tokens: tokens),
                const SizedBox(width: 1),
              ],
              _TitleViewportIconButton(
                icon: PhosphorIconsRegular.desktop,
                tooltip: 'Desktop',
                selected: !mobileOn,
                onTap: mobileOn ? onToggleMobileLayout : null,
              ),
              const SizedBox(width: 1),
              _TitleViewportIconButton(
                icon: PhosphorIconsRegular.deviceMobile,
                tooltip: 'Mobile',
                selected: mobileOn,
                onTap: !mobileOn ? onToggleMobileLayout : null,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TitleViewportIconButton extends StatefulWidget {
  const _TitleViewportIconButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_TitleViewportIconButton> createState() =>
      _TitleViewportIconButtonState();
}

class _TitleViewportIconButtonState extends State<_TitleViewportIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected;
    final fg = active || _hover ? FfTokens.nocturneTx : FfTokens.nocturneT2;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(5),
            hoverColor: Colors.transparent,
            child: Container(
              height: 20,
              constraints: const BoxConstraints(minWidth: 22),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: active
                    ? FfTokens.nocturneAccentSoft
                    : (_hover ? FfTokens.nocturneHv : Colors.transparent),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Icon(widget.icon, size: 13, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _TitleFitSizeButton extends StatefulWidget {
  const _TitleFitSizeButton({required this.tokens});

  final FfTokens tokens;

  @override
  State<_TitleFitSizeButton> createState() => _TitleFitSizeButtonState();
}

class _TitleFitSizeButtonState extends State<_TitleFitSizeButton> {
  final MenuController _menu = MenuController();
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final sizeLabel = _windowSizeLabel(MediaQuery.sizeOf(context));
    final open = _menu.isOpen;
    final fg = open || _hover ? FfTokens.nocturneTx : FfTokens.nocturneT2;
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(FfTokens.nocturneSf),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: FfTokens.nocturneLn2),
          ),
        ),
      ),
      builder: (context, controller, child) {
        return Tooltip(
          message: 'Window size',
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
                borderRadius: BorderRadius.circular(5),
                hoverColor: Colors.transparent,
                child: Container(
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: open || _hover
                        ? (open
                            ? FfTokens.nocturneAccentSoft
                            : FfTokens.nocturneHv)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        PhosphorIconsRegular.cornersOut,
                        size: 13,
                        color: fg,
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        PhosphorIconsRegular.caretDown,
                        size: 9,
                        color: fg.withValues(alpha: 0.7),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      menuChildren: [
        for (final option in _windowSizeOptions)
          MenuItemButton(
            onPressed: () {
              _menu.close();
              unawaited(_resizeWindow(context, option.$1));
            },
            child: Text(
              option.$2,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight:
                    option.$2 == sizeLabel ? FontWeight.w600 : FontWeight.w500,
                color: option.$2 == sizeLabel ? t.accent : t.text,
              ),
            ),
          ),
      ],
    );
  }
}

class _TitleNewSessionButton extends StatelessWidget {
  const _TitleNewSessionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const fg = FfTokens.nocturneTx;
    return Tooltip(
      message: 'New session',
      waitDuration: const Duration(milliseconds: 350),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          hoverColor: Colors.transparent,
          child: Container(
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: FfTokens.nocturneHv,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: FfTokens.nocturneLn),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(PhosphorIconsRegular.plus, size: 12, color: fg),
                SizedBox(width: 5),
                Text(
                  'New session',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    height: 1,
                    color: fg,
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
  });

  final FfTokens tokens;
  final CaptionV2Controller? controller;
  final VoidCallback onOpenSettings;
  final Future<void> Function() onAdminClosed;

  @override
  State<_TitleAccountChip> createState() => _TitleAccountChipState();
}

class _TitleAccountChipState extends State<_TitleAccountChip> {
  final MenuController _menu = MenuController();
  bool _hover = false;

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
      final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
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
                  fontWeight: FontWeight.w700,
                  height: 1,
                  color: FfTokens.nocturneTx,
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
                      color: FfTokens.gold,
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
      String? shortcut,
      Color? color,
      required VoidCallback onTap,
    }) {
      return MenuItemButton(
        onPressed: onTap,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 8),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          overlayColor: WidgetStatePropertyAll(
            FfTokens.nocturneHv.withValues(alpha: 0.9),
          ),
        ),
        child: SizedBox(
          width: 220,
          height: 28,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: color ?? FfTokens.nocturneTx,
                  ),
                ),
              ),
              if (shortcut != null)
                Text(
                  shortcut,
                  style: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.nocturneT3,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 6),
      consumeOutsideTap: true,
      style: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(FfTokens.nocturneSf),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(12),
        padding: WidgetStatePropertyAll(EdgeInsets.all(5)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(10)),
            side: BorderSide(color: FfTokens.nocturneLn2),
          ),
        ),
        shadowColor: WidgetStatePropertyAll(Color(0x80000000)),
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
                borderRadius: BorderRadius.circular(13),
                hoverColor: Colors.transparent,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 26,
                  padding: const EdgeInsets.fromLTRB(2, 0, 5, 0),
                  decoration: BoxDecoration(
                    color: active ? FfTokens.nocturneHv : FfTokens.nocturneEl,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: active
                          ? FfTokens.nocturneLn2
                          : FfTokens.nocturneLn,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      avatar(),
                      const SizedBox(width: 3),
                      Icon(
                        PhosphorIconsRegular.gearSix,
                        size: 13,
                        color: active
                            ? FfTokens.nocturneTx
                            : FfTokens.nocturneT2,
                      ),
                    ],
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
                avatar(size: 28, fontSize: 10.5),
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
                          fontSize: 12.5,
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
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: FfTokens.nocturneT2,
                        ),
                      ),
                    ],
                  ),
                ),
                const Text(
                  'Synced',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionOk,
                  ),
                ),
              ],
            ),
          ),
        if (signedIn)
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Divider(height: 1, thickness: 1, color: FfTokens.nocturneLn),
          ),
        menuItem(
          label: 'Settings…',
          shortcut: '$mod,',
          onTap: widget.onOpenSettings,
        ),
        menuItem(
          label: 'Account & billing…',
          onTap: () => unawaited(
            _TopChrome._openPreferences(
              context,
              widget.controller,
              openAccount: true,
            ),
          ),
        ),
        menuItem(
          label: 'Report a problem…',
          onTap: () => unawaited(
            showBugReportDialog(context, screen: 'caption_v2'),
          ),
        ),
        menuItem(
          label: 'Keyboard shortcuts',
          shortcut: '?',
          onTap: () => unawaited(
            showCaptionV2ShortcutsDialog(context, ftpMode: ftpMode),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Divider(height: 1, thickness: 1, color: FfTokens.nocturneLn),
        ),
        if (signedIn) ...[
          menuItem(
            label: 'Switch account',
            onTap: () => unawaited(_switchAccount()),
          ),
          menuItem(
            label: 'Sign out',
            color: FfTokens.danger,
            onTap: () => unawaited(AuthService.instance.signOut()),
          ),
        ] else
          menuItem(
            label: 'Sign in',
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
    ScaffoldMessenger.of(context).showSnackBar(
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
    final matching = names.isNotEmpty
        ? names
        : (query.isNotEmpty ? query : '');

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
class _SessionLoadingPane extends StatelessWidget {
  const _SessionLoadingPane({
    required this.tokens,
    required this.label,
    this.onStop,
  });

  final FfTokens tokens;
  final String label;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Preparing session',
                textAlign: TextAlign.center,
                style: tokens.labelStyle.copyWith(
                  fontSize: tokens.textSizeBody,
                  color: tokens.text,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: tokens.secondaryLabelStyle.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              if (onStop != null) ...[
                const SizedBox(height: 16),
                TextButton(
                  onPressed: onStop,
                  child: Text(
                    'Stop',
                    style: tokens.metaStyle.copyWith(
                      color: tokens.text,
                      fontWeight: FontWeight.w600,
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
            style: t.labelStyle.copyWith(fontSize: t.textSizeBody, color: t.text),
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
                              child: CircularProgressIndicator(strokeWidth: 2),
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
