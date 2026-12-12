import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../screens/caption_v2/data/caption_v2_controller.dart';
import '../../screens/caption_v2/data/staff_line.dart';
import '../auth_service.dart';
import '../mlb_api_service.dart';
import '../preferences_service.dart';
import 'remote_protocol.dart';
import 'wheel_categories.dart';

/// Desktop BLE peripheral: advertises FloFile remote service and applies
/// phone commands to [CaptionV2Controller].
class BluetoothRemoteHost extends ChangeNotifier {
  BluetoothRemoteHost._();
  static final BluetoothRemoteHost instance = BluetoothRemoteHost._();

  CaptionV2Controller? _controller;
  bool _listening = false;
  bool _advertising = false;
  bool _authed = false;
  String? _connectedDeviceLabel;
  String? _lastPhoneLabelCache;
  String? _cachedHostName;
  String? _pin;
  String? _status;
  String? _lastError;
  Timer? _stateDebounce;
  Timer? _heartbeat;

  /// Last phone command — the heartbeat's full roster dump (many BLE chunks)
  /// is skipped while the photographer is actively tapping so it never
  /// queues ahead of the patch that echoes their tap.
  DateTime? _lastRemoteCommandAt;
  bool _pushInFlight = false;
  bool _pushDirty = false;
  bool _pushFullNext = false;
  String? _lastCatalogFingerprint;
  Future<void> _commandQueue = Future<void>.value();

  /// Typing commands bypass the heavy queue and coalesce to the latest value.
  RemoteCommand? _pendingCaptionCmd;
  RemoteCommand? _pendingCustomVerbCmd;
  bool _typingDrainInFlight = false;
  final RemoteChunkAssembler _rxAssembler = RemoteChunkAssembler();

  StreamSubscription<BlePeripheralAdvertisingStateChanged>? _advSub;
  StreamSubscription<BlePeripheralCharacteristicSubscriptionChanged>?
      _subStream;
  StreamSubscription<List<BleCentral>>? _centralsSub;

  /// Wired from the caption screen so remote Copy matches the Mac toolbar.
  Future<void> Function()? onRemoteCopy;

  /// Returns null on success, or an error reason when nothing could be pasted.
  Future<String?> Function()? onRemotePaste;

  /// Returns null on success, or an error reason when no previous caption exists.
  Future<String?> Function()? onRemotePasteLast;

  /// Save current (or selection) and FTP — same as the Mac FTP button.
  Future<void> Function()? onRemoteFtp;

  /// Phone opened / focused the Remote page (enter Big Picture on desktop).
  VoidCallback? onRemoteOpened;

  /// Phone left the Remote page but may stay paired in the background.
  VoidCallback? onRemoteClosed;

  /// Any authed phone command (tap, save, view change…). Desktop uses it to
  /// make sure it is in Big Picture while the remote is being used.
  VoidCallback? onRemoteActivity;

  /// Latest phone Remote view (team tab / verbs page). The desktop Big
  /// Picture remote follows it so phone presses show on the same page.
  ValueNotifier<RemoteViewState?> get remoteView => _remoteView;
  static final ValueNotifier<RemoteViewState?> _remoteView =
      ValueNotifier<RemoteViewState?>(null);

  bool get isListening => _listening;
  bool get isAdvertising => _advertising;
  bool get isAuthed => _authed;
  bool get isConnected => _authed;
  String? get connectedDeviceLabel => _connectedDeviceLabel;

  /// Label for UI chips. Falls back to the signed-in account ("Mark's iPhone")
  /// when iOS withholds the real device name.
  String get connectedDeviceDisplayLabel {
    if (_isUsefulDeviceLabel(_connectedDeviceLabel)) {
      return _prettifyDeviceLabel(_connectedDeviceLabel)!;
    }
    if (_isUsefulDeviceLabel(_lastPhoneLabelCache)) {
      return _prettifyDeviceLabel(_lastPhoneLabelCache)!;
    }
    try {
      final user = AuthService.instance.currentUser;
      final person = (user?.displayName ?? '').trim().isNotEmpty
          ? user!.displayName!.trim()
          : (user?.email?.split('@').first ?? '').trim();
      if (person.isNotEmpty) {
        final first = person.split(RegExp(r'\s+')).first.trim();
        if (first.isNotEmpty && first.length <= 24) {
          final possessive =
              first.toLowerCase().endsWith('s') ? "$first'" : "$first's";
          return "$possessive iPhone";
        }
      }
    } catch (_) {}
    final raw = (_connectedDeviceLabel ?? '').trim();
    return raw.isEmpty ? 'Phone' : raw;
  }

  String? get pin => _pin;
  String? get status => _status;
  String? get lastError => _lastError;
  String get advertiseName =>
      _pin == null ? '' : FlofileRemoteBle.advertiseName(_pin!);

  bool get isDesktopHostPlatform {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
  }

  Future<void> attachController(CaptionV2Controller controller) async {
    if (_controller == controller) return;
    _controller?.removeListener(_onControllerChanged);
    _controller = controller;
    _controller!.addListener(_onControllerChanged);
    if (_listening) {
      await _pushState();
    }
  }

  Future<void> detachController() async {
    _controller?.removeListener(_onControllerChanged);
    _controller = null;
  }

  /// Loads the stable PIN for UI even before advertising starts.
  Future<void> ensurePinLoaded() async {
    if (!isDesktopHostPlatform) return;
    if (_pin != null) {
      _cachedHostName ??= _syncDesktopHostNameFallback();
      unawaited(_refreshHostNameInBackground());
      return;
    }
    _pin = await _loadOrCreatePin();
    _cachedHostName ??= _syncDesktopHostNameFallback();
    unawaited(_refreshHostNameInBackground());
    notifyListeners();
  }

  Future<void> startListening() async {
    if (!isDesktopHostPlatform) {
      _lastError = 'Bluetooth host runs on desktop only';
      notifyListeners();
      return;
    }
    if (_listening) return;

    _authed = false;
    _connectedDeviceLabel = null;
    _lastError = null;
    _status = 'Starting Bluetooth…';
    notifyListeners();

    try {
      _pin = await _loadOrCreatePin();
      try {
        final prefs = await PreferencesService.getInstance();
        _lastPhoneLabelCache = await prefs.getBluetoothRemoteLastPhoneLabel();
      } catch (_) {}
      // Never block advertising on hostname lookup — resolve in the background.
      _cachedHostName ??= _syncDesktopHostNameFallback();
      unawaited(_refreshHostNameInBackground());
      final caps = await UniversalBlePeripheral.getCapabilities();
      if (!caps.supportsPeripheralMode) {
        throw StateError('This desktop does not support BLE peripheral mode');
      }
      // CBPeripheralManager starts as `.unknown` until CoreBluetooth reports
      // power state — poll briefly instead of failing immediately.
      await _waitUntilBluetoothReady();

      _wireCallbacks();
      await UniversalBlePeripheral.clearServices();
      await UniversalBlePeripheral.addService(
        BlePeripheralService(
          uuid: FlofileRemoteBle.serviceUuid,
          primary: true,
          characteristics: [
            BlePeripheralCharacteristic(
              uuid: FlofileRemoteBle.rxCharacteristicUuid,
              properties: [
                CharacteristicProperty.write,
                CharacteristicProperty.writeWithoutResponse,
              ],
              permissions: [
                PeripheralAttributePermission.writeable,
              ],
            ),
            BlePeripheralCharacteristic(
              uuid: FlofileRemoteBle.txCharacteristicUuid,
              properties: [
                CharacteristicProperty.read,
                CharacteristicProperty.notify,
              ],
              permissions: [
                PeripheralAttributePermission.readable,
              ],
            ),
          ],
        ),
      );

      final isWindows =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
      await _startAdvertisingSafe(
        localName: isWindows ? null : advertiseName,
      );

      _listening = true;
      _lastError = null;
      _status = isWindows
          ? 'Waiting for phone… PIN $_pin'
          : 'Waiting for phone… PIN $advertiseName';
      _startHeartbeat();
      notifyListeners();
      await _pushState();
    } catch (e) {
      _stopHeartbeat();
      _listening = false;
      _advertising = false;
      _lastError = e.toString();
      _status = 'Bluetooth host failed';
      notifyListeners();
    }
  }

  /// Restart advertising so a phone can pair with the current PIN.
  Future<void> beginPairing() async {
    if (!isDesktopHostPlatform) return;
    _authed = false;
    _connectedDeviceLabel = null;
    _lastError = null;
    _status = 'Ready to pair…';
    notifyListeners();
    if (_listening) {
      await stopListening();
    }
    await startListening();
    if (_listening && _lastError == null) {
      _status = 'Ready to pair — enter PIN $_pin on the phone';
      notifyListeners();
    }
  }

  Future<void> stopListening() async {
    _stopHeartbeat();
    _stateDebounce?.cancel();
    _stateDebounce = null;
    await _advSub?.cancel();
    _advSub = null;
    await _subStream?.cancel();
    _subStream = null;
    await _centralsSub?.cancel();
    _centralsSub = null;
    try {
      if (_listening || _advertising) {
        await UniversalBlePeripheral.stopAdvertising();
      }
    } catch (_) {}
    try {
      await UniversalBlePeripheral.clearServices();
    } catch (_) {}
    _listening = false;
    _advertising = false;
    _authed = false;
    _connectedDeviceLabel = null;
    // Keep [_pin] so the Preferences / title chip still show the stable code.
    _status = null;
    _lastError = null;
    notifyListeners();
  }

  /// Creates a new PIN and revokes previously paired phones until they re-enter it.
  Future<void> rotatePairingPin() async {
    final prefs = await PreferencesService.getInstance();
    await prefs.clearBluetoothRemotePairingPin();
    _pin = await _loadOrCreatePin();
    _authed = false;
    _connectedDeviceLabel = null;
    _lastError = null;
    notifyListeners();
    await beginPairing();
  }

  Future<void> _startAdvertisingSafe({String? localName}) async {
    try {
      await UniversalBlePeripheral.stopAdvertising();
    } catch (_) {}
    try {
      await UniversalBlePeripheral.startAdvertising(
        services: [FlofileRemoteBle.serviceUuid],
        localName: localName,
      );
    } catch (e) {
      final msg = e.toString().toLowerCase();
      // Already advertising is fine — phone can still discover us.
      if (msg.contains('already started') ||
          msg.contains('already advertising')) {
        return;
      }
      rethrow;
    }
  }

  void _wireCallbacks() {
    _advSub?.cancel();
    _advSub = UniversalBlePeripheral.advertisingStateStream.listen((event) {
      _advertising = event.state == PeripheralAdvertisingState.advertising;
      if (event.error != null && event.error!.isNotEmpty) {
        final err = event.error!.toLowerCase();
        // macOS can report this while advertising is already fine.
        if (!(err.contains('already started') ||
            err.contains('already advertising'))) {
          _lastError = event.error;
          _status = 'Advertising error';
        }
      } else if (_advertising) {
        _status = 'Advertising as $advertiseName';
      }
      notifyListeners();
    });

    UniversalBlePeripheral.setWriteRequestHandlers(
      (deviceId, characteristicId, offset, value) {
        if (characteristicId.toLowerCase() !=
            FlofileRemoteBle.rxCharacteristicUuid.toLowerCase()) {
          return PeripheralWriteRequestResult();
        }
        final raw = decodeRemoteMessage(value ?? const []);
        if (raw == null) return PeripheralWriteRequestResult();
        // Reassemble multi-packet caption / command writes.
        final json = _rxAssembler.take(raw);
        if (json != null) {
          unawaited(_handleMessage(json));
        }
        return PeripheralWriteRequestResult();
      },
    );

    _subStream?.cancel();
    _subStream =
        UniversalBlePeripheral.characteristicSubscriptionStream.listen((event) {
      if (event.isSubscribed) {
        if (!_adoptDeviceLabel(event.name)) {
          _rememberSubscribedCentralName();
        }
        // New subscriber — reset fingerprint so the next push is a full state.
        _lastCatalogFingerprint = null;
        unawaited(_pushSmart(forceFull: true));
      } else {
        _authed = false;
        _connectedDeviceLabel = null;
        _lastCatalogFingerprint = null;
        if (_listening) {
          _status = 'Ready to pair — enter PIN $_pin on the phone';
        }
        notifyListeners();
      }
    });

    // BLE GAP names often arrive after subscribe/hello — keep the chip updated.
    _centralsSub?.cancel();
    _centralsSub =
        UniversalBlePeripheral.subscribedCentralsStream.listen((centrals) {
      for (final central in centrals) {
        if (_adoptDeviceLabel(central.name)) {
          if (_authed) {
            _status = '$connectedDeviceDisplayLabel connected';
          }
          notifyListeners();
          return;
        }
      }
    });
  }

  /// Turns "Marks-iPhone.local" into "Marks iPhone".
  static String? _prettifyDeviceLabel(String? raw) {
    var name = (raw ?? '').trim();
    if (name.isEmpty) return null;
    name = name.replaceAll(
      RegExp(r'\.local$', caseSensitive: false),
      '',
    );
    if (name.contains('-') || name.contains('_')) {
      name = name.replaceAll(RegExp(r'[-_]+'), ' ');
    }
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return name.isEmpty ? null : name;
  }

  static bool _isUsefulDeviceLabel(String? raw) {
    final name = _prettifyDeviceLabel(raw);
    if (name == null) return false;
    final lower = name.toLowerCase();
    const junk = {
      'localhost',
      '127.0.0.1',
      'unknown',
      'null',
      'phone',
      'iphone',
      'ipad',
      'android',
      'device',
    };
    if (junk.contains(lower)) return false;
    if (RegExp(r'^\d+(\.\d+){1,3}$').hasMatch(name)) return false;
    return true;
  }

  /// Prefer a real phone name over generic placeholders like "Phone".
  /// Returns true only when the stored label changes.
  bool _adoptDeviceLabel(String? raw) {
    if (!_isUsefulDeviceLabel(raw)) return false;
    final next = _prettifyDeviceLabel(raw)!;
    if (_connectedDeviceLabel == next) return false;
    // Don't replace a good name with another equally-good one from noise.
    if (_isUsefulDeviceLabel(_connectedDeviceLabel)) return false;
    _connectedDeviceLabel = next;
    _lastPhoneLabelCache = next;
    unawaited(() async {
      try {
        final prefs = await PreferencesService.getInstance();
        await prefs.saveBluetoothRemoteLastPhoneLabel(next);
      } catch (_) {}
    }());
    return true;
  }

  void _rememberSubscribedCentralName() {
    try {
      for (final central in UniversalBlePeripheral.subscribedCentrals) {
        if (_adoptDeviceLabel(central.name)) return;
      }
    } catch (_) {}
  }

  Future<void> _handleMessage(Map<String, dynamic> json) {
    final type = json['t']?.toString();
    if (type != 'cmd') return Future<void>.value();
    final cmd = RemoteCommand.fromJson(json);

    // Caption / custom-verb typing: never block behind save or full state sync.
    // Keep separate pending slots so one doesn't clobber the other.
    if (cmd.op == RemoteCommandOp.caption) {
      _pendingCaptionCmd = cmd;
      unawaited(_drainTypingCommands());
      return Future<void>.value();
    }
    if (cmd.op == RemoteCommandOp.customVerb) {
      _pendingCustomVerbCmd = cmd;
      unawaited(_drainTypingCommands());
      return Future<void>.value();
    }

    // Serialize other commands so rapid player taps can't race.
    _commandQueue = _commandQueue.then((_) => _handleMessageBody(cmd));
    return _commandQueue;
  }

  Future<void> _drainTypingCommands() async {
    if (_typingDrainInFlight) return;
    _typingDrainInFlight = true;
    try {
      while (_pendingCaptionCmd != null || _pendingCustomVerbCmd != null) {
        final caption = _pendingCaptionCmd;
        final custom = _pendingCustomVerbCmd;
        _pendingCaptionCmd = null;
        _pendingCustomVerbCmd = null;
        if (caption != null) {
          final ack = await _applyCommand(caption);
          unawaited(_notifyJson(ack.toJson()));
        }
        if (custom != null) {
          final ack = await _applyCommand(custom);
          unawaited(_notifyJson(ack.toJson()));
        }
      }
    } finally {
      _typingDrainInFlight = false;
      if (_pendingCaptionCmd != null || _pendingCustomVerbCmd != null) {
        unawaited(_drainTypingCommands());
      }
    }
  }

  Future<void> _handleMessageBody(RemoteCommand cmd) async {
    final ack = await _applyCommand(cmd);
    // Don't block the queue waiting for the ack notification to flush.
    unawaited(_notifyJson(ack.toJson()));
    // Still push after a refused save/savePrev so the phone rolls back its
    // optimistic frame advance.
    final pushDespiteError = !ack.ok &&
        (cmd.op == RemoteCommandOp.save ||
            cmd.op == RemoteCommandOp.savePrev ||
            cmd.op == RemoteCommandOp.ftp);
    if (!ack.ok && !pushDespiteError) return;
    // View changes are UI-only — nothing in the session to push back.
    if (cmd.op == RemoteCommandOp.view) return;
    // Hello / first auth must deliver the full roster — patches alone leave
    // the phone stuck on "Waiting for caption session to start".
    final forceFull = cmd.op == RemoteCommandOp.hello;
    unawaited(_pushSmart(forceFull: forceFull));
  }

  /// Snapshot of the live session for BLE notify or the local desktop remote.
  RemoteSessionState snapshotSession() => _buildState();

  /// Apply a remote command without BLE auth — used by the Big Picture overlay.
  Future<RemoteAck> applyLocalCommand(RemoteCommand cmd) async {
    final c = _controller;
    if (c == null) {
      return const RemoteAck(ok: false, error: 'No active caption session');
    }
    if (!_remoteUiReady(c) &&
        cmd.op != RemoteCommandOp.remoteOpen &&
        cmd.op != RemoteCommandOp.hello) {
      final label = (c.sessionLoadingLabel ?? '').trim();
      return RemoteAck(
        ok: false,
        error: label.isEmpty ? 'Loading session…' : label,
      );
    }
    return _dispatchSessionCommand(c, cmd);
  }

  Future<RemoteAck> _applyCommand(RemoteCommand cmd) async {
    if (cmd.op == RemoteCommandOp.hello) {
      if (cmd.pin != null && cmd.pin == _pin) {
        _authed = true;
        final helloName = cmd.deviceName?.trim();
        // Prefer a real phone name. Ignore junk like "localhost" from
        // Platform.localHostname on iOS.
        if (!_adoptDeviceLabel(helloName) &&
            !_isUsefulDeviceLabel(_connectedDeviceLabel)) {
          _rememberSubscribedCentralName();
          if (!_isUsefulDeviceLabel(_connectedDeviceLabel)) {
            if (_isUsefulDeviceLabel(_lastPhoneLabelCache)) {
              _connectedDeviceLabel =
                  _prettifyDeviceLabel(_lastPhoneLabelCache);
            } else {
              _connectedDeviceLabel = 'Phone';
            }
          }
        }
        // Ack immediately — don't await hostname resolution on the hello path.
        unawaited(_refreshHostNameInBackground());
        _status = '$connectedDeviceDisplayLabel connected';
        notifyListeners();
        return RemoteAck(ok: true, hostName: _desktopHostName());
      }
      _authed = false;
      _connectedDeviceLabel = null;
      return const RemoteAck(ok: false, error: 'Bad PIN');
    }

    if (!_authed) {
      return const RemoteAck(ok: false, error: 'Send hello with PIN first');
    }

    // Before the activity hook: closing the page is not "using the remote".
    if (cmd.op == RemoteCommandOp.remoteClose) {
      onRemoteClosed?.call();
      return const RemoteAck(ok: true);
    }

    onRemoteActivity?.call();

    if (cmd.op == RemoteCommandOp.view) {
      final view = RemoteViewState.tryParse(cmd.text);
      if (view != null) remoteView.value = view;
      return const RemoteAck(ok: true);
    }

    // Remote UI open — allow even before a caption folder is loaded (Big Picture
    // waits until sessionReady on the desktop side).
    if (cmd.op == RemoteCommandOp.remoteOpen) {
      onRemoteOpened?.call();
      return const RemoteAck(ok: true);
    }

    final c = _controller;
    if (c == null) {
      return const RemoteAck(ok: false, error: 'No active caption session');
    }
    // Wait for desktop sessionReady (not post-open strip warm / OCR).
    if (!_remoteUiReady(c)) {
      final label = (c.sessionLoadingLabel ?? '').trim();
      return RemoteAck(
        ok: false,
        error: label.isEmpty ? 'Loading session…' : label,
      );
    }

    return _dispatchSessionCommand(c, cmd);
  }

  Future<RemoteAck> _dispatchSessionCommand(
    CaptionV2Controller c,
    RemoteCommand cmd,
  ) async {
    _lastRemoteCommandAt = DateTime.now();
    try {
      switch (cmd.op) {
        case RemoteCommandOp.hello:
          break;
        case RemoteCommandOp.player:
          final code = cmd.code?.trim() ?? '';
          final hit = _playerForCode(c, code);
          if (hit == null) {
            return RemoteAck(ok: false, error: 'Unknown player $code');
          }
          // Same toggle as tapping a roster tile on the Mac / phone caption UI.
          c.selectPlayer(hit.player, isHome: hit.isHome);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.playerPin:
          final code = cmd.code?.trim() ?? '';
          final hit = _playerForCode(c, code);
          if (hit == null) {
            return RemoteAck(ok: false, error: 'Unknown player $code');
          }
          c.togglePlayerPin(hit.player, isHome: hit.isHome);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.staff:
          final parsed = _parseAlsoStaffCode(cmd.code?.trim() ?? '');
          if (parsed == null) {
            return RemoteAck(
              ok: false,
              error: 'Unknown staff ${cmd.code}',
            );
          }
          StaffLine? line;
          for (final s in c.staffForSide(isHome: parsed.isHome)) {
            if (s.key == parsed.key) {
              line = s;
              break;
            }
          }
          if (line == null) {
            return RemoteAck(
              ok: false,
              error: 'Unknown staff ${cmd.code}',
            );
          }
          c.toggleStaffLine(line, isHome: parsed.isHome);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.also:
          final parsed = _parseAlsoSubjectCode(cmd.code?.trim() ?? '');
          if (parsed == null) {
            return RemoteAck(
              ok: false,
              error: 'Unknown also ${cmd.code}',
            );
          }
          c.toggleTeamSubject(isHome: parsed.isHome, kind: parsed.kind);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.verb:
          final key = cmd.verbKey?.trim() ?? '';
          if (key.isEmpty || c.verbDefinition(key) == null) {
            return RemoteAck(ok: false, error: 'Unknown verb $key');
          }
          // Same toggle as tapping a selected verb tile again on desktop.
          if (c.selectedVerb == key) {
            c.clearSelectedVerbOnly();
          } else {
            c.selectVerb(key);
          }
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.verbPin:
          final key = cmd.verbKey?.trim() ?? '';
          if (key.isEmpty || c.verbDefinition(key) == null) {
            return RemoteAck(ok: false, error: 'Unknown verb $key');
          }
          c.toggleVerbPin(key);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.verbFavorite:
          final key = cmd.verbKey?.trim() ?? '';
          if (key.isEmpty || c.verbDefinition(key) == null) {
            return RemoteAck(ok: false, error: 'Unknown verb $key');
          }
          await c.toggleVerbFavorite(key);
          break;
        case RemoteCommandOp.verbQuick:
          final key = cmd.verbKey?.trim() ?? '';
          if (key.isEmpty || c.verbDefinition(key) == null) {
            return RemoteAck(ok: false, error: 'Unknown verb $key');
          }
          await c.toggleQuickVerb(key);
          break;
        case RemoteCommandOp.wheelCategories:
          final raw = cmd.text ?? '[]';
          try {
            final decoded = jsonDecode(raw);
            final cats = decodeWheelCategories(decoded);
            await c.saveWheelCategories(cats);
          } catch (e) {
            return RemoteAck(ok: false, error: 'Bad wheel categories: $e');
          }
          break;
        case RemoteCommandOp.caption:
          final text = cmd.text ?? '';
          // Echo of the live preview (focus / sync) — don't mark a file
          // caption as typed-over when the remote box just mirrors it.
          if (text == c.displayedCaption && c.manualCaptionOverride == null) {
            break;
          }
          c.setManualCaption(text);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.customVerb:
          c.setCustomVerbPhrase(cmd.text ?? '');
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.customVerbPin:
          c.toggleCustomVerbPin();
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.customVerbLast:
          c.useLastCustomVerb();
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.remoteOpen:
        case RemoteCommandOp.remoteClose:
          // Handled before the session-operable gate.
          break;
        case RemoteCommandOp.refresh:
          c.resetCurrentCaption();
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.freeform:
          final on = cmd.enabled;
          if (on == null) {
            return const RemoteAck(ok: false, error: 'Missing freeform');
          }
          if (on) {
            c.turnFreeformOn();
          } else {
            c.turnFreeformOff();
          }
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.historySelect:
          final index = cmd.inning;
          if (index == null || index < 0 || index >= c.captionHistory.length) {
            return const RemoteAck(ok: false, error: 'Bad history index');
          }
          await c.applyCaptionHistoryEntry(c.captionHistory[index]);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.clear:
          c.clearFrameCaption();
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.copy:
          final copy = onRemoteCopy;
          if (copy == null) {
            return const RemoteAck(ok: false, error: 'Unsupported');
          }
          await copy();
          break;
        case RemoteCommandOp.paste:
          final paste = onRemotePaste;
          if (paste == null) {
            return const RemoteAck(ok: false, error: 'Unsupported');
          }
          final pasteError = await paste();
          if (pasteError != null) {
            return RemoteAck(ok: false, error: pasteError);
          }
          break;
        case RemoteCommandOp.pasteLast:
          final pasteLast = onRemotePasteLast;
          if (pasteLast == null) {
            return const RemoteAck(ok: false, error: 'Unsupported');
          }
          final pasteLastError = await pasteLast();
          if (pasteLastError != null) {
            return RemoteAck(ok: false, error: pasteLastError);
          }
          break;
        case RemoteCommandOp.next:
          c.nextFrame();
          break;
        case RemoteCommandOp.prev:
          c.prevFrame();
          break;
        case RemoteCommandOp.save:
          // Await so local Big Picture / phone get a real ok/error instead of
          // an optimistic advance that silently snaps back on refusal
          // (freeform empty lead, incomplete caption, missing photographer).
          final savedNext = await c.saveAndNext();
          if (!savedNext) {
            final msg = (c.statusMessage ?? '').trim();
            return RemoteAck(
              ok: false,
              error: msg.isEmpty ? 'Save failed' : msg,
            );
          }
          break;
        case RemoteCommandOp.savePrev:
          final savedPrev = await c.saveAndPrevious();
          if (!savedPrev) {
            final msg = (c.statusMessage ?? '').trim();
            return RemoteAck(
              ok: false,
              error: msg.isEmpty ? 'Save failed' : msg,
            );
          }
          break;
        case RemoteCommandOp.ftp:
          final ftp = onRemoteFtp;
          if (ftp == null) {
            return const RemoteAck(ok: false, error: 'Unsupported');
          }
          if (!c.ftpModeEnabled) {
            return const RemoteAck(ok: false, error: 'FTP mode off');
          }
          // Confirmations / transmit run on the Mac; don't block BLE on I/O.
          unawaited(() async {
            await ftp();
            await _pushState();
          }());
          break;
        case RemoteCommandOp.inning:
          final value = cmd.inning;
          if (value == null) {
            return const RemoteAck(ok: false, error: 'Missing inning');
          }
          c.pickInning(value);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.half:
          final half = cmd.half?.trim().toUpperCase() ?? '';
          if (half != '1H' && half != '2H') {
            return const RemoteAck(ok: false, error: 'Missing half');
          }
          if (!c.supportsTimingHalves) {
            return const RemoteAck(ok: false, error: 'Halves unsupported');
          }
          c.pickTimingHalf(half);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.quarterMode:
          final on = cmd.enabled;
          if (on == null) {
            return const RemoteAck(ok: false, error: 'Missing quarterMode');
          }
          if (!c.supportsTimingHalves) {
            return const RemoteAck(ok: false, error: 'Halves unsupported');
          }
          c.setTimingByQuarter(on);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.pre:
          final on = cmd.enabled ?? true;
          c.setPre(on);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.post:
          final on = cmd.enabled ?? true;
          c.setPost(on);
          c.noteRemoteCaptionChange();
          break;
        case RemoteCommandOp.view:
          final view = RemoteViewState.tryParse(cmd.text);
          if (view != null) remoteView.value = view;
          break;
        case RemoteCommandOp.unsupported:
          return const RemoteAck(ok: false, error: 'Unsupported');
      }
      return const RemoteAck(ok: true);
    } catch (e) {
      return RemoteAck(ok: false, error: e.toString());
    }
  }

  ({bool isHome, String key})? _parseAlsoStaffCode(String code) {
    final match = RegExp(r'^([hv]):([A-Za-z0-9_]+)$').firstMatch(code);
    if (match == null) return null;
    return (isHome: match.group(1) == 'h', key: match.group(2)!);
  }

  ({bool isHome, TeamSubjectKind kind})? _parseAlsoSubjectCode(String code) {
    final match = RegExp(r'^([hv]):(players|name|teammates)$').firstMatch(code);
    if (match == null) return null;
    final kindName = match.group(2)!;
    final kind = TeamSubjectKind.values.firstWhere(
      (k) => k.name == kindName,
      orElse: () => TeamSubjectKind.players,
    );
    if (kind.name != kindName) return null;
    return (isHome: match.group(1) == 'h', kind: kind);
  }

  RosterHit? _playerForCode(CaptionV2Controller c, String code) {
    final match = RegExp(
      r'^([hv])\1?(\d{1,3})$',
      caseSensitive: false,
    ).firstMatch(code.trim());
    if (match == null) return null;
    final isHome = match.group(1)!.toLowerCase() == 'h';
    final jersey = match.group(2)!;
    final roster = isHome ? c.homeRoster : c.awayRoster;
    for (final player in roster) {
      if ((player.jerseyNumber ?? '').trim() == jersey) {
        return RosterHit(player: player, isHome: isHome);
      }
    }
    return null;
  }

  void _onControllerChanged() {
    _stateDebounce?.cancel();
    // Coalesce controller spam into one small patch (or full if catalog moved).
    _stateDebounce = Timer(const Duration(milliseconds: 32), () {
      unawaited(_pushSmart(forceFull: false));
    });
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    // Periodic full sync heals phones that missed the initial roster dump.
    _heartbeat = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!_listening || !_authed || _pushInFlight) return;
      final lastCmd = _lastRemoteCommandAt;
      if (lastCmd != null &&
          DateTime.now().difference(lastCmd) < const Duration(seconds: 4)) {
        return;
      }
      unawaited(_pushSmart(forceFull: true));
    });
  }

  void _stopHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
  }

  /// Folder loaded.
  bool _remoteSessionOperable(CaptionV2Controller c) =>
      c.imagePaths.isNotEmpty;

  /// Phone remote chrome / commands — same bar as desktop leaving the
  /// session rocket (`sessionReady` and not still in [sessionLoading]).
  bool _remoteUiReady(CaptionV2Controller c) {
    if (c.sessionLoading || !c.sessionReady) return false;
    return _remoteSessionOperable(c);
  }

  Future<void> _pushState() => _pushSmart(forceFull: true);

  /// Prefer tiny [RemoteSessionState.toPatchJson] payloads. Full roster/verb
  /// dumps only when the catalog fingerprint changes (or [forceFull]).
  Future<void> _pushSmart({required bool forceFull}) async {
    if (!_listening) return;
    if (forceFull) _pushFullNext = true;
    if (_pushInFlight) {
      _pushDirty = true;
      return;
    }
    _pushInFlight = true;
    try {
      do {
        _pushDirty = false;
        final wantFull = _pushFullNext;
        _pushFullNext = false;
        final state = _buildState();
        final fp = state.catalogFingerprint;
        final catalogChanged =
            _lastCatalogFingerprint == null || _lastCatalogFingerprint != fp;
        if (wantFull || catalogChanged || !_authed) {
          _lastCatalogFingerprint = fp;
          await _notifyJson(state.toJson());
        } else {
          await _notifyJson(state.toPatchJson());
        }
      } while (_pushDirty);
    } finally {
      _pushInFlight = false;
    }
  }

  RemoteSessionState _buildState() {
    final hostName = _desktopHostName();
    final c = _controller;
    // Still advertise the computer name when no caption session is open so the
    // phone can show "Connected · Mark's MacBook" instead of the BLE PIN code.
    if (c == null) {
      return RemoteSessionState(
        home: const [],
        away: const [],
        verbs: const [],
        selectedCodes: const [],
        inning: 1,
        maxInning: 9,
        periodLabel: 'inning',
        periodTitle: 'Inning',
        regulationCount: 9,
        extraLabel: 'X',
        frameIndex: 0,
        frameCount: 0,
        captionPreview: '',
        hostName: hostName,
        sessionLoading: false,
        sessionReady: false,
      );
    }

    // Pull coaches if the roster is up but staff hasn't loaded yet.
    if ((c.homeRoster.isNotEmpty && c.homeStaff.isEmpty) ||
        (c.awayRoster.isNotEmpty && c.awayStaff.isEmpty)) {
      unawaited(c.ensureStaffLoaded());
    }

    final sportKey = c.sport.trim().toLowerCase();
    final isFootball = sportKey == 'football' ||
        sportKey == 'nfl' ||
        sportKey == 'ncaafb' ||
        sportKey == 'ncaaf';

    List<RemotePlayerInfo> mapRoster(
      List<Player> roster, {
      required bool isHome,
    }) {
      final out = <RemotePlayerInfo>[];
      for (final p in roster) {
        final jersey = (p.jerseyNumber ?? '').trim();
        if (jersey.isEmpty) continue;
        final prefix = isHome ? 'h' : 'v';
        final full = p.fullName.trim();
        out.add(
          RemotePlayerInfo(
            jersey: jersey,
            // Prefer fullName so the remote can show a surname, not "#34".
            name: full.isNotEmpty ? full : p.displayName,
            code: '$prefix$jersey',
            // Offense / defense / special teams is football only. Read from
            // a baseball roster, "P" is a punter and pitchers get hidden.
            unit: isFootball ? _footballUnitFor(p.position) : null,
            position:
                (p.position ?? '').trim().isEmpty ? null : p.position!.trim(),
            favorite: c.isPlayerFavorite(p, isHome: isHome),
          ),
        );
      }
      return out;
    }

    final verbs = <RemoteVerbInfo>[];
    final seen = <String>{};
    for (final category in c.verbCategories) {
      final list = c.verbCatalog.verbsByCategory[category] ?? const [];
      for (final v in list) {
        if (!seen.add(v.key)) continue;
        verbs.add(
          RemoteVerbInfo(
            key: v.key,
            label: v.label,
            favorite: c.isVerbFavorite(v.key),
            blocked: !c.verbFitsTiming(v.key),
          ),
        );
      }
    }
    verbs.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );

    final verbHistory = <String>[
      for (final key in c.verbIndexHistory.take(c.verbIndexHistoryLimit))
        if (c.verbDefinition(key) != null) key,
    ];

    final selectedCodes = <String>[
      for (final hit in c.selectedPlayers)
        if (!StaffLine.isStaffPlayer(hit.player))
          if ((hit.player.jerseyNumber ?? '').trim().isNotEmpty)
            '${hit.isHome ? 'h' : 'v'}${(hit.player.jerseyNumber ?? '').trim()}',
    ];
    final selectedStaffCodes = <String>[
      for (final hit in c.selectedPlayers)
        if (StaffLine.isStaffPlayer(hit.player))
          '${hit.isHome ? 'h' : 'v'}:${(hit.player.playerId ?? '').replaceFirst('staff:', '')}',
    ];

    String? pinnedPlayerCode;
    final pinned = c.pinnedPlayer;
    if (pinned != null) {
      final jersey = (pinned.player.jerseyNumber ?? '').trim();
      if (jersey.isNotEmpty) {
        pinnedPlayerCode = '${pinned.isHome ? 'h' : 'v'}$jersey';
      }
    }

    List<String> alsoKinds({required bool isHome}) {
      final out = <String>[];
      for (final kind in TeamSubjectKind.values) {
        final on = c.isTeamSubjectSelected(isHome: isHome, kind: kind) ||
            (kind == TeamSubjectKind.teammates &&
                c.withTeammatesIsHome == isHome);
        if (on) out.add(kind.name);
      }
      return out;
    }

    List<RemoteStaffInfo> mapStaff(List<StaffLine> staff,
        {required bool isHome}) {
      final prefix = isHome ? 'h' : 'v';
      return [
        for (final line in staff)
          RemoteStaffInfo(
            key: line.key,
            abbrev: line.roleAbbrev,
            name: line.shortLastName,
            code: '$prefix:${line.key}',
          ),
      ];
    }

    final paths = c.imagePaths;
    final frameCount = paths.length;
    final frameIndex =
        frameCount == 0 ? 0 : c.currentIndex.clamp(0, frameCount - 1);

    return RemoteSessionState(
      home: mapRoster(c.homeRoster, isHome: true),
      away: mapRoster(c.awayRoster, isHome: false),
      verbs: verbs,
      homeStaff: mapStaff(c.homeStaff, isHome: true),
      awayStaff: mapStaff(c.awayStaff, isHome: false),
      selectedCodes: selectedCodes,
      selectedStaffCodes: selectedStaffCodes,
      alsoHome: alsoKinds(isHome: true),
      alsoAway: alsoKinds(isHome: false),
      selectedVerb: c.selectedVerb,
      pinnedVerb: c.pinnedVerb,
      pinnedPlayerCode: pinnedPlayerCode,
      customVerb: c.customVerbPhrase,
      customVerbPinned: c.customVerbPinned,
      lastCustomVerb: c.lastCustomVerbPhrase,
      verbHistory: verbHistory,
      inning: c.pickedInning,
      maxInning: c.timingMaxInning,
      periodLabel: c.timingUnitNoun,
      periodTitle: c.timingTrackLabel,
      regulationCount: c.timingRegulationCount,
      extraLabel: c.timingExtraLabel,
      supportsHalves: c.supportsTimingHalves,
      quarterMode: c.timingByQuarter,
      timingHalf: c.pickedTimingHalf,
      preGame: c.preGame,
      postGame: c.postGame,
      frameIndex: frameIndex,
      frameCount: frameCount,
      // Same text the desktop caption box / Big Picture show.
      captionPreview: c.displayedCaption,
      hostName: hostName,
      homeAbbr: c.homeAbbr.trim().isEmpty ? 'Home' : c.homeAbbr.trim(),
      awayAbbr: c.awayAbbr.trim().isEmpty ? 'Away' : c.awayAbbr.trim(),
      sport: c.sport.trim(),
      // Mirror desktop session load so the phone keeps the rocket / hides
      // player·verb buttons until the Mac finishes opening the folder.
      sessionLoading:
          c.sessionLoading || (!_remoteSessionOperable(c) && !c.sessionReady),
      sessionLoadingLabel: c.sessionLoading
          ? (c.sessionLoadingLabel ?? 'Loading session…')
          : (!_remoteSessionOperable(c) && !c.sessionReady
              ? 'Loading session…'
              : null),
      sessionReady:
          c.sessionReady && !c.sessionLoading && _remoteSessionOperable(c),
      ftpModeEnabled: c.ftpModeEnabled,
      ftpLabel: c.ftpMobileButtonLabel,
      freeformMode: c.freeformMode,
      showPersonalityField: c.showPersonalityField,
      personality: _remotePersonalityLabel(c),
      captionHistory: [
        for (final entry in c.captionHistory.take(5))
          RemoteCaptionHistoryEntry(
            body: entry.body,
            savedAt: entry.savedAt,
          ),
      ],
      quickVerbs: () {
        final keys = [
          for (final key
              in c.quickVerbKeys.take(CaptionV2Controller.quickVerbLimit))
            if (c.verbDefinition(key) != null) key,
        ];
        keys.sort((a, b) {
          final la = c.verbDefinition(a)?.label ?? a;
          final lb = c.verbDefinition(b)?.label ?? b;
          return la.toLowerCase().compareTo(lb.toLowerCase());
        });
        return keys;
      }(),
      wheelCategories: c.wheelCategories.isEmpty
          ? defaultWheelCategoriesForSport(
              c.sport,
              quickVerbKeys: c.quickVerbKeys,
            )
          : List<WheelCategory>.from(c.wheelCategories),
    );
  }

  /// Same personality string Big Picture shows above the caption.
  String _remotePersonalityLabel(CaptionV2Controller c) {
    final live = c.personality.trim();
    if (live.isNotEmpty) {
      return live.replaceAll(RegExp(r'\s*;\s*'), ';');
    }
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

  String _desktopHostName() {
    final cached = (_cachedHostName ?? '').trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(cached)) return cached;
    return _syncDesktopHostNameFallback();
  }

  String _syncDesktopHostNameFallback() {
    try {
      final name = Platform.localHostname
          .trim()
          .replaceAll(RegExp(r'\.local$', caseSensitive: false), '');
      if (FlofileRemoteBle.isUsefulHostDisplayName(name)) return name;
    } catch (_) {}
    return 'Desktop';
  }

  Future<void> _refreshHostNameInBackground() async {
    try {
      final name = await _resolveDesktopHostName()
          .timeout(const Duration(milliseconds: 800));
      if (!FlofileRemoteBle.isUsefulHostDisplayName(name)) return;
      if (_cachedHostName == name) return;
      _cachedHostName = name;
      if (_listening && _authed) {
        unawaited(_pushState());
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<String> _resolveDesktopHostName() async {
    String stripLocal(String raw) =>
        raw.trim().replaceAll(RegExp(r'\.local$', caseSensitive: false), '');

    // DeviceInfo only — avoid Process.run/scutil in the sandboxed Mac app
    // (it can hang and block BLE advertising / hello ack).
    try {
      final plugin = DeviceInfoPlugin();
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        final mac = await plugin.macOsInfo;
        final name = stripLocal(mac.computerName);
        if (FlofileRemoteBle.isUsefulHostDisplayName(name)) return name;
      } else if (defaultTargetPlatform == TargetPlatform.windows) {
        final win = await plugin.windowsInfo;
        final name = win.computerName.trim();
        if (FlofileRemoteBle.isUsefulHostDisplayName(name)) return name;
      } else if (defaultTargetPlatform == TargetPlatform.linux) {
        final linux = await plugin.linuxInfo;
        final name =
            (linux.prettyName.trim().isNotEmpty ? linux.prettyName : linux.name)
                .trim();
        if (FlofileRemoteBle.isUsefulHostDisplayName(name)) return name;
      }
    } catch (_) {}

    return _syncDesktopHostNameFallback();
  }

  static const Set<String> _footballOffense = {
    'C',
    'FB',
    'G',
    'HB',
    'LG',
    'LT',
    'OG',
    'OL',
    'QB',
    'RB',
    'RG',
    'RT',
    'T',
    'TE',
    'WR',
  };
  static const Set<String> _footballDefense = {
    'CB',
    'DB',
    'DE',
    'DL',
    'DT',
    'EDGE',
    'FS',
    'ILB',
    'LB',
    'MLB',
    'NT',
    'OLB',
    'S',
    'SS',
  };
  static const Set<String> _footballSpecialTeams = {
    'K',
    'KR',
    'LS',
    'P',
    'PK',
    'PR',
  };

  String? _footballUnitFor(String? rawPosition) {
    final raw = (rawPosition ?? '').trim().toUpperCase();
    if (raw.isEmpty) return null;
    final token = raw
        .split(RegExp(r'[/,\-|]'))
        .map((e) => e.trim())
        .firstWhere((e) => e.isNotEmpty, orElse: () => raw);
    if (_footballSpecialTeams.contains(token)) return 'st';
    if (_footballDefense.contains(token)) return 'def';
    if (_footballOffense.contains(token)) return 'off';
    return 'off';
  }

  Future<void> _notifyJson(Map<String, dynamic> json) async {
    try {
      // Wire cap 180 — must fit ATT MTU after base64/JSON chunk wrapping.
      final chunks = encodeRemoteMessageChunked(json, maxWireBytes: 180);
      for (var i = 0; i < chunks.length; i++) {
        await UniversalBlePeripheral.updateCharacteristicValue(
          characteristicId: FlofileRemoteBle.txCharacteristicUuid,
          value: Uint8List.fromList(chunks[i]),
        );
        // Small gap when multi-chunk so CoreBluetooth doesn't drop packets.
        if (i + 1 < chunks.length) {
          await Future<void>.delayed(const Duration(milliseconds: 4));
        }
      }
    } catch (_) {}
  }

  Future<String> _loadOrCreatePin() async {
    final prefs = await PreferencesService.getInstance();
    final existing = await prefs.getBluetoothRemotePairingPin();
    if (existing != null) return existing;
    final pin = _generatePin();
    await prefs.saveBluetoothRemotePairingPin(pin);
    return pin;
  }

  Future<void> _waitUntilBluetoothReady({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final deadline = DateTime.now().add(timeout);
    PeripheralReadinessState? last;
    while (DateTime.now().isBefore(deadline)) {
      last = await UniversalBlePeripheral.getAvailabilityState();
      switch (last) {
        case PeripheralReadinessState.ready:
          return;
        case PeripheralReadinessState.bluetoothOff:
          throw StateError('Turn Bluetooth on in System Settings');
        case PeripheralReadinessState.unauthorized:
          throw StateError(
            'Allow FloFile Bluetooth access in System Settings → Privacy & Security → Bluetooth',
          );
        case PeripheralReadinessState.unsupported:
          throw StateError(
              'This Mac does not support Bluetooth peripheral mode');
        case PeripheralReadinessState.unknown:
          _status = 'Waiting for Bluetooth…';
          notifyListeners();
          await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    throw StateError(
        'Bluetooth not ready (${last ?? PeripheralReadinessState.unknown})');
  }

  String _generatePin() {
    final n = Random.secure().nextInt(9000) + 1000;
    return n.toString();
  }
}
