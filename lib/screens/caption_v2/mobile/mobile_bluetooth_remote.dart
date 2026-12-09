import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, MaskFilter, BlurStyle;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/bluetooth_remote/bluetooth_remote_client.dart';
import '../../../services/bluetooth_remote/bluetooth_remote_host.dart';
import '../../../services/bluetooth_remote/local_remote_facade.dart';
import '../../../services/bluetooth_remote/remote_protocol.dart';
import '../../../services/bluetooth_remote/wheel_categories.dart';
import '../../../services/preferences_service.dart';
import '../../../theme/ff_glass_sheen.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/flo_loading_rocket.dart';
import '../data/caption_history.dart';
import '../data/caption_v2_controller.dart';
import '../widgets/aa_text_size_control.dart';
import '../widgets/freeform_pill.dart';
import '../widgets/ftp_history_dialog.dart';
import '../widgets/transmit_dock.dart' show FtpInfoBar, FtpInfoSummary;
import 'mobile_design.dart';
import 'mobile_phone_frame.dart';
import '../../../widgets/top_toast.dart';

/// Phone Bluetooth remote — also opens locally on desktop Big Picture.
class MobileBluetoothRemotePage extends StatefulWidget {
  const MobileBluetoothRemotePage({
    super.key,
    this.localController,
    this.onEditCaptionStyle,
    this.onEditRosters,
    this.onEditVerbs,
    this.onCopy,
    this.onPaste,
    this.onPasteLast,
    this.onRefresh,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
  });

  /// When set, runs against this session in-process (no BLE).
  final CaptionV2Controller? localController;

  /// Desktop Big Picture: open the caption-style editor from the caption title.
  final VoidCallback? onEditCaptionStyle;

  /// Desktop Big Picture: open the shared roster editor.
  final VoidCallback? onEditRosters;

  /// Desktop Big Picture: open Preferences → Verbs.
  final VoidCallback? onEditVerbs;

  /// Desktop Big Picture tool strip (above Save / FTP).
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onPasteLast;
  final VoidCallback? onRefresh;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const MobileBluetoothRemotePage(),
      ),
    );
  }

  /// Desktop Big Picture: compact phone remote anchored at [globalPosition].
  static Future<void> openLocal(
    BuildContext context,
    CaptionV2Controller controller, {
    Offset? globalPosition,
  }) {
    const phoneW = 300.0;
    const phoneH = 560.0;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Remote',
      barrierColor: Colors.transparent,
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(ctx);
        final anchor =
            globalPosition ?? Offset(size.width / 2, size.height / 2);
        final left = (anchor.dx - phoneW / 2)
            .clamp(8.0, math.max(8.0, size.width - phoneW - 8))
            .toDouble();
        final top = (anchor.dy - phoneH / 2)
            .clamp(8.0, math.max(8.0, size.height - phoneH - 8))
            .toDouble();
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: phoneW,
              height: phoneH,
              child: FadeTransition(
                opacity: animation,
                child: Material(
                  color: Colors.transparent,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: MobileDesign.bg.withValues(alpha: 0.82),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: const Color(0x662A2F36),
                        width: 1.5,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 28,
                          offset: Offset(0, 12),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: ScrollConfiguration(
                        behavior: const MobileDragScrollBehavior(),
                        child: ColoredBox(
                          color: MobileDesign.bg.withValues(alpha: 0.55),
                          child: MobileBluetoothRemotePage(
                            localController: controller,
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
      },
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return child;
      },
    );
  }

  @override
  State<MobileBluetoothRemotePage> createState() =>
      _MobileBluetoothRemotePageState();
}

class _MobileBluetoothRemotePageState extends State<MobileBluetoothRemotePage>
    with WidgetsBindingObserver {
  static const _playerGap = 5.0;
  static const _rosterCols = 7;
  static const _rosterTileHMin = 30.0;

  /// Jersey-range label + glowing rule above each roster row (matches captioning).
  static const _rangeLabelH = 15.0;
  static const _contentPad = 12.0;

  /// Near-black behind the grey cards and bottom dock.
  static final _panelBg = FfTokens.nocturneDeep;

  /// rgba(255,255,255,.07)
  static const _hairline = Color(0x12FFFFFF);

  /// White at 3% over a grey card (header / period / tabs).
  static const _barWash = Color(0x08FFFFFF);

  /// Player / verb / ALSO chips — one step lighter than the card.
  static const _rosterChip = Color(0xFF242B32);
  static const _selectedLabel = Color(0xFFCFE7F3);
  static const _selectedName = Color(0xFF9FC7DB);
  static const _verbTabPin = Color(0xFF7FB4CF);
  static const double _captionBoxMinH = 90;
  static const double _captionBoxMaxH = 320;
  static const double _captionBoxDefaultH = 140;

  late final dynamic _client;
  LocalRemoteFacade? _localFacade;
  final _pinCtrl = TextEditingController();
  final _captionCtrl = TextEditingController();
  final _captionFocus = FocusNode();
  final _pageFocus = FocusNode(debugLabel: 'remoteMainPages');
  final _customVerbCtrl = TextEditingController();
  final _customVerbFocus = FocusNode(debugLabel: 'remoteCustomVerb');

  /// Team body is only Home/Away. Verbs is a separate overlay, never a
  /// middle page — Tab/wheel cannot land on it.
  bool _awayTeam = false;
  bool _showingVerbs = false;
  int get _mainPage => _showingVerbs ? 1 : (_awayTeam ? 2 : 0);

  /// Tabs (0 home · 1 verbs · 2 away) showing favourites only (★ toggle).
  final Set<int> _favesOnly = {};

  void _toggleFaves(int page) => _tap(() => setState(() {
        if (!_favesOnly.remove(page)) _favesOnly.add(page);
      }));

  /// Team roster honouring that tab's ★ favourites filter.
  List<RemotePlayerInfo> _teamPlayers(RemoteSessionState s, bool isHome) {
    final all = isHome ? s.home : s.away;
    if (!_favesOnly.contains(isHome ? 0 : 2)) return all;
    return all.where((p) => p.favorite).toList();
  }

  Timer? _statusTicker;

  /// Big Picture: Space/Tab uses so the hint strip can retire learned keys.
  Map<String, int> _keyHintUses = const {};
  bool _keyHintsLoaded = false;

  /// Key whose hint keycap is briefly lit after a press.
  String? _litKey;
  Timer? _litKeyTimer;
  bool _lastTickStale = false;
  Timer? _captionSendTimer;
  Timer? _customVerbSendTimer;
  DateTime? _lastWheelPageSwitch;
  double _wheelPageAccum = 0;
  String _lastSyncedCaption = '';
  String _lastSyncedCustomVerb = '';
  int _lastSyncedFrameIndex = -1;

  String? _rememberedPin;
  String? _rememberedHostName;
  bool _pairingLoaded = false;
  bool _showPinEntry = false;
  _FootballUnit _homeUnit = _FootballUnit.off;
  _FootballUnit _awayUnit = _FootballUnit.off;

  /// Set true to re-enable hold/double-tap verb wheel + list popover.
  /// Implementation is kept below; UI wiring is gated on this flag.
  static const bool _holdVerbPickerEnabled = false;

  /// Hold-for-verb wheel over the roster card body.
  _VerbWheelSession? _verbWheel;

  /// Hold-for-verb list popover (alternate to the wheel).
  _VerbListSession? _verbList;

  /// `wheel` (default) or `list` — hold verb picker UI.
  String _holdVerbUi = 'wheel';

  /// 320 ms hold-to-open on a player tile (design trigger).
  Timer? _playerHoldTimer;
  int? _holdPointerId;
  Offset? _holdOriginGlobal;
  double _holdTravel = 0;
  RemotePlayerInfo? _holdPlayer;
  Rect? _holdTileRect;

  /// Double-tap also opens the picker (does not pin on release).
  String? _lastPlayerTapCode;
  DateTime? _lastPlayerTapAt;

  /// Double-tap a verb → jump to the roster still missing a player.
  String? _lastVerbTapKey;
  DateTime? _lastVerbTapAt;
  bool _remoteOpenNotified = false;
  bool _customEditorOpen = false;
  double _captionFontSize = PreferencesService.captionTextSizeDefault;
  double _captionBoxHeight = _captionBoxDefaultH;
  PreferencesService? _prefs;

  bool get _isLocal => widget.localController != null;

  /// In-app (Visual layout) the remote sits on a frosted panel: its boxes
  /// turn translucent so the glass shows through. The phone keeps solids.
  Color _glass(Color c) => _isLocal ? c.withValues(alpha: 0.3) : c;

  /// Last view sent to the desktop (phone) so only changes go over BLE.
  RemoteViewState? _lastSentView;
  bool _viewSendScheduled = false;

  RemoteViewState get _currentView => RemoteViewState(
        awayTeam: _awayTeam,
        showingVerbs: _showingVerbs,
        homeUnit: _homeUnit.name,
        awayUnit: _awayUnit.name,
      );

  /// Phone: after each build, push the visible page to the desktop when it
  /// changed so the Big Picture remote shows the same tab.
  void _scheduleViewSync() {
    if (_isLocal || _viewSendScheduled) return;
    _viewSendScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewSendScheduled = false;
      if (!mounted || !_client.isPairedLive) return;
      final view = _currentView;
      if (view == _lastSentView) return;
      _lastSentView = view;
      unawaited(_client.sendView(view));
    });
  }

  /// Desktop Big Picture: follow the phone's page while a phone is driving.
  void _onPhoneViewChanged() {
    final view = BluetoothRemoteHost.instance.remoteView.value;
    if (view == null || !mounted) return;
    _FootballUnit unit(String name) => _FootballUnit.values.firstWhere(
          (u) => u.name == name,
          orElse: () => _FootballUnit.off,
        );
    setState(() {
      _awayTeam = view.awayTeam;
      _showingVerbs = view.showingVerbs;
      _homeUnit = unit(view.homeUnit);
      _awayUnit = unit(view.awayUnit);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final local = widget.localController;
    if (local != null) {
      _localFacade = LocalRemoteFacade(local);
      _client = _localFacade!;
    } else {
      _client = BluetoothRemoteClient.instance;
    }
    _client.addListener(_onClient);
    _captionFocus.addListener(_onCaptionFocusChanged);
    _customVerbFocus.addListener(_onCustomVerbFocusChanged);
    // Tab → Home↔Away. Hardware handler so it works even when Big Picture
    // focus is outside this subtree (Shortcuts alone miss those presses).
    HardwareKeyboard.instance.addHandler(_handleHardwareTeamKeys);
    widget.localController?.addListener(_onLocalControllerChanged);
    if (local != null) {
      BluetoothRemoteHost.instance.remoteView.addListener(_onPhoneViewChanged);
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _onPhoneViewChanged());
    }
    // Only the stale-state header depends on wall-clock time: rebuild the
    // whole remote only when that flips, not every second.
    _statusTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _captionFocus.hasFocus || _customVerbFocus.hasFocus) {
        return;
      }
      final stale = _isStateStale();
      if (stale == _lastTickStale) return;
      _lastTickStale = stale;
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrap());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_ensureConnectedToRememberedHost());
    }
    // Backgrounding cancels an open verb picker with no selection change.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _closeVerbPicker();
    }
  }

  void _closeVerbPicker() {
    if (_verbWheel == null && _verbList == null) return;
    setState(() {
      _verbWheel = null;
      _verbList = null;
    });
  }

  void _closeVerbWheel() => _closeVerbPicker();

  Future<void> _bootstrap() async {
    final prefs = await PreferencesService.getInstance();
    final captionSize = await prefs.getCaptionTextSize();
    final captionH = await prefs.getBluetoothRemoteCaptionHeight();
    final holdUi = await prefs.getBluetoothRemoteHoldVerbUi();
    if (_isLocal) {
      final hintUses = await prefs.getBigPictureKeyHintUses();
      if (!mounted) return;
      setState(() {
        _keyHintUses = hintUses;
        _keyHintsLoaded = true;
        _prefs = prefs;
        _pairingLoaded = true;
        _showPinEntry = false;
        _rememberedHostName = 'This Mac';
        _captionFontSize = captionSize;
        _captionBoxHeight = captionH;
        _holdVerbUi = holdUi;
      });
      _syncCaptionFromSession(force: true);
      return;
    }
    final remembered = await _client.loadRememberedPairing();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _rememberedPin = remembered.pin;
      _rememberedHostName = remembered.hostName;
      _pairingLoaded = true;
      _captionFontSize = captionSize;
      _captionBoxHeight = captionH;
      _holdVerbUi = holdUi;
      _showPinEntry = remembered.pin == null && !_client.authed;
      if (remembered.pin != null) {
        _pinCtrl.text = remembered.pin!;
      }
    });
    await _ensureConnectedToRememberedHost();
    _notifyRemoteOpenIfReady();
  }

  void _notifyRemoteOpenIfReady() {
    if (!_client.isPairedLive || _remoteOpenNotified) return;
    _remoteOpenNotified = true;
    unawaited(_client.notifyRemoteOpen());
  }

  Future<void> _ensureConnectedToRememberedHost() async {
    if (!_pairingLoaded || !mounted) return;
    if (_client.isPairedLive) {
      _notifyRemoteOpenIfReady();
      return;
    }
    final pin = (_rememberedPin ?? '').trim();
    if (pin.length == 4) {
      _client.startPresenceWatch();
      return;
    }
    // No remembered pair — manual scan so the user can pick a host.
    if (!_client.connecting && !_client.scanning) {
      await _client.startScan();
    }
  }

  void _cancelPlayerHold({bool clearPointer = true}) {
    _playerHoldTimer?.cancel();
    _playerHoldTimer = null;
    _holdPlayer = null;
    _holdTileRect = null;
    _holdOriginGlobal = null;
    _holdTravel = 0;
    if (clearPointer) _holdPointerId = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelPlayerHold();
    _statusTicker?.cancel();
    _litKeyTimer?.cancel();
    _client.removeListener(_onClient);
    _localFacade?.dispose();
    // Hub may resume presence watch after pop; leave the live pair alone.
    _pinCtrl.dispose();
    _captionSendTimer?.cancel();
    _customVerbSendTimer?.cancel();
    _captionFocus.removeListener(_onCaptionFocusChanged);
    _captionFocus.dispose();
    _customVerbFocus.removeListener(_onCustomVerbFocusChanged);
    _customVerbFocus.dispose();
    HardwareKeyboard.instance.removeHandler(_handleHardwareTeamKeys);
    widget.localController?.removeListener(_onLocalControllerChanged);
    if (_isLocal) {
      BluetoothRemoteHost.instance.remoteView
          .removeListener(_onPhoneViewChanged);
    }
    _pageFocus.dispose();
    _captionCtrl.dispose();
    _customVerbCtrl.dispose();
    super.dispose();
  }

  /// Do not follow desktop columnFocus. Auto-advance and Space on the
  /// captioning columns set it to Verbs (1); Tab/wheel on this remote own
  /// Home↔Away themselves.
  void _onLocalControllerChanged() {}

  /// Big Picture / remote: Tab = Home↔Away, Space = Verbs.
  /// Always consume Tab so WidgetsApp NextFocusIntent cannot walk the
  /// Home → Verbs → Away buttons.
  bool _handleHardwareTeamKeys(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final key = event.logicalKey;
    final isTab = key == LogicalKeyboardKey.tab;
    final isSpace = key == LogicalKeyboardKey.space;
    if (!isTab && !isSpace) return false;
    if (!mounted) return false;
    final linked = _isLocal || (_client.connected && _client.authed);
    if (!linked) return false;
    final typing = _captionFocus.hasFocus ||
        _customVerbFocus.hasFocus ||
        _customEditorOpen;
    if (isTab) {
      if (!typing) {
        if (_canCycleMainPages && event is KeyDownEvent) _noteKeyUsed('tab');
        _cycleTeams(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      }
      return true;
    }
    if (typing) return false;
    if (_verbWheel != null || _verbList != null) return true;
    if (_canCycleMainPages && _mainPage != 1 && event is KeyDownEvent) {
      _noteKeyUsed('space');
    }
    _goToVerbsPage();
    return true;
  }

  /// Saved use-count meaning "user tapped Hide". Preferences → Big Picture
  /// keyboard hints → Show again clears it.
  static const _keyHintHiddenMark = 999;

  /// Light the hint keycap briefly so the user sees which shortcut fired.
  void _noteKeyUsed(String key) {
    if (!_isLocal) return;
    _litKeyTimer?.cancel();
    setState(() => _litKey = key);
    _litKeyTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _litKey = null);
    });
  }

  bool _keyHintVisible(String key) =>
      (_keyHintUses[key] ?? 0) < _keyHintHiddenMark;

  void _hideKeyHints() {
    HapticFeedback.selectionClick();
    setState(() {
      _keyHintUses = {
        for (final k in PreferencesService.keyHintKeys) k: _keyHintHiddenMark,
      };
    });
    final prefs = _prefs;
    if (prefs == null) return;
    for (final k in PreferencesService.keyHintKeys) {
      unawaited(prefs.saveBigPictureKeyHintUses(k, _keyHintHiddenMark));
    }
  }

  /// Big Picture: one quiet line above TOR · ⚡ · FLA that only shows the
  /// keys that do something right now, and retires each once learned.
  Widget _keyHintStrip(RemoteSessionState s) {
    final hints = <Widget>[
      if (_keyHintVisible('tab'))
        _KeyHint(
          keyLabel: 'Tab',
          action: 'to cycle between teams',
          lit: _litKey == 'tab',
        ),
      if (_keyHintVisible('space'))
        _KeyHint(
          keyLabel: 'Space bar',
          action: 'to go to verbs',
          lit: _litKey == 'space',
        ),
    ];
    final show = _keyHintsLoaded && hints.isNotEmpty;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox(width: double.infinity, height: 0)
          : Container(
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: _hairline)),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(right: 10),
                        child: Text(
                          'Speed shortcuts:',
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: Color(0xFFB4B9BE),
                          ),
                        ),
                      ),
                      for (var i = 0; i < hints.length; i++) ...[
                        if (i > 0)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10),
                            child: Text(
                              '·',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF4A4F55),
                              ),
                            ),
                          ),
                        hints[i],
                      ],
                    ],
                  ),
                  Positioned(
                    right: 6,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Tooltip(
                        message: 'Hide shortcut hints\n'
                            '(Preferences → Big Picture keyboard hints to show again)',
                        child: InkWell(
                          onTap: _hideKeyHints,
                          canRequestFocus: false,
                          borderRadius: BorderRadius.circular(4),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            child: Text(
                              'Hide',
                              style: TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.3,
                                color: Color(0xFF6A6E73),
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
    );
  }

  void _goToVerbsPage() {
    if (!_canCycleMainPages) return;
    if (_mainPage == 1) return;
    _goToMainPage(1);
  }

  void _onCaptionFocusChanged() {
    if (!_captionFocus.hasFocus) {
      _flushCaptionToDesktop();
    }
    if (mounted) setState(() {});
  }

  void _onCustomVerbFocusChanged() {
    if (!_customVerbFocus.hasFocus) {
      _flushCustomVerbToDesktop();
    }
    if (mounted) setState(() {});
  }

  Future<void> _openCustomVerbEditor() async {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    _syncCustomVerbFromSession(force: true);

    // Freeze underlay layout while the sheet + keyboard are up so the verb
    // columns don't shift from view-inset / safe-area changes.
    setState(() => _customEditorOpen = true);

    // Modal route + fresh FocusNode is the reliable iOS keyboard path.
    // In-page TextFields on this remote were getting focus without an IME.
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: MobileDesign.panel,
        barrierColor: const Color(0x99000000),
        builder: (sheetContext) {
          return _RemoteCustomVerbSheet(
            initialText: _customVerbCtrl.text,
            pinned: _client.session.customVerbPinned,
            lastCustomVerb: _client.session.lastCustomVerb,
            onChanged: (value) {
              _customVerbCtrl.value = TextEditingValue(
                text: value,
                selection: TextSelection.collapsed(offset: value.length),
              );
              _lastSyncedCustomVerb = value;
              unawaited(_client.setCustomVerb(value));
            },
            onTogglePin: () {
              unawaited(_client.toggleCustomVerbPin());
            },
            onUseLast: () {
              final last = _client.session.lastCustomVerb.trim();
              if (last.isEmpty) return null;
              unawaited(_client.useLastCustomVerb());
              return last;
            },
            onDone: () {
              _flushCustomVerbToDesktop();
              Navigator.of(sheetContext).pop();
            },
          );
        },
      );
    } finally {
      if (mounted) {
        _syncCustomVerbFromSession(force: true);
        setState(() => _customEditorOpen = false);
      }
    }
  }

  void _syncCaptionFromSession({bool force = false}) {
    final frame = _client.session.frameIndex;
    final frameChanged = frame != _lastSyncedFrameIndex;
    _lastSyncedFrameIndex = frame;
    final next = _client.session.captionPreview;
    // Don't clobber in-progress typing. Still take host text when the frame
    // advances, or when the box still matches the last sync (e.g. IPTC
    // original caption finished loading under an empty optimistic box).
    if (!force &&
        !frameChanged &&
        _captionFocus.hasFocus &&
        _captionCtrl.text != _lastSyncedCaption) {
      return;
    }
    if (next == _captionCtrl.text) {
      _lastSyncedCaption = next;
      return;
    }
    _captionCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _lastSyncedCaption = next;
  }

  void _syncCustomVerbFromSession({bool force = false}) {
    if (!force && _customVerbFocus.hasFocus) return;
    final s = _client.session;
    final next = s.customVerbPinned && s.customVerb.trim().isEmpty
        ? s.lastCustomVerb
        : s.customVerb;
    if (next == _customVerbCtrl.text) {
      _lastSyncedCustomVerb = next;
      return;
    }
    _customVerbCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _lastSyncedCustomVerb = next;
  }

  void _onDesktopCustomVerbChanged(String value) {
    _lastSyncedCustomVerb = value;
    unawaited(_client.setCustomVerb(value));
    setState(() {});
  }

  void _useLastDesktopCustomVerb() {
    final last = _client.session.lastCustomVerb.trim();
    if (last.isEmpty) return;
    unawaited(_client.useLastCustomVerb());
    _customVerbCtrl.value = TextEditingValue(
      text: last,
      selection: TextSelection.collapsed(offset: last.length),
    );
    _lastSyncedCustomVerb = last;
    setState(() {});
  }

  void _onCaptionEdited(String value) {
    _captionSendTimer?.cancel();
    // Coalesce on the client write queue — push every keystroke live.
    _lastSyncedCaption = value;
    unawaited(_client.setCaption(value));
    // Re-fit the box height to the text as it grows (Visual mode).
    if (_isLocal && mounted) setState(() {});
  }

  void _flushCaptionToDesktop() {
    _captionSendTimer?.cancel();
    final value = _captionCtrl.text;
    if (value == _lastSyncedCaption) return;
    unawaited(_client.setCaption(value));
    _lastSyncedCaption = value;
  }

  void _flushCustomVerbToDesktop() {
    _customVerbSendTimer?.cancel();
    final value = _customVerbCtrl.text;
    if (value == _lastSyncedCustomVerb) return;
    unawaited(_client.setCustomVerb(value));
    _lastSyncedCustomVerb = value;
  }

  void _onClient() {
    if (!mounted) return;
    _syncCaptionFromSession();
    _syncCustomVerbFromSession();
    // Always redraw: period / players / verbs must track the desktop even
    // while a text field has focus (the syncs above already protect typing).
    setState(() {});
    if (_client.authed && _rememberedPin == null) {
      final pin = _pinCtrl.text.trim();
      if (pin.length == 4) {
        _rememberedPin = pin;
        _rememberedHostName = _client.connectedName;
        _showPinEntry = false;
      }
    }
    // Once paired, keep watching so a drop auto-heals while this page is open.
    if (_client.isPairedLive && (_rememberedPin ?? '').trim().length == 4) {
      _client.startPresenceWatch();
      _notifyRemoteOpenIfReady();
    } else if (!_client.isPairedLive) {
      _remoteOpenNotified = false;
      // Resend the page on the next pair so the desktop matches at once.
      _lastSentView = null;
    }
  }

  Future<void> _forgetPairing() async {
    await _client.forgetRememberedPairing();
    if (!mounted) return;
    setState(() {
      _rememberedPin = null;
      _rememberedHostName = null;
      _showPinEntry = true;
      _pinCtrl.clear();
    });
  }

  Future<void> _disconnect() async {
    await _client.disconnect();
    await _ensureConnectedToRememberedHost();
  }

  Future<void> _forgetCurrentMac() async {
    await _client.disconnect();
    await _forgetPairing();
    await _client.startScan();
  }

  Future<void> _connect(RemoteHostCandidate host) async {
    final pin = _pinCtrl.text.trim().isNotEmpty
        ? _pinCtrl.text.trim()
        : (host.pinHint ?? _rememberedPin ?? '');
    if (pin.length != 4) {
      setState(() => _showPinEntry = true);
      ScaffoldMessenger.of(context).showTopSnackBar(
        const SnackBar(
          content: Text('Enter the 4-digit PIN shown on the desktop'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    await _client.connect(host, pin: pin);
  }

  void _dismissKeyboard() {
    if (!_captionFocus.hasFocus) return;
    _flushCaptionToDesktop();
    _captionFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _tap(VoidCallback action) {
    _dismissKeyboard();
    HapticFeedback.selectionClick();
    action();
  }

  Future<void> _tapAsync(Future<void> Function() action) async {
    _dismissKeyboard();
    // Fire-and-forget: awaiting the platform haptic call delayed every
    // remote command by a platform-channel round trip.
    unawaited(HapticFeedback.selectionClick());
    await action();
  }

  bool _isFootball(RemoteSessionState s) {
    final sport = s.sport.trim().toLowerCase();
    return sport == 'football' ||
        sport == 'nfl' ||
        sport == 'ncaafb' ||
        sport == 'ncaaf';
  }

  bool _isStateStale() {
    final at = _client.lastStateAt;
    if (!_client.connected || !_client.authed || at == null) return false;
    return DateTime.now().difference(at) > const Duration(seconds: 5);
  }

  bool _isSessionLoading(RemoteSessionState s) => s.sessionLoading == true;

  bool _isSessionReady(RemoteSessionState s) => s.sessionReady != false;

  String get _recognizedHostLabel {
    final fromState = _client.session.hostName.trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(fromState)) {
      return fromState;
    }
    final connected = (_client.connectedName ?? '').trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(connected)) {
      return connected;
    }
    final remembered = (_rememberedHostName ?? '').trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(remembered)) {
      return remembered;
    }
    return 'Desktop';
  }

  _RemoteHeaderState _headerState(RemoteSessionState s) {
    if (_client.connected && _client.authed) {
      final sessionOpen = _isSessionReady(s) && !_isSessionLoading(s);
      // Show the Mac as recognized right away — session wait lives in the body.
      if (_isStateStale() && !sessionOpen) {
        return const _RemoteHeaderState(
          label: 'Waiting for desktop app',
          dot: MobileDesign.textMuted,
          ring: Color(0x146A6E73),
        );
      }
      if (!sessionOpen) {
        return const _RemoteHeaderState(
          label: 'Waiting for desktop app',
          dot: MobileDesign.gold,
          ring: Color(0x26E8C547),
        );
      }
      return _RemoteHeaderState(
        label: _recognizedHostLabel,
        dot: _isStateStale() ? MobileDesign.gold : MobileDesign.ok,
        ring:
            _isStateStale() ? const Color(0x26E8C547) : const Color(0x267FD6A0),
      );
    }
    final status = (_client.status ?? '').toLowerCase();
    if (_client.connecting ||
        _client.connected ||
        status.contains('authenticating') ||
        status.contains('connecting') ||
        status.contains('pairing')) {
      return _RemoteHeaderState(
        label: _client.connected
            ? 'Recognized · $_recognizedHostLabel'
            : 'Pairing…',
        dot: MobileDesign.gold,
        ring: const Color(0x26E8C547),
      );
    }
    return const _RemoteHeaderState(
      label: 'Not connected',
      dot: MobileDesign.danger,
      ring: Color(0x26F07167),
    );
  }

  bool get _isPairingInFlight =>
      _client.connecting || (_client.connected && !_client.authed);

  @override
  Widget build(BuildContext context) {
    _scheduleViewSync();
    final s = _client.session;
    final linked = _isLocal || (_client.connected && _client.authed);
    // Keep buttons hidden until desktop reports sessionReady (rosters/verbs
    // alone are not enough — they arrive mid-load while the Mac rocket runs).
    final waitingSession =
        !_isLocal && linked && (_isSessionLoading(s) || !_isSessionReady(s));
    // Pairing + desktop session prep reuse the rocket + photographer loader.
    if (!_isLocal && (_isPairingInFlight || waitingSession)) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: MobileDesign.bg,
          body: _remoteAppLoadingPane(
            title: waitingSession
                ? 'Waiting for desktop app'
                : (_client.connected ? 'Recognized' : 'Connecting'),
            label: waitingSession
                ? (_isSessionLoading(s)
                    ? ((s.sessionLoadingLabel ?? '').trim().isEmpty
                        ? 'Desktop is still loading…'
                        : s.sessionLoadingLabel!.trim())
                    : 'Open a caption session on desktop to start')
                : (_client.connected
                    ? _recognizedHostLabel
                    : (_recognizedHostLabel == 'Desktop'
                        ? 'Connecting to your desktop FloFile'
                        : 'Connecting to $_recognizedHostLabel')),
          ),
        ),
      );
    }

    final showRemoteChrome = linked;

    // Bottom safe area is applied inside the action dock so the dock
    // chrome extends edge-to-edge while controls stay clear of the home indicator.
    Widget body = SafeArea(
      top: !_isLocal,
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_isLocal)
            (!showRemoteChrome ? _pairingHeader() : _remoteHeader(s)),
          if (!linked)
            Expanded(child: _pairingPane())
          else
            Expanded(child: _connectedBody(s)),
        ],
      ),
    );
    // Keep underlay metrics stable while the custom sheet keyboard is up.
    if (_customEditorOpen) {
      final mq = MediaQuery.of(context);
      body = MediaQuery(
        data: mq.copyWith(viewInsets: EdgeInsets.zero),
        child: body,
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ScrollConfiguration(
        // Drop FloScrollBehavior's 12px gutter so roster tiles span edge-to-edge.
        behavior: const MobileDragScrollBehavior(),
        child: Scaffold(
          // Near-black behind the grey cards (#0B0E10). Local Big Picture
          // paints the same via its parent; keep opaque for the phone remote.
          backgroundColor: _isLocal ? Colors.transparent : _panelBg,
          // Only shrink for caption editing. Custom-verb sheet owns its own
          // keyboard inset — resizing here made the verb grid jump/jank.
          resizeToAvoidBottomInset:
              !_customEditorOpen && _captionFocus.hasFocus,
          body: body,
        ),
      ),
    );
  }

  /// Same rocket + photographer as caption session loading.
  Widget _remoteAppLoadingPane({
    required String title,
    required String label,
  }) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final topPad = MediaQuery.paddingOf(context).top;
    return Stack(
      fit: StackFit.expand,
      children: [
        const FloLoadingRocket(
          claimActive: false,
          cruiseOnly: true,
        ),
        Positioned(
          top: topPad + 4,
          left: 4,
          child: IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              PhosphorIconsRegular.caretLeft,
              color: MobileDesign.textSecondary,
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 32 + bottomPad),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: MobileDesign.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 13,
                      color: MobileDesign.textSecondary,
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

  Widget _pairingHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Close remote',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              PhosphorIconsRegular.caretLeft,
              color: MobileDesign.text,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Bluetooth Remote',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: MobileDesign.text,
                  ),
                ),
                Text(
                  _client.status ?? 'Not connected',
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 12,
                    color: MobileDesign.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Rescan',
            onPressed: _client.scanning ? null : _client.startScan,
            icon: Icon(
              PhosphorIconsRegular.arrowsClockwise,
              color:
                  _client.scanning ? MobileDesign.textMuted : MobileDesign.text,
            ),
          ),
        ],
      ),
    );
  }

  Widget _remoteHeader(RemoteSessionState s) {
    final state = _headerState(s);
    final frameText = s.frameCount <= 0
        ? '0 / 0'
        : '${(s.frameIndex + 1).clamp(1, s.frameCount)} / ${s.frameCount}';
    // Single-line header (title · status) — thin so the verb buttons get
    // the height.
    return Container(
      color: MobileDesign.panel,
      height: 36,
      padding: const EdgeInsets.fromLTRB(0, 0, 6, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(
              PhosphorIconsRegular.caretLeft,
              size: 18,
              color: MobileDesign.textSecondary,
            ),
          ),
          const Text(
            'Remote',
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: MobileDesign.text,
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: state.dot,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: state.ring,
                  blurRadius: 0,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              state.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 12,
                color: MobileDesign.textSecondary,
              ),
            ),
          ),
          Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: MobileDesign.chip,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: frameText.split('/').first.trim(),
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFE8EEF4),
                    ),
                  ),
                  TextSpan(
                    text: ' / ${frameText.split('/').last.trim()}',
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF6A6E73),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!_isLocal) ...[
            const SizedBox(width: 6),
            PopupMenuButton<_RemoteMenuAction>(
              tooltip: 'Remote menu',
              padding: EdgeInsets.zero,
              color: MobileDesign.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: MobileDesign.line2),
              ),
              onSelected: (value) {
                switch (value) {
                  case _RemoteMenuAction.disconnect:
                    unawaited(_disconnect());
                  case _RemoteMenuAction.forget:
                    unawaited(_forgetCurrentMac());
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: _RemoteMenuAction.disconnect,
                  child: Text('Disconnect'),
                ),
                PopupMenuItem(
                  value: _RemoteMenuAction.forget,
                  child: Text('Forget this Mac'),
                ),
              ],
              child: const SizedBox(
                width: 32,
                height: 32,
                child: Icon(
                  PhosphorIconsBold.dotsThree,
                  size: 18,
                  color: MobileDesign.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _connectedBody(RemoteSessionState s) {
    // Session wait is handled by the rocket loader in [build].
    final captionFocused = !_isLocal && _captionFocus.hasFocus;
    // Only compact for caption focus — not the custom-verb sheet keyboard.
    final compactForKeyboard = captionFocused;
    final bottomInset = !_isLocal ? MediaQuery.paddingOf(context).bottom : 0.0;
    return Focus(
      focusNode: _pageFocus,
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        // Consume only — hardware handler already switches the page.
        // Calling _cycleTeams here too made Tab leave Verbs then immediately
        // toggle back, so it looked stuck on one team.
        if (event.logicalKey == LogicalKeyboardKey.tab) {
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.space) {
          if (_captionFocus.hasFocus || _customVerbFocus.hasFocus) {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ColoredBox(
        // Desktop Visual: clear so the glass pane behind shows through.
        color: _isLocal ? Colors.transparent : _panelBg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  4,
                  4,
                  4,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (captionFocused)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: _dismissKeyboard,
                            icon: const Icon(
                              PhosphorIconsRegular.check,
                              size: 16,
                              color: MobileDesign.accentBright,
                            ),
                            label: const Text(
                              'Done',
                              style: TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: MobileDesign.accentBright,
                              ),
                            ),
                          ),
                        ),
                      ),
                    // Caption card owns the period footer.
                    _captionPreviewBox(s),
                    const SizedBox(height: 6),
                    // Roster card owns TOR · VERBS · FLA + ALSO.
                    // Use Listener (not GestureDetector) so long-press pin
                    // on player/verb tiles isn't stolen by a parent tap arena.
                    Expanded(
                      child: ExcludeFocusTraversal(
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) {
                            _dismissKeyboard();
                            if (!_pageFocus.hasFocus) {
                              _pageFocus.requestFocus();
                            }
                          },
                          child: _rosterCard(s),
                        ),
                      ),
                    ),
                    // Tight gap — custom field sits just above the dock.
                    const SizedBox(height: 4),
                  ],
                ),
              ),
            ),
            if (!compactForKeyboard) _actionDock(s, bottomInset: bottomInset),
          ],
        ),
      ),
    );
  }

  /// Grey roster card: tab bar on top, PageView body, ALSO inside each roster page.
  Widget _rosterCard(RemoteSessionState s) {
    final wheel = _holdVerbPickerEnabled ? _verbWheel : null;
    final list = _holdVerbPickerEnabled ? _verbList : null;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // Near-black — close to the panel bg so chips (#242B32) pop harder.
        color: _glass(const Color(0xFF0C0F12)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isLocal) _keyHintStrip(s),
          _mainSwitch(s),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Touch swipe: home ← → verbs ← → away (was a PageView).
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  supportedDevices: const {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.stylus,
                  },
                  onHorizontalDragStart: (_) => _swipeDx = 0,
                  onHorizontalDragUpdate: (d) => _swipeDx += d.delta.dx,
                  onHorizontalDragEnd: (d) =>
                      _onMainSwipe(d.primaryVelocity ?? 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _showingVerbs
                            ? _verbsScreen(s)
                            : IndexedStack(
                                index: _awayTeam ? 1 : 0,
                                sizing: StackFit.expand,
                                children: [
                                  _rosterScreen(s, isHome: true),
                                  _rosterScreen(s, isHome: false),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
                // Steal wheel for Home↔Away (nested scrollables would eat it).
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerSignal: _onMainPointerSignal,
                    child: const SizedBox.expand(),
                  ),
                ),
                if (wheel != null)
                  _VerbWheelOverlay(
                    session: wheel,
                    onGeometry: (center, scale, barRect) {
                      wheel.centerGlobal = center;
                      wheel.scale = scale;
                      wheel.barGlobalRect = barRect;
                    },
                    onSelectCategory: _setWheelCategory,
                    onEditCategories: () {
                      _closeVerbPicker();
                      unawaited(_openWheelCategoriesEditor());
                    },
                    onStickyPointer: wheel.sticky
                        ? (event) => _onStickyWheelPointer(event)
                        : null,
                  ),
                if (list != null)
                  _VerbListOverlay(
                    session: list,
                    onGeometry: (stripRect, rowRects) {
                      list.stripGlobalRect = stripRect;
                      list.rowGlobalRects = rowRects;
                    },
                    onSelectCategory: _setListCategory,
                    onEditCategories: () {
                      _closeVerbPicker();
                      unawaited(_openWheelCategoriesEditor());
                    },
                    onStickyPointer: (event) => _onStickyListPointer(event),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<WheelCategory> _resolvedWheelCategories(RemoteSessionState s) {
    if (s.wheelCategories.isNotEmpty) {
      return List<WheelCategory>.from(s.wheelCategories);
    }
    return defaultWheelCategoriesForSport(
      s.sport,
      quickVerbKeys: s.quickVerbs,
    );
  }

  List<RemoteVerbInfo> _verbsForCategory(
    RemoteSessionState s,
    WheelCategory cat,
  ) {
    final byKey = {for (final v in s.verbs) v.key: v};
    final out = <RemoteVerbInfo>[];
    final seen = <String>{};
    for (final key in cat.verbKeys) {
      final v = byKey[key];
      if (v == null || !seen.add(v.key)) continue;
      out.add(v);
      if (out.length >= 8) break;
    }
    out.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return out;
  }

  void _setWheelCategory(int index) {
    final wheel = _verbWheel;
    if (wheel == null) return;
    if (index < 0 || index >= wheel.categories.length) return;
    if (index == wheel.categoryIndex) {
      setState(() {
        wheel.fingerOnBar = true;
        wheel.fingerOnPencil = false;
        wheel.hotIndex = null;
      });
      return;
    }
    HapticFeedback.selectionClick();
    final s = _client.session;
    final cat = wheel.categories[index];
    setState(() {
      wheel.categoryIndex = index;
      wheel.verbs = _verbsForCategory(s, cat);
      wheel.hotIndex = null;
      wheel.fingerOnBar = true;
      wheel.fingerOnPencil = false;
      wheel.emptyAddWedge = wheel.verbs.isEmpty;
    });
  }

  void _setListCategory(int index) {
    final list = _verbList;
    if (list == null) return;
    if (index < 0 || index >= list.categories.length) return;
    if (index == list.categoryIndex) {
      setState(() {
        list.fingerOnStrip = true;
        list.fingerOnPencil = false;
        list.hotIndex = null;
      });
      return;
    }
    HapticFeedback.selectionClick();
    final s = _client.session;
    final cat = list.categories[index];
    setState(() {
      list.categoryIndex = index;
      list.verbs = _verbsForCategory(s, cat);
      list.hotIndex = null;
      list.fingerOnStrip = true;
      list.fingerOnPencil = false;
    });
  }

  Future<void> _openWheelCategoriesEditor() async {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    final s = _client.session;
    final initial = _resolvedWheelCategories(s);
    final result = await showModalBottomSheet<List<WheelCategory>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: MobileDesign.panel,
      barrierColor: const Color(0x99000000),
      builder: (ctx) => _WheelCategoriesEditorSheet(
        categories: initial,
        verbs: s.verbs,
        sport: s.sport,
      ),
    );
    if (!mounted || result == null) return;
    await _client.setWheelCategories(result);
    if (mounted) setState(() {});
  }

  bool _openVerbWheel(
    RemotePlayerInfo p,
    Offset globalPosition, {
    double maxTravel = 0,
    bool fromHold = false,
  }) {
    final s = _client.session;
    final categories = _resolvedWheelCategories(s);
    final anyVerbs = categories.any((c) => c.verbKeys.isNotEmpty);
    if (!anyVerbs) return false;
    final catIndex = wheelCategoryIndexForSituation(
      categories: categories,
      isGoalie: p.isGoalie,
      preGame: s.preGame,
      postGame: s.postGame,
    );
    final cat = categories[catIndex];
    final verbs = _verbsForCategory(s, cat);
    HapticFeedback.lightImpact();
    setState(() {
      _verbList = null;
      _verbWheel = _VerbWheelSession(
        player: p,
        categories: categories,
        categoryIndex: catIndex,
        verbs: verbs,
        emptyAddWedge: verbs.isEmpty,
        // Overlay tracks the next pointer (double-tap) or the continuing hold.
        sticky: true,
        fromHold: fromHold,
        originGlobal: globalPosition,
        currentGlobal: globalPosition,
        maxTravel: maxTravel,
      );
    });
    return true;
  }

  bool _openVerbList(
    RemotePlayerInfo p,
    Offset globalPosition,
    Rect tileGlobalRect, {
    double maxTravel = 0,
    bool fromHold = false,
  }) {
    final s = _client.session;
    final categories = _resolvedWheelCategories(s);
    final anyVerbs = categories.any((c) => c.verbKeys.isNotEmpty);
    if (!anyVerbs) return false;
    final catIndex = wheelCategoryIndexForSituation(
      categories: categories,
      isGoalie: p.isGoalie,
      preGame: s.preGame,
      postGame: s.postGame,
    );
    final cat = categories[catIndex];
    final verbs = _verbsForCategory(s, cat);
    HapticFeedback.lightImpact();
    setState(() {
      _verbWheel = null;
      _verbList = _VerbListSession(
        player: p,
        categories: categories,
        categoryIndex: catIndex,
        verbs: verbs,
        fromHold: fromHold,
        originGlobal: globalPosition,
        currentGlobal: globalPosition,
        tileGlobalRect: tileGlobalRect,
        maxTravel: maxTravel,
      );
    });
    return true;
  }

  void _openVerbPicker(
    RemotePlayerInfo p,
    Offset globalPosition, {
    Rect? tileRect,
    double maxTravel = 0,
    bool fromHold = false,
  }) {
    if (!_holdVerbPickerEnabled) return;
    if (_verbWheel != null || _verbList != null) return;
    final rect = tileRect ??
        Rect.fromCenter(center: globalPosition, width: 48, height: 56);
    final opened = _holdVerbUi == 'list'
        ? _openVerbList(
            p,
            globalPosition,
            rect,
            maxTravel: maxTravel,
            fromHold: fromHold,
          )
        : _openVerbWheel(
            p,
            globalPosition,
            maxTravel: maxTravel,
            fromHold: fromHold,
          );
    if (!opened && fromHold) {
      // Every category empty → today's long-press pin.
      HapticFeedback.selectionClick();
      unawaited(_client.togglePlayerPin(p.code));
      _cancelPlayerHold();
    }
  }

  void _firePlayerHold() {
    if (!_holdVerbPickerEnabled) {
      _cancelPlayerHold();
      return;
    }
    final p = _holdPlayer;
    final origin = _holdOriginGlobal;
    if (p == null || origin == null) return;
    if (_verbWheel != null || _verbList != null) return;
    final travel = _holdTravel;
    final tileRect =
        _holdTileRect ?? Rect.fromCenter(center: origin, width: 48, height: 56);
    _playerHoldTimer = null;
    _lastPlayerTapAt = null;
    _openVerbPicker(
      p,
      origin,
      tileRect: tileRect,
      maxTravel: travel,
      fromHold: true,
    );
  }

  Future<void> _setHoldVerbUi(String ui) async {
    final next = ui.trim().toLowerCase() == 'list' ? 'list' : 'wheel';
    if (_holdVerbUi == next) return;
    HapticFeedback.selectionClick();
    setState(() => _holdVerbUi = next);
    await _prefs?.saveBluetoothRemoteHoldVerbUi(next);
  }

  void _onStickyWheelPointer(PointerEvent event) {
    final wheel = _verbWheel;
    if (wheel == null || !wheel.sticky) return;

    if (event is PointerDownEvent) {
      wheel.originGlobal = event.position;
      wheel.currentGlobal = event.position;
      wheel.maxTravel = 0;
      wheel.hotIndex = null;
      wheel.fingerOnBar = false;
      wheel.fingerOnPencil = false;
      setState(() {});
      return;
    }
    if (event is PointerMoveEvent) {
      wheel.currentGlobal = event.position;
      final travel = (wheel.currentGlobal - wheel.originGlobal).distance;
      if (travel > wheel.maxTravel) wheel.maxTravel = travel;
      _updateWheelFromFinger(wheel);
      setState(() {});
      return;
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      wheel.currentGlobal = event.position;
      final travel = (wheel.currentGlobal - wheel.originGlobal).distance;
      if (travel > wheel.maxTravel) wheel.maxTravel = travel;
      _updateWheelFromFinger(wheel);
      _holdPointerId = null;

      // Hold-open + still finger → pin via commit. Double-tap sticky uses
      // the light-tap path below (close / keep open / pick) without pinning.
      if (wheel.fromHold && wheel.maxTravel <= 12) {
        _commitVerbWheelRelease(wheel);
        return;
      }

      final center = wheel.centerGlobal;
      final dist =
          center == null ? 0.0 : (wheel.currentGlobal - center).distance;
      final scale = wheel.scale;
      final dismissR = (_HudVerbWheelPainter.outerR + 10 + 26 + 8) * scale;
      final outer = _HudVerbWheelPainter.outerR * scale;
      final inner = _HudVerbWheelPainter.innerR * scale;

      // Light re-tap after sticky open: wedge / outside / centre.
      if (wheel.hotIndex == null &&
          !wheel.fingerOnBar &&
          !wheel.fingerOnPencil) {
        if (center == null) {
          setState(() {});
          return;
        }
        if (dist > dismissR) {
          _closeVerbWheel();
          return;
        }
        if (dist >= inner && dist <= outer + 4 * scale) {
          final n = wheel.emptyAddWedge ? 1 : math.max(3, wheel.verbs.length);
          if (n > 0) {
            final delta = wheel.currentGlobal - center;
            var idx = _verbWheelIndexForDelta(delta, n);
            if (wheel.emptyAddWedge) {
              wheel.hotIndex = 0;
              _commitVerbWheelRelease(wheel);
              return;
            }
            if (idx < wheel.verbs.length) {
              wheel.hotIndex = idx;
              _commitVerbWheelRelease(wheel);
              return;
            }
          }
        }
        setState(() {});
        return;
      }
      _commitVerbWheelRelease(wheel);
    }
  }

  void _updateWheelFromFinger(_VerbWheelSession wheel) {
    final center = wheel.centerGlobal;
    if (center == null) return;

    final delta = wheel.currentGlobal - center;
    final dist = delta.distance;
    final scale = wheel.scale;
    final outer = _HudVerbWheelPainter.outerR * scale;
    final ringInner = outer + 10 * scale;
    final ringOuter = ringInner + 26 * scale;
    final angle = math.atan2(delta.dx, -delta.dy); // 0 = top, + = clockwise
    const start = -85 * math.pi / 180;
    const span = 170 * math.pi / 180;
    const pen = 15 * math.pi / 180;
    final nCats = wheel.categories.length;
    final catSpan = nCats <= 0 ? span : (span - pen) / nCats;
    final inRing = nCats > 0 &&
        dist >= ringInner - 2 * scale &&
        dist <= ringOuter + 4 * scale &&
        angle >= start &&
        angle <= start + span;

    if (inRing) {
      wheel.hotIndex = null;
      final pencilStart = start + nCats * catSpan;
      if (angle >= pencilStart) {
        wheel.fingerOnBar = true;
        wheel.fingerOnPencil = true;
        return;
      }
      wheel.fingerOnPencil = false;
      var best = 0;
      for (var i = 0; i < nCats; i++) {
        final a0 = start + i * catSpan;
        final a1 = a0 + catSpan;
        if (angle >= a0 && angle < a1) {
          best = i;
          break;
        }
        best = i;
      }
      if (best != wheel.categoryIndex) {
        _setWheelCategory(best);
      } else {
        wheel.fingerOnBar = true;
      }
      return;
    }

    wheel.fingerOnBar = false;
    wheel.fingerOnPencil = false;
    int? hot;
    final n = wheel.emptyAddWedge ? 1 : math.max(3, wheel.verbs.length);
    // Require travel so a still hold-finger (often far from wheel centre)
    // can still release to pin without lighting a wedge.
    if (wheel.maxTravel > 12 &&
        n > 0 &&
        dist > 40 * scale &&
        dist < ringInner) {
      hot = _verbWheelIndexForDelta(delta, n);
      // Padded empty wedges (min 3) are not selectable.
      if (!wheel.emptyAddWedge && hot >= wheel.verbs.length) {
        hot = null;
      }
    }
    if (hot != wheel.hotIndex) {
      wheel.hotIndex = hot;
      if (hot != null) HapticFeedback.selectionClick();
    }
  }

  void _commitVerbWheelRelease(_VerbWheelSession wheel) {
    final onBar = wheel.fingerOnBar;
    final onPencil = wheel.fingerOnPencil;
    final hot = onBar ? null : wheel.hotIndex;
    final player = wheel.player;
    final verbs = List<RemoteVerbInfo>.from(wheel.verbs);
    final emptyAdd = wheel.emptyAddWedge;
    final still = wheel.maxTravel <= 12;

    // Hold still → pin/unpin. Double-tap open never pins on a still release.
    if (still && wheel.fromHold && !onPencil) {
      setState(() => _verbWheel = null);
      HapticFeedback.selectionClick();
      unawaited(_client.togglePlayerPin(player.code));
      return;
    }

    // Sticky wheel: releasing on a category keeps it open (tap/slide switch).
    if (onBar && !onPencil && wheel.sticky) {
      setState(() {
        wheel.fingerOnBar = false;
        wheel.hotIndex = null;
        wheel.maxTravel = 0;
      });
      return;
    }

    setState(() => _verbWheel = null);

    if (onPencil) {
      unawaited(_openWheelCategoriesEditor());
      return;
    }
    // Releasing on a category (non-sticky) → close, no change.
    if (onBar) return;
    if (hot != null && emptyAdd && hot == 0) {
      unawaited(_openWheelCategoriesEditor());
      return;
    }
    if (hot != null && hot >= 0 && hot < verbs.length) {
      unawaited(_selectPlayerAndVerb(player, verbs[hot]));
      return;
    }
    // Centre / cancel → no change.
  }

  void _onStickyListPointer(PointerEvent event) {
    final list = _verbList;
    if (list == null) return;

    if (event is PointerDownEvent) {
      // Fresh press after hold-open — restart tracking.
      list.originGlobal = event.position;
      list.currentGlobal = event.position;
      list.maxTravel = 0;
      list.hotIndex = null;
      list.fingerOnStrip = false;
      list.fingerOnPencil = false;
      setState(() {});
      return;
    }
    if (event is PointerMoveEvent) {
      list.currentGlobal = event.position;
      final travel = (list.currentGlobal - list.originGlobal).distance;
      if (travel > list.maxTravel) list.maxTravel = travel;
      _updateListFromFinger(list);
      setState(() {});
      return;
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      list.currentGlobal = event.position;
      final travel = (list.currentGlobal - list.originGlobal).distance;
      if (travel > list.maxTravel) list.maxTravel = travel;
      _updateListFromFinger(list);
      _holdPointerId = null;
      _commitVerbListRelease(list);
    }
  }

  void _updateListFromFinger(_VerbListSession list) {
    if (list.maxTravel <= 12) {
      list.hotIndex = null;
      list.fingerOnStrip = false;
      list.fingerOnPencil = false;
      return;
    }

    final pos = list.currentGlobal;
    final strip = list.stripGlobalRect;
    if (strip != null &&
        pos.dy >= strip.top - 4 &&
        pos.dy <= strip.bottom + 4) {
      list.hotIndex = null;
      list.fingerOnStrip = true;
      final nCats = list.categories.length;
      // Layout: [cat × n] with 4px gaps, then 4px + 26px pencil.
      const gap = 4.0;
      const pencilW = 26.0;
      final pencilLeft = strip.right - pencilW;
      if (pos.dx >= pencilLeft - 2) {
        list.fingerOnPencil = true;
        return;
      }
      list.fingerOnPencil = false;
      if (nCats <= 0) return;
      final catsSpan = (pencilLeft - gap) - strip.left;
      final piecePitch = catsSpan / nCats;
      final idx =
          ((pos.dx - strip.left) / piecePitch).floor().clamp(0, nCats - 1);
      if (idx != list.categoryIndex) {
        _setListCategory(idx);
      }
      return;
    }

    list.fingerOnStrip = false;
    list.fingerOnPencil = false;
    final rows = list.rowGlobalRects;
    if (rows.isEmpty || list.verbs.isEmpty) {
      list.hotIndex = null;
      return;
    }

    int? hot;
    if (pos.dy < rows.first.top) {
      hot = 0;
    } else if (pos.dy > rows.last.bottom) {
      hot = rows.length - 1;
    } else {
      for (var i = 0; i < rows.length; i++) {
        if (pos.dy >= rows[i].top && pos.dy <= rows[i].bottom) {
          hot = i;
          break;
        }
        // Gaps between rows: pick nearest by y.
        if (i < rows.length - 1 &&
            pos.dy > rows[i].bottom &&
            pos.dy < rows[i + 1].top) {
          final mid = (rows[i].bottom + rows[i + 1].top) / 2;
          hot = pos.dy < mid ? i : i + 1;
          break;
        }
      }
      hot ??= rows.length - 1;
    }
    if (hot != null && hot >= list.verbs.length) {
      hot = list.verbs.length - 1;
    }
    if (hot != list.hotIndex) {
      list.hotIndex = hot;
      if (hot != null) HapticFeedback.selectionClick();
    }
  }

  void _commitVerbListRelease(_VerbListSession list) {
    final onStrip = list.fingerOnStrip;
    final onPencil = list.fingerOnPencil;
    final hot = onStrip ? null : list.hotIndex;
    final player = list.player;
    final verbs = List<RemoteVerbInfo>.from(list.verbs);
    final still = list.maxTravel <= 12;

    // Hold still → pin. Double-tap sticky: still release closes with no pin.
    if (still) {
      setState(() => _verbList = null);
      if (list.fromHold) {
        HapticFeedback.selectionClick();
        unawaited(_client.togglePlayerPin(player.code));
      }
      return;
    }

    setState(() => _verbList = null);

    if (onPencil) {
      unawaited(_openWheelCategoriesEditor());
      return;
    }
    // Release on a category piece → close, no change.
    if (onStrip) return;
    if (hot != null && hot >= 0 && hot < verbs.length) {
      unawaited(_selectPlayerAndVerb(player, verbs[hot]));
    }
  }

  Future<void> _selectPlayerAndVerb(
    RemotePlayerInfo player,
    RemoteVerbInfo verb,
  ) async {
    // Ensure both end selected (selectPlayer / selectVerb toggle if already on).
    if (!_client.session.selectedCodes.contains(player.code)) {
      await _client.selectPlayer(player.code);
    }
    if (_client.session.selectedVerb != verb.key) {
      await _selectVerbFromRemote(verb.key);
    }
    if (mounted) setState(() {});
  }

  /// Double-tap a roster tile → keep player selected and jump to VERBS.
  Future<void> _selectPlayerAndGoToVerbs(RemotePlayerInfo player) async {
    if (!_client.session.selectedCodes.contains(player.code)) {
      await _client.selectPlayer(player.code);
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    _goToMainPage(1);
  }

  /// Roster page (0 home / 2 away) that still needs a selected player.
  /// Returns 1 (verbs) when both sides already have someone selected.
  int _rosterPageNeedingPlayer(RemoteSessionState s) {
    final homeCodes = {for (final p in s.home) p.code};
    final awayCodes = {for (final p in s.away) p.code};
    final homeSelected = s.selectedCodes.any(homeCodes.contains);
    final awaySelected = s.selectedCodes.any(awayCodes.contains);
    if (!homeSelected) return 0;
    if (!awaySelected) return 2;
    return 1;
  }

  /// Double-tap a verb → keep it selected and jump to the open roster side.
  Future<void> _selectVerbAndGoToOpenRoster(String key) async {
    if (_client.session.selectedVerb != key) {
      await _selectVerbFromRemote(key);
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    final page = _rosterPageNeedingPlayer(_client.session);
    if (page != _mainPage) _goToMainPage(page);
  }

  void _onVerbTap(String key) {
    final now = DateTime.now();
    final isDouble = _lastVerbTapKey == key &&
        _lastVerbTapAt != null &&
        now.difference(_lastVerbTapAt!) < const Duration(milliseconds: 600);
    if (isDouble) {
      _lastVerbTapKey = null;
      _lastVerbTapAt = null;
      unawaited(_selectVerbAndGoToOpenRoster(key));
      return;
    }
    _lastVerbTapKey = key;
    _lastVerbTapAt = now;
    unawaited(_tapAsync(() => _selectVerbFromRemote(key)));
  }

  /// Wedge index for a delta from wheel centre (0 = top, clockwise).
  static int _verbWheelIndexForDelta(Offset delta, int n) {
    if (n <= 0) return 0;
    // Angle 0 at top, clockwise — matches the HTML sin/cos mapping.
    var angle = math.atan2(delta.dx, -delta.dy);
    if (angle < 0) angle += 2 * math.pi;
    final step = 2 * math.pi / n;
    return ((angle + step / 2) / step).floor() % n;
  }

  /// Tools + Save/FTP pinned under the cards.
  Widget _actionDock(RemoteSessionState s, {required double bottomInset}) {
    final saveError = (_client.lastError as String?)?.trim();
    return Container(
      color: _isLocal ? Colors.transparent : _panelBg,
      padding: EdgeInsets.fromLTRB(4, 4, 4, 6 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_localFtpInfo() case final info?) ...[
            info,
            const SizedBox(height: 5),
          ],
          _toolsRow(s),
          if (saveError != null && saveError.isNotEmpty) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                saveError,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE8A45A),
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          _dock(s),
        ],
      ),
    );
  }

  /// Desktop visual layout (local session, FTP on): the same FTP info as
  /// the Firebar dock — profile, sent · to send · failed, History — in a
  /// quiet tray above the Copy · Paste tool row.
  Widget? _localFtpInfo() {
    final c = widget.localController;
    if (c == null) return null;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.ftpModeEnabled) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: _glass(const Color(0xFF0F1215)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: FfTokens.nocturneLn),
          ),
          child: FtpInfoBar(
            plain: true,
            height: 36,
            radius: 10,
            info: FtpInfoSummary(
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
          ),
        );
      },
    );
  }

  Widget _rosterScreen(RemoteSessionState s, {required bool isHome}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final teamPlayers = _teamPlayers(s, isHome);
          final unit = isHome ? _homeUnit : _awayUnit;
          final filtered = _filterPlayersForUnit(teamPlayers, unit);
          final rosterPlayers = filtered.isEmpty ? teamPlayers : filtered;
          final count = math.max(1, rosterPlayers.length);
          final showRail = _isFootball(s) && _teamHasUnits(teamPlayers);
          const railReserve = 42.0;
          const alsoGap = 6.0;
          const alsoRowH = 30.0;
          const alsoBottomPad = 10.0;
          final gridWidth =
              (constraints.maxWidth - (showRail ? railReserve : 0.0))
                  .clamp(0.0, double.infinity);
          final gridHeight =
              (constraints.maxHeight - alsoGap - alsoRowH - alsoBottomPad)
                  .clamp(0.0, double.infinity);

          // Pick columns closest to square, then stretch tile height so the
          // filled rows always consume the full roster area (no empty gap).
          // Each row also carries a jersey-range index label.
          var bestCols = _rosterCols;
          var bestScore = double.infinity;
          for (var cols = 4; cols <= 8; cols++) {
            final rows = ((count + cols - 1) ~/ cols).clamp(1, 99);
            if (gridWidth <= 0 || gridHeight <= 0) break;
            final tileW = (gridWidth - (cols - 1) * _playerGap) / cols;
            final tileH =
                (gridHeight - rows * _rangeLabelH - (rows - 1) * _playerGap) /
                    rows;
            if (tileW < _rosterTileHMin || tileH < _rosterTileHMin) {
              continue;
            }
            final ratio = tileW / tileH;
            final score = (ratio - 1.0).abs();
            if (score < bestScore) {
              bestScore = score;
              bestCols = cols;
            }
          }
          final rows = ((count + bestCols - 1) ~/ bestCols).clamp(1, 99);
          // Scroll only when min-size tiles can't fit; otherwise fill height.
          final minContentH =
              rows * (_rosterTileHMin + _rangeLabelH) + (rows - 1) * _playerGap;
          final needsScroll = minContentH > gridHeight + 0.5;
          final tileHeight = needsScroll
              ? _rosterTileHMin
              : math.max(
                  _rosterTileHMin,
                  (gridHeight - rows * _rangeLabelH - (rows - 1) * _playerGap) /
                      rows,
                );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _rosterPageContent(
                  s,
                  isHome: isHome,
                  tileHeight: tileHeight,
                  columns: bestCols,
                  scrollable: needsScroll,
                  expand: !needsScroll,
                ),
              ),
              const SizedBox(height: alsoGap),
              _alsoRow(s, isHome: isHome),
              const SizedBox(height: alsoBottomPad),
            ],
          );
        },
      ),
    );
  }

  Widget _alsoRow(
    RemoteSessionState s, {
    required bool isHome,
  }) {
    final staff = isHome ? s.homeStaff : s.awayStaff;
    final also = isHome ? s.alsoHome : s.alsoAway;
    final prefix = isHome ? 'h' : 'v';
    final playersOn = also.contains('players');
    final teamOn = also.contains('name');
    final teamsOn = also.contains('teammates');

    final chips = <Widget>[
      for (final line in staff)
        _AlsoChip(
          selected: s.selectedStaffCodes.contains(line.code),
          onTap: () => unawaited(
            _tapAsync(() => _client.toggleStaff(line.code)),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: line.abbrev,
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF6A6E73),
                  ),
                ),
                TextSpan(
                  text: ' ${line.name}',
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.text,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
      _AlsoChip(
        label: 'Players',
        selected: playersOn,
        onTap: () => unawaited(
          _tapAsync(() => _client.toggleAlso('$prefix:players')),
        ),
      ),
      _AlsoChip(
        label: 'Team',
        selected: teamOn,
        onTap: () => unawaited(
          _tapAsync(() => _client.toggleAlso('$prefix:name')),
        ),
      ),
      _AlsoChip(
        label: 'Teams',
        selected: teamsOn,
        onTap: () => unawaited(
          _tapAsync(() => _client.toggleAlso('$prefix:teammates')),
        ),
      ),
    ];

    // Chips share the card width equally (reference `.also` / `.ch{flex:1}`).
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(child: chips[i]),
          ],
        ],
      ),
    );
  }

  Widget _verbsScreen(RemoteSessionState s) {
    return ColoredBox(
      color: _glass(const Color(0xFF0F1316)),
      child: Padding(
        // List is full-bleed; CUSTOM keeps its own side inset.
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
        child: _verbListView(s),
      ),
    );
  }

  Future<void> _selectVerbFromRemote(String key) async {
    final deselecting = _client.session.selectedVerb == key;
    if (!deselecting) {
      _customVerbCtrl.clear();
      _lastSyncedCustomVerb = '';
    }
    await _client.selectVerb(key);
    if (mounted) setState(() {});
  }

  void _goToMainPage(int page) {
    final next = page.clamp(0, 2);
    setState(() {
      if (next == 1) {
        _showingVerbs = true;
      } else {
        _showingVerbs = false;
        _awayTeam = next == 2;
      }
    });
  }

  bool get _canCycleMainPages =>
      !_customEditorOpen &&
      !_captionFocus.hasFocus &&
      !_customVerbFocus.hasFocus &&
      _verbWheel == null &&
      _verbList == null;

  double _swipeDx = 0;

  /// Horizontal swipe on the card body steps one page: left → next.
  void _onMainSwipe(double velocity) {
    final dx = _swipeDx;
    _swipeDx = 0;
    if (!_canCycleMainPages) return;
    final flung = velocity.abs() > 300;
    if (!flung && dx.abs() < 60) return;
    final dir = (flung ? velocity : dx) < 0 ? 1 : -1;
    final next = _mainPage + dir;
    if (next < 0 || next > 2) return;
    HapticFeedback.selectionClick();
    _goToMainPage(next);
    widget.localController?.setColumnFocus(next);
  }

  /// Tab / mouse wheel: Home ↔ Away. Leaves Verbs back to the last team.
  void _cycleTeams([int delta = 1]) {
    if (!_canCycleMainPages) return;
    setState(() {
      if (_showingVerbs) {
        _showingVerbs = false;
      } else {
        _awayTeam = !_awayTeam;
      }
    });
  }

  void _onMainPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_canCycleMainPages) {
      _wheelPageAccum = 0;
      return;
    }
    // Claim the wheel so nested scrollables don't also move.
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      if (resolved is! PointerScrollEvent) return;
      final dy = resolved.scrollDelta.dy;
      final dx = resolved.scrollDelta.dx;
      final delta = dx.abs() > dy.abs() ? dx : dy;
      if (delta.abs() < 1) return;

      // Accumulate so a light flick doesn't jump Home ↔ Away.
      if (_wheelPageAccum != 0 && delta.sign != _wheelPageAccum.sign) {
        _wheelPageAccum = 0;
      }
      _wheelPageAccum += delta;
      const threshold = 48.0;
      if (_wheelPageAccum.abs() < threshold) return;

      final now = DateTime.now();
      final last = _lastWheelPageSwitch;
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 420)) {
        return;
      }
      _lastWheelPageSwitch = now;
      final direction = _wheelPageAccum > 0 ? 1 : -1;
      _wheelPageAccum = 0;
      _cycleTeams(direction);
    });
  }

  void _saveAndGoPrevious() {
    HapticFeedback.selectionClick();
    unawaited(_client.saveAndRetreat());
    _optimisticAdvanceLocal();
  }

  void _saveAndGoNext() {
    HapticFeedback.selectionClick();
    unawaited(_client.saveAndAdvance());
    _optimisticAdvanceLocal();
  }

  RemotePlayerInfo? _pinnedPlayerOf(RemoteSessionState s) {
    final code = (s.pinnedPlayerCode ?? '').trim();
    if (code.isEmpty) return null;
    for (final p in s.home) {
      if (p.code == code) return p;
    }
    for (final p in s.away) {
      if (p.code == code) return p;
    }
    return null;
  }

  String? _pinnedVerbLabelOf(RemoteSessionState s) {
    if (s.customVerbPinned) {
      final custom = _customVerbCtrl.text.trim().isNotEmpty
          ? _customVerbCtrl.text.trim()
          : (s.lastCustomVerb.trim().isNotEmpty
              ? s.lastCustomVerb.trim()
              : s.customVerb.trim());
      if (custom.isNotEmpty) return custom;
    }
    final key = (s.pinnedVerb ?? '').trim();
    if (key.isEmpty) return null;
    for (final v in s.verbs) {
      if (v.key == key) return v.label;
    }
    return key;
  }

  Widget _mainSwitch(RemoteSessionState s) {
    final homeSelected =
        s.home.where((p) => s.selectedCodes.contains(p.code)).length;
    final awaySelected =
        s.away.where((p) => s.selectedCodes.contains(p.code)).length;
    final verbSelected =
        (s.selectedVerb ?? '').trim().isNotEmpty || _customVerbActive(s);
    final editRosters = _isLocal ? widget.onEditRosters : null;
    final editVerbs = _isLocal ? widget.onEditVerbs : null;
    final homeAbbr =
        s.homeAbbr.trim().isEmpty ? 'HOME' : s.homeAbbr.trim().toUpperCase();
    final awayAbbr =
        s.awayAbbr.trim().isEmpty ? 'AWAY' : s.awayAbbr.trim().toUpperCase();

    // Tab bar matches the period footer: wash, hairline, no track.
    // Pins sit inside their tab (home player · verb · away player).
    final pins = _tabPins(s);
    // ExcludeFocus: otherwise keyboard Tab focus-walks Home→Verbs→Away.
    // Big Picture key hints live in [_keyHintStrip], not on the tabs.
    return ExcludeFocus(
      child: Container(
        height: _isLocal ? 38 : 36,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: const BoxDecoration(
          color: _barWash,
          border: Border(bottom: BorderSide(color: _hairline)),
        ),
        child: Row(
          children: [
            Expanded(
              child: _mainSwitchHalf(
                title: homeAbbr,
                selected: _mainPage == 0,
                badgeCount: _mainPage == 0 ? 0 : homeSelected,
                showPin: false,
                pin: pins.home,
                favesOn: _favesOnly.contains(0),
                onToggleFaves: () => _toggleFaves(0),
                onTap: () => _tap(() {
                  _goToMainPage(0);
                  widget.localController?.setColumnFocus(0);
                }),
                onEdit: editRosters,
                editTooltip: 'Edit roster',
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: _mainSwitchHalf(
                title: '',
                titleIcon: PhosphorIconsRegular.lightning,
                selected: _mainPage == 1,
                badgeCount: 0,
                showPin: false,
                pin: pins.verb,
                favesOn: _favesOnly.contains(1),
                onToggleFaves: () => _toggleFaves(1),
                showVerbDot: _mainPage != 1 && verbSelected,
                onTap: () => _tap(() {
                  _goToMainPage(1);
                  widget.localController?.setColumnFocus(1);
                }),
                onEdit: editVerbs,
                editTooltip: 'Edit verbs',
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: _mainSwitchHalf(
                title: awayAbbr,
                selected: _mainPage == 2,
                badgeCount: _mainPage == 2 ? 0 : awaySelected,
                showPin: false,
                pin: pins.away,
                favesOn: _favesOnly.contains(2),
                onToggleFaves: () => _toggleFaves(2),
                onTap: () => _tap(() {
                  _goToMainPage(2);
                  widget.localController?.setColumnFocus(2);
                }),
                onEdit: editRosters,
                editTooltip: 'Edit roster',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _noFavesHint(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 13,
              color: MobileDesign.textSecondary,
            ),
          ),
        ),
      );

  /// Pins shown inside the TOR · ⚡ · FLA tabs: home player, verb, away.
  ({Widget? home, Widget? verb, Widget? away}) _tabPins(RemoteSessionState s) {
    final pinnedPlayer = _pinnedPlayerOf(s);
    final pinnedCode = (s.pinnedPlayerCode ?? '').trim();
    final homeCodes = {for (final p in s.home) p.code};
    final awayCodes = {for (final p in s.away) p.code};
    final playerIsHome = pinnedPlayer != null
        ? homeCodes.contains(pinnedPlayer.code)
        : pinnedCode.startsWith('h');
    final playerIsAway = pinnedPlayer != null
        ? awayCodes.contains(pinnedPlayer.code)
        : pinnedCode.startsWith('v');
    final homePlayer = playerIsHome ? pinnedPlayer : null;
    final awayPlayer = playerIsAway ? pinnedPlayer : null;
    final pinnedVerbLabel = _pinnedVerbLabelOf(s);

    Widget playerPin(RemotePlayerInfo p) => _TabPin(
          large: !_isLocal,
          jersey: p.jersey.trim(),
          label: _playerSurname(p.name),
          onUnpin: () => unawaited(_tapAsync(() {
            if (p.code.isEmpty) return Future<void>.value();
            return _client.togglePlayerPin(p.code);
          })),
        );

    return (
      home: homePlayer == null ? null : playerPin(homePlayer),
      away: awayPlayer == null ? null : playerPin(awayPlayer),
      verb: pinnedVerbLabel == null
          ? null
          : _TabPin(
              large: !_isLocal,
              label: pinnedVerbLabel,
              onUnpin: () => unawaited(_tapAsync(() {
                if (s.customVerbPinned) {
                  return _client.toggleCustomVerbPin();
                }
                final key = (s.pinnedVerb ?? '').trim();
                if (key.isEmpty) return Future<void>.value();
                return _client.toggleVerbPin(key);
              })),
            ),
    );
  }

  Widget _mainSwitchHalf({
    required String title,
    required bool selected,
    required int badgeCount,
    required bool showPin,
    required VoidCallback onTap,
    IconData? titleIcon,
    bool showVerbDot = false,
    VoidCallback? onEdit,
    String? editTooltip,
    Widget? pin,
    bool favesOn = false,
    VoidCallback? onToggleFaves,
  }) {
    final ink = selected ? const Color(0xFFE8EEF4) : const Color(0xFF959AA0);
    return _HoverBuilder(
      builder: (hovered) => Material(
        color: selected ? MobileDesign.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: onTap,
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: _isLocal ? 30 : 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border:
                  selected ? Border.all(color: MobileDesign.accentEdge) : null,
            ),
            child: Stack(
              children: [
                // Label stays centred; pencil is absolutely positioned.
                Center(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: onToggleFaves != null ? 28 : 6,
                      right: onEdit != null ? 30 : 6,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showPin) ...[
                              const Icon(
                                PhosphorIconsFill.pushPin,
                                size: 11,
                                color: _verbTabPin,
                              ),
                              const SizedBox(width: 4),
                            ],
                            if (titleIcon != null) ...[
                              Icon(
                                titleIcon,
                                size: _isLocal ? 15 : 20,
                                color:
                                    selected ? MobileDesign.accentBright : ink,
                              ),
                              if (title.isNotEmpty) const SizedBox(width: 4),
                            ],
                            if (title.isNotEmpty)
                              Flexible(
                                child: Text(
                                  title,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize:
                                        showPin ? 11.5 : (_isLocal ? 12.5 : 16),
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: showPin ? 0.2 : 1.08,
                                    color: ink,
                                  ),
                                ),
                              ),
                            if (badgeCount > 0) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: MobileDesign.accentBright,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '$badgeCount',
                                  style: const TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0E181F),
                                  ),
                                ),
                              ),
                            ],
                            if (showVerbDot) ...[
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
                            if (pin != null) ...[
                              const SizedBox(width: 6),
                              Flexible(flex: 3, child: pin),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // ★ favourites-only toggle (gold when on), left edge.
                if (onToggleFaves != null)
                  Positioned(
                    left: 4,
                    top: 0,
                    bottom: 0,
                    child: Tooltip(
                      message: favesOn ? 'Show all' : 'Favourites only',
                      waitDuration: const Duration(milliseconds: 280),
                      child: InkWell(
                        onTap: onToggleFaves,
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: Icon(
                            favesOn
                                ? PhosphorIconsFill.star
                                : PhosphorIconsRegular.star,
                            size: _isLocal ? 13 : 15,
                            color: favesOn
                                ? MobileDesign.gold
                                : const Color(0xFF6A6E73),
                          ),
                        ),
                      ),
                    ),
                  ),
                // Pencil only on the active or hovered tab — not on all three.
                if (onEdit != null && (selected || hovered))
                  Positioned(
                    right: 10,
                    top: 0,
                    bottom: 0,
                    child: Tooltip(
                      message: editTooltip ?? 'Edit',
                      waitDuration: const Duration(milliseconds: 280),
                      child: InkWell(
                        onTap: onEdit,
                        borderRadius: BorderRadius.circular(5),
                        child: const SizedBox(
                          width: 22,
                          height: 22,
                          child: Icon(
                            PhosphorIconsRegular.pencilSimple,
                            size: 12,
                            color: Color(0xFF6A6E73),
                          ),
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

  Widget _rosterPageContent(
    RemoteSessionState s, {
    required bool isHome,
    required double tileHeight,
    int columns = _rosterCols,
    bool scrollable = false,
    bool expand = false,
  }) {
    final teamPlayers = _teamPlayers(s, isHome);
    if (teamPlayers.isEmpty && _favesOnly.contains(isHome ? 0 : 2)) {
      return _noFavesHint('No favourite players — star them on the Mac');
    }
    final unit = isHome ? _homeUnit : _awayUnit;
    final filtered = _filterPlayersForUnit(teamPlayers, unit);
    final showRail = _isFootball(s) && _teamHasUnits(teamPlayers);
    final rosterPlayers = filtered.isEmpty ? teamPlayers : filtered;
    final nameSize = (tileHeight * 0.16).clamp(8.5, 12.0);
    final numberSize = (tileHeight * 0.42).clamp(14.0, 36.0);

    final grid = _playerGrid(
      players: rosterPlayers,
      selected: s.selectedCodes,
      pinnedCode: s.pinnedPlayerCode,
      columns: columns,
      tileHeight: tileHeight,
      nameSize: nameSize,
      numberSize: numberSize,
      radius: 11,
      scrollable: scrollable,
      expand: expand,
    );

    if (!showRail) return grid;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _footballRail(teamPlayers, unit, isHome: isHome),
        const SizedBox(width: 6),
        Expanded(child: grid),
      ],
    );
  }

  bool _customVerbActive(RemoteSessionState s) {
    final text = _customVerbCtrl.text.trim().isNotEmpty
        ? _customVerbCtrl.text
        : (s.customVerbPinned && s.lastCustomVerb.trim().isNotEmpty
            ? s.lastCustomVerb
            : s.customVerb);
    return text.trim().isNotEmpty;
  }

  Widget _verbListView(RemoteSessionState s) {
    final verbs = List<RemoteVerbInfo>.from(
      _favesOnly.contains(1) ? s.verbs.where((v) => v.favorite) : s.verbs,
    )..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    if (verbs.isEmpty && _favesOnly.contains(1)) {
      return _noFavesHint('No favourite verbs — star them on the Mac');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _VerbIndexList(
            verbs: verbs,
            selectedKey: s.selectedVerb,
            pinnedKey: s.pinnedVerb,
            onTap: _onVerbTap,
            onLongPress: (key) => unawaited(
              _tapAsync(() => _client.toggleVerbPin(key)),
            ),
            onSecondaryTap: (key) => unawaited(
              _tapAsync(() => _client.toggleQuickVerb(key)),
            ),
            // Phone: custom verb is the last tile (third column); it opens
            // the custom-verb sheet. Mac Visual keeps the inline field.
            trailing: _isLocal ? null : _phoneCustomVerbButton(s, tile: true),
          ),
        ),
        if (_isLocal) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _customVerbRow(s),
          ),
        ],
      ],
    );
  }

  /// Single "Custom verb" button for the phone; shows the active custom
  /// verb (and a pin when pinned) so the state stays visible.
  Widget _phoneCustomVerbButton(RemoteSessionState s, {bool tile = false}) {
    final pinned = s.customVerbPinned;
    final active = _customVerbActive(s);
    final text = _customVerbCtrl.text.trim().isNotEmpty
        ? _customVerbCtrl.text.trim()
        : (pinned ? s.lastCustomVerb.trim() : s.customVerb.trim());
    final radius = BorderRadius.circular(8);
    return Material(
      color: active ? MobileDesign.accentSoft : const Color(0xFF242B32),
      borderRadius: radius,
      child: InkWell(
        onTap: () => unawaited(_openCustomVerbEditor()),
        borderRadius: radius,
        child: Container(
          // Tile: fills its verb-grid slot; otherwise a standalone strip.
          height: tile ? null : 36,
          padding: EdgeInsets.symmetric(horizontal: tile ? 8 : 12),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: active
                  ? MobileDesign.accentBright
                  : (pinned ? MobileDesign.accentEdge : Colors.transparent),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                pinned
                    ? PhosphorIconsFill.pushPin
                    : PhosphorIconsRegular.pencilSimple,
                size: tile ? 13 : 16,
                color: pinned
                    ? _PinnedUnderTabChip._pinInk
                    : MobileDesign.textSecondary,
              ),
              SizedBox(width: tile ? 5 : 8),
              Flexible(
                child: Text(
                  active && text.isNotEmpty
                      ? text
                      : (tile ? 'Custom' : 'Custom verb'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: tile ? 13 : 15,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? const Color(0xFFCFE7F3)
                        : const Color(0xFFDDE3E8),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _customVerbRow(RemoteSessionState s) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'CUSTOM',
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: _isLocal ? 11 : 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.14 * (_isLocal ? 11 : 13),
              color: const Color(0xFFF2F6FA),
              height: 1,
              shadows: [
                Shadow(
                  color: Colors.white.withValues(alpha: 0.45),
                  blurRadius: 8,
                ),
                Shadow(
                  color: Colors.white.withValues(alpha: 0.55),
                  blurRadius: 2,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: _desktopCustomVerbField(s)),
        ],
      ),
    );
  }

  Widget _desktopCustomVerbField(RemoteSessionState s) {
    final pinned = s.customVerbPinned;
    final canUseLast = s.lastCustomVerb.trim().isNotEmpty;
    final canPin =
        _customVerbCtrl.text.trim().isNotEmpty || pinned || canUseLast;
    final active = _customVerbActive(s);
    // Phone: sheet for typing (avoids keyboard layout jump); pin/last stay here.
    final phoneSheet = !_isLocal;
    // Match verb letter-row panels (#181D22).
    return Container(
      height: _isLocal ? 34 : 42,
      decoration: BoxDecoration(
        color: active ? MobileDesign.accentSoft : const Color(0xFF181D22),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: pinned
              ? MobileDesign.accentEdge
              : (active ? MobileDesign.accentBright : const Color(0x12FFFFFF)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _customVerbCtrl,
              focusNode: phoneSheet ? null : _customVerbFocus,
              readOnly: pinned || phoneSheet,
              onTap: phoneSheet && !pinned
                  ? () => unawaited(_openCustomVerbEditor())
                  : null,
              onChanged: phoneSheet ? null : _onDesktopCustomVerbChanged,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: _isLocal ? 14.5 : 17,
                fontWeight: FontWeight.w500,
                height: 1.1,
                color:
                    active ? const Color(0xFFCFE7F3) : const Color(0xFFDDE3E8),
              ),
              cursorColor: MobileDesign.accentBright,
              decoration: const InputDecoration(
                isDense: true,
                isCollapsed: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.fromLTRB(10, 6, 4, 6),
              ),
            ),
          ),
          _desktopCustomVerbAction(
            icon: PhosphorIconsRegular.clockCounterClockwise,
            tooltip: 'Use last custom verb',
            enabled: canUseLast,
            onTap: _useLastDesktopCustomVerb,
          ),
          _desktopCustomVerbAction(
            icon: pinned
                ? PhosphorIconsFill.pushPin
                : PhosphorIconsRegular.pushPin,
            tooltip: pinned ? 'Unpin custom verb' : 'Pin custom verb',
            enabled: canPin,
            selected: pinned,
            onTap: () => unawaited(_tapAsync(_client.toggleCustomVerbPin)),
          ),
        ],
      ),
    );
  }

  Widget _desktopCustomVerbAction({
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
    bool selected = false,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 280),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 28,
          height: 34,
          child: Icon(
            icon,
            size: 14,
            color: !enabled
                ? MobileDesign.textSecondary.withValues(alpha: 0.35)
                : (selected
                    ? MobileDesign.accentBright
                    : MobileDesign.textSecondary),
          ),
        ),
      ),
    );
  }

  String _personalityLabel(RemoteSessionState s) {
    final fromHost = s.personality.trim();
    if (fromHost.isNotEmpty) {
      return fromHost.replaceAll(RegExp(r'\s*;\s*'), ';');
    }
    // Older hosts omit personality — approximate from selected names.
    final codes = s.selectedCodes.toSet();
    final names = <String>[
      for (final p in [...s.home, ...s.away])
        if (codes.contains(p.code) && p.name.trim().isNotEmpty) p.name.trim(),
    ];
    return names.join(';');
  }

  Future<void> _stepCaptionFont(double delta) async {
    final next = (_captionFontSize + delta).clamp(
      PreferencesService.captionTextSizeMin,
      PreferencesService.captionTextSizeMax,
    );
    if (next == _captionFontSize) return;
    setState(() => _captionFontSize = next);
    final prefs = _prefs ?? await PreferencesService.getInstance();
    _prefs = prefs;
    await prefs.saveCaptionTextSize(next);
  }

  Future<void> _persistCaptionBoxHeight(double height) async {
    final prefs = _prefs ?? await PreferencesService.getInstance();
    _prefs = prefs;
    await prefs.saveBluetoothRemoteCaptionHeight(height);
  }

  // Compact caption body metrics (shared by layout and the fit estimate).
  static const _captionPadH = 12.0;
  static const _captionPadV = 6.0;
  static const _personalityGap = 2.0;
  static const _captionLineH = 1.3;
  double get _personalityRowH => _isLocal ? 17.0 : 19.0;

  /// Body height that just fits the caption text, never above [maxH] (the
  /// user's dragged size). Focused keeps [maxH] so typing has room.
  double _fitCaptionBodyH({
    required double width,
    required double maxH,
    required bool showPersonality,
    required bool focused,
  }) {
    if (focused || !width.isFinite) return maxH;
    final painter = TextPainter(
      text: TextSpan(
        text: _captionCtrl.text.isEmpty ? ' ' : _captionCtrl.text,
        style: TextStyle(
          fontFamily: MobileDesign.font,
          fontSize: _captionFontSize,
          fontWeight: FontWeight.w400,
          height: _captionLineH,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(1.0, width - _captionPadH * 2 - 2));
    final textH = painter.height;
    painter.dispose();
    final contentH = _captionPadV * 2 +
        (showPersonality ? _personalityRowH + _personalityGap : 0) +
        textH +
        4; // caret / rounding slack
    return math.min(maxH, math.max(56.0, contentH));
  }

  Widget _captionPreviewBox(RemoteSessionState s) {
    final focused = _captionFocus.hasFocus;
    final personality = _personalityLabel(s);
    final showPersonality = s.showPersonalityField;
    // Phone remote only — in desktop Visual mode the box stays put on focus.
    final focusBoost = focused && !_isLocal ? 24.0 : 0.0;
    // Resize grip is an invisible strip on the body's bottom edge.
    const absorbedGrip = 0.0;
    final bodyH = (_captionBoxHeight + focusBoost + absorbedGrip).clamp(
        _captionBoxMinH + absorbedGrip, _captionBoxMaxH + 40 + absorbedGrip);
    const chip = Color(0xFF1E242A);
    const captionLabel = Color(0xFF959AA0);
    final borderColor = focused ? MobileDesign.accent : _hairline;
    final borderWidth = focused ? 1.5 : 1.0;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _glass(MobileDesign.panel),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            // Slim header — leaves more room for the verb/roster buttons.
            height: 26,
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
            decoration: const BoxDecoration(
              color: _barWash,
              border: Border(
                bottom: BorderSide(color: _hairline),
              ),
            ),
            child: Row(
              children: [
                Flexible(
                  child: Row(
                    children: [
                      const Flexible(
                        child: Text(
                          'CAPTION',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.47,
                            height: 1,
                            color: captionLabel,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AaTextSizeControl(
                        height: 22,
                        segmentWidth: 24,
                        radius: 6,
                        fillColor: chip,
                        canSmaller: _captionFontSize >
                            PreferencesService.captionTextSizeMin,
                        canLarger: _captionFontSize <
                            PreferencesService.captionTextSizeMax,
                        onSmaller: () => unawaited(_stepCaptionFont(-1)),
                        onLarger: () => unawaited(_stepCaptionFont(1)),
                      ),
                      if (widget.onEditCaptionStyle != null) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Edit caption structure',
                          waitDuration: const Duration(milliseconds: 280),
                          child: Material(
                            color: chip,
                            borderRadius: BorderRadius.circular(6),
                            child: InkWell(
                              onTap: widget.onEditCaptionStyle,
                              borderRadius: BorderRadius.circular(6),
                              child: const SizedBox(
                                height: 22,
                                width: 22,
                                child: Icon(
                                  PhosphorIconsRegular.pencilSimple,
                                  size: 12,
                                  color: captionLabel,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                FreeformPill(
                  on: s.freeformMode,
                  onTap: () {
                    unawaited(
                      _tapAsync(() => _client.setFreeform(!s.freeformMode)),
                    );
                  },
                  mobile: !_isLocal,
                  height: 20,
                ),
              ],
            ),
          ),
          // Shrinks to the caption text (up to the user's dragged height) so
          // short captions don't leave dead space above the buttons.
          LayoutBuilder(
            builder: (context, box) => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: _fitCaptionBodyH(
                width: box.maxWidth,
                maxH: bodyH,
                showPersonality: showPersonality,
                // Visual mode: stay fitted to the text while typing instead
                // of jumping to the full dragged height on focus.
                focused: focused && !_isLocal,
              ),
              width: double.infinity,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      _captionPadH,
                      _captionPadV,
                      _captionPadH,
                      _captionPadV,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showPersonality) ...[
                          SizedBox(
                            height: _personalityRowH,
                            child: Row(
                              children: [
                                Text(
                                  'PERSONALITY',
                                  style: TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: _isLocal ? 10 : 11.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.4,
                                    height: 1,
                                    color: const Color(0xFF6A6E73),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    personality.isEmpty ? '—' : personality,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: MobileDesign.font,
                                      fontSize: _isLocal ? 13 : 15,
                                      fontWeight: FontWeight.w600,
                                      color: personality.isEmpty
                                          ? const Color(0xFF6A6E73)
                                          : const Color(0xFFE8EEF4),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: _personalityGap),
                        ],
                        Expanded(
                          child: TextField(
                            controller: _captionCtrl,
                            focusNode: _captionFocus,
                            maxLines: null,
                            expands: true,
                            textAlignVertical: TextAlignVertical.top,
                            // iOS shows Done / ✓ on the return key and dismisses (no newline).
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.done,
                            textCapitalization: s.freeformMode
                                ? TextCapitalization.none
                                : TextCapitalization.sentences,
                            cursorColor: MobileDesign.accentBright,
                            style: TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: _captionFontSize,
                              fontWeight: FontWeight.w400,
                              height: _captionLineH,
                              color: const Color(0xFFE2E7EC),
                            ),
                            decoration: const InputDecoration(
                              isCollapsed: true,
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                            ),
                            onChanged: _onCaptionEdited,
                            onEditingComplete: _dismissKeyboard,
                            onSubmitted: (_) => _dismissKeyboard(),
                            onTap: () {
                              // Ensure keyboard + caret when tapping the box.
                              if (!_captionFocus.hasFocus) {
                                _captionFocus.requestFocus();
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Hover the box's foot for the resize cursor; no visible bar.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 6,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeUpDown,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          final next = (_captionBoxHeight + details.delta.dy)
                              .clamp(_captionBoxMinH, _captionBoxMaxH);
                          if (next == _captionBoxHeight) return;
                          setState(() => _captionBoxHeight = next);
                        },
                        onVerticalDragEnd: (_) => unawaited(
                            _persistCaptionBoxHeight(_captionBoxHeight)),
                        onDoubleTap: () {
                          setState(
                              () => _captionBoxHeight = _captionBoxDefaultH);
                          unawaited(
                              _persistCaptionBoxHeight(_captionBoxDefaultH));
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Period footer — fixed; resize grip only changes bodyH above.
          _periodRow(s),
        ],
      ),
    );
  }

  Widget _toolsRow(RemoteSessionState s) {
    // Phone remote: bigger hit targets + labels (shrink-to-fit per slot).
    const toolH = 36.0;
    final toolIcon = _isLocal ? 14.0 : 17.0;
    final toolFs = _isLocal ? 11.5 : 14.0;
    Widget tool({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
    }) {
      return Expanded(
        child: Tooltip(
          message: label,
          waitDuration: const Duration(milliseconds: 280),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: toolH,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: toolIcon,
                      color: onTap == null
                          ? MobileDesign.textSecondary.withValues(alpha: 0.45)
                          : const Color(0xFF959AA0),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: _RemoteFitText(
                        label,
                        minFontSize: 10,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: toolFs,
                          fontWeight: FontWeight.w600,
                          color: onTap == null
                              ? MobileDesign.textSecondary
                                  .withValues(alpha: 0.45)
                              : const Color(0xFFC9D0D6),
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

    final history = s.captionHistory;
    final historyEnabled = history.isNotEmpty;

    final listMode = _holdVerbUi == 'list';

    return Container(
      height: toolH,
      decoration: BoxDecoration(
        color: _glass(MobileDesign.panel),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: _hairline),
      ),
      child: Row(
        children: [
          if (_holdVerbPickerEnabled)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 2),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF161C21),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: SizedBox(
                  height: 28,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HoldVerbUiSeg(
                        label: 'Wheel',
                        selected: !listMode,
                        onTap: () => unawaited(_setHoldVerbUi('wheel')),
                      ),
                      _HoldVerbUiSeg(
                        label: 'List',
                        selected: listMode,
                        onTap: () => unawaited(_setHoldVerbUi('list')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          tool(
            icon: PhosphorIconsRegular.copy,
            label: 'Copy',
            onTap: widget.onCopy ??
                () => unawaited(_tapAsync(_client.copyCaption)),
          ),
          tool(
            icon: PhosphorIconsRegular.clipboardText,
            label: 'Paste',
            onTap: widget.onPaste ??
                () => unawaited(_tapAsync(_client.pasteCaption)),
          ),
          tool(
            icon: PhosphorIconsRegular.arrowBendDownLeft,
            label: 'Paste last',
            onTap: widget.onPasteLast ??
                () => unawaited(_tapAsync(_client.pasteLastCaption)),
          ),
          Expanded(
            child: PopupMenuButton<int>(
              tooltip: 'History',
              enabled: historyEnabled,
              padding: EdgeInsets.zero,
              offset: const Offset(0, -8),
              position: PopupMenuPosition.over,
              color: MobileDesign.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: Color(0x14E8EEF4)),
              ),
              onSelected: (index) {
                final localSelect = widget.onCaptionHistorySelect;
                final localList = widget.captionHistory;
                if (_isLocal &&
                    localSelect != null &&
                    index >= 0 &&
                    index < localList.length) {
                  localSelect(localList[index]);
                  return;
                }
                unawaited(_tapAsync(() => _client.selectCaptionHistory(index)));
              },
              itemBuilder: (context) => [
                for (var i = 0; i < history.length; i++)
                  PopupMenuItem<int>(
                    value: i,
                    child: Text(
                      history[i].body.trim().isEmpty
                          ? '(empty caption)'
                          : history[i].body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 12.5,
                        color: MobileDesign.text,
                      ),
                    ),
                  ),
              ],
              child: SizedBox(
                height: toolH,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      PhosphorIconsRegular.clockCounterClockwise,
                      size: toolIcon - 1,
                      color: historyEnabled
                          ? const Color(0xFF959AA0)
                          : MobileDesign.textSecondary.withValues(alpha: 0.45),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: _RemoteFitText(
                        'History',
                        minFontSize: 10,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: toolFs,
                          fontWeight: FontWeight.w600,
                          color: historyEnabled
                              ? const Color(0xFFC9D0D6)
                              : MobileDesign.textSecondary
                                  .withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          tool(
            icon: PhosphorIconsRegular.arrowClockwise,
            label: 'Refresh',
            onTap: () {
              if (widget.onRefresh != null) {
                widget.onRefresh!();
                return;
              }
              unawaited(_tapAsync(_client.refreshCaption));
            },
          ),
        ],
      ),
    );
  }

  Widget _periodRow(RemoteSessionState s) {
    final reg = s.resolvedRegulationCount.clamp(1, 27);
    final extra = s.resolvedExtraLabel;
    final showHalves = s.supportsHalves && !s.quarterMode;
    final chips =
        <({String label, bool selected, Future<void> Function() onTap})>[
      (
        label: 'Pre',
        selected: s.preGame,
        onTap: () => _client.setPre(!s.preGame),
      ),
      if (showHalves) ...[
        (
          label: '1H',
          selected: !s.preGame && !s.postGame && s.timingHalf == '1H',
          onTap: () => _client.setHalf('1H'),
        ),
        (
          label: '2H',
          selected: !s.preGame && !s.postGame && s.timingHalf == '2H',
          onTap: () => _client.setHalf('2H'),
        ),
      ] else ...[
        for (var i = 1; i <= reg; i++)
          (
            label: '$i',
            selected: !s.preGame &&
                !s.postGame &&
                s.timingHalf == null &&
                s.inning == i,
            onTap: () => _client.setInning(i),
          ),
      ],
      (
        label: extra,
        selected:
            !s.preGame && !s.postGame && s.timingHalf == null && s.inning > reg,
        onTap: () => _client.setInning(reg + 1),
      ),
      (
        label: 'Post',
        selected: s.postGame,
        onTap: () => _client.setPost(!s.postGame),
      ),
    ];

    // Footer strip of the caption card — kept slim (header is 26px) so the
    // verb/roster buttons below get the height.
    return Container(
      height: _isLocal ? 28 : 30,
      padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
      decoration: const BoxDecoration(
        color: _barWash,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      child: Row(
        children: [
          Text(
            s.resolvedPeriodTitle.toUpperCase(),
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: _isLocal ? 10 : 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              height: 1,
              color: const Color(0xFF6A6E73),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                for (final chip in chips)
                  Expanded(
                    child: _PeriodButton(
                      large: !_isLocal,
                      label: chip.label,
                      selected: chip.selected,
                      onTap: () => _tapAsync(chip.onTap),
                    ),
                  ),
              ],
            ),
          ),
          if (s.supportsHalves) ...[
            const SizedBox(width: 6),
            _HalfQuarterToggle(
              quarterMode: s.quarterMode,
              onChanged: (quarters) =>
                  _tapAsync(() => _client.setQuarterMode(quarters)),
            ),
          ],
        ],
      ),
    );
  }

  void _optimisticAdvanceLocal() {
    // Prefer the facade's optimistic session caption (next frame's cached
    // file caption) over clearing to empty — otherwise Big Picture looks like
    // it never read the original IPTC until the real snapshot arrives.
    if (!_captionFocus.hasFocus) {
      final next = _client.session.captionPreview;
      _captionCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _lastSyncedCaption = next;
    }
    if (!_client.session.customVerbPinned) {
      _customVerbCtrl.clear();
      _lastSyncedCustomVerb = '';
    }
  }

  // Phone dock trimmed so the verb grid gets the height.
  double get _dockBtnH => _isLocal ? 44.0 : 40.0;
  static const _dockBtnRadius = 10.0;

  Widget _dock(RemoteSessionState s) {
    final showFtp = s.ftpModeEnabled;
    final ftpLabel = s.ftpLabel.trim().isEmpty ? 'FTP' : s.ftpLabel.trim();
    // Looks unchanged — parent _actionDock owns padding / top hairline.
    return Row(
      children: [
        if (showFtp) ...[
          Expanded(
            child: _dockSaveChip(
              label: '\u2039 Save',
              onTap: _saveAndGoPrevious,
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: _dockPrimary(
              label: ftpLabel,
              onTap: () {
                HapticFeedback.selectionClick();
                // Optimistic clear + step; host saveAndFtp does real work.
                unawaited(_client.saveAndFtp());
                _optimisticAdvanceLocal();
              },
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: _dockSaveChip(
              label: 'Save \u203a',
              onTap: _saveAndGoNext,
            ),
          ),
        ] else ...[
          _dockButton(
            width: 48,
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(_client.prevFrame());
            },
            child: const Icon(
              PhosphorIconsRegular.caretLeft,
              size: 18,
              color: MobileDesign.textSecondary,
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: _dockPrimary(
              label: 'Save \u203a',
              onTap: _saveAndGoNext,
            ),
          ),
          const SizedBox(width: 5),
          _dockButton(
            width: 48,
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(_client.nextFrame());
            },
            child: const Icon(
              PhosphorIconsRegular.caretRight,
              size: 18,
              color: MobileDesign.textSecondary,
            ),
          ),
        ],
      ],
    );
  }

  Widget _dockButton({
    required double width,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(_dockBtnRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(_dockBtnRadius),
        child: SizedBox(
          width: width,
          height: _dockBtnH,
          child: Center(child: child),
        ),
      ),
    );
  }

  Widget _dockSaveChip({
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(_dockBtnRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(_dockBtnRadius),
        child: SizedBox(
          width: double.infinity,
          height: _dockBtnH,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: _isLocal ? 14 : 17,
                fontWeight: FontWeight.w600,
                color: MobileDesign.text,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dockPrimary({
    required String label,
    required VoidCallback onTap,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_dockBtnRadius),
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
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_dockBtnRadius),
          child: SizedBox(
            height: _dockBtnH,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: _isLocal ? 15 : 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Number-sorted chunks for range labels (e.g. "3–20") above each row.
  List<({String title, List<RemotePlayerInfo> players})> _numberSortedRows(
    List<RemotePlayerInfo> players, {
    required int columns,
  }) {
    final cols = columns.clamp(1, 12);
    final sorted = List<RemotePlayerInfo>.from(players)
      ..sort((a, b) {
        final an = int.tryParse(a.jersey.trim());
        final bn = int.tryParse(b.jersey.trim());
        if (an != null && bn != null) return an.compareTo(bn);
        if (an != null) return -1;
        if (bn != null) return 1;
        return a.jersey.compareTo(b.jersey);
      });
    final out = <({String title, List<RemotePlayerInfo> players})>[];
    for (var i = 0; i < sorted.length; i += cols) {
      final end = i + cols > sorted.length ? sorted.length : i + cols;
      final row = sorted.sublist(i, end);
      out.add((title: _rangeLabelFor(row), players: row));
    }
    return out;
  }

  String _rangeLabelFor(List<RemotePlayerInfo> row) {
    int? min;
    int? max;
    for (final p in row) {
      final n = int.tryParse(p.jersey.trim());
      if (n == null) continue;
      min = min == null ? n : math.min(min, n);
      max = max == null ? n : math.max(max, n);
    }
    if (min == null || max == null) return row.first.jersey;
    if (min == max) return '$min';
    return '$min–$max';
  }

  Widget _rangeLabelRow(String title, {required bool isFirst}) =>
      _remoteRangeLabelRow(title, isFirst: isFirst, height: _rangeLabelH);

  Widget _playerGrid({
    required List<RemotePlayerInfo> players,
    required List<String> selected,
    required String? pinnedCode,
    required int columns,
    required double tileHeight,
    required double nameSize,
    required double numberSize,
    required double radius,
    bool scrollable = false,
    bool expand = false,
  }) {
    if (players.isEmpty) {
      return const Center(
        child: Text(
          'No roster synced yet',
          style: TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 13,
            color: MobileDesign.textSecondary,
          ),
        ),
      );
    }

    final rows = _numberSortedRows(players, columns: columns);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: _playerGap),
          _rangeLabelRow(rows[i].title, isFirst: i == 0),
          SizedBox(
            height: tileHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var col = 0; col < columns; col++) ...[
                  if (col > 0) const SizedBox(width: _playerGap),
                  Expanded(
                    child: col < rows[i].players.length
                        ? _playerTile(
                            rows[i].players[col],
                            selected: selected,
                            pinnedCode: pinnedCode,
                            nameSize: nameSize,
                            numberSize: numberSize,
                            radius: radius,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );

    if (!scrollable && expand) {
      return body;
    }
    return SingleChildScrollView(
      primary: false,
      physics: scrollable
          ? const BouncingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      child: body,
    );
  }

  Widget _playerTile(
    RemotePlayerInfo p, {
    required List<String> selected,
    required String? pinnedCode,
    required double nameSize,
    required double numberSize,
    required double radius,
  }) {
    final on = selected.contains(p.code);
    final pinned = pinnedCode == p.code;
    final goalie = p.isGoalie;
    final short = _playerSurname(p.name);
    final held = _holdVerbPickerEnabled && _verbList?.player.code == p.code;
    final numberColor =
        held ? Colors.white : (on ? _selectedLabel : MobileDesign.text);
    // Desktop (Visual mode) matches the Info roster: flat navy tiles with a
    // navy hairline, surname in spaced capitals, glowing jersey number.
    Color borderColor = _isLocal ? const Color(0x14FFFFFF) : Colors.transparent;
    if (held) {
      borderColor = const Color(0xFF8FD3F5);
    } else if (on) {
      borderColor = MobileDesign.accentBright;
    } else if (pinned) {
      borderColor = MobileDesign.accentEdge;
    }
    final fill = held
        ? const Color(0xFF16232C)
        : _isLocal
            ? (on
                ? FfTokens.accentHover.withValues(alpha: 0.18)
                : const Color(0x0FFFFFFF))
            : (on ? MobileDesign.accentSoft : _rosterChip);

    Widget tileFace() {
      return SizedBox.expand(
        child: CustomPaint(
          // Frosted glass + reflection; off while held (it glows instead).
          painter: FfGlassSheen(
            radius: radius,
            strength: held || _isLocal ? 0 : 1.0,
            selected: on,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: borderColor,
                width: held ? 1.5 : 1,
              ),
              boxShadow: held
                  ? const [
                      BoxShadow(
                        color: Color(0x595AC8FA),
                        blurRadius: 7,
                      ),
                    ]
                  : null,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _RemoteFitText(
                    _isLocal ? short.toUpperCase() : short,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    minFontSize: 6.5,
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: _isLocal ? nameSize * 0.85 : nameSize,
                      fontWeight: FontWeight.w600,
                      letterSpacing: _isLocal ? 1.2 : 0.45,
                      height: 1.05,
                      color: held
                          ? const Color(0xFF9FC7DB)
                          : (on ? _selectedName : const Color(0xFF959AA0)),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    p.jersey,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: _isLocal ? 'InterTight' : MobileDesign.font,
                      fontSize: _isLocal ? numberSize * 1.06 : numberSize,
                      fontWeight: FontWeight.w800,
                      height: _isLocal ? 1.04 : 1.08,
                      letterSpacing: (_isLocal ? -0.035 : -0.02) * numberSize,
                      fontFeatures: MobileDesign.tabular,
                      color: numberColor,
                      shadows: FfTokens.jerseyGlow(
                        color: numberColor,
                        selected: on || held,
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

    // Feature off: tap = select, double-tap = select + VERBS page,
    // long-press / right-click = pin.
    // Manual double-tap window (600 ms) — Flutter's built-in ~300 ms is too
    // tight on desktop and the 2nd click was toggling the player off.
    Widget gestures() {
      if (!_holdVerbPickerEnabled) {
        return GestureDetector(
          onSecondaryTap: () {
            HapticFeedback.selectionClick();
            unawaited(_client.togglePlayerPin(p.code));
          },
          onLongPress: () {
            HapticFeedback.selectionClick();
            unawaited(_client.togglePlayerPin(p.code));
          },
          onTapUp: (details) {
            final kb = HardwareKeyboard.instance;
            if (kb.isMetaPressed || kb.isControlPressed) {
              HapticFeedback.selectionClick();
              unawaited(_client.togglePlayerPin(p.code));
              return;
            }
            final now = DateTime.now();
            final isDouble = _lastPlayerTapCode == p.code &&
                _lastPlayerTapAt != null &&
                now.difference(_lastPlayerTapAt!) <
                    const Duration(milliseconds: 600);
            if (isDouble) {
              _lastPlayerTapAt = null;
              _lastPlayerTapCode = null;
              // Do not call selectPlayer again — it toggles and would clear.
              unawaited(_selectPlayerAndGoToVerbs(p));
              return;
            }
            _lastPlayerTapAt = now;
            _lastPlayerTapCode = p.code;
            HapticFeedback.selectionClick();
            unawaited(_client.selectPlayer(p.code));
          },
          child: tileFace(),
        );
      }

      // Feature on: hold 320 ms / double-tap opens wheel or list.
      return Builder(
        builder: (tileContext) {
          Rect? tileRectOf() {
            final box = tileContext.findRenderObject() as RenderBox?;
            if (box == null || !box.hasSize) return null;
            return box.localToGlobal(Offset.zero) & box.size;
          }

          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (_verbWheel != null || _verbList != null) return;
              final kb = HardwareKeyboard.instance;
              if (kb.isMetaPressed || kb.isControlPressed) {
                HapticFeedback.selectionClick();
                unawaited(_client.togglePlayerPin(p.code));
                return;
              }
              _cancelPlayerHold();
              _holdPointerId = event.pointer;
              _holdOriginGlobal = event.position;
              _holdTravel = 0;
              _holdPlayer = p;
              _holdTileRect = tileRectOf();
              _playerHoldTimer = Timer(
                const Duration(milliseconds: 320),
                _firePlayerHold,
              );
            },
            onPointerMove: (event) {
              if (event.pointer != _holdPointerId) return;
              if (_verbList != null) {
                _onStickyListPointer(event);
                return;
              }
              if (_verbWheel != null) {
                _onStickyWheelPointer(event);
                return;
              }
              final origin = _holdOriginGlobal;
              if (origin == null) return;
              final travel = (event.position - origin).distance;
              if (travel > _holdTravel) _holdTravel = travel;
              if (travel > 12) _cancelPlayerHold();
            },
            onPointerUp: (event) {
              if (event.pointer != _holdPointerId) return;
              if (_verbList != null) {
                _onStickyListPointer(event);
                return;
              }
              if (_verbWheel != null) {
                _onStickyWheelPointer(event);
                return;
              }
              final pending = _playerHoldTimer?.isActive ?? false;
              final origin = _holdOriginGlobal ?? event.position;
              final tileRect = _holdTileRect ?? tileRectOf();
              _cancelPlayerHold();
              if (!pending) return;

              final now = DateTime.now();
              final isDouble = _lastPlayerTapCode == p.code &&
                  _lastPlayerTapAt != null &&
                  now.difference(_lastPlayerTapAt!) <
                      const Duration(milliseconds: 400);
              _lastPlayerTapAt = now;
              _lastPlayerTapCode = p.code;
              if (isDouble) {
                _lastPlayerTapAt = null;
                _openVerbPicker(
                  p,
                  origin,
                  tileRect: tileRect,
                  fromHold: false,
                );
                return;
              }
              HapticFeedback.selectionClick();
              unawaited(_client.selectPlayer(p.code));
            },
            onPointerCancel: (event) {
              if (event.pointer != _holdPointerId) return;
              if (_verbList != null) {
                _onStickyListPointer(event);
                return;
              }
              if (_verbWheel != null) {
                _onStickyWheelPointer(event);
                return;
              }
              _cancelPlayerHold();
            },
            child: GestureDetector(
              onSecondaryTap: () {
                HapticFeedback.selectionClick();
                unawaited(_client.togglePlayerPin(p.code));
              },
              child: tileFace(),
            ),
          );
        },
      );
    }

    // In-app (Visual layout): the Info roster's tile — lit from above, a
    // soft shadow, lifts on hover and springs back from a press.
    Widget surface(bool hovered) {
      if (!_isLocal || held) {
        return Material(
          color: fill,
          borderRadius: BorderRadius.circular(radius),
          elevation: held ? 8 : 0,
          shadowColor: held ? const Color(0x595AC8FA) : Colors.transparent,
          child: gestures(),
        );
      }
      final base = FfGlassSheen.tint(
        on
            ? MobileDesign.accentSoft
            : (hovered ? const Color(0xFF283039) : const Color(0xFF1F262D)),
        selected: on,
      );
      return AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(base, Colors.white, 0.06)!, base],
            stops: const [0, 0.6],
          ),
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [FfGlassSheen.chipShadow(hovered: hovered, selected: on)],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(radius),
          child: gestures(),
        ),
      );
    }

    final tile = Stack(
      clipBehavior: Clip.none,
      children: [
        _isLocal ? _LiftTile(builder: surface) : surface(false),
        if (pinned)
          const Positioned(
            top: -5,
            right: -4,
            child: _RemotePinBadge(),
          ),
        // Same bottom-right G mark as desktop roster polish tiles.
        if (goalie)
          Positioned(
            right: 2,
            bottom: 2,
            child: Opacity(
              opacity: 0.7,
              child: Container(
                width: 10,
                height: 10,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: MobileDesign.accentEdge,
                  borderRadius: BorderRadius.circular(2),
                ),
                child: const Text(
                  'G',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 7,
                    fontWeight: FontWeight.w800,
                    height: 1,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return tile;
  }

  Widget _footballRail(
    List<RemotePlayerInfo> players,
    _FootballUnit selected, {
    required bool isHome,
  }) {
    final counts = {
      _FootballUnit.off:
          _filterPlayersForUnit(players, _FootballUnit.off).length,
      _FootballUnit.def:
          _filterPlayersForUnit(players, _FootballUnit.def).length,
      _FootballUnit.st: _filterPlayersForUnit(players, _FootballUnit.st).length,
    };

    Widget button(_FootballUnit unit, String label) {
      final on = selected == unit;
      return Expanded(
        child: Material(
          color: on ? MobileDesign.accentSoft : _rosterChip,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: () => _tap(() {
              setState(() {
                if (isHome) {
                  _homeUnit = unit;
                } else {
                  _awayUnit = unit;
                }
              });
            }),
            borderRadius: BorderRadius.circular(8),
            child: Container(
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
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color:
                          on ? MobileDesign.text : MobileDesign.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${counts[unit] ?? 0}',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color:
                          on ? const Color(0xFF9FC3D8) : MobileDesign.textMuted,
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

  List<RemotePlayerInfo> _filterPlayersForUnit(
    List<RemotePlayerInfo> players,
    _FootballUnit unit,
  ) {
    final key = unit.name;
    final withUnits =
        players.where((p) => p.unit != null && p.unit!.isNotEmpty).toList();
    if (withUnits.isEmpty) return players;
    final filtered = players.where((p) => (p.unit ?? 'off') == key).toList();
    return filtered.isEmpty ? players : filtered;
  }

  bool _teamHasUnits(List<RemotePlayerInfo> players) {
    return players.any((p) => p.unit != null && p.unit!.isNotEmpty);
  }

  /// Last name for roster tiles. Strips a trailing `#34` from displayName.
  String _playerSurname(String name) {
    var raw = name.trim();
    if (raw.isEmpty) return '';
    raw = raw.replaceFirst(RegExp(r'\s*#\d+\s*$'), '').trim();
    if (raw.isEmpty) return '';
    // Drop a lone leading jersey token if present ("34 Auston Matthews").
    raw = raw.replaceFirst(RegExp(r'^#?\d+\s+'), '').trim();
    if (raw.isEmpty) return '';
    final parts = raw.split(RegExp(r'\s+'));
    return parts.last.toUpperCase();
  }

  Widget _pairingPane() {
    final paired = _rememberedPin != null && !_showPinEntry;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
      children: [
        Text(
          paired
              ? 'Looking for your paired desktop. Tap a host if it doesn’t connect on its own.'
              : 'On the desktop: turn on Accept Bluetooth remote, then enter the PIN shown there once.',
          style: const TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 13,
            height: 1.35,
            color: MobileDesign.textSecondary,
          ),
        ),
        if (paired) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                PhosphorIconsRegular.link,
                size: 16,
                color: MobileDesign.ok,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _rememberedHostName == null || _rememberedHostName!.isEmpty
                      ? 'Paired desktop saved'
                      : 'Paired · $_rememberedHostName',
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.text,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => unawaited(_forgetPairing()),
                child: const Text(
                  'Forget',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.danger,
                  ),
                ),
              ),
            ],
          ),
        ] else ...[
          const SizedBox(height: 14),
          const Text(
            'PIN',
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: MobileDesign.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            maxLength: 4,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
              color: MobileDesign.text,
            ),
            decoration: InputDecoration(
              counterText: '',
              filled: true,
              fillColor: MobileDesign.input,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.otherBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.otherBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.accent),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (paired) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _showPinEntry = true),
              child: const Text(
                'Enter a different PIN',
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: MobileDesign.accentBright,
                ),
              ),
            ),
          ),
        ],
        if (_showPinEntry && paired) ...[
          const SizedBox(height: 6),
          TextField(
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            maxLength: 4,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
              color: MobileDesign.text,
            ),
            decoration: InputDecoration(
              counterText: '',
              filled: true,
              fillColor: MobileDesign.input,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.otherBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.otherBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: MobileDesign.accent),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 18),
        _sectionLabel('NEARBY HOSTS'),
        const SizedBox(height: 8),
        if (_client.scanning && _client.hosts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: MobileDesign.accent,
                ),
              ),
            ),
          )
        else if (_client.hosts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              _client.lastError ?? 'No FloFile hosts advertising nearby.',
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 13,
                color: MobileDesign.textSecondary,
              ),
            ),
          )
        else
          ..._client.hosts.map((h) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: MobileDesign.panel,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap:
                      _client.connecting ? null : () => unawaited(_connect(h)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          PhosphorIconsRegular.desktop,
                          color: MobileDesign.accentBright,
                          size: 22,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                h.name,
                                style: const TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: MobileDesign.text,
                                ),
                              ),
                              if (h.pinHint != null)
                                Text(
                                  'PIN hint ${h.pinHint}',
                                  style: const TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: 12,
                                    color: MobileDesign.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(
                          PhosphorIconsRegular.caretRight,
                          color: MobileDesign.textMuted,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        if (_client.lastError != null && _client.hosts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _client.lastError!,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 12,
              color: MobileDesign.danger,
            ),
          ),
        ],
      ],
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontFamily: MobileDesign.font,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
        color: MobileDesign.textMuted,
      ),
    );
  }
}

enum _RemoteMenuAction { disconnect, forget }

enum _FootballUnit { off, def, st }

class _AlsoChip extends StatelessWidget {
  const _AlsoChip({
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
    return Material(
      color: selected ? MobileDesign.accentSoft : const Color(0xFF242B32),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: CustomPaint(
          painter: FfGlassSheen(radius: 9, selected: selected),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected
                    ? MobileDesign.accentBright
                    : const Color(0x12FFFFFF),
              ),
            ),
            child: child ??
                Text(
                  label!,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.text,
                  ),
                ),
          ),
        ),
      ),
    );
  }
}

/// Rebuilds with mouse-hover state (desktop Big Picture).
class _HoverBuilder extends StatefulWidget {
  const _HoverBuilder({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_HoverBuilder> createState() => _HoverBuilderState();
}

class _HoverBuilderState extends State<_HoverBuilder> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.builder(_hovered),
    );
  }
}

/// `[space] verbs` — one entry in the Big Picture key hint strip.
class _KeyHint extends StatelessWidget {
  const _KeyHint({
    required this.keyLabel,
    required this.action,
    this.lit = false,
  });

  final String keyLabel;
  final String action;
  final bool lit;

  static const _fade = Duration(milliseconds: 160);

  @override
  Widget build(BuildContext context) {
    // Lit = the key was just pressed: the whole hint glows in accent.
    return AnimatedContainer(
      duration: _fade,
      curve: Curves.easeOut,
      padding: const EdgeInsets.fromLTRB(3, 2, 7, 2),
      decoration: BoxDecoration(
        color: lit ? MobileDesign.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: lit ? MobileDesign.accentEdge : Colors.transparent,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedScale(
            scale: lit ? 1.12 : 1,
            duration: _fade,
            curve: Curves.easeOut,
            child: _RemoteKbd(keyLabel, lit: lit),
          ),
          const SizedBox(width: 6),
          AnimatedDefaultTextStyle(
            duration: _fade,
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: lit ? MobileDesign.accentBright : const Color(0xFF8A9096),
            ),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

class _RemoteKbd extends StatelessWidget {
  const _RemoteKbd(this.label, {this.lit = false});

  final String label;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: _KeyHint._fade,
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      decoration: BoxDecoration(
        color: lit ? MobileDesign.accentBright : const Color(0xFF1A1F24),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: lit ? MobileDesign.accentBright : const Color(0x22FFFFFF),
        ),
      ),
      child: AnimatedDefaultTextStyle(
        duration: _KeyHint._fade,
        style: TextStyle(
          fontFamily: MobileDesign.font,
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          height: 1.2,
          color: lit ? const Color(0xFF0E181F) : const Color(0xFF8A9096),
        ),
        child: Text(label),
      ),
    );
  }
}

/// Pin chip under a TOR / ⚡ / FLA tab — design/mobile Remote verbs page.
/// Compact pin shown inside a TOR · ⚡ · FLA tab: pin, jersey, name, ✕.
/// Tapping the body falls through to the tab; ✕ unpins.
class _TabPin extends StatelessWidget {
  const _TabPin({
    required this.label,
    required this.onUnpin,
    this.jersey = '',
    this.large = false,
  });

  final String label;
  final String jersey;
  final VoidCallback onUnpin;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final fs = large ? 12.5 : 11.0;
    const ink = _PinnedUnderTabChip._pinInk;
    return LayoutBuilder(
      builder: (context, box) {
        // Number only when the surname would be cut off.
        var showLabel = true;
        if (jersey.isNotEmpty && box.maxWidth.isFinite) {
          final scaler = MediaQuery.textScalerOf(context);
          double w(String t, FontWeight weight) {
            final tp = TextPainter(
              text: TextSpan(
                text: t,
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: fs,
                  fontWeight: weight,
                ),
              ),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
              maxLines: 1,
            )..layout();
            final width = tp.width;
            tp.dispose();
            return width;
          }

          final chrome = 5 + (large ? 11 : 9.5) + 3 + 3 + (large ? 22 : 18) + 2;
          final need =
              chrome + w(jersey, FontWeight.w700) + w(label, FontWeight.w600);
          showLabel = need <= box.maxWidth;
        }
        return _chip(fs, ink, showLabel);
      },
    );
  }

  Widget _chip(double fs, Color ink, bool showLabel) {
    return Container(
      height: large ? 24 : 20,
      padding: const EdgeInsets.only(left: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF16232C),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: MobileDesign.accentEdge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsFill.pushPin, size: large ? 11 : 9.5, color: ink),
          const SizedBox(width: 3),
          if (jersey.isNotEmpty) ...[
            Text(
              jersey,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: fs,
                fontWeight: FontWeight.w700,
                height: 1,
                color: ink,
              ),
            ),
            if (showLabel) const SizedBox(width: 3),
          ],
          if (showLabel || jersey.isEmpty)
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: fs,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  letterSpacing: 0,
                  color: _PinnedUnderTabChip._label,
                ),
              ),
            ),
          InkWell(
            onTap: onUnpin,
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: large ? 22 : 18,
              height: large ? 22 : 18,
              child: Center(
                child: Text(
                  '✕',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: large ? 10 : 8.5,
                    fontWeight: FontWeight.w600,
                    height: 1,
                    color: ink,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PinnedUnderTabChip extends StatelessWidget {
  const _PinnedUnderTabChip({
    required this.label,
    required this.onTap,
    required this.onUnpin,
    this.jersey = '',
    this.large = false,
  });

  /// Phone remote: taller chip, bigger label.
  final bool large;
  final String jersey;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onUnpin;

  static const _pinInk = Color(0xFF7FB4CF);
  static const _label = Color(0xFFCFE7F3);

  @override
  Widget build(BuildContext context) {
    final fs = large ? 15.0 : 11.5;
    return Material(
      color: MobileDesign.accentSoft,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: large ? 30 : 22,
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(7, 0, 5, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: MobileDesign.accentEdge),
          ),
          child: Row(
            children: [
              Icon(
                PhosphorIconsFill.pushPin,
                size: large ? 13 : 10,
                color: _pinInk,
              ),
              const SizedBox(width: 4),
              if (jersey.isNotEmpty) ...[
                Text(
                  jersey,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: fs,
                    fontWeight: FontWeight.w700,
                    height: 1,
                    color: _pinInk,
                  ),
                ),
                const SizedBox(width: 3),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: fs,
                    fontWeight: FontWeight.w600,
                    height: 1,
                    color: _label,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              InkWell(
                onTap: onUnpin,
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: large ? 24 : 16,
                  height: large ? 24 : 16,
                  child: Center(
                    child: Text(
                      '✕',
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: large ? 11 : 8.5,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: _pinInk,
                      ),
                    ),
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

class _RemotePinBadge extends StatelessWidget {
  const _RemotePinBadge({
    this.size = 16,
    this.ringColor = MobileDesign.bg,
  });

  final double size;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF5A8EAB),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: ringColor,
            blurRadius: 0,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Icon(
        PhosphorIconsFill.pushPin,
        size: size <= 15 ? 9 : 9.5,
        color: const Color(0xFF0C1A22),
      ),
    );
  }
}

/// One verb tile in [_VerbIndexList]: the whole tile is the hit target.
class _VerbTile extends StatefulWidget {
  const _VerbTile({
    required this.label,
    required this.selected,
    required this.pinned,
    required this.fontSize,
    required this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final String label;
  final bool selected;
  final bool pinned;
  final double fontSize;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  @override
  State<_VerbTile> createState() => _VerbTileState();
}

class _VerbTileState extends State<_VerbTile> {
  static const _verbInk = Color(0xFFDDE3E8);
  static const _selectedLabel = Color(0xFFCFE7F3);

  /// Same fill as roster number tiles.
  static const _fill = Color(0xFF242B32);

  /// Cmd/Ctrl is often released before [onTap]; capture it on pointer-down.
  bool _cmdPin = false;

  void _captureCmd(PointerDownEvent _) {
    final kb = HardwareKeyboard.instance;
    _cmdPin =
        widget.onLongPress != null && (kb.isMetaPressed || kb.isControlPressed);
  }

  void _onTap() {
    if (_cmdPin) {
      _cmdPin = false;
      widget.onLongPress?.call();
      return;
    }
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final fs = widget.fontSize;
    final radius = BorderRadius.circular(math.min(10.0, fs * 0.55));
    final Color fill = selected ? MobileDesign.accentSoft : _fill;
    final Color edge = selected
        ? MobileDesign.accentBright
        : (widget.pinned ? MobileDesign.accentEdge : Colors.transparent);
    return Material(
      color: fill,
      borderRadius: radius,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _captureCmd,
        onPointerCancel: (_) => _cmdPin = false,
        child: InkWell(
          onTap: _onTap,
          onTapCancel: () => _cmdPin = false,
          // Cmd-click / long-press → pin. Right-click → quick verb (desktop).
          onLongPress: widget.onLongPress,
          onSecondaryTap: widget.onSecondaryTap ?? widget.onLongPress,
          borderRadius: radius,
          hoverColor: Colors.white.withValues(alpha: 0.06),
          highlightColor: Colors.white.withValues(alpha: 0.08),
          splashColor: Colors.white.withValues(alpha: 0.06),
          child: Container(
            // Foreground border so selection never shifts the layout.
            foregroundDecoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: edge,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Stack(
              children: [
                // Glass face under the label, same as the roster tiles.
                Positioned.fill(
                  child: CustomPaint(
                    painter: FfGlassSheen(
                      radius: radius.topLeft.x,
                      selected: selected,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _VerbIndexList._hPad(fs),
                    ),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.pinned) ...[
                              Icon(
                                PhosphorIconsFill.pushPin,
                                size: fs * _VerbIndexList.pinIconRatio,
                                color: _PinnedUnderTabChip._pinInk,
                              ),
                              SizedBox(
                                width: fs * _VerbIndexList.pinGapRatio,
                              ),
                            ],
                            Text(
                              widget.label,
                              softWrap: false,
                              // '\n' marks a two-line split from the fit.
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: fs,
                                fontWeight: FontWeight.w500,
                                height: 1.2,
                                color: selected ? _selectedLabel : _verbInk,
                              ),
                            ),
                          ],
                        ),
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

/// One-line label that shrinks down to [minFontSize] instead of ellipsizing.
class _RemoteFitText extends StatelessWidget {
  const _RemoteFitText(
    this.text, {
    required this.style,
    required this.minFontSize,
    this.maxLines = 1,
    this.textAlign = TextAlign.center,
  });

  final String text;
  final TextStyle style;
  final double minFontSize;
  final int maxLines;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        var size = style.fontSize ?? 12;
        if (maxWidth.isFinite && maxWidth > 0) {
          final painter = TextPainter(textDirection: TextDirection.ltr);
          while (size > minFontSize) {
            painter.text = TextSpan(
              text: text,
              style: style.copyWith(fontSize: size),
            );
            painter.layout();
            if (painter.width <= maxWidth + 0.5) break;
            size -= 0.25;
          }
        }
        return Text(
          text,
          maxLines: maxLines,
          softWrap: false,
          overflow: TextOverflow.visible,
          textAlign: textAlign,
          style: style.copyWith(
            fontSize: size,
            letterSpacing: size < (style.fontSize ?? size)
                ? -0.01 * size
                : style.letterSpacing,
          ),
        );
      },
    );
  }
}

class _RemoteHeaderState {
  const _RemoteHeaderState({
    required this.label,
    required this.dot,
    required this.ring,
  });

  final String label;
  final Color dot;
  final Color ring;
}

/// Index label + glowing rule above a tile row ("3–20" roster, "A–C" verbs).
Widget _remoteRangeLabelRow(
  String title, {
  required bool isFirst,
  required double height,
}) {
  final ink = MobileDesign.textMuted;
  final label = Text(
    title,
    style: TextStyle(
      fontFamily: MobileDesign.font,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      height: 1,
      color: ink,
      fontFeatures: MobileDesign.tabular,
    ),
  );
  final rule = Container(
    height: 1,
    decoration: BoxDecoration(
      color: MobileDesign.text.withValues(alpha: 0.14),
      boxShadow: [
        BoxShadow(
          color: MobileDesign.text.withValues(alpha: 0.28),
          blurRadius: 6,
          spreadRadius: 0.5,
        ),
      ],
    ),
  );
  return SizedBox(
    height: height,
    child: Padding(
      padding: EdgeInsets.only(
        top: isFirst ? 0 : 1,
        bottom: 1,
        left: 1,
        right: 1,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          label,
          const SizedBox(width: 6),
          Expanded(child: rule),
        ],
      ),
    ),
  );
}

/// A–Z verb tiles, laid out like the roster's number index: verbs flow
/// alphabetically into justified rows that fill the panel, and a vertical
/// letter rail on the left labels each row's range (A, or A ┆ C) with the
/// same muted ink and glowing rule as the roster's jersey-range index.
///
/// Shared by the phone remote and the Mac's Visual mode (same page).
class _VerbIndexList extends StatelessWidget {
  const _VerbIndexList({
    required this.verbs,
    required this.selectedKey,
    required this.pinnedKey,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    this.trailing,
    this.columns = 3,
    this.wrapLongLabels = false,
  });

  /// Grid: long labels may break onto two lines when that allows a
  /// bigger font than keeping every label on one line.
  final bool wrapLongLabels;

  /// Extra tile after the last verb (phone: Custom verb). Grid mode puts it
  /// in the third column's first free slot, else on its own row below.
  final Widget? trailing;

  final List<RemoteVerbInfo> verbs;
  final String? selectedKey;
  final String? pinnedKey;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onLongPress;
  final ValueChanged<String> onSecondaryTap;

  static const _minFs = 11.0;
  static const _maxFs = 22.0;
  static const _gap = 3.0; // tight so all rows fit without scrolling
  static const _sidePad = 6.0;
  static const _railW = 22.0;
  static const _labelH = 15.0; // matches roster _rangeLabelH

  /// Grid: letter margin left of each column; the letter sits beside the
  /// first verb of that letter (outside the button).
  static const _marginW = 20.0;

  /// Grid: column-top letter ranges (off — the margin letters replace them).
  static const _columnHeaders = false;

  /// Fixed grid columns (like the roster numbers). 0 = justified flow rows.
  final int columns;
  int get _columns => columns;

  /// Grid mode always fits the panel; it scrolls only below this (never in
  /// practice — a last resort for a tiny window).
  static const _minGridTileH = 12.0;
  static const _railGap = 4.0;

  /// Tile height must be at least font × this so rows stay easy to hit.
  static const _tapRatio = 2.3;

  /// Fallback when even the smallest font can't fit: scroll at this height.
  static const _scrollFs = 14.0;
  static const _scrollTileH = 40.0;

  static const pinIconRatio = 0.9;
  static const pinGapRatio = 0.3;

  // Single-entry memo: text measuring only changes with labels / size / pin.
  static String? _fitKey;
  static _VerbTileFit? _fitCache;

  static double _hPad(double fs) => fs * 0.7;

  List<_VerbTileItem> get _items {
    final out = <_VerbTileItem>[];
    String? letter;
    var group = -1;
    for (final v in verbs) {
      final label = v.label.trim();
      final l = label.isEmpty ? '#' : label[0].toUpperCase();
      final start = l != letter;
      if (start) {
        letter = l;
        group++;
      }
      out.add(_VerbTileItem(
        verb: v,
        letter: l,
        group: group,
        letterStart: start,
      ));
    }
    return out;
  }

  /// Label widths at 100px; text width scales linearly with font size.
  List<double> _measure(List<_VerbTileItem> items, TextScaler scaler) {
    final out = <double>[];
    for (final item in items) {
      final p = TextPainter(
        text: TextSpan(
          text: item.verb.label,
          style: const TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 100,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      out.add(p.width / 100);
      p.dispose();
    }
    return out;
  }

  double _natural(_VerbTileItem item, double unitW, double fs) =>
      unitW * fs +
      _hPad(fs) * 2 +
      (item.verb.key == pinnedKey ? fs * (pinIconRatio + pinGapRatio) : 0);

  List<List<int>> _pack(
    List<_VerbTileItem> items,
    List<double> unitW,
    double fs,
    double width,
  ) {
    final lines = <List<int>>[];
    var line = <int>[];
    var x = 0.0;
    for (var i = 0; i < items.length; i++) {
      final w = _natural(items[i], unitW[i], fs);
      final next = line.isEmpty ? w : x + _gap + w;
      if (line.isNotEmpty && next > width + 0.5) {
        lines.add(line);
        line = <int>[i];
        x = w;
      } else {
        line.add(i);
        x = next;
      }
    }
    if (line.isNotEmpty) lines.add(line);
    return lines;
  }

  _VerbTileFit _fit(
    List<_VerbTileItem> items,
    double width,
    double height,
    TextScaler scaler,
  ) {
    final unitW = _measure(items, scaler);
    if (_columns > 0) return _fitGrid(items, unitW, width, height, scaler);
    if (height.isFinite && height > 0) {
      // Largest font whose rows still leave tall, comfortable tiles.
      for (var fs = _maxFs; fs >= _minFs; fs -= 0.5) {
        final lines = _pack(items, unitW, fs, width);
        final n = lines.length;
        final tileH = (height - _gap * (n - 1)) / n;
        if (tileH >= scaler.scale(fs) * _tapRatio) {
          return _VerbTileFit(fs: fs, lines: lines, unitW: unitW);
        }
      }
    }
    return _VerbTileFit(
      fs: _scrollFs,
      lines: _pack(items, unitW, _scrollFs, width),
      unitW: unitW,
      scroll: true,
    );
  }

  /// Column start indices (plus the end) that split the list only at letter
  /// boundaries, picking the split that makes the longest column shortest
  /// (ties: most even columns). Falls back to plain thirds if a single
  /// letter group alone would need more than half the panel's rows.
  List<int> _columnStarts(List<_VerbTileItem> items) {
    final n = items.length;
    final cuts = <int>[
      for (var i = 1; i < n; i++)
        if (items[i].letterStart) i,
      n,
    ];
    List<int>? best;
    var bestMax = 1 << 30;
    var bestSpread = 1 << 30;
    void consider(List<int> st) {
      var mx = 0;
      var mn = 1 << 30;
      for (var c = 0; c < _columns; c++) {
        final len = st[c + 1] - st[c];
        mx = math.max(mx, len);
        mn = math.min(mn, len);
      }
      if (mx < bestMax || (mx == bestMax && mx - mn < bestSpread)) {
        best = st;
        bestMax = mx;
        bestSpread = mx - mn;
      }
    }

    if (_columns == 3) {
      for (final a in cuts) {
        for (final b in cuts) {
          if (b < a) continue;
          consider([0, a, b, n]);
        }
      }
    } else if (_columns == 2) {
      for (final a in cuts) {
        consider([0, a, n]);
      }
    }
    final even = (n / _columns).ceil();
    // Keep group-aligned columns unless they cost more than 2 extra rows.
    if (best != null && bestMax <= even + 2) return best!;
    return [for (var c = 0; c <= _columns; c++) math.min(n, c * even)];
  }

  /// Fixed [_columns] grid: every tile the same width; font is the largest
  /// that fits the widest label in a column and the row height.
  _VerbTileFit _fitGrid(
    List<_VerbTileItem> items,
    List<double> unitW,
    double width,
    double height,
    TextScaler scaler,
  ) {
    // Alphabetical down each column, then across. Columns break only
    // between letter groups (no letter spills into the next column).
    final starts = _columnStarts(items);
    var rows = 0;
    for (var c = 0; c < _columns; c++) {
      rows = math.max(rows, starts[c + 1] - starts[c]);
    }
    final lines = <List<int>>[
      for (var r = 0; r < rows; r++)
        [
          for (var c = 0; c < _columns; c++)
            starts[c] + r < starts[c + 1] ? starts[c] + r : -1,
        ],
    ];
    final n = lines.length;
    final colW = (width - _gap * (_columns - 1)) / _columns - _marginW;
    var widest = 0.0;
    for (var i = 0; i < items.length; i++) {
      final pin =
          items[i].verb.key == pinnedKey ? pinIconRatio + pinGapRatio : 0;
      // Text width + side padding (1.4 × fs) per unit of font size.
      widest = math.max(widest, unitW[i] + pin + 1.4);
    }
    // Column headers ("A–F") take one label row + gap off the top.
    final tileH = height.isFinite
        ? (height - (_columnHeaders ? _labelH + _gap : 0) - _gap * (n - 1)) / n
        : 0.0;
    final scroll = tileH < _minGridTileH;
    final rowH = scroll ? _scrollTileH : tileH;
    final fs = [
      _maxFs,
      colW / widest,
      rowH / (scaler.scale(1) * 1.7),
    ].reduce(math.min).clamp(_minFs, _maxFs).toDouble();
    if (wrapLongLabels) {
      final wrapped = _fitWrapped(items, unitW, colW, rowH, scaler);
      if (wrapped != null && wrapped.fs > fs + 0.25) {
        return _VerbTileFit(
          fs: wrapped.fs,
          lines: lines,
          unitW: unitW,
          scroll: scroll,
          colStarts: starts,
          labels: wrapped.labels,
        );
      }
    }
    return _VerbTileFit(
      fs: fs,
      lines: lines,
      unitW: unitW,
      scroll: scroll,
      colStarts: starts,
    );
  }

  double _unitWidth(String text, TextScaler scaler) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontFamily: MobileDesign.font,
          fontSize: 100,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = p.width / 100;
    p.dispose();
    return w;
  }

  /// Two-line variant: each multi-word label gets its most balanced word
  /// split; labels that already fit on one line at the chosen size stay
  /// whole. Returns null when wrapping can't beat [_minFs].
  ({double fs, List<String> labels})? _fitWrapped(
    List<_VerbTileItem> items,
    List<double> unitW,
    double colW,
    double rowH,
    TextScaler scaler,
  ) {
    final split = <String?>[];
    final splitW = <double>[];
    for (var i = 0; i < items.length; i++) {
      final words = items[i].verb.label.trim().split(RegExp(r'\s+'));
      String? best;
      var bestW = unitW[i];
      for (var k = 1; k < words.length; k++) {
        final a = words.sublist(0, k).join(' ');
        final b = words.sublist(k).join(' ');
        final w = math.max(_unitWidth(a, scaler), _unitWidth(b, scaler));
        if (w < bestW) {
          bestW = w;
          best = '$a\n$b';
        }
      }
      split.add(best);
      splitW.add(bestW);
    }
    // Two lines of text (1.2 line height) plus breathing room.
    final hCap = rowH / (scaler.scale(1) * 2.75);
    double widestFor(double fs) {
      var widest = 0.0;
      for (var i = 0; i < items.length; i++) {
        final pin =
            items[i].verb.key == pinnedKey ? pinIconRatio + pinGapRatio : 0;
        final one = unitW[i] + pin + 1.4;
        final w = one * fs <= colW ? one : splitW[i] + pin + 1.4;
        widest = math.max(widest, w);
      }
      return widest;
    }

    for (var fs = _maxFs; fs >= _minFs; fs -= 0.25) {
      if (fs > hCap) continue;
      if (widestFor(fs) * fs > colW) continue;
      final labels = <String>[
        for (var i = 0; i < items.length; i++)
          () {
            final pin =
                items[i].verb.key == pinnedKey ? pinIconRatio + pinGapRatio : 0;
            final fitsOne = (unitW[i] + pin + 1.4) * fs <= colW;
            return fitsOne || split[i] == null
                ? items[i].verb.label
                : split[i]!;
          }(),
      ];
      return (fs: fs, labels: labels);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'No verbs',
          style: TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 12.5,
            color: Color(0xFF6A6E73),
          ),
        ),
      );
    }
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(
          1.0,
          constraints.maxWidth -
              _sidePad * 2 -
              (_columns > 0 ? 0 : _railW + _railGap),
        );
        final height = constraints.maxHeight;
        final key = '${width.toStringAsFixed(1)}|${height.toStringAsFixed(1)}|'
            '${scaler.scale(100)}|$pinnedKey|$_columns|$wrapLongLabels|$_gap|$_minGridTileH|$_labelH|$_marginW|$_columnHeaders|groupcols1|'
            '${verbs.map((v) => v.label).join('\u0001')}';
        final _VerbTileFit fit;
        if (key == _fitKey && _fitCache != null) {
          fit = _fitCache!;
        } else {
          fit = _fit(items, width, height, scaler);
          _fitKey = key;
          _fitCache = fit;
        }

        Widget labeled(int i, Widget row) {
          if (_columns > 0) return row; // letters live on the tiles
          final idx = fit.lines[i];
          // Index the letters that start on this row, so ranges never
          // overlap when a letter spills over from the row above.
          final starts = [
            for (final j in idx)
              if (items[j].letterStart) items[j].letter,
          ];
          final first = starts.isEmpty ? null : starts.first;
          final last = starts.isEmpty ? null : starts.last;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _railW,
                child: first == null
                    ? const SizedBox.shrink()
                    : _VerbRailLabel(first: first, last: last!),
              ),
              const SizedBox(width: _railGap),
              Expanded(child: row),
            ],
          );
        }

        // Trailing tile slot: first free row of the last column.
        var tRow = -1;
        if (trailing != null &&
            _columns > 0 &&
            fit.colStarts.length == _columns + 1) {
          final lastLen = fit.colStarts[_columns] - fit.colStarts[_columns - 1];
          if (lastLen < fit.lines.length) tRow = lastLen;
        }
        final trailingBelow = trailing != null && tRow < 0;
        Widget trailingCell() => Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: _marginW),
                Expanded(child: trailing!),
              ],
            );

        Widget line(List<int> idx, [int row = -1]) => Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < math.max(idx.length, _columns); j++) ...[
                  if (j > 0) const SizedBox(width: _gap),
                  Expanded(
                    // Grid: equal columns. Flow: spare width shared in
                    // proportion to each tile's natural size.
                    flex: _columns > 0 || j >= idx.length
                        ? 1
                        : math.max(
                            1,
                            (_natural(items[idx[j]], fit.unitW[idx[j]],
                                        fit.fs) *
                                    10)
                                .round(),
                          ),
                    child: j >= idx.length || idx[j] < 0
                        ? (row == tRow && j == _columns - 1 && tRow >= 0
                            ? trailingCell()
                            : const SizedBox.shrink())
                        : _columns > 0
                            ? _marginCell(items, idx[j], fit)
                            : _tile(
                                items[idx[j]],
                                fit.fs,
                                fit.labels.isEmpty ? null : fit.labels[idx[j]],
                              ),
                  ),
                ],
              ],
            );

        // Grid: letter range at the top of each column, like the roster's
        // jersey-range labels ("A–F", "G–P", "P–W").
        Widget? header;
        if (_columns > 0 && _columnHeaders) {
          String range(int c) {
            final a = fit.colStarts[c];
            final b = fit.colStarts[c + 1] - 1;
            if (a > b) return '';
            final x = items[a].letter;
            final y = items[b].letter;
            return x == y ? x : '$x–$y';
          }

          header = Row(
            children: [
              for (var c = 0; c < _columns; c++) ...[
                if (c > 0) const SizedBox(width: _gap),
                Expanded(
                  child: _remoteRangeLabelRow(
                    range(c),
                    isFirst: true,
                    height: _labelH,
                  ),
                ),
              ],
            ],
          );
        }

        if (fit.scroll) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: _sidePad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null) ...[header, const SizedBox(height: _gap)],
                for (var i = 0; i < fit.lines.length; i++) ...[
                  if (i > 0) const SizedBox(height: _gap),
                  SizedBox(
                    height: _scrollTileH,
                    child: labeled(i, line(fit.lines[i], i)),
                  ),
                ],
                if (trailingBelow) ...[
                  const SizedBox(height: _gap),
                  SizedBox(height: 30, child: trailing),
                ],
              ],
            ),
          );
        }
        final grid = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header != null) ...[header, const SizedBox(height: _gap)],
            for (var i = 0; i < fit.lines.length; i++) ...[
              if (i > 0) const SizedBox(height: _gap),
              Expanded(child: labeled(i, line(fit.lines[i], i))),
            ],
            if (trailingBelow) ...[
              const SizedBox(height: _gap),
              SizedBox(height: 30, child: trailing),
            ],
          ],
        );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: _sidePad),
          child: grid,
        );
      },
    );
  }

  /// Grid cell: letter margin (only on a letter's first verb) + the tile.
  Widget _marginCell(List<_VerbTileItem> items, int i, _VerbTileFit fit) {
    final item = items[i];
    final fs = fit.fs;
    final n = items.length;
    final colTop = fit.colStarts.contains(i);
    final colBottom = fit.colStarts.contains(i + 1) || i == n - 1;
    // Spine stays inside its column; a group that carries over to the top
    // of the next column repeats its letter there.
    final continues =
        !colBottom && i + 1 < n && items[i + 1].letter == item.letter;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: _marginW,
          child: item.letterStart || colTop
              ? Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Line only when the letter has more than one verb.
                    if (continues)
                      Positioned.fill(
                        right: 4,
                        child: CustomPaint(
                          key: const ValueKey('verbBracket'),
                          painter: _MarginBracketPainter(
                            above: false,
                            below: continues,
                            topCap: false,
                            letterGap: math.min(17.0, fs * 1.15) * 0.75,
                            gap: _gap,
                          ),
                        ),
                      ),
                    Padding(
                      // Breathing room between the letter and its button.
                      padding: const EdgeInsets.only(right: 4),
                      child: Center(
                        child: Text(
                          item.letter,
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: math.min(17.0, fs * 1.15),
                            fontWeight: FontWeight.w800,
                            height: 1,
                            color: Colors.white,
                            // Same glow as the original A–Z letter column.
                            shadows: [
                              Shadow(
                                color: Colors.white.withValues(alpha: 0.45),
                                blurRadius: 8,
                              ),
                              Shadow(
                                color: Colors.white.withValues(alpha: 0.6),
                                blurRadius: 2,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: CustomPaint(
                    key: const ValueKey('verbBracket'),
                    size: Size.infinite,
                    painter: _MarginBracketPainter(
                      above: true,
                      below: continues,
                      letterGap: 0,
                      gap: _gap,
                    ),
                  ),
                ),
        ),
        Expanded(
          child: _tile(
            item,
            fs,
            fit.labels.isEmpty ? null : fit.labels[i],
          ),
        ),
      ],
    );
  }

  Widget _tile(_VerbTileItem item, double fs, [String? label]) {
    final key = item.verb.key;
    final tile = _VerbTile(
      label: label ?? item.verb.label,
      selected: selectedKey == key,
      pinned: pinnedKey == key,
      fontSize: fs,
      onTap: () => onTap(key),
      onLongPress: () => onLongPress(key),
      onSecondaryTap: () => onSecondaryTap(key),
    );
    // Wrong game timing: dimmed (the host refuses the pick).
    if (!item.verb.blocked || selectedKey == key) return tile;
    return Opacity(opacity: 0.3, child: tile);
  }
}

/// Vertical index cell for one verb row: "A", or "A" ┆ "C" for a range.
/// Same ink and glow as the roster's jersey-range rule, turned upright.
class _VerbRailLabel extends StatelessWidget {
  const _VerbRailLabel({required this.first, required this.last});

  final String first;
  final String last;

  @override
  Widget build(BuildContext context) {
    Text letter(String l) => Text(
          l,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            height: 1,
            color: MobileDesign.textMuted,
          ),
        );
    if (first == last) return Center(child: letter(first));
    final rule = Container(
      width: 1,
      decoration: BoxDecoration(
        color: MobileDesign.text.withValues(alpha: 0.14),
        boxShadow: [
          BoxShadow(
            color: MobileDesign.text.withValues(alpha: 0.28),
            blurRadius: 6,
            spreadRadius: 0.5,
          ),
        ],
      ),
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        height: 44,
        child: Column(
          children: [
            letter(first),
            const SizedBox(height: 3),
            Expanded(child: rule),
            const SizedBox(height: 3),
            letter(last),
          ],
        ),
      ),
    );
  }
}

/// Filler for the verb-grid letter margin: a thin glowing spine from a
/// letter down through the rest of its verbs, ending in a small dot.
class _MarginBracketPainter extends CustomPainter {
  const _MarginBracketPainter({
    required this.above,
    required this.below,
    required this.letterGap,
    required this.gap,
    this.topCap = false,
  });

  /// First verb of a letter: horizontal cap on the tile's top edge.
  final bool topCap;

  /// Line comes in from the row above (bridging the row gap).
  final bool above;

  /// Line continues to the row below.
  final bool below;

  /// Half-height kept clear around a letter at the centre (0 = no letter).
  final double letterGap;
  final double gap;

  // Plain grey line (white letters stay the bright accent).
  static const _ink = Color(0xFF1F2429);

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final cy = size.height / 2;
    // A group's last verb: run to the tile's bottom edge and end in a dot.
    final endY = size.height - 2.5;
    const topY = 2.5;
    final top = above ? -gap : cy + letterGap;
    final bottom = below ? size.height : endY;
    final line = Paint()
      ..color = _ink
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    void seg(Offset a, Offset b) => canvas.drawLine(a, b, line);

    if (topCap) {
      // Top of the letter's section: cap, then a stub down to the letter.
      seg(Offset(x - 4, topY), Offset(x + 4, topY));
      if (cy - letterGap > topY)
        seg(Offset(x, topY), Offset(x, cy - letterGap));
    }
    if (bottom > top) seg(Offset(x, top), Offset(x, bottom));
    if (!below && letterGap == 0) {
      // End of the group: a small dot at the tile's bottom edge.
      canvas.drawCircle(Offset(x, endY), 2.5, Paint()..color = _ink);
    }
  }

  @override
  bool shouldRepaint(covariant _MarginBracketPainter old) =>
      old.above != above ||
      old.below != below ||
      old.letterGap != letterGap ||
      old.gap != gap ||
      old.topCap != topCap;
}

class _VerbTileItem {
  const _VerbTileItem({
    required this.verb,
    required this.letter,
    required this.group,
    required this.letterStart,
  });

  final RemoteVerbInfo verb;
  final String letter;
  final int group;
  final bool letterStart;
}

class _VerbTileFit {
  const _VerbTileFit({
    required this.fs,
    required this.lines,
    required this.unitW,
    this.scroll = false,
    this.colStarts = const [],
    this.labels = const [],
  });

  /// Display text per item ('\n' where a long label breaks); empty = labels
  /// as-is.
  final List<String> labels;

  final double fs;
  final List<List<int>> lines;
  final List<double> unitW;
  final bool scroll;

  /// Grid: first item index of each column, plus the item count at the end.
  final List<int> colStarts;
}

class _PeriodButton extends StatelessWidget {
  const _PeriodButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.large = false,
  });

  final bool large;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Material(
        color: selected ? MobileDesign.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: large ? 26 : 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border:
                  selected ? Border.all(color: MobileDesign.accentEdge) : null,
            ),
            child: Text(
              label,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: large ? 15 : 12.5,
                fontWeight: FontWeight.w600,
                height: 1,
                color: selected
                    ? const Color(0xFFE8EEF4)
                    : const Color(0xFF959AA0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HalfQuarterToggle extends StatelessWidget {
  const _HalfQuarterToggle({
    required this.quarterMode,
    required this.onChanged,
  });

  final bool quarterMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // Compact so it sits in the 32px period footer without overflowing.
    return Container(
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF242B32),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: MobileDesign.line2),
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
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? MobileDesign.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
          border: selected ? Border.all(color: MobileDesign.line2) : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? MobileDesign.text : MobileDesign.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Modal custom-verb editor — own [FocusNode] so iOS always attaches the IME.
class _RemoteCustomVerbSheet extends StatefulWidget {
  const _RemoteCustomVerbSheet({
    required this.initialText,
    required this.pinned,
    required this.lastCustomVerb,
    required this.onChanged,
    required this.onTogglePin,
    required this.onUseLast,
    required this.onDone,
  });

  final String initialText;
  final bool pinned;
  final String lastCustomVerb;
  final ValueChanged<String> onChanged;
  final VoidCallback onTogglePin;
  final String? Function() onUseLast;
  final VoidCallback onDone;

  @override
  State<_RemoteCustomVerbSheet> createState() => _RemoteCustomVerbSheetState();
}

class _RemoteCustomVerbSheetState extends State<_RemoteCustomVerbSheet> {
  static const _pinGold = Color(0xBFE8C547);
  static const _pinGoldStrong = Color(0xCCE8C547);

  late final TextEditingController _ctrl;
  late final FocusNode _focus;
  late bool _pinned;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _focus = FocusNode(debugLabel: 'remoteCustomVerbSheet');
    _pinned = widget.pinned;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _emit(String value) {
    // Client coalesces BLE writes; send every keystroke so desktop tracks live.
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final canUseLast = widget.lastCustomVerb.trim().isNotEmpty;
    final canPin = _ctrl.text.trim().isNotEmpty || canUseLast || _pinned;

    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'CUSTOM',
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: MobileDesign.textMuted,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      widget.onChanged(_ctrl.text);
                      widget.onDone();
                    },
                    icon: const Icon(
                      PhosphorIconsRegular.check,
                      size: 16,
                      color: MobileDesign.accentBright,
                    ),
                    label: const Text(
                      'Done',
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: MobileDesign.accentBright,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                height: 52,
                decoration: BoxDecoration(
                  color: MobileDesign.input,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _pinned ? _pinGold : MobileDesign.accent,
                    width: 1.5,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focus,
                        autofocus: true,
                        readOnly: _pinned,
                        showCursor: !_pinned,
                        keyboardType: TextInputType.text,
                        // iOS return key becomes Done / ✓ and dismisses.
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.none,
                        cursorColor: MobileDesign.accentBright,
                        style: const TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: MobileDesign.text,
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.fromLTRB(14, 14, 4, 14),
                        ),
                        onChanged: (value) {
                          _emit(value);
                          setState(() {});
                        },
                        onEditingComplete: () {
                          widget.onChanged(_ctrl.text);
                          widget.onDone();
                        },
                        onSubmitted: (_) {
                          widget.onChanged(_ctrl.text);
                          widget.onDone();
                        },
                      ),
                    ),
                    _sheetAction(
                      icon: PhosphorIconsRegular.clockCounterClockwise,
                      enabled: canUseLast,
                      onTap: () {
                        final last = widget.onUseLast();
                        if (last == null || last.isEmpty) return;
                        _ctrl.value = TextEditingValue(
                          text: last,
                          selection:
                              TextSelection.collapsed(offset: last.length),
                        );
                        _emit(last);
                        _focus.requestFocus();
                        setState(() {});
                      },
                    ),
                    _sheetAction(
                      icon: _pinned
                          ? PhosphorIconsFill.pushPin
                          : PhosphorIconsRegular.pushPin,
                      enabled: canPin,
                      selected: _pinned,
                      onTap: () {
                        widget.onTogglePin();
                        setState(() => _pinned = !_pinned);
                        if (!_pinned) {
                          _focus.requestFocus();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetAction({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
    bool selected = false,
  }) {
    final color = !enabled
        ? MobileDesign.textMuted.withValues(alpha: 0.35)
        : selected
            ? _pinGoldStrong
            : MobileDesign.textSecondary;
    return SizedBox(
      width: 42,
      height: 52,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(8),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

/// Compact Wheel / List segmented control in the tools row.
class _HoldVerbUiSeg extends StatelessWidget {
  const _HoldVerbUiSeg({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Hold verb picker: $label',
      waitDuration: const Duration(milliseconds: 280),
      child: Material(
        color: selected ? const Color(0xFF16232C) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border:
                        Border.all(color: const Color(0xFF8FD3F5), width: 1),
                  )
                : null,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.04,
                color: selected
                    ? const Color(0xFFE6F6FF)
                    : const Color(0xFF7F8A93),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In-progress double-tap verb list popover over a roster card.
class _VerbListSession {
  _VerbListSession({
    required this.player,
    required this.categories,
    required this.categoryIndex,
    required this.verbs,
    required this.originGlobal,
    required this.currentGlobal,
    required this.tileGlobalRect,
    this.fromHold = false,
    this.maxTravel = 0,
  });

  final RemotePlayerInfo player;
  final List<WheelCategory> categories;
  int categoryIndex;
  List<RemoteVerbInfo> verbs;

  /// True when opened by a 320 ms hold (still release pins).
  final bool fromHold;
  Offset originGlobal;
  Offset currentGlobal;
  Rect tileGlobalRect;
  Rect? stripGlobalRect;
  List<Rect> rowGlobalRects = const [];
  double maxTravel;
  int? hotIndex;
  bool fingerOnStrip = false;
  bool fingerOnPencil = false;

  WheelCategory get activeCategory => categories[categoryIndex];
}

/// Scrim + HUD verb list popover beside the held tile.
class _VerbListOverlay extends StatefulWidget {
  const _VerbListOverlay({
    required this.session,
    required this.onGeometry,
    required this.onSelectCategory,
    required this.onEditCategories,
    required this.onStickyPointer,
  });

  final _VerbListSession session;
  final void Function(Rect stripRect, List<Rect> rowRects) onGeometry;
  final ValueChanged<int> onSelectCategory;
  final VoidCallback onEditCategories;
  final ValueChanged<PointerEvent> onStickyPointer;

  @override
  State<_VerbListOverlay> createState() => _VerbListOverlayState();
}

class _VerbListOverlayState extends State<_VerbListOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _anim;
  late final AnimationController _crossfade;
  late final Animation<double> _fade;
  late final Animation<double> _slide;
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _stripKey = GlobalKey();
  final List<GlobalKey> _rowKeys = [];
  Offset _overlayOrigin = Offset.zero;

  static const double _popWIdeal = 280;
  static const double _popWMin = 220;
  static const double _catH = 26;
  static const double _rowH = 31;
  static const double _hintH = 28;
  static const double _gap = 4;
  static const double _listTopGap = 6;
  static const double _hintTopGap = 7;

  @override
  void initState() {
    super.initState();
    final reduce = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.reduceMotion;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
    _crossfade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
      value: 1,
    );
    _fade = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _slide = reduce
        ? const AlwaysStoppedAnimation(0)
        : Tween<double>(begin: 6, end: 0).animate(
            CurvedAnimation(parent: _anim, curve: Curves.easeOut),
          );
    _syncRowKeys();
    _anim.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportGeometry());
  }

  @override
  void didUpdateWidget(covariant _VerbListOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRowKeys();
    if (oldWidget.session.categoryIndex != widget.session.categoryIndex ||
        oldWidget.session.verbs != widget.session.verbs) {
      _crossfade.forward(from: 0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportGeometry());
  }

  void _syncRowKeys() {
    final n = widget.session.verbs.length.clamp(0, 8);
    while (_rowKeys.length < n) {
      _rowKeys.add(GlobalKey());
    }
    if (_rowKeys.length > n) {
      _rowKeys.removeRange(n, _rowKeys.length);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _crossfade.dispose();
    super.dispose();
  }

  void _reportGeometry() {
    final stripBox = _stripKey.currentContext?.findRenderObject() as RenderBox?;
    if (stripBox == null || !stripBox.hasSize) return;
    final stripTopLeft = stripBox.localToGlobal(Offset.zero);
    final stripRect = stripTopLeft & stripBox.size;
    final rows = <Rect>[];
    for (final key in _rowKeys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      rows.add(box.localToGlobal(Offset.zero) & box.size);
    }
    widget.onGeometry(stripRect, rows);
  }

  double _popoverHeight(int verbCount) {
    final n = verbCount.clamp(0, 8);
    final listH = n <= 0 ? 0.0 : n * _rowH + (n - 1) * _gap;
    return _catH + _listTopGap + listH + _hintTopGap + _hintH;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final hot = session.fingerOnStrip ? null : session.hotIndex;
    final surname = _surnameOf(session.player.name);
    final reduce = MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding
            .instance.platformDispatcher.accessibilityFeatures.reduceMotion;
    final catName = session.activeCategory.name;

    final body = FadeTransition(
      opacity: _fade,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tileGlobal = session.tileGlobalRect;
          // Prefer a live origin from this layout pass when available.
          final layoutBox = context.findRenderObject() as RenderBox?;
          final origin =
              (layoutBox != null && layoutBox.hasSize && layoutBox.attached)
                  ? layoutBox.localToGlobal(Offset.zero)
                  : _overlayOrigin;
          final tileLocal = Rect.fromLTRB(
            tileGlobal.left - origin.dx,
            tileGlobal.top - origin.dy,
            tileGlobal.right - origin.dx,
            tileGlobal.bottom - origin.dy,
          );
          final popH = _popoverHeight(session.verbs.length);
          final maxW = constraints.maxWidth;
          final maxH = constraints.maxHeight;
          const margin = 6.0;
          const gap = 6.0;
          // Never ask for more width than the card; allow shrinking below 220.
          var popW = math.min(_popWIdeal, math.max(120.0, maxW - 2 * margin));

          // Prefer the side that can fit the full popover; otherwise the
          // side with more room (shrink to fit). Never spill past the card.
          final roomRight = maxW - tileLocal.right - gap - margin;
          final roomLeft = tileLocal.left - gap - margin;
          late double left;
          late double slideSign;
          if (roomRight >= popW) {
            left = tileLocal.right + gap;
            slideSign = 1;
          } else if (roomLeft >= popW) {
            left = tileLocal.left - gap - popW;
            slideSign = -1;
          } else if (roomRight >= roomLeft && roomRight >= 120) {
            popW = roomRight;
            left = tileLocal.right + gap;
            slideSign = 1;
          } else if (roomLeft >= 120) {
            popW = roomLeft;
            left = tileLocal.left - gap - popW;
            slideSign = -1;
          } else {
            // Neither side fits — open above/below, centered on the tile.
            left = tileLocal.center.dx - popW / 2;
            slideSign = 0;
          }
          // Hard clamp: popover must stay fully inside the card body.
          left = left.clamp(margin, math.max(margin, maxW - margin - popW));

          // Align first list row with tile top → strip sits above that.
          var top = tileLocal.top - _catH - _listTopGap;
          if (slideSign == 0) {
            final above = tileLocal.top - gap - popH;
            final below = tileLocal.bottom + gap;
            top = above >= margin
                ? above
                : (below + popH <= maxH - margin ? below : margin);
          }
          top = top.clamp(margin, math.max(margin, maxH - margin - popH));

          Widget hintChild;
          if (session.fingerOnStrip) {
            hintChild = Text.rich(
              TextSpan(
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE8EEF4),
                ),
                children: [
                  TextSpan(
                    text: catName,
                    style: const TextStyle(color: Color(0xFF8FD3F5)),
                  ),
                  const TextSpan(text: ' · slide back down to pick'),
                ],
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
          } else if (hot != null && hot < session.verbs.length) {
            hintChild = Text.rich(
              TextSpan(
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE8EEF4),
                ),
                children: [
                  TextSpan(text: '$surname '),
                  TextSpan(
                    text: session.verbs[hot].label.toLowerCase(),
                    style: const TextStyle(color: Color(0xFF8FD3F5)),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
          } else {
            hintChild = const Text(
              'Slide to pick · up for categories',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFFE8EEF4),
              ),
            );
          }

          final nCats = session.categories.length;
          final verbs = session.verbs.take(8).toList(growable: false);

          return Stack(
            key: _stackKey,
            fit: StackFit.expand,
            children: [
              // Scrim over card body (tab bar is outside this stack).
              const ColoredBox(color: Color(0xB306080A)), // .70
              // Lit held tile above the scrim.
              Positioned(
                left: tileLocal.left,
                top: tileLocal.top,
                width: tileLocal.width,
                height: tileLocal.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF16232C),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: const Color(0xFF8FD3F5),
                      width: 1.5,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x595AC8FA),
                        blurRadius: 7,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        surname.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 7.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF9FC7DB),
                        ),
                      ),
                      Text(
                        session.player.jersey,
                        maxLines: 1,
                        style: const TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: left,
                top: top,
                width: popW,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_anim, _slide]),
                  builder: (context, child) {
                    // Keep the open-slide inside the card (don't push past).
                    var dx = reduce ? 0.0 : _slide.value * slideSign;
                    if (left + dx < margin) dx = margin - left;
                    if (left + dx + popW > maxW - margin) {
                      dx = maxW - margin - popW - left;
                    }
                    return Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    );
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Category strip
                      SizedBox(
                        key: _stripKey,
                        height: _catH,
                        child: Row(
                          children: [
                            for (var i = 0; i < nCats; i++) ...[
                              if (i > 0) const SizedBox(width: _gap),
                              Expanded(
                                child: _VerbListCatPiece(
                                  label: session.categories[i].name,
                                  active: i == session.categoryIndex,
                                  fingerOn: session.fingerOnStrip &&
                                      !session.fingerOnPencil &&
                                      i == session.categoryIndex,
                                  onTap: () => widget.onSelectCategory(i),
                                ),
                              ),
                            ],
                            if (nCats > 0) const SizedBox(width: _gap),
                            _VerbListCatPiece(
                              label: '✎',
                              active: false,
                              pencil: true,
                              fingerOn: session.fingerOnPencil,
                              onTap: widget.onEditCategories,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: _listTopGap),
                      // Verb rows
                      FadeTransition(
                        opacity: _crossfade,
                        child: Column(
                          children: [
                            for (var i = 0; i < verbs.length; i++) ...[
                              if (i > 0) const SizedBox(height: _gap),
                              _VerbListRow(
                                key: _rowKeys[i],
                                label: verbs[i].label,
                                hot: hot == i,
                                stagger: reduce ? 0 : (i * 12).clamp(0, 96),
                                anim: _anim,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: _hintTopGap),
                      Container(
                        height: _hintH,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0E1215),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0x595A8EAB),
                          ),
                        ),
                        child: hintChild,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: widget.onStickyPointer,
      onPointerMove: widget.onStickyPointer,
      onPointerUp: widget.onStickyPointer,
      onPointerCancel: widget.onStickyPointer,
      child: body,
    );
  }

  static String _surnameOf(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return '';
    return parts.last;
  }
}

class _VerbListCatPiece extends StatelessWidget {
  const _VerbListCatPiece({
    required this.label,
    required this.active,
    required this.onTap,
    this.pencil = false,
    this.fingerOn = false,
  });

  final String label;
  final bool active;
  final bool pencil;
  final bool fingerOn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = active || fingerOn;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: pencil ? 26 : null,
        height: 26,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: on ? const Color(0xFF16232C) : const Color(0xFF161C21),
            borderRadius: BorderRadius.circular(7),
            border: fingerOn
                ? Border.all(color: const Color(0xFF8FD3F5), width: 1.5)
                : null,
          ),
          child: Stack(
            children: [
              Center(
                child: Text(
                  pencil ? label : label.toUpperCase(),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: pencil ? 11 : 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: pencil ? 0 : 0.08 * 9.5,
                    color: on
                        ? const Color(0xFFE6F6FF)
                        : (pencil
                            ? const Color(0xFF7FB4CF)
                            : const Color(0xFF7F8A93)),
                  ),
                ),
              ),
              if (!pencil)
                Positioned(
                  left: 7,
                  right: 7,
                  bottom: 2,
                  child: Container(
                    height: on ? 2.5 : 1.5,
                    decoration: BoxDecoration(
                      color: on
                          ? const Color(0xFF8FD3F5)
                          : const Color(0x735A8EAB),
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: on
                          ? const [
                              BoxShadow(
                                color: Color(0xFF5AC8FA),
                                blurRadius: 6,
                              ),
                            ]
                          : null,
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

class _VerbListRow extends StatelessWidget {
  const _VerbListRow({
    super.key,
    required this.label,
    required this.hot,
    required this.stagger,
    required this.anim,
  });

  final String label;
  final bool hot;
  final int stagger;
  final Animation<double> anim;

  @override
  Widget build(BuildContext context) {
    final start = (stagger / 140).clamp(0.0, 0.85);
    final rowFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: anim,
        curve: Interval(start, 1, curve: Curves.easeOut),
      ),
    );
    return FadeTransition(
      opacity: rowFade,
      child: SizedBox(
        height: 31,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: const Color(0xFF161C21),
            gradient: hot
                ? const LinearGradient(
                    colors: [
                      Color(0x615AC8FA), // 38%
                      Color(0x0F5AC8FA), // 6%
                      Color(0xFF161C21),
                    ],
                    stops: [0.0, 0.75, 0.75],
                  )
                : null,
          ),
          child: Stack(
            children: [
              Positioned(
                left: hot ? 4 : 5,
                top: hot ? 6 : 8,
                bottom: hot ? 6 : 8,
                child: Container(
                  width: hot ? 3 : 1.5,
                  decoration: BoxDecoration(
                    color:
                        hot ? const Color(0xFFBDEBFF) : const Color(0x8C5A8EAB),
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: hot
                        ? const [
                            BoxShadow(
                              color: Color(0xFF5AC8FA),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _RemoteFitText(
                    label,
                    maxLines: 1,
                    minFontSize: 12,
                    textAlign: TextAlign.left,
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: hot ? 14 : 13.5,
                      fontWeight: hot ? FontWeight.w700 : FontWeight.w600,
                      color: hot ? Colors.white : const Color(0xFFC3CCD3),
                    ),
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

/// In-progress hold-for-verb wheel over a roster card.
class _VerbWheelSession {
  _VerbWheelSession({
    required this.player,
    required this.categories,
    required this.categoryIndex,
    required this.verbs,
    required this.emptyAddWedge,
    required this.originGlobal,
    required this.currentGlobal,
    this.sticky = false,
    this.fromHold = false,
    this.maxTravel = 0,
  });

  final RemotePlayerInfo player;
  final List<WheelCategory> categories;
  int categoryIndex;
  List<RemoteVerbInfo> verbs;
  bool emptyAddWedge;

  /// Double-tap / hold open — overlay owns the pointer afterward.
  final bool sticky;

  /// True when opened by a 320 ms hold (still release pins).
  final bool fromHold;
  Offset originGlobal;
  Offset currentGlobal;
  Offset? centerGlobal;
  Rect? barGlobalRect;
  double scale = 1;
  double maxTravel;
  int? hotIndex;
  bool fingerOnBar = false;
  bool fingerOnPencil = false;

  WheelCategory get activeCategory => categories[categoryIndex];
}

/// Scrim + HUD-rim weapon wheel (centred on the card body).
class _VerbWheelOverlay extends StatefulWidget {
  const _VerbWheelOverlay({
    required this.session,
    required this.onGeometry,
    required this.onSelectCategory,
    required this.onEditCategories,
    this.onStickyPointer,
  });

  final _VerbWheelSession session;
  final void Function(Offset centerGlobal, double scale, Rect barRect)
      onGeometry;
  final ValueChanged<int> onSelectCategory;
  final VoidCallback onEditCategories;

  /// When set (sticky / double-tap open), overlay tracks the next pointer.
  final ValueChanged<PointerEvent>? onStickyPointer;

  @override
  State<_VerbWheelOverlay> createState() => _VerbWheelOverlayState();
}

class _VerbWheelOverlayState extends State<_VerbWheelOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _anim;
  late final AnimationController _arcAnim;
  late final AnimationController _crossfade;
  late final Animation<double> _fade;
  late final Animation<double> _scale;
  late final Animation<double> _arcDraw;
  final GlobalKey _wheelKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final reduce = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.reduceMotion;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
    _arcAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _crossfade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
      value: 1,
    );
    _fade = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _scale = reduce
        ? const AlwaysStoppedAnimation(1)
        : Tween<double>(begin: 0.9, end: 1).animate(
            CurvedAnimation(parent: _anim, curve: Curves.easeOut),
          );
    _arcDraw = reduce
        ? const AlwaysStoppedAnimation(1)
        : CurvedAnimation(parent: _arcAnim, curve: Curves.easeOut);
    _anim.forward();
    _arcAnim.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportGeometry());
  }

  @override
  void didUpdateWidget(covariant _VerbWheelOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.categoryIndex != widget.session.categoryIndex ||
        oldWidget.session.verbs != widget.session.verbs) {
      _crossfade.forward(from: 0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportGeometry());
  }

  @override
  void dispose() {
    _anim.dispose();
    _arcAnim.dispose();
    _crossfade.dispose();
    super.dispose();
  }

  void _reportGeometry() {
    final wheelBox = _wheelKey.currentContext?.findRenderObject() as RenderBox?;
    if (wheelBox == null || !wheelBox.hasSize) return;
    // Paint size includes ring pad; recover the layout scale from design width.
    const design = (_HudVerbWheelPainter.outerR + 10 + 26) * 2 + 8;
    final scale = (wheelBox.size.shortestSide / design).clamp(0.01, 10.0);
    final center = wheelBox.localToGlobal(wheelBox.size.center(Offset.zero));
    final ringOuter = (_HudVerbWheelPainter.outerR + 10 + 26) * scale;
    final barRect = Rect.fromCenter(
      center: center.translate(0, -ringOuter * 0.55),
      width: ringOuter * 2.2,
      height: ringOuter * 1.15,
    );
    widget.onGeometry(center, scale, barRect);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final hot = session.fingerOnBar ? null : session.hotIndex;
    final surname = _surnameOf(session.player.name);
    final surnameUp = surname.toUpperCase();
    final jersey = session.player.jersey.trim();
    final reduce = MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding
            .instance.platformDispatcher.accessibilityFeatures.reduceMotion;
    final catName = session.activeCategory.name;

    final labels = session.emptyAddWedge
        ? const ['+ Add verbs']
        : [
            for (final v in session.verbs) v.label,
            // Pad to minimum 3 equal wedges.
            if (session.verbs.length < 3)
              for (var i = session.verbs.length; i < 3; i++) '',
          ];

    final body = FadeTransition(
      opacity: _fade,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Dim scrim — light blur per prompt §2; HUD says no heavy blur.
          ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
              child: const ColoredBox(color: Color(0xB806080A)), // .72
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              // Fit wheel + ring + hint in the card.
              const design = (_HudVerbWheelPainter.outerR + 10 + 26) * 2 + 8;
              final scale = (constraints.maxWidth / design).clamp(0.55, 1.0);
              final outer = _HudVerbWheelPainter.outerR * scale;
              final stackSize = design * scale;
              final wheelCenter = Offset(stackSize / 2, stackSize / 2);

              final Widget hintChild;
              if (session.fingerOnBar) {
                hintChild = Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 12 * scale.clamp(0.85, 1.0),
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFE8EEF4),
                    ),
                    children: [
                      TextSpan(
                        text: catName,
                        style: const TextStyle(color: Color(0xFF8FD3F5)),
                      ),
                      const TextSpan(text: ' · slide back in to pick'),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                );
              } else if (hot != null &&
                  !session.emptyAddWedge &&
                  hot < session.verbs.length) {
                hintChild = Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 12 * scale.clamp(0.85, 1.0),
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFE8EEF4),
                    ),
                    children: [
                      TextSpan(text: '$surname '),
                      TextSpan(
                        text: session.verbs[hot].label.toLowerCase(),
                        style: const TextStyle(color: Color(0xFF8FD3F5)),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                );
              } else {
                hintChild = Text(
                  'Slide out to pick · into the ring to change',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 12 * scale.clamp(0.85, 1.0),
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFE8EEF4),
                  ),
                );
              }

              final nCats = session.categories.length;
              const start = -85 * math.pi / 180;
              const span = 170 * math.pi / 180;
              const pen = 15 * math.pi / 180;
              final catSpan = nCats <= 0 ? span : (span - pen) / nCats;
              final ringMid = outer + (10 + 13) * scale;

              Offset ringPos(double a) => Offset(
                    wheelCenter.dx + ringMid * math.sin(a),
                    wheelCenter.dy - ringMid * math.cos(a),
                  );

              return Column(
                children: [
                  Expanded(
                    child: Center(
                      child: ScaleTransition(
                        scale:
                            reduce ? const AlwaysStoppedAnimation(1) : _scale,
                        child: FadeTransition(
                          opacity: _crossfade,
                          child: AnimatedBuilder(
                            animation: _arcDraw,
                            builder: (context, _) {
                              return SizedBox(
                                width: stackSize,
                                height: stackSize,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      child: CustomPaint(
                                        key: _wheelKey,
                                        size: Size(stackSize, stackSize),
                                        painter: _HudVerbWheelPainter(
                                          center: wheelCenter,
                                          scale: scale,
                                          labels: labels,
                                          hotIndex: hot,
                                          finger: session.centerGlobal == null
                                              ? null
                                              : session.currentGlobal -
                                                  session.centerGlobal!,
                                          fingerOnBar: session.fingerOnBar,
                                          categoryNames: [
                                            for (final c in session.categories)
                                              c.name,
                                          ],
                                          activeCategory: session.categoryIndex,
                                          fingerOnPencil:
                                              session.fingerOnPencil,
                                          arcDrawT: _arcDraw.value,
                                          showReleasePin: false,
                                          surname: surnameUp,
                                          jersey: jersey,
                                        ),
                                      ),
                                    ),
                                    ..._ringHitTargets(
                                      nCats: nCats,
                                      catSpan: catSpan,
                                      start: start,
                                      pen: pen,
                                      ringPos: ringPos,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16 * scale,
                      0,
                      16 * scale,
                      10 * scale,
                    ),
                    child: Container(
                      width: double.infinity,
                      height: 28,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E1215),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0x595A8EAB), // .35
                        ),
                      ),
                      child: hintChild,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );

    final sticky = widget.onStickyPointer;
    if (sticky == null) return body;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: sticky,
      onPointerMove: sticky,
      onPointerUp: sticky,
      onPointerCancel: sticky,
      child: body,
    );
  }

  List<Widget> _ringHitTargets({
    required int nCats,
    required double catSpan,
    required double start,
    required double pen,
    required Offset Function(double a) ringPos,
  }) {
    final out = <Widget>[];
    for (var i = 0; i < nCats; i++) {
      final a0 = start + i * catSpan;
      final a1 = a0 + catSpan;
      final pos = ringPos((a0 + a1) / 2);
      out.add(
        Positioned(
          left: pos.dx - 22,
          top: pos.dy - 16,
          width: 44,
          height: 32,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onSelectCategory(i),
          ),
        ),
      );
    }
    final p0 = start + nCats * catSpan;
    final p1 = p0 + pen;
    final pencil = ringPos((p0 + p1) / 2);
    out.add(
      Positioned(
        left: pencil.dx - 16,
        top: pencil.dy - 16,
        width: 32,
        height: 32,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onEditCategories,
        ),
      ),
    );
    return out;
  }

  static String _surnameOf(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return '';
    return parts.last;
  }
}

/// Single CustomPainter for the HUD-rim wheel + category ring (60 fps).
class _HudVerbWheelPainter extends CustomPainter {
  _HudVerbWheelPainter({
    required this.center,
    required this.scale,
    required this.labels,
    required this.hotIndex,
    required this.finger,
    required this.fingerOnBar,
    required this.categoryNames,
    required this.activeCategory,
    required this.fingerOnPencil,
    required this.arcDrawT,
    required this.showReleasePin,
    required this.surname,
    required this.jersey,
  });

  static const outerR = 124.0;
  static const innerR = 46.0;
  static const discR = 39.0; // inner − 7
  static const halfGap = 3.0; // → 6 px parallel gaps

  final Offset center;
  final double scale;
  final List<String> labels;
  final int? hotIndex;
  final Offset? finger;
  final bool fingerOnBar;
  final List<String> categoryNames;
  final int activeCategory;
  final bool fingerOnPencil;
  final double arcDrawT;
  final bool showReleasePin;
  final String surname;
  final String jersey;

  static const _piece = Color(0xFF161C21);
  static const _pieceActive = Color(0xFF16232C);
  static const _labelIdle = Color(0xFFB7C1C9);
  static const _catIdle = Color(0xFF7F8A93);
  static const _catActive = Color(0xFFE6F6FF);
  static const _rimIdle = Color(0x8C5A8EAB); // .55
  static const _rimCatIdle = Color(0x735A8EAB); // .45
  static const _rimHot = Color(0xFFBDEBFF);
  static const _rimActive = Color(0xFF8FD3F5);
  static const _glow = Color(0xFF5AC8FA);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = center.dx;
    final cy = center.dy;
    final r0 = innerR * scale;
    final r1 = outerR * scale;
    final disc = discR * scale;
    final R0 = r1 + 10 * scale;
    final R1 = R0 + 26 * scale;
    final gap = halfGap * scale;
    final t = arcDrawT.clamp(0.0, 1.0);

    // —— Category ring (solid pieces, no connector arc to the wheel) ——
    const start = -85 * math.pi / 180;
    const span = 170 * math.pi / 180;
    const pen = 15 * math.pi / 180;
    final nCats = categoryNames.length;
    final catSpan = nCats <= 0 ? span : (span - pen) / nCats;

    for (var i = 0; i < nCats; i++) {
      final a0 = start + i * catSpan;
      final a1 = a0 + catSpan;
      final on = i == activeCategory;
      final under = fingerOnBar && !fingerOnPencil && on;
      final path = _parallelWedge(cx, cy, R0, R1, a0, a1, gap);
      canvas.drawPath(path, Paint()..color = on ? _pieceActive : _piece);

      // Outer rim arc (draw-on).
      final inset = 2 * math.pi / 180;
      final arcA0 = a0 + inset;
      final arcA1 = a1 - inset;
      final drawn1 = arcA0 + (arcA1 - arcA0) * t;
      if (drawn1 > arcA0) {
        _strokeArc(
          canvas,
          cx,
          cy,
          R1 - 2 * scale,
          arcA0,
          drawn1,
          color: on ? _rimActive : _rimCatIdle,
          width: on ? 3 * scale : 1.5 * scale,
        );
        if (on) {
          _strokeArc(
            canvas,
            cx,
            cy,
            R1 - 2 * scale,
            arcA0 + 0.8 * math.pi / 180,
            drawn1 - 0.8 * math.pi / 180,
            color: _glow.withValues(alpha: 0.55),
            width: 5 * scale,
            blur: 4,
          );
        }
        if (under) {
          _strokeArc(
            canvas,
            cx,
            cy,
            R1 - 2 * scale,
            arcA0,
            drawn1,
            color: const Color(0xFF7FB4CF),
            width: 2 * scale,
          );
        }
      }

      _paintCatLabel(
        canvas,
        categoryNames[i].toUpperCase(),
        cx: cx,
        cy: cy,
        radius: (R0 + R1) / 2 - 4 * scale,
        a0: a0,
        a1: a1,
        active: on,
      );
    }

    // Pencil piece (no rim arc).
    if (nCats >= 0) {
      final a0 = start + nCats * catSpan;
      final a1 = a0 + pen;
      final path = _parallelWedge(cx, cy, R0, R1, a0, a1, gap);
      canvas.drawPath(
        path,
        Paint()..color = fingerOnPencil ? _pieceActive : _piece,
      );
      final mid = (a0 + a1) / 2;
      final px = cx + ((R0 + R1) / 2) * math.sin(mid);
      final py = cy - ((R0 + R1) / 2) * math.cos(mid);
      _paintPencil(canvas, Offset(px, py), scale);
    }

    // —— Verb wedges ——
    final n = labels.length;
    if (n > 0) {
      final step = 2 * math.pi / n;
      for (var i = 0; i < n; i++) {
        final a0 = (i - 0.5) * step;
        final a1 = (i + 0.5) * step;
        final hot = !fingerOnBar && i == hotIndex;
        final path = _parallelWedge(cx, cy, r0, r1, a0, a1, gap);
        canvas.drawPath(path, Paint()..color = _piece);
        if (hot) {
          canvas.save();
          canvas.clipPath(path);
          final shader = RadialGradient(
            center: Alignment.center,
            radius: 1,
            colors: const [
              Color(0x005AC8FA),
              Color(0x615AC8FA), // .38
            ],
            stops: const [0.35, 1.0],
          ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r1));
          canvas.drawRect(
            Rect.fromCircle(center: Offset(cx, cy), radius: r1 + 4),
            Paint()..shader = shader,
          );
          canvas.restore();
        }

        final inset = 2.5 * math.pi / 180;
        final arcA0 = a0 + inset;
        final arcA1 = a1 - inset;
        final drawn1 = arcA0 + (arcA1 - arcA0) * t;
        if (drawn1 > arcA0) {
          if (hot) {
            _strokeArc(
              canvas,
              cx,
              cy,
              r1 - 1.5 * scale,
              arcA0,
              drawn1,
              color: _glow.withValues(alpha: 0.6),
              width: 6 * scale,
              blur: 4,
            );
          }
          _strokeArc(
            canvas,
            cx,
            cy,
            r1 - 1.5 * scale,
            arcA0,
            drawn1,
            color: hot ? _rimHot : _rimIdle,
            width: hot ? 3 * scale : 1.5 * scale,
          );
        }

        final label = labels[i];
        if (label.isNotEmpty) {
          final am = i * step;
          final lr = (r0 + r1) / 2 + 2 * scale;
          final lx = cx + lr * math.sin(am);
          final ly = cy - lr * math.cos(am);
          _paintVerbLabel(
            canvas,
            label,
            center: Offset(lx, ly),
            hot: hot,
          );
        }
      }

      // Thin finger line to hot wedge (not while in the ring).
      if (!fingerOnBar && hotIndex != null) {
        final i = hotIndex!;
        final am = i * step;
        final aim = finger != null && finger!.distance > 1
            ? finger!
            : Offset(math.sin(am), -math.cos(am)) * (108 * scale);
        final dir = aim / aim.distance;
        final tip = Offset(cx, cy) + dir * (108 * scale);
        canvas.drawLine(
          Offset(cx, cy),
          tip,
          Paint()
            ..color = const Color(0x8C9FD0EA) // .55
            ..strokeWidth = 1.2 * scale
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    // —— Centre disc ——
    canvas.drawCircle(
      Offset(cx, cy),
      disc,
      Paint()..color = const Color(0xFF0B0E10),
    );
    _strokeArc(
      canvas,
      cx,
      cy,
      disc,
      0,
      2 * math.pi * t,
      color: _glow.withValues(alpha: 0.4),
      width: 3 * scale,
      blur: 4,
      fullCircle: true,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      disc,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale
        ..color = _rimActive,
    );

    final nameStyle = TextStyle(
      fontFamily: MobileDesign.font,
      fontSize: 7.5 * scale,
      fontWeight: FontWeight.w700,
      letterSpacing: 1,
      height: 1,
      color: const Color(0xFF9FC7DB),
    );
    final nameTp = TextPainter(
      text: TextSpan(text: surname, style: nameStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: disc * 1.6);
    nameTp.paint(
      canvas,
      Offset(cx - nameTp.width / 2, cy - 12 * scale - nameTp.height / 2),
    );

    final numStyle = TextStyle(
      fontFamily: MobileDesign.font,
      fontSize: 21 * scale,
      fontWeight: FontWeight.w800,
      height: 1,
      color: Colors.white,
      fontFeatures: MobileDesign.tabular,
    );
    final numTp = TextPainter(
      text: TextSpan(text: jersey, style: numStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    numTp.paint(
      canvas,
      Offset(cx - numTp.width / 2, cy + 2 * scale - numTp.height / 2),
    );

    if (showReleasePin) {
      final pinStyle = TextStyle(
        fontFamily: MobileDesign.font,
        fontSize: 8.5 * scale,
        fontWeight: FontWeight.w600,
        height: 1,
        color: const Color(0xFF7FB4CF),
      );
      final pinTp = TextPainter(
        text: TextSpan(text: 'release = pin', style: pinStyle),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      pinTp.paint(
        canvas,
        Offset(cx - pinTp.width / 2, cy + 16 * scale),
      );
    }
  }

  void _paintPencil(Canvas canvas, Offset c, double scale) {
    final s = 12.0 * scale;
    final path = Path()
      ..moveTo(c.dx - s * 0.33, c.dy + s * 0.33)
      ..lineTo(c.dx - s * 0.33, c.dy + s * 0.5)
      ..lineTo(c.dx - s * 0.17, c.dy + s * 0.5)
      ..lineTo(c.dx + s * 0.42, c.dy - s * 0.08)
      ..lineTo(c.dx + s * 0.25, c.dy - s * 0.25)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFF7FB4CF),
    );
  }

  void _paintCatLabel(
    Canvas canvas,
    String text, {
    required double cx,
    required double cy,
    required double radius,
    required double a0,
    required double a1,
    required bool active,
  }) {
    if (text.isEmpty) return;
    var fontSize = 10.5 * scale;
    final weight = active ? FontWeight.w800 : FontWeight.w600;
    final color = active ? _catActive : _catIdle;
    final mid = (a0 + a1) / 2;
    final avail = (a1 - a0) * radius * 0.85;

    TextPainter measure(double fs) {
      return TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: fs,
            fontWeight: weight,
            letterSpacing: 0.6,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
    }

    var tp = measure(fontSize);
    if (tp.width > avail) {
      fontSize = 9 * scale;
      tp = measure(fontSize);
    }
    String draw = text;
    if (tp.width > avail && text.isNotEmpty) {
      // Ellipsize.
      draw = text;
      while (draw.length > 1) {
        draw = '${draw.substring(0, draw.length - 1)}…';
        tp = TextPainter(
          text: TextSpan(
            text: draw,
            style: TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: fontSize,
              fontWeight: weight,
              letterSpacing: 0.6,
              color: color,
              height: 1,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        if (tp.width <= avail) break;
      }
    }

    // Letter-by-letter along the arc, upright (never upside down).
    final chars = <String>[for (final r in draw.runes) String.fromCharCode(r)];
    final painters = <TextPainter>[];
    var total = 0.0;
    for (final ch in chars) {
      final p = TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: fontSize,
            fontWeight: weight,
            letterSpacing: 0,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      painters.add(p);
      total += p.width;
    }
    final gap = 0.55 * scale;
    total += gap * math.max(0, chars.length - 1);

    var angle = mid - (total / radius) / 2;
    for (var i = 0; i < painters.length; i++) {
      final p = painters[i];
      final half = p.width / (2 * radius);
      final a = angle + half;
      final x = cx + radius * math.sin(a);
      final y = cy - radius * math.cos(a);
      canvas.save();
      canvas.translate(x, y);
      // Tops point outward; keep readable L→R across the top.
      canvas.rotate(a);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
      angle += p.width / radius + gap / radius;
    }
  }

  void _paintVerbLabel(
    Canvas canvas,
    String label, {
    required Offset center,
    required bool hot,
  }) {
    final lines = _wrapVerb(label);
    final fontSize = (hot ? 13.0 : 12.0) * scale;
    final style = TextStyle(
      fontFamily: MobileDesign.font,
      fontSize: fontSize,
      fontWeight: hot ? FontWeight.w700 : FontWeight.w600,
      color: hot ? Colors.white : _labelIdle,
      height: 1.1,
    );
    final lineH = 14 * scale;
    for (var j = 0; j < lines.length; j++) {
      final tp = TextPainter(
        text: TextSpan(text: lines[j], style: style),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final dy = (j - (lines.length - 1) / 2) * lineH;
      tp.paint(
        canvas,
        Offset(center.dx - tp.width / 2, center.dy - tp.height / 2 + dy),
      );
    }
  }

  static List<String> _wrapVerb(String t) {
    const splits = {
      'Celebrates a Goal': ['Celebrates', 'a Goal'],
      'Goes to the Net': ['Goes to', 'the Net'],
      'Guards the Net': ['Guards', 'the Net'],
      'Handles the Puck': ['Handles', 'the Puck'],
      'Stands in Net': ['Stands', 'in Net'],
      'Takes the Ice': ['Takes', 'the Ice'],
      'Player Introductions': ['Player', 'Intros'],
      'National Anthem': ['National', 'Anthem'],
      'Locker Room': ['Locker', 'Room'],
      'Post Game Win': ['Post Game', 'Win'],
      'Post Game Loss': ['Post Game', 'Loss'],
      'Walks to the Ice': ['Walks to', 'the Ice'],
      'Three Stars': ['Three', 'Stars'],
    };
    final known = splits[t];
    if (known != null) return known;
    final words = t.split(' ');
    if (t.length <= 10 || words.length < 2) return [t];
    final mid = (words.length / 2).ceil();
    return [
      words.sublist(0, mid).join(' '),
      words.sublist(mid).join(' '),
    ];
  }

  void _strokeArc(
    Canvas canvas,
    double cx,
    double cy,
    double r,
    double a0,
    double a1, {
    required Color color,
    required double width,
    double blur = 0,
    bool fullCircle = false,
  }) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = color;
    if (blur > 0) {
      paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    }
    if (fullCircle) {
      canvas.drawCircle(Offset(cx, cy), r, paint);
      return;
    }
    // Our angles: 0 = top, clockwise. Flutter: 0 = east, clockwise.
    final start = -math.pi / 2 + a0;
    final sweep = a1 - a0;
    if (sweep <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r),
      start,
      sweep,
      false,
      paint,
    );
  }

  /// Constant-width (parallel) gap wedge: offset each edge by [half] px.
  static Path _parallelWedge(
    double cx,
    double cy,
    double r0,
    double r1,
    double a0,
    double a1,
    double half,
  ) {
    Offset p(double r, double a) => Offset(
          cx + r * math.sin(a),
          cy - r * math.cos(a),
        );
    final o0 = math.asin((half / r0).clamp(0.0, 0.99));
    final o1 = math.asin((half / r1).clamp(0.0, 0.99));
    final c0 = a0 + o1;
    final c1 = a1 - o1;
    final b0 = a0 + o0;
    final b1 = a1 - o0;
    return Path()
      ..moveTo(p(r1, c0).dx, p(r1, c0).dy)
      ..arcToPoint(
        p(r1, c1),
        radius: Radius.circular(r1),
        clockwise: true,
      )
      ..lineTo(p(r0, b1).dx, p(r0, b1).dy)
      ..arcToPoint(
        p(r0, b0),
        radius: Radius.circular(r0),
        clockwise: false,
      )
      ..close();
  }

  @override
  bool shouldRepaint(covariant _HudVerbWheelPainter old) {
    return old.center != center ||
        old.scale != scale ||
        old.hotIndex != hotIndex ||
        old.finger != finger ||
        old.fingerOnBar != fingerOnBar ||
        old.fingerOnPencil != fingerOnPencil ||
        old.activeCategory != activeCategory ||
        old.arcDrawT != arcDrawT ||
        old.showReleasePin != showReleasePin ||
        old.labels != labels ||
        old.categoryNames != categoryNames ||
        old.surname != surname ||
        old.jersey != jersey;
  }
}

/// Editor for verb-wheel categories (rename / reorder / verbs / situation).
class _WheelCategoriesEditorSheet extends StatefulWidget {
  const _WheelCategoriesEditorSheet({
    required this.categories,
    required this.verbs,
    required this.sport,
  });

  final List<WheelCategory> categories;
  final List<RemoteVerbInfo> verbs;
  final String sport;

  @override
  State<_WheelCategoriesEditorSheet> createState() =>
      _WheelCategoriesEditorSheetState();
}

class _WheelCategoriesEditorSheetState
    extends State<_WheelCategoriesEditorSheet> {
  late List<WheelCategory> _cats;
  late final List<TextEditingController> _nameCtrls;

  @override
  void initState() {
    super.initState();
    _cats = [
      for (final c in widget.categories)
        c.copyWith(verbKeys: List<String>.from(c.verbKeys)),
    ];
    _nameCtrls = [
      for (final c in _cats) TextEditingController(text: c.name),
    ];
  }

  @override
  void dispose() {
    for (final c in _nameCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_cats);

  Future<void> _confirmDelete(int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileDesign.panel,
        title: const Text('Delete category?'),
        content: Text('Remove "${_cats[index].name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() {
        _cats.removeAt(index);
        _nameCtrls.removeAt(index).dispose();
      });
    }
  }

  Future<void> _editVerbs(int index) async {
    final cat = _cats[index];
    final selected = cat.verbKeys.toSet();
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: MobileDesign.panel,
      builder: (ctx) => _WheelCategoryVerbPicker(
        verbs: widget.verbs,
        selectedKeys: selected,
        title: cat.name,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _cats[index] = cat.copyWith(verbKeys: result);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 12, 14, 10 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Wheel categories',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: MobileDesign.text,
                  ),
                ),
              ),
              TextButton(
                onPressed: _save,
                child: const Text(
                  'Done',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.accentBright,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.55,
            ),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              itemCount: _cats.length,
              onReorder: (from, to) {
                setState(() {
                  var t = to;
                  if (from < t) t -= 1;
                  final item = _cats.removeAt(from);
                  _cats.insert(t, item);
                  final ctrl = _nameCtrls.removeAt(from);
                  _nameCtrls.insert(t, ctrl);
                });
              },
              itemBuilder: (context, i) {
                final cat = _cats[i];
                return ListTile(
                  key: ValueKey(cat.id),
                  dense: true,
                  title: TextField(
                    controller: _nameCtrls[i],
                    maxLength: 10,
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: MobileDesign.text,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      counterText: '',
                    ),
                    onChanged: (v) {
                      _cats[i] = _cats[i].copyWith(name: v.trim());
                    },
                  ),
                  subtitle: Text(
                    '${cat.verbKeys.length}/8 · ${_situationLabel(cat.situation)}',
                    style: const TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 12,
                      color: MobileDesign.textMuted,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PopupMenuButton<WheelCategorySituation>(
                        tooltip: 'Auto pick for',
                        onSelected: (s) {
                          setState(() {
                            // Only one category per situation.
                            _cats = [
                              for (var j = 0; j < _cats.length; j++)
                                _cats[j].copyWith(
                                  situation: j == i
                                      ? s
                                      : (_cats[j].situation == s
                                          ? WheelCategorySituation.inGame
                                          : _cats[j].situation),
                                ),
                            ];
                          });
                        },
                        itemBuilder: (_) => [
                          for (final s in WheelCategorySituation.values)
                            PopupMenuItem(
                              value: s,
                              child: Text(_situationLabel(s)),
                            ),
                        ],
                        child: const Icon(
                          PhosphorIconsRegular.lightning,
                          size: 16,
                          color: Color(0xFF7FB4CF),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edit verbs',
                        onPressed: () => unawaited(_editVerbs(i)),
                        icon: const Icon(
                          PhosphorIconsRegular.listBullets,
                          size: 16,
                          color: MobileDesign.textSecondary,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        onPressed: _cats.length <= 1
                            ? null
                            : () => unawaited(_confirmDelete(i)),
                        icon: const Icon(
                          PhosphorIconsRegular.trash,
                          size: 16,
                          color: MobileDesign.textMuted,
                        ),
                      ),
                      const Icon(
                        PhosphorIconsRegular.dotsSixVertical,
                        size: 16,
                        color: MobileDesign.textMuted,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (_cats.length < 6)
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _cats.add(
                    WheelCategory(
                      id: 'c${DateTime.now().microsecondsSinceEpoch}',
                      name: 'New',
                      verbKeys: const [],
                      situation: WheelCategorySituation.inGame,
                    ),
                  );
                  _nameCtrls.add(TextEditingController(text: 'New'));
                });
              },
              icon: const Icon(PhosphorIconsBold.plus, size: 14),
              label: const Text('Add category'),
            ),
        ],
      ),
    );
  }

  static String _situationLabel(WheelCategorySituation s) {
    return switch (s) {
      WheelCategorySituation.pre => 'Pre period',
      WheelCategorySituation.post => 'Post period',
      WheelCategorySituation.inGame => 'In-game',
      WheelCategorySituation.goalie => 'Goalie',
    };
  }
}

class _WheelCategoryVerbPicker extends StatefulWidget {
  const _WheelCategoryVerbPicker({
    required this.verbs,
    required this.selectedKeys,
    required this.title,
  });

  final List<RemoteVerbInfo> verbs;
  final Set<String> selectedKeys;
  final String title;

  @override
  State<_WheelCategoryVerbPicker> createState() =>
      _WheelCategoryVerbPickerState();
}

class _WheelCategoryVerbPickerState extends State<_WheelCategoryVerbPicker> {
  late final Set<String> _selected;
  late final List<String> _order;
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = {...widget.selectedKeys};
    _order = [
      for (final k in widget.selectedKeys)
        if (_selected.contains(k)) k,
    ];
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(String key) {
    setState(() {
      if (_selected.remove(key)) {
        _order.remove(key);
      } else if (_selected.length < 8) {
        _selected.add(key);
        _order.add(key);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final filtered = [
      for (final v in widget.verbs)
        if (_query.isEmpty ||
            v.label.toLowerCase().contains(_query.toLowerCase()))
          v,
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 12, 14, 10 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Verbs · ${widget.title}',
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: MobileDesign.text,
                  ),
                ),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.pop(context, List<String>.from(_order)),
                child: Text(
                  'Done (${_selected.length}/8)',
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontWeight: FontWeight.w600,
                    color: MobileDesign.accentBright,
                  ),
                ),
              ),
            ],
          ),
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v.trim()),
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 14,
              color: MobileDesign.text,
            ),
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(PhosphorIconsRegular.magnifyingGlass, size: 16),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.5,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: filtered.length,
              itemBuilder: (context, i) {
                final v = filtered[i];
                final on = _selected.contains(v.key);
                final locked = !on && _selected.length >= 8;
                return ListTile(
                  dense: true,
                  enabled: on || !locked,
                  onTap: locked ? null : () => _toggle(v.key),
                  leading: Icon(
                    on
                        ? PhosphorIconsFill.checkCircle
                        : PhosphorIconsRegular.circle,
                    size: 18,
                    color:
                        on ? const Color(0xFF7FB4CF) : MobileDesign.textMuted,
                  ),
                  title: Text(
                    v.label,
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 14.5,
                      color:
                          locked ? MobileDesign.textMuted : MobileDesign.text,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Public face of the remote's lettered verb list, so the phone caption
/// workspace can use the same A–Z margin layout.
class RemoteVerbIndexList extends StatelessWidget {
  const RemoteVerbIndexList({
    super.key,
    required this.verbs,
    required this.selectedKey,
    required this.pinnedKey,
    required this.onTap,
    required this.onLongPress,
    this.columns = 3,
    this.wrapLongLabels = false,
  });

  final bool wrapLongLabels;
  final List<RemoteVerbInfo> verbs;
  final String? selectedKey;
  final String? pinnedKey;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onLongPress;
  final int columns;

  @override
  Widget build(BuildContext context) {
    return _VerbIndexList(
      columns: columns,
      wrapLongLabels: wrapLongLabels,
      verbs: verbs,
      selectedKey: selectedKey,
      pinnedKey: pinnedKey,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
    );
  }
}

/// Hover lift and press spring for an in-app roster tile, as in the Info
/// layout's roster: rises a touch on hover, dips to 94% while pressed and
/// springs back on release. [builder] gets the hover state for its fill.
class _LiftTile extends StatefulWidget {
  const _LiftTile({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_LiftTile> createState() => _LiftTileState();
}

class _LiftTileState extends State<_LiftTile> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => setState(() => _pressed = true),
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1,
          duration: Duration(milliseconds: _pressed ? 70 : 320),
          curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
          child: AnimatedSlide(
            offset: Offset(0, _hovered && !_pressed ? -0.02 : 0),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            child: widget.builder(_hovered),
          ),
        ),
      ),
    );
  }
}
