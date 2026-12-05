import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/bluetooth_remote/bluetooth_remote_client.dart';
import '../../../services/bluetooth_remote/local_remote_facade.dart';
import '../../../services/bluetooth_remote/remote_protocol.dart';
import '../../../services/preferences_service.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/flo_loading_rocket.dart';
import '../data/caption_history.dart';
import '../data/caption_v2_controller.dart';
import '../widgets/aa_text_size_control.dart';
import '../widgets/freeform_pill.dart';
import 'mobile_design.dart';
import 'mobile_phone_frame.dart';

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
        final anchor = globalPosition ??
            Offset(size.width / 2, size.height / 2);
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
  static const _panelBg = FfTokens.nocturneDeep;
  /// rgba(255,255,255,.07)
  static const _hairline = Color(0x12FFFFFF);
  /// White at 3% over a grey card (header / period / tabs).
  static const _barWash = Color(0x08FFFFFF);
  /// Player / verb / ALSO chips — one step lighter than the card.
  static const _rosterChip = Color(0xFF242B32);
  static const _selectedLabel = Color(0xFFCFE7F3);
  static const _selectedName = Color(0xFF9FC7DB);
  static const _verbTabPin = Color(0xFF7FB4CF);
  static const double _captionBoxMinH = 110;
  static const double _captionBoxMaxH = 320;
  static const double _captionBoxDefaultH = 168;

  late final dynamic _client;
  LocalRemoteFacade? _localFacade;
  final _pinCtrl = TextEditingController();
  final _captionCtrl = TextEditingController();
  final _captionFocus = FocusNode();
  final _pageFocus = FocusNode(debugLabel: 'remoteMainPages');
  final _customVerbCtrl = TextEditingController();
  final _customVerbFocus = FocusNode(debugLabel: 'remoteCustomVerb');
  /// 0 = Home roster, 1 = Verbs, 2 = Away roster.
  final PageController _mainPageController = PageController();
  Timer? _statusTicker;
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
  int _mainPage = 0;
  _FootballUnit _homeUnit = _FootballUnit.off;
  _FootballUnit _awayUnit = _FootballUnit.off;
  bool _remoteOpenNotified = false;
  bool _customEditorOpen = false;
  double _captionFontSize = PreferencesService.captionTextSizeDefault;
  double _captionBoxHeight = _captionBoxDefaultH;
  PreferencesService? _prefs;

  bool get _isLocal => widget.localController != null;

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
    _statusTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _captionFocus.hasFocus || _customVerbFocus.hasFocus) {
        return;
      }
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
  }

  Future<void> _bootstrap() async {
    final prefs = await PreferencesService.getInstance();
    final captionSize = await prefs.getCaptionTextSize();
    final captionH = await prefs.getBluetoothRemoteCaptionHeight();
    if (_isLocal) {
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _pairingLoaded = true;
        _showPinEntry = false;
        _rememberedHostName = 'This Mac';
        _captionFontSize = captionSize;
        _captionBoxHeight = captionH;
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statusTicker?.cancel();
    _client.removeListener(_onClient);
    _localFacade?.dispose();
    // Hub may resume presence watch after pop; leave the live pair alone.
    _pinCtrl.dispose();
    _mainPageController.dispose();
    _captionSendTimer?.cancel();
    _customVerbSendTimer?.cancel();
    _captionFocus.removeListener(_onCaptionFocusChanged);
    _captionFocus.dispose();
    _customVerbFocus.removeListener(_onCustomVerbFocusChanged);
    _customVerbFocus.dispose();
    _pageFocus.dispose();
    _captionCtrl.dispose();
    _customVerbCtrl.dispose();
    super.dispose();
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
    if (_captionFocus.hasFocus || _customVerbFocus.hasFocus) return;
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
      ScaffoldMessenger.of(context).showSnackBar(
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
    await HapticFeedback.selectionClick();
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
        ring: _isStateStale()
            ? const Color(0x26E8C547)
            : const Color(0x267FD6A0),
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
    final s = _client.session;
    final linked = _isLocal || (_client.connected && _client.authed);
    // Keep buttons hidden until desktop reports sessionReady (rosters/verbs
    // alone are not enough — they arrive mid-load while the Mac rocket runs).
    final waitingSession = !_isLocal &&
        linked &&
        (_isSessionLoading(s) || !_isSessionReady(s));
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
    return Container(
      color: MobileDesign.panel,
      height: 48,
      padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              PhosphorIconsRegular.caretLeft,
              size: 18,
              color: MobileDesign.textSecondary,
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Remote',
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: MobileDesign.text,
                  ),
                ),
                const SizedBox(height: 1),
                Row(
                  children: [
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
                          fontSize: 11,
                          color: MobileDesign.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Container(
            height: 30,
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
                width: 34,
                height: 34,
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
      onKeyEvent: _onPageKeyEvent,
      child: Listener(
        onPointerSignal: _onMainPointerSignal,
        child: ColoredBox(
          color: _panelBg,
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
                      // Tight gap — custom field sits just above the dock.
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
              if (!compactForKeyboard) _actionDock(s, bottomInset: bottomInset),
            ],
          ),
        ),
      ),
    );
  }

  /// Grey roster card: tab bar on top, PageView body, ALSO inside each roster page.
  Widget _rosterCard(RemoteSessionState s) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // Near-black — close to the panel bg so chips (#242B32) pop harder.
        color: const Color(0xFF0C0F12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _mainSwitch(s),
          _pinnedStrip(s),
          _quickVerbsRow(s),
          Expanded(
            child: PageView(
              controller: _mainPageController,
              onPageChanged: (page) {
                setState(() => _mainPage = page);
              },
              children: [
                _rosterScreen(s, isHome: true),
                _verbsScreen(s),
                _rosterScreen(s, isHome: false),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _quickVerbCount = 12;
  static const _quickStarInk = Color(0xFF7FB4CF);

  /// Quick verbs under the pin strip — curated keys first, then fill so the
  /// row stays useful on phone even if `quickVerbs` hasn't synced yet.
  List<RemoteVerbInfo> _quickVerbs(RemoteSessionState s) {
    final byKey = {for (final v in s.verbs) v.key: v};
    final out = <RemoteVerbInfo>[];
    final seen = <String>{};
    void add(RemoteVerbInfo? v) {
      if (v == null || !seen.add(v.key) || out.length >= _quickVerbCount) {
        return;
      }
      out.add(v);
    }

    for (final key in s.quickVerbs) {
      add(byKey[key]);
    }
    // Phone BLE can briefly miss curated keys after connect; keep the strip
    // populated from history / favorites / A–Z so it never looks empty.
    if (out.isEmpty) {
      for (final key in s.verbHistory) {
        add(byKey[key]);
      }
      for (final v in s.verbs) {
        if (v.favorite) add(v);
      }
      final alpha = List<RemoteVerbInfo>.from(s.verbs)
        ..sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        );
      for (final v in alpha) {
        add(v);
      }
    }
    out.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return out;
  }

  Future<void> _openQuickVerbPicker() async {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    final verbs = List<RemoteVerbInfo>.from(_client.session.verbs)
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: MobileDesign.panel,
      barrierColor: const Color(0x99000000),
      builder: (sheetContext) {
        return _QuickVerbPickerSheet(
          verbs: verbs,
          isQuick: (key) => _client.session.quickVerbs.contains(key),
          canAddMore: () =>
              _client.session.quickVerbs.length < _quickVerbCount,
          onToggle: (key) => _tapAsync(() => _client.toggleQuickVerb(key)),
          onDone: () => Navigator.of(sheetContext).pop(),
        );
      },
    );
    if (mounted) setState(() {});
  }

  Widget _quickVerbsRow(RemoteSessionState s) {
    final quick = _quickVerbs(s);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: const BoxDecoration(
        color: Color(0x0F5A8EAB), // rgba(90,142,171,.06)
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      // ~2 wrap lines (~56 px content) at remote width — GestureDetector
      // chips avoid Material min-tap bloat that was shoving verbs onto 3–4 lines.
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Equal side insets keep verbs centered between corner star and edit.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Wrap(
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 0,
              runSpacing: 0,
              children: [
                for (var i = 0; i < quick.length; i++) ...[
                  _QuickVerbStripWord(
                    label: quick[i].label,
                    selected: s.selectedVerb == quick[i].key,
                    pinned: s.pinnedVerb == quick[i].key,
                    showDot: i < quick.length - 1,
                    onTap: () => unawaited(
                      _tapAsync(() => _selectVerbFromRemote(quick[i].key)),
                    ),
                    onLongPress: () => unawaited(
                      _tapAsync(() => _client.toggleVerbPin(quick[i].key)),
                    ),
                    onSecondaryTap: () => unawaited(
                      _tapAsync(() => _client.toggleQuickVerb(quick[i].key)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Positioned(
            top: 0,
            left: 0,
            child: SizedBox(
              width: 22,
              height: 22,
              child: Icon(
                PhosphorIconsFill.star,
                size: 13,
                color: _quickStarInk,
                shadows: [
                  Shadow(
                    color: Color(0x807FB4CF),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: _QuickVerbEditChip(
              onTap: () => unawaited(_openQuickVerbPicker()),
            ),
          ),
        ],
      ),
    );
  }

  /// Tools + Save/FTP pinned under the cards.
  Widget _actionDock(RemoteSessionState s, {required double bottomInset}) {
    final saveError = (_client.lastError as String?)?.trim();
    return Container(
      decoration: const BoxDecoration(
        color: _panelBg,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      padding: EdgeInsets.fromLTRB(4, 4, 4, 6 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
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

  Widget _rosterScreen(RemoteSessionState s, {required bool isHome}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final teamPlayers = isHome ? s.home : s.away;
          final unit = isHome ? _homeUnit : _awayUnit;
          final filtered = _filterPlayersForUnit(teamPlayers, unit);
          final rosterPlayers = filtered.isEmpty ? teamPlayers : filtered;
          final count = math.max(1, rosterPlayers.length);
          final showRail = _isFootball(s) && _teamHasUnits(teamPlayers);
          const railReserve = 42.0;
          const alsoGap = 6.0;
          const alsoRowH = 30.0;
          const alsoBottomPad = 10.0;
          final gridWidth = (constraints.maxWidth -
                  (showRail ? railReserve : 0.0))
              .clamp(0.0, double.infinity);
          final gridHeight = (constraints.maxHeight -
                  alsoGap -
                  alsoRowH -
                  alsoBottomPad)
              .clamp(0.0, double.infinity);

          // Pick columns closest to square, then stretch tile height so the
          // filled rows always consume the full roster area (no empty gap).
          // Each row also carries a jersey-range index label.
          var bestCols = _rosterCols;
          var bestScore = double.infinity;
          for (var cols = 4; cols <= 8; cols++) {
            final rows = ((count + cols - 1) ~/ cols).clamp(1, 99);
            if (gridWidth <= 0 || gridHeight <= 0) break;
            final tileW =
                (gridWidth - (cols - 1) * _playerGap) / cols;
            final tileH = (gridHeight -
                    rows * _rangeLabelH -
                    (rows - 1) * _playerGap) /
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
          final rows =
              ((count + bestCols - 1) ~/ bestCols).clamp(1, 99);
          // Scroll only when min-size tiles can't fit; otherwise fill height.
          final minContentH = rows * (_rosterTileHMin + _rangeLabelH) +
              (rows - 1) * _playerGap;
          final needsScroll = minContentH > gridHeight + 0.5;
          final tileHeight = needsScroll
              ? _rosterTileHMin
              : math.max(
                  _rosterTileHMin,
                  (gridHeight -
                          rows * _rangeLabelH -
                          (rows - 1) * _playerGap) /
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
      color: const Color(0xFF0F1316),
      child: Padding(
        // Keep sides/top; pull CUSTOM snug to the card bottom above the dock.
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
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
    final from = _mainPage;
    setState(() => _mainPage = page);
    if (!_mainPageController.hasClients) return;
    // Home ↔ Away would animate through Verbs; jump so the tab doesn't
    // visually cross the middle page.
    if ((from - page).abs() > 1) {
      _mainPageController.jumpToPage(page);
      return;
    }
    unawaited(
      _mainPageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  bool get _canCycleMainPages =>
      !_customEditorOpen &&
      !_captionFocus.hasFocus &&
      !_customVerbFocus.hasFocus;

  void _cycleMainPage(int delta) {
    if (!_canCycleMainPages) return;
    final next = (_mainPage + delta) % 3;
    final page = next < 0 ? next + 3 : next;
    if (page == _mainPage) return;
    _tap(() => _goToMainPage(page));
  }

  KeyEventResult _onPageKeyEvent(FocusNode node, KeyEvent event) {
    if (!_canCycleMainPages) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    _cycleMainPage(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
    return KeyEventResult.handled;
  }

  void _onMainPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_canCycleMainPages) {
      _wheelPageAccum = 0;
      return;
    }
    final dy = event.scrollDelta.dy;
    final dx = event.scrollDelta.dx;
    final delta = dx.abs() > dy.abs() ? dx : dy;
    if (delta.abs() < 1) return;

    // Accumulate so a light flick doesn't jump Home ↔ Verbs ↔ Away.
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
    // Scroll down / right → next page (Home → Verbs → Away).
    _cycleMainPage(direction);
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
    final verbSelected = (s.selectedVerb ?? '').trim().isNotEmpty ||
        _customVerbActive(s);
    final editRosters =
        _isLocal ? widget.onEditRosters : null;
    final editVerbs = _isLocal ? widget.onEditVerbs : null;
    final homeAbbr = s.homeAbbr.trim().isEmpty
        ? 'HOME'
        : s.homeAbbr.trim().toUpperCase();
    final awayAbbr = s.awayAbbr.trim().isEmpty
        ? 'AWAY'
        : s.awayAbbr.trim().toUpperCase();

    // Tab bar matches the period footer: height 32, wash, hairline, no track.
    // Pinned verb sits in the Actions title; player pins stay in [_pinnedStrip].
    final pinnedVerbLabel = _pinnedVerbLabelOf(s);
    return Container(
      height: 32,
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
              onTap: () => _tap(() => _goToMainPage(0)),
              onEdit: editRosters,
              editTooltip: 'Edit roster',
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: _mainSwitchHalf(
              title: pinnedVerbLabel ?? '',
              titleIcon: PhosphorIconsRegular.lightning,
              selected: _mainPage == 1,
              badgeCount: 0,
              showPin: pinnedVerbLabel != null,
              showVerbDot: _mainPage != 1 &&
                  verbSelected &&
                  pinnedVerbLabel == null,
              onTap: () => _tap(() => _goToMainPage(1)),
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
              onTap: () => _tap(() => _goToMainPage(2)),
              onEdit: editRosters,
              editTooltip: 'Edit roster',
            ),
          ),
        ],
      ),
    );
  }

  /// Pin row under TOR · Actions · FLA — player pins only (verb lives in the tab).
  Widget _pinnedStrip(RemoteSessionState s) {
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
    final hasPins = homePlayer != null ||
        (playerIsHome && pinnedCode.isNotEmpty) ||
        awayPlayer != null ||
        (playerIsAway && pinnedCode.isNotEmpty);

    Widget cell({required Widget? chip}) {
      return Expanded(
        child: chip == null
            ? const SizedBox.shrink()
            : Align(
                alignment: Alignment.center,
                child: SizedBox(
                  width: double.infinity,
                  child: chip,
                ),
              ),
      );
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: !hasPins
          ? const SizedBox(width: double.infinity, height: 0)
          : Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: const BoxDecoration(
                color: Color(0x0D5A8EAB), // rgba(90,142,171,.05)
                border: Border(bottom: BorderSide(color: _hairline)),
              ),
              child: Row(
                children: [
                  cell(
                    chip: homePlayer != null
                        ? _PinnedUnderTabChip(
                            jersey: homePlayer.jersey.trim(),
                            label: _playerSurname(homePlayer.name),
                            onTap: () => _tap(() => _goToMainPage(0)),
                            onUnpin: () => unawaited(_tapAsync(() {
                              final code = homePlayer.code;
                              if (code.isEmpty) return Future<void>.value();
                              return _client.togglePlayerPin(code);
                            })),
                          )
                        : null,
                  ),
                  const SizedBox(width: 2),
                  // Middle cell empty — pinned verb shows in the Actions tab title.
                  cell(chip: null),
                  const SizedBox(width: 2),
                  cell(
                    chip: awayPlayer != null
                        ? _PinnedUnderTabChip(
                            jersey: awayPlayer.jersey.trim(),
                            label: _playerSurname(awayPlayer.name),
                            onTap: () => _tap(() => _goToMainPage(2)),
                            onUnpin: () => unawaited(_tapAsync(() {
                              final code = awayPlayer.code;
                              if (code.isEmpty) return Future<void>.value();
                              return _client.togglePlayerPin(code);
                            })),
                          )
                        : null,
                  ),
                ],
              ),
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
  }) {
    final ink = selected ? const Color(0xFFE8EEF4) : const Color(0xFF959AA0);
    return Material(
      color: selected ? MobileDesign.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? Border.all(color: MobileDesign.accentEdge)
                : null,
          ),
          child: Stack(
            children: [
              // Label stays centred; pencil is absolutely positioned.
              Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: onEdit != null ? 30 : 6,
                  ),
                  child: Row(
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
                          size: 15,
                          color: selected
                              ? MobileDesign.accentBright
                              : ink,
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
                              fontSize: showPin ? 11.5 : 12.5,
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
                    ],
                  ),
                ),
              ),
              if (onEdit != null)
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
    final teamPlayers = isHome ? s.home : s.away;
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
    final verbs = List<RemoteVerbInfo>.from(s.verbs)
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Quick verbs live in [_quickVerbsRow] under the pin strip — no
        // favorites star filter on desktop or phone remote.
        Expanded(
          child: _VerbIndexList(
            verbs: verbs,
            favesOnly: false,
            selectedKey: s.selectedVerb,
            pinnedKey: s.pinnedVerb,
            onTap: (key) => unawaited(
              _tapAsync(() => _selectVerbFromRemote(key)),
            ),
            onLongPress: (key) => unawaited(
              _tapAsync(() => _client.toggleVerbPin(key)),
            ),
            onSecondaryTap: (key) => unawaited(
              _tapAsync(() => _client.toggleQuickVerb(key)),
            ),
          ),
        ),
        const SizedBox(height: 4),
        _customVerbRow(s),
      ],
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
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.14 * 11,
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
      height: 34,
      decoration: BoxDecoration(
        color: active ? MobileDesign.accentSoft : const Color(0xFF181D22),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: pinned
              ? MobileDesign.accentEdge
              : (active
                  ? MobileDesign.accentBright
                  : const Color(0x12FFFFFF)),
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
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                height: 1.1,
                color: active
                    ? const Color(0xFFCFE7F3)
                    : const Color(0xFFDDE3E8),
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


  Widget _captionPreviewBox(RemoteSessionState s) {
    final focused = _captionFocus.hasFocus;
    final personality = _personalityLabel(s);
    final showPersonality = s.showPersonalityField;
    final focusBoost = focused ? 24.0 : 0.0;
    // Grip used to sit in a 14px row under the box; absorb it into the body
    // height so resizing still only moves the caption body (footer stays fixed).
    const absorbedGrip = 14.0;
    final bodyH = (_captionBoxHeight + focusBoost + absorbedGrip)
        .clamp(_captionBoxMinH + absorbedGrip, _captionBoxMaxH + 40 + absorbedGrip);
    const chip = Color(0xFF1E242A);
    const captionLabel = Color(0xFF959AA0);
    final borderColor = focused ? MobileDesign.accent : _hairline;
    final borderWidth = focused ? 1.5 : 1.0;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: MobileDesign.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 32,
            padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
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
                            fontSize: 10.5,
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
                  height: 22,
                ),
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: bodyH,
            width: double.infinity,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showPersonality) ...[
                        SizedBox(
                          height: 20,
                          child: Row(
                            children: [
                              const Text(
                                'PERSONALITY',
                                style: TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                  height: 1,
                                  color: Color(0xFF6A6E73),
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
                                    fontSize: 13,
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
                        const SizedBox(height: 6),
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
                            height: 1.42,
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
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 6,
                  child: Center(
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
                        child: const Tooltip(
                          message:
                              'Drag to resize caption. Double-click to reset.',
                          waitDuration: Duration(milliseconds: 400),
                          child: SizedBox(
                            width: 44,
                            height: 16,
                            child: Center(
                              child: SizedBox(
                                width: 36,
                                height: 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Color(0xFF353C43),
                                    borderRadius:
                                        BorderRadius.all(Radius.circular(2)),
                                  ),
                                ),
                              ),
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
          // Period footer — fixed; resize grip only changes bodyH above.
          _periodRow(s),
        ],
      ),
    );
  }

  Widget _toolsRow(RemoteSessionState s) {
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
                height: 36,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: onTap == null
                          ? MobileDesign.textSecondary.withValues(alpha: 0.45)
                          : const Color(0xFF959AA0),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 11.5,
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

    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: MobileDesign.panel,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: _hairline),
      ),
      child: Row(
        children: [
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
                height: 36,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      PhosphorIconsRegular.clockCounterClockwise,
                      size: 13,
                      color: historyEnabled
                          ? const Color(0xFF959AA0)
                          : MobileDesign.textSecondary.withValues(alpha: 0.45),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'History',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 11.5,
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
    final chips = <({String label, bool selected, Future<void> Function() onTap})>[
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
        selected: !s.preGame &&
            !s.postGame &&
            s.timingHalf == null &&
            s.inning > reg,
        onTap: () => _client.setInning(reg + 1),
      ),
      (
        label: 'Post',
        selected: s.postGame,
        onTap: () => _client.setPost(!s.postGame),
      ),
    ];

    // Footer strip of the caption card — matched to the 32px CAPTION header.
    return Container(
      height: 32,
      padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
      decoration: const BoxDecoration(
        color: _barWash,
        border: Border(top: BorderSide(color: _hairline)),
      ),
      child: Row(
        children: [
          Text(
            s.resolvedPeriodTitle.toUpperCase(),
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              height: 1,
              color: Color(0xFF6A6E73),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                for (final chip in chips)
                  Expanded(
                    child: _PeriodButton(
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

  static const _dockBtnH = 44.0;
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
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 14,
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
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 15,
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

  Widget _rangeLabelRow(String title, {required bool isFirst}) {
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
      height: _rangeLabelH,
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
    final numberColor = on ? _selectedLabel : MobileDesign.text;
    Color borderColor = Colors.transparent;
    if (on) {
      borderColor = MobileDesign.accentBright;
    } else if (pinned) {
      borderColor = MobileDesign.accentEdge;
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: on ? MobileDesign.accentSoft : _rosterChip,
          borderRadius: BorderRadius.circular(radius),
          child: InkWell(
            // Don't await BLE — optimistic toggle updates the tile immediately.
            // Tap again on a selected player deselects (host + client toggle).
            // Long-press / right-click (desktop Big Picture) pins.
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(_client.selectPlayer(p.code));
            },
            onLongPress: () {
              HapticFeedback.selectionClick();
              unawaited(_client.togglePlayerPin(p.code));
            },
            onSecondaryTap: () {
              HapticFeedback.selectionClick();
              unawaited(_client.togglePlayerPin(p.code));
            },
            borderRadius: BorderRadius.circular(radius),
            child: SizedBox.expand(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: borderColor),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _RemoteFitText(
                        short,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        minFontSize: 6.5,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: nameSize,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.45,
                          height: 1.05,
                          color: on
                              ? _selectedName
                              : const Color(0xFF959AA0),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        p.jersey,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: numberSize,
                          fontWeight: FontWeight.w800,
                          height: 1.08,
                          letterSpacing: -0.02 * numberSize,
                          fontFeatures: MobileDesign.tabular,
                          color: numberColor,
                          shadows: FfTokens.jerseyGlow(
                            color: numberColor,
                            selected: on,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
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
      color: selected
          ? MobileDesign.accentSoft
          : const Color(0xFF242B32),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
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
    );
  }
}

/// Compact quick-verb word + trailing · (no Material tap-target padding).
class _QuickVerbStripWord extends StatelessWidget {
  const _QuickVerbStripWord({
    required this.label,
    required this.selected,
    required this.pinned,
    required this.showDot,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
  });

  final String label;
  final bool selected;
  final bool pinned;
  final bool showDot;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSecondaryTap;

  static const _ink = Color(0xFFDDE3E8);
  static const _selectedInk = Color(0xFFCFE7F3);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              onLongPress: onLongPress,
              onSecondaryTap: onSecondaryTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? MobileDesign.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: selected
                      ? Border.all(color: MobileDesign.accentBright)
                      : (pinned
                          ? Border.all(color: MobileDesign.accentEdge)
                          : null),
                ),
                child: Text(
                  label,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 18 / 13,
                    color: selected ? _selectedInk : _ink,
                  ),
                ),
              ),
            ),
            if (pinned)
              const Positioned(
                top: -4,
                right: -4,
                child: _RemotePinBadge(
                  size: 12,
                  ringColor: Color(0xFF0F1316),
                ),
              ),
          ],
        ),
        if (showDot)
          const Padding(
            padding: EdgeInsets.only(left: 1, right: 1),
            child: Text(
              '·',
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF3E464D),
                height: 1,
              ),
            ),
          ),
      ],
    );
  }
}

/// Edit control in the top-right of the quick-verb strip.
class _QuickVerbEditChip extends StatelessWidget {
  const _QuickVerbEditChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: const SizedBox(
          width: 22,
          height: 22,
          child: Icon(
            PhosphorIconsBold.pencilSimple,
            size: 13,
            color: MobileDesign.accentBright,
          ),
        ),
      ),
    );
  }
}

/// Picker to add/remove curated quick verbs (uses [toggleQuickVerb]).
class _QuickVerbPickerSheet extends StatefulWidget {
  const _QuickVerbPickerSheet({
    required this.verbs,
    required this.isQuick,
    required this.canAddMore,
    required this.onToggle,
    required this.onDone,
  });

  final List<RemoteVerbInfo> verbs;
  final bool Function(String key) isQuick;
  final bool Function() canAddMore;
  final Future<void> Function(String key) onToggle;
  final VoidCallback onDone;

  @override
  State<_QuickVerbPickerSheet> createState() => _QuickVerbPickerSheetState();
}

class _QuickVerbPickerSheetState extends State<_QuickVerbPickerSheet> {
  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 12, 14, 10 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  PhosphorIconsFill.star,
                  size: 16,
                  color: Color(0xFF7FB4CF),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Quick verbs',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: MobileDesign.text,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onDone,
                  child: Text(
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
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55,
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.verbs.length,
                itemBuilder: (context, i) {
                  final v = widget.verbs[i];
                  final on = widget.isQuick(v.key);
                  final lockedOut = !on && !widget.canAddMore();
                  return ListTile(
                    dense: true,
                    enabled: on || !lockedOut,
                    onTap: lockedOut
                        ? null
                        : () async {
                            await widget.onToggle(v.key);
                            if (mounted) setState(() {});
                          },
                    leading: Icon(
                      on
                          ? PhosphorIconsFill.star
                          : PhosphorIconsRegular.star,
                      size: 18,
                      color: on
                          ? const Color(0xFF7FB4CF)
                          : MobileDesign.textMuted,
                    ),
                    title: Text(
                      v.label,
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: lockedOut
                            ? MobileDesign.textMuted
                            : MobileDesign.text,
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

/// Pin chip under a TOR / VERBS / FLA tab (design/desktop/Big Picture pinned under tabs).
class _PinnedUnderTabChip extends StatelessWidget {
  const _PinnedUnderTabChip({
    required this.label,
    required this.onTap,
    required this.onUnpin,
    this.jersey = '',
  });

  final String jersey;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onUnpin;

  static const _pinInk = Color(0xFF7FB4CF);
  static const _label = Color(0xFFCFE7F3);

  @override
  Widget build(BuildContext context) {
    final isPlayer = jersey.isNotEmpty;
    // Players: accentSoft. Verbs: deeper teal so the middle chip reads apart.
    final fill = isPlayer ? MobileDesign.accentSoft : const Color(0xFF2A4554);
    final ring = isPlayer ? MobileDesign.accentEdge : const Color(0xFF4A7A96);
    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 24,
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(8, 0, 5, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: ring),
          ),
          child: isPlayer ? _playerRow() : _verbRow(),
        ),
      ),
    );
  }

  /// Player: pin · number · surname · × (content packs left of the ×).
  Widget _playerRow() {
    return Row(
      children: [
        const Icon(
          PhosphorIconsFill.pushPin,
          size: 12,
          color: _pinInk,
        ),
        const SizedBox(width: 5),
        Text(
          jersey,
          style: const TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            height: 1,
            color: _pinInk,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              height: 1,
              color: _label,
            ),
          ),
        ),
        const SizedBox(width: 2),
        _unpinButton(),
      ],
    );
  }

  /// Verb: label dead-centred in the chip; pin left, × right.
  Widget _verbRow() {
    return Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              height: 1,
              color: _label,
            ),
          ),
        ),
        const Align(
          alignment: Alignment.centerLeft,
          child: Icon(
            PhosphorIconsFill.pushPin,
            size: 12,
            color: _pinInk,
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: _unpinButton(),
        ),
      ],
    );
  }

  Widget _unpinButton() {
    return InkWell(
      onTap: onUnpin,
      borderRadius: BorderRadius.circular(4),
      child: const SizedBox(
        width: 18,
        height: 18,
        child: Center(
          child: Icon(
            PhosphorIconsBold.x,
            size: 10,
            color: _pinInk,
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

/// Verb word chip — shared by letter rows, Recent, and Custom.
class _VerbWordChip extends StatefulWidget {
  const _VerbWordChip({
    required this.label,
    required this.selected,
    required this.pinned,
    required this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onToggleFavorite,
    this.historyStyle = false,
    this.dense = false,
  });

  final String label;
  final bool selected;
  final bool pinned;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onToggleFavorite;
  final bool historyStyle;
  final bool dense;

  @override
  State<_VerbWordChip> createState() => _VerbWordChipState();
}

class _VerbWordChipState extends State<_VerbWordChip> {
  static const _verbInk = Color(0xFFDDE3E8);
  static const _selectedLabel = Color(0xFFCFE7F3);
  static const _listBg = Color(0xFF0F1316);

  /// Cmd/Ctrl is often released before [onTap]; capture it on pointer-down.
  bool _cmdPin = false;

  void _onTapDown(TapDownDetails _) {
    final kb = HardwareKeyboard.instance;
    _cmdPin = widget.onLongPress != null &&
        (kb.isMetaPressed || kb.isControlPressed);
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
    final ink = widget.selected ? _selectedLabel : _verbInk;
    final radius =
        BorderRadius.circular(widget.historyStyle || widget.dense ? 6 : 7);
    final pad = widget.historyStyle
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
        : (widget.dense
            ? const EdgeInsets.symmetric(horizontal: 7, vertical: 2)
            : const EdgeInsets.symmetric(horizontal: 7, vertical: 4));
    // Recent uses the same type size as the verb list words.
    final fontSize = widget.dense ? 12.5 : 14.5;
    final lineHeight = widget.dense ? 1.15 : 20 / 14.5;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color:
              widget.selected ? MobileDesign.accentSoft : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTapDown: _onTapDown,
            onTapCancel: () => _cmdPin = false,
            onTap: _onTap,
            onLongPress: widget.onLongPress,
            onDoubleTap: widget.onToggleFavorite,
            // Desktop: right-click adds/removes quick-use. Phone: long-press pins.
            // Favorites stay on double-click / double-tap.
            onSecondaryTap: widget.onSecondaryTap ??
                widget.onToggleFavorite ??
                widget.onLongPress,
            borderRadius: radius,
            hoverColor: Colors.white.withValues(alpha: 0.05),
            highlightColor: Colors.white.withValues(alpha: 0.05),
            splashColor: Colors.white.withValues(alpha: 0.05),
            child: Container(
              padding: pad,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: widget.selected
                    ? Border.all(color: MobileDesign.accentBright)
                    : (widget.pinned
                        ? Border.all(color: MobileDesign.accentEdge)
                        : null),
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w500,
                  height: lineHeight,
                  color: ink,
                ),
              ),
            ),
          ),
        ),
        if (widget.pinned)
          Positioned(
            top: widget.dense ? -4 : -5,
            right: widget.dense ? -4 : -5,
            child: _RemotePinBadge(
              size: widget.dense ? 13 : 15,
              ringColor: _listBg,
            ),
          ),
      ],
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

/// Mac-style Verb Index: letter column + wrapping word chips per letter.
class _VerbIndexList extends StatelessWidget {
  const _VerbIndexList({
    required this.verbs,
    required this.favesOnly,
    required this.selectedKey,
    required this.pinnedKey,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    this.onToggleFavorite,
  });

  final List<RemoteVerbInfo> verbs;
  final bool favesOnly;
  final String? selectedKey;
  final String? pinnedKey;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onLongPress;
  final ValueChanged<String> onSecondaryTap;
  final ValueChanged<String>? onToggleFavorite;

  static const _letterColW = 34.0;
  static const _letterInk = Color(0xFFF2F6FA);
  static const _rowBg = Color(0xFF181D22);
  static const _chipCharW = 7.4; // ~14.5 Inter medium
  static const _chipPadX = 18.0;
  /// Dot + side pads + wrap gap between word units.
  static const _dotW = 16.0;
  static const _lineHComfort = 30.0;
  static const _lineHDense = 24.0;

  List<(String, List<RemoteVerbInfo>)> get _groups {
    final out = <(String, List<RemoteVerbInfo>)>[];
    String? current;
    var bucket = <RemoteVerbInfo>[];
    for (final v in verbs) {
      final label = v.label.trim();
      final letter = label.isEmpty ? '#' : label[0].toUpperCase();
      if (current != letter) {
        if (current != null && bucket.isNotEmpty) {
          out.add((current, bucket));
        }
        current = letter;
        bucket = <RemoteVerbInfo>[];
      }
      bucket.add(v);
    }
    if (current != null && bucket.isNotEmpty) {
      out.add((current, bucket));
    }
    return out;
  }

  /// Approx wrap-line count so multi-word letters (P, S) get more flex.
  int _estimateLines(List<RemoteVerbInfo> verbs, double wrapWidth) {
    if (verbs.isEmpty || wrapWidth <= 0) return 1;
    var lines = 1;
    var x = 0.0;
    for (var i = 0; i < verbs.length; i++) {
      final unit =
          verbs[i].label.length * _chipCharW + _chipPadX + (i > 0 ? _dotW : 0);
      if (x > 0 && x + unit > wrapWidth) {
        lines++;
        x = verbs[i].label.length * _chipCharW + _chipPadX;
      } else {
        x += unit;
      }
    }
    return lines.clamp(1, 4);
  }

  /// Split letter groups into two columns, reading down the left then right.
  /// Balance by wrap-line weight so both columns fill to similar density.
  List<List<(String, List<RemoteVerbInfo>)>> _columns(
    List<(String, List<RemoteVerbInfo>)> groups, {
    double wrapWidth = 200,
  }) {
    if (groups.length <= 1) return [groups];
    final weights = [
      for (final g in groups) _estimateLines(g.$2, wrapWidth),
    ];
    final total = weights.fold<int>(0, (n, w) => n + w);
    final target = (total + 1) ~/ 2;
    final left = <(String, List<RemoteVerbInfo>)>[];
    final right = <(String, List<RemoteVerbInfo>)>[];
    var leftWeight = 0;
    var fillLeft = true;
    for (var i = 0; i < groups.length; i++) {
      if (fillLeft && (left.isEmpty || leftWeight < target)) {
        left.add(groups[i]);
        leftWeight += weights[i];
        if (leftWeight >= target) fillLeft = false;
      } else {
        right.add(groups[i]);
      }
    }
    if (right.isEmpty) return [left];
    return [left, right];
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    if (groups.isEmpty) {
      return Center(
        child: Text(
          favesOnly ? 'No favorites yet' : 'No verbs',
          style: const TextStyle(
            fontFamily: MobileDesign.font,
            fontSize: 12.5,
            color: Color(0xFF6A6E73),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final width = constraints.maxWidth;
        if (!height.isFinite || height <= 0 || !width.isFinite || width <= 0) {
          return const SizedBox.shrink();
        }

        final gap = 6.0;
        final approxColW = ((width - gap) / 2).clamp(1.0, width);
        final approxWrap =
            (approxColW - _letterColW - 4).clamp(1.0, 10000.0);
        final cols = _columns(groups, wrapWidth: approxWrap);
        final colCount = cols.length;
        final colGap = colCount > 1 ? gap : 0.0;
        final colW =
            ((width - colGap) / colCount).clamp(1.0, width);
        final wrapWidth = (colW - _letterColW - 4).clamp(1.0, 10000.0);

        var maxEstH = 0.0;
        for (final col in cols) {
          final lines = [
            for (final g in col) _estimateLines(g.$2, wrapWidth),
          ];
          final total = lines.fold<int>(0, (sum, n) => sum + n);
          maxEstH = math.max(maxEstH, total * _lineHComfort);
        }
        final dense = maxEstH > height;

        Widget buildCol(List<(String, List<RemoteVerbInfo>)> col) {
          final lineCounts = [
            for (final g in col) _estimateLines(g.$2, wrapWidth),
          ];
          final totalFlex =
              lineCounts.fold<int>(0, (sum, n) => sum + n).clamp(1, 9999);
          const gapH = 5.0;
          final gapCount = math.max(0, col.length - 1);
          final rowBudget =
              (height - gapCount * gapH).clamp(0.0, height);
          // Explicit pixel heights so the column always consumes the full
          // slot — Expanded alone was leaving a dead zone under the list.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < col.length; i++) ...[
                if (i > 0) const SizedBox(height: gapH),
                SizedBox(
                  height: rowBudget * (lineCounts[i] / totalFlex),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _rowBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _letterRow(
                        col[i],
                        dense: dense,
                        maxWidth: colW,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        }

        final body = colCount == 1
            ? buildCol(cols.first)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: buildCol(cols[0])),
                  SizedBox(width: colGap),
                  Expanded(child: buildCol(cols[1])),
                ],
              );

        return SizedBox(
          width: width,
          height: height,
          child: body,
        );
      },
    );
  }

  Widget _letterRow(
    (String, List<RemoteVerbInfo>) group, {
    required bool dense,
    required double maxWidth,
  }) {
    final letterSize = dense ? 13.0 : 15.0;
    final letterW = dense ? 26.0 : 30.0;
    return SizedBox(
      width: maxWidth,
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, dense ? 1 : 2, 2, dense ? 1 : 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: letterW,
              child: Text(
                group.$1,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: letterSize,
                  fontWeight: FontWeight.w800,
                  height: dense ? 18 / 13 : 22 / 15,
                  color: _letterInk,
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
            ),
            Expanded(
              child: Wrap(
                spacing: dense ? 2 : 4,
                runSpacing: dense ? 2 : 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (var j = 0; j < group.$2.length; j++)
                    _wordUnit(
                      group.$2[j],
                      showDot: j < group.$2.length - 1,
                      dense: dense,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Word + trailing "·" as one no-wrap unit so wraps never start with a dot.
  Widget _wordUnit(
    RemoteVerbInfo verb, {
    required bool showDot,
    required bool dense,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _VerbWordChip(
          label: verb.label,
          selected: selectedKey == verb.key,
          pinned: pinnedKey == verb.key,
          onTap: () => onTap(verb.key),
          onLongPress: () => onLongPress(verb.key),
          onSecondaryTap: () => onSecondaryTap(verb.key),
          onToggleFavorite: onToggleFavorite == null
              ? null
              : () => onToggleFavorite!(verb.key),
          dense: dense,
        ),
        if (showDot)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: dense ? 2 : 4),
            child: Text(
              '·',
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: dense ? 11 : 12,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF3E464D),
                height: 1,
              ),
            ),
          ),
      ],
    );
  }
}

class _PeriodButton extends StatelessWidget {
  const _PeriodButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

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
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: selected
                  ? Border.all(color: MobileDesign.accentEdge)
                  : null,
            ),
            child: Text(
              label,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 12.5,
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
    final canPin =
        _ctrl.text.trim().isNotEmpty || canUseLast || _pinned;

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
