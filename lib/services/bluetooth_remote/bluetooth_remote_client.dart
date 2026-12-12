import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:universal_ble/universal_ble.dart';

import '../auth_service.dart';
import '../preferences_service.dart';
import 'remote_protocol.dart';
import 'wheel_categories.dart';

class RemoteHostCandidate {
  const RemoteHostCandidate({
    required this.device,
    required this.name,
    required this.pinHint,
  });

  final BleDevice device;
  final String name;
  final String? pinHint;
}

/// Phone BLE central: scans for FloFile hosts and sends remote commands.
///
/// Shared singleton so the start hub can pair in the background and the Remote
/// page reuses the same live connection.
class BluetoothRemoteClient extends ChangeNotifier {
  BluetoothRemoteClient._();
  static final BluetoothRemoteClient instance = BluetoothRemoteClient._();

  /// Prefer [instance]. Kept for call sites that still construct a client.
  factory BluetoothRemoteClient() => instance;

  final List<RemoteHostCandidate> hosts = [];
  RemoteSessionState session = RemoteSessionState.empty;

  bool scanning = false;
  bool connecting = false;
  bool connected = false;
  bool authed = false;
  String? status;
  String? lastError;
  String? connectedName;
  DateTime? lastStateAt;

  BleDevice? _device;
  BleCharacteristic? _rx;
  BleCharacteristic? _tx;
  StreamSubscription<BleDevice>? _scanSub;
  StreamSubscription<Uint8List>? _txSub;
  StreamSubscription<bool>? _connSub;
  String? _expectedPin;
  final _assembler = RemoteChunkAssembler();

  /// True while [reconnectToRememberedHost] is actively scanning / connecting.
  bool _reconnectBusy = false;
  DateTime? _lastReconnectAttemptAt;
  Timer? _presenceWatch;
  int _presenceWatchGen = 0;

  bool get isPhoneRemotePlatform {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
  }

  /// Live pair — phone remote is authed against a desktop host.
  bool get isPairedLive => connected && authed;

  /// Foreground presence watch is running (periodic reconnect while unpaired).
  bool get isPresenceWatchActive => _presenceWatch != null;

  /// Requests Bluetooth access and waits until the system has a definite answer.
  ///
  /// On iOS the permission sheet is tied to CoreBluetooth — ask via
  /// [Permission.bluetooth] first, then touch the adapter and poll until
  /// availability leaves [AvailabilityState.unknown] (sheet dismissed).
  Future<bool> ensurePermissions() async {
    if (kIsWeb) return false;

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await UniversalBle.requestPermissions();
      } catch (_) {}
      final scan = await Permission.bluetoothScan.request();
      final connect = await Permission.bluetoothConnect.request();
      if (!scan.isGranted || !connect.isGranted) {
        lastError = 'Bluetooth permission denied';
        notifyListeners();
        return false;
      }
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      // Must await the system sheet before any CB / scan work (or the rocket
      // would animate behind the dialog).
      try {
        await Permission.bluetooth.request();
      } catch (_) {}
      try {
        await UniversalBle.requestPermissions();
      } catch (_) {}
    } else {
      try {
        await UniversalBle.requestPermissions();
      } catch (_) {}
    }

    AvailabilityState? state;
    try {
      state = await UniversalBle.getBluetoothAvailabilityState();
      for (var i = 0; i < 100 && state == AvailabilityState.unknown; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        state = await UniversalBle.getBluetoothAvailabilityState();
      }
    } catch (e) {
      lastError = 'Bluetooth unavailable: $e';
      notifyListeners();
      return false;
    }

    if (state != AvailabilityState.poweredOn) {
      lastError = 'Turn Bluetooth on';
      notifyListeners();
      return false;
    }
    return true;
  }

  Future<void> startScan(
      {Duration timeout = const Duration(seconds: 12)}) async {
    if (!await ensurePermissions()) return;
    await stopScan();
    hosts.clear();
    scanning = true;
    status = 'Scanning for FloFile…';
    lastError = null;
    notifyListeners();

    UniversalBle.onScanResult = (device) {
      final name = (device.name ?? '').trim();
      final pin = FlofileRemoteBle.pinFromAdvertiseName(name);
      final hasService = device.services.any(
        (u) => u.toLowerCase() == FlofileRemoteBle.serviceUuid.toLowerCase(),
      );
      if (pin == null &&
          !hasService &&
          !name.toUpperCase().startsWith(FlofileRemoteBle.advertisePrefix)) {
        return;
      }
      final existing =
          hosts.indexWhere((h) => h.device.deviceId == device.deviceId);
      final candidate = RemoteHostCandidate(
        device: device,
        name: name.isEmpty ? 'FloFile' : name,
        pinHint: pin,
      );
      if (existing < 0) {
        hosts.add(candidate);
        notifyListeners();
      } else if (hosts[existing].name != candidate.name) {
        hosts[existing] = candidate;
        notifyListeners();
      }
    };

    try {
      // Service UUID only — Windows cannot set a custom localName, so a name
      // prefix filter would hide those hosts.
      await UniversalBle.startScan(
        scanFilter: ScanFilter(
          withServices: [FlofileRemoteBle.serviceUuid],
        ),
        skipDuplicates: true,
      );
    } catch (_) {
      try {
        await UniversalBle.startScan(skipDuplicates: true);
      } catch (e2) {
        lastError = e2.toString();
        status = 'Scan failed';
        scanning = false;
        notifyListeners();
        return;
      }
    }

    final scanGen = _presenceWatchGen;
    unawaited(() async {
      await Future<void>.delayed(timeout);
      if (!scanning || scanGen != _presenceWatchGen) return;
      await stopScan();
      if (isPairedLive || connecting) return;
      status = hosts.isEmpty ? 'No hosts found' : 'Select a host';
      notifyListeners();
    }());
  }

  Future<void> stopScan() async {
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
    UniversalBle.onScanResult = null;
    await _scanSub?.cancel();
    _scanSub = null;
    scanning = false;
  }

  Future<void> connect(RemoteHostCandidate host, {required String pin}) async {
    await disconnect();
    await stopScan();

    connecting = true;
    connected = false;
    authed = false;
    _expectedPin = pin.trim();
    connectedName = host.name;
    status = 'Connecting…';
    lastError = null;
    session = RemoteSessionState.empty;
    notifyListeners();

    try {
      _device = host.device;
      _connSub = _device!.connectionStream.listen((isConnected) {
        if (!isConnected && connected) {
          connected = false;
          authed = false;
          status = 'Disconnected';
          notifyListeners();
          // Presence watch (hub / Remote / resume) will retry while foregrounded.
          if (_presenceWatch != null) {
            unawaited(reconnectToRememberedHost());
          }
        }
      });

      await _device!.connect();
      await _device!.discoverServices();
      _rx = await _device!.getCharacteristic(
        FlofileRemoteBle.rxCharacteristicUuid,
        service: FlofileRemoteBle.serviceUuid,
      );
      _tx = await _device!.getCharacteristic(
        FlofileRemoteBle.txCharacteristicUuid,
        service: FlofileRemoteBle.serviceUuid,
      );

      await _tx!.notifications.subscribe();
      _txSub = _tx!.onValueReceived.listen(_onTxValue);

      connected = true;
      connecting = false;
      status = 'Authenticating…';
      notifyListeners();

      await send(
        RemoteCommand.hello(
          _expectedPin!,
          deviceName: await _localDeviceLabel(),
        ),
      );
    } catch (e) {
      connecting = false;
      connected = false;
      lastError = e.toString();
      status = 'Connection failed';
      await disconnect();
      notifyListeners();
    }
  }

  static const _deviceInfoChannel = MethodChannel('caption_writer/device_info');

  /// Best-effort friendly name for the phone/remote shown on the desktop host.
  Future<String> _localDeviceLabel() async {
    String? prettify(String? raw) {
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

    bool useful(String? raw) {
      final name = prettify(raw);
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

    Future<void> remember(String label) async {
      try {
        final prefs = await PreferencesService.getInstance();
        await prefs.saveBluetoothRemoteDeviceLabel(label);
      } catch (_) {}
    }

    String? fromPersonName(String? raw) {
      final person = (raw ?? '').trim();
      if (person.isEmpty) return null;
      final first = person.split(RegExp(r'\s+')).first.trim();
      if (first.isEmpty || first.length > 24) return null;
      final possessive =
          first.toLowerCase().endsWith('s') ? "$first'" : "$first's";
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return '$possessive iPhone';
      }
      if (defaultTargetPlatform == TargetPlatform.android) {
        return '$possessive phone';
      }
      return '$possessive device';
    }

    // 1) Native user-assigned name (iOS entitlement) / device_info_plus.
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final native = prettify(
          await _deviceInfoChannel.invokeMethod<String>('getUserDeviceName'),
        );
        if (useful(native)) {
          await remember(native!);
          return native;
        }
      }
      final plugin = DeviceInfoPlugin();
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = await plugin.iosInfo;
        final name = prettify(ios.name);
        if (useful(name)) {
          await remember(name!);
          return name;
        }
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        final android = await plugin.androidInfo;
        final name = prettify(
          android.name.trim().isNotEmpty ? android.name : android.model,
        );
        if (useful(name)) {
          await remember(name!);
          return name;
        }
        final model = prettify(android.model);
        if (model != null && model.isNotEmpty) {
          await remember(model);
          return model;
        }
      } else if (defaultTargetPlatform == TargetPlatform.macOS) {
        final mac = await plugin.macOsInfo;
        final name = prettify(mac.computerName);
        if (useful(name)) {
          await remember(name!);
          return name;
        }
      }
    } catch (_) {}

    // 2) Hostname — often "Marks-iPhone" when UIDevice name is locked down.
    try {
      final host = prettify(Platform.localHostname);
      if (useful(host)) {
        await remember(host!);
        return host;
      }
    } catch (_) {}

    // 3) Previously saved good label from this phone.
    try {
      final prefs = await PreferencesService.getInstance();
      final remembered = prettify(await prefs.getBluetoothRemoteDeviceLabel());
      if (useful(remembered)) return remembered!;
    } catch (_) {}

    // 4) Signed-in account → "Mark's iPhone".
    try {
      final user = AuthService.instance.currentUser;
      final fromAuth = fromPersonName(user?.displayName) ??
          fromPersonName(user?.email?.split('@').first);
      if (useful(fromAuth)) {
        await remember(fromAuth!);
        return fromAuth;
      }
    } catch (_) {}

    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'iPhone';
      case TargetPlatform.android:
        return 'Android';
      default:
        return 'Phone';
    }
  }

  void _applyHostNameFromSession() {
    final host = session.hostName.trim();
    if (FlofileRemoteBle.isUsefulHostDisplayName(host) &&
        connectedName != host) {
      connectedName = host;
      if (authed && _expectedPin != null) {
        unawaited(_rememberPairing(_expectedPin!, host));
      }
    }
  }

  void _onTxValue(Uint8List value) {
    final raw = decodeRemoteMessage(value);
    if (raw == null) return;
    final json = _assembler.take(raw);
    if (json == null) return;
    final type = json['t']?.toString();
    if (type == 'state') {
      session = _applyHolds(RemoteSessionState.fromJson(json));
      lastStateAt = DateTime.now();
      _applyHostNameFromSession();
      notifyListeners();
    } else if (type == 'patch') {
      session = _applyHolds(session.applyPatch(json));
      lastStateAt = DateTime.now();
      _applyHostNameFromSession();
      notifyListeners();
    } else if (type == 'ack') {
      final ack = RemoteAck.fromJson(json);
      if (!ack.ok) {
        lastError = ack.error;
        if ((ack.error ?? '').toLowerCase().contains('pin')) {
          authed = false;
          status = 'Bad PIN';
        }
      } else if (!authed && _expectedPin != null) {
        authed = true;
        status = 'Connected';
        final fromAck = (ack.hostName ?? '').trim();
        if (FlofileRemoteBle.isUsefulHostDisplayName(fromAck)) {
          connectedName = fromAck;
          session = session.copyWithHostName(fromAck);
        }
        final label = FlofileRemoteBle.isUsefulHostDisplayName(connectedName)
            ? connectedName
            : FlofileRemoteBle.isUsefulHostDisplayName(session.hostName)
                ? session.hostName.trim()
                : FlofileRemoteBle.isUsefulHostDisplayName(fromAck)
                    ? fromAck
                    : null;
        unawaited(_rememberPairing(_expectedPin!, label));
      }
      notifyListeners();
    }
  }

  Future<void> _rememberPairing(String pin, String? hostName) async {
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.saveBluetoothRemoteRememberedPairing(
        pin: pin,
        hostName: hostName,
      );
    } catch (_) {}
  }

  Future<({String? pin, String? hostName})> loadRememberedPairing() async {
    final prefs = await PreferencesService.getInstance();
    return (
      pin: await prefs.getBluetoothRemoteRememberedPin(),
      hostName: await prefs.getBluetoothRemoteRememberedHostName(),
    );
  }

  Future<bool> hasRememberedPairing() async {
    final remembered = await loadRememberedPairing();
    return (remembered.pin ?? '').trim().length == 4;
  }

  Future<void> forgetRememberedPairing() async {
    final prefs = await PreferencesService.getInstance();
    await prefs.clearBluetoothRemoteRememberedPairing();
  }

  /// Best matching remembered host from the current [hosts] scan list.
  RemoteHostCandidate? findRememberedHost({
    required String pin,
    String? hostName,
  }) {
    if (hosts.isEmpty) return null;
    final rememberedName = (hostName ?? '').trim().toUpperCase();
    for (final h in hosts) {
      if (h.pinHint == pin) return h;
      if (rememberedName.isNotEmpty &&
          h.name.trim().toUpperCase() == rememberedName) {
        return h;
      }
    }
    if (hosts.length == 1) return hosts.first;
    return null;
  }

  /// Scan (if needed) and connect to the remembered desktop while both apps
  /// are in the foreground. Coalesces overlapping calls; no-ops without a PIN.
  Future<bool> reconnectToRememberedHost({
    Duration cooldown = const Duration(seconds: 2),
    Duration scanTimeout = const Duration(seconds: 12),
  }) async {
    if (isPairedLive || connecting) return isPairedLive;
    if (_reconnectBusy) return false;

    final now = DateTime.now();
    if (_lastReconnectAttemptAt != null &&
        now.difference(_lastReconnectAttemptAt!) < cooldown) {
      return false;
    }

    final remembered = await loadRememberedPairing();
    final pin = (remembered.pin ?? '').trim();
    if (pin.length != 4) return false;

    _reconnectBusy = true;
    _lastReconnectAttemptAt = now;
    try {
      var host = findRememberedHost(pin: pin, hostName: remembered.hostName);
      if (host == null) {
        if (!scanning) {
          await startScan(timeout: scanTimeout);
        }
        final deadline = DateTime.now().add(scanTimeout);
        while (
            DateTime.now().isBefore(deadline) && !isPairedLive && !connecting) {
          host = findRememberedHost(pin: pin, hostName: remembered.hostName);
          if (host != null) break;
          if (!scanning) break;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (host == null || isPairedLive || connecting) {
        return isPairedLive;
      }
      await connect(host, pin: pin);
      return isPairedLive;
    } finally {
      _reconnectBusy = false;
    }
  }

  /// While FloFile is foregrounded, periodically look for the remembered
  /// desktop if we are not already paired. Stops on [stopPresenceWatch].
  void startPresenceWatch({
    Duration interval = const Duration(seconds: 8),
  }) {
    if (_presenceWatch != null) return;
    _presenceWatchGen++;
    _presenceWatch = Timer.periodic(interval, (_) {
      if (isPairedLive || connecting || _reconnectBusy) return;
      unawaited(reconnectToRememberedHost());
    });
    // Kick immediately so the tile updates without waiting for the first tick.
    unawaited(reconnectToRememberedHost(cooldown: Duration.zero));
  }

  void stopPresenceWatch({bool stopScanning = true}) {
    _presenceWatch?.cancel();
    _presenceWatch = null;
    _presenceWatchGen++;
    if (stopScanning && !isPairedLive && !connecting) {
      unawaited(stopScan());
    }
  }

  /// Serializes GATT writes so fire-and-forget packets don't collide.
  Future<void> _writeQueue = Future<void>.value();

  Future<void> send(
    RemoteCommand command, {
    bool withResponse = false,
  }) {
    final done = Completer<void>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        await _sendNow(command, withResponse: withResponse);
      } finally {
        if (!done.isCompleted) done.complete();
      }
    }).catchError((Object _) {
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  Future<void> _sendNow(
    RemoteCommand command, {
    required bool withResponse,
  }) async {
    final rx = _rx;
    if (rx == null || !connected) {
      lastError = 'Not connected';
      notifyListeners();
      return;
    }
    // Protocol-level chunks (not raw byte splits) so long captions survive MTU.
    final packets = encodeRemoteMessageChunked(
      command.toJson(),
      maxWireBytes: 180,
    );
    final needResponse = withResponse || packets.length > 1;

    Future<void> writeAll(bool respond) async {
      for (var i = 0; i < packets.length; i++) {
        await rx.write(
          Uint8List.fromList(packets[i]),
          withResponse: respond,
        );
        if (i + 1 < packets.length) {
          await Future<void>.delayed(const Duration(milliseconds: 4));
        }
      }
    }

    try {
      await writeAll(needResponse);
    } catch (e) {
      // Some stacks reject write-without-response; retry once with response.
      if (!needResponse) {
        try {
          await writeAll(true);
          return;
        } catch (e2) {
          lastError = e2.toString();
          notifyListeners();
          return;
        }
      }
      lastError = e.toString();
      notifyListeners();
    }
  }

  /// Instant UI toggle; host [selectPlayer] also toggles (tap again = off).
  Future<void> selectPlayer(String code) {
    final codes = List<String>.from(session.selectedCodes);
    if (codes.contains(code)) {
      codes.remove(code);
    } else {
      codes.add(code);
    }
    session = session.copyWith(selectedCodes: codes);
    _holdCodeMembership(code, codes.contains(code));
    notifyListeners();
    return send(RemoteCommand.player(code));
  }

  Future<void> togglePlayerPin(String code) =>
      send(RemoteCommand.playerPin(code));

  /// Toggle a coaching-staff Also chip (`h:headCoach`).
  Future<void> toggleStaff(String code) {
    final codes = List<String>.from(session.selectedStaffCodes);
    if (codes.contains(code)) {
      codes.remove(code);
    } else {
      codes.add(code);
    }
    session = session.copyWith(selectedStaffCodes: codes);
    final wantStaff = codes.contains(code);
    _hold(
      'staff:$code',
      matches: (s) => s.selectedStaffCodes.contains(code) == wantStaff,
      apply: (s) {
        final next = List<String>.from(s.selectedStaffCodes)..remove(code);
        if (wantStaff) next.add(code);
        return s.copyWith(selectedStaffCodes: next);
      },
    );
    notifyListeners();
    return send(RemoteCommand.staff(code));
  }

  /// Toggle Players / Team / Teams (`h:players` / `h:name` / `h:teammates`).
  Future<void> toggleAlso(String code) {
    final isHome = code.startsWith('h:');
    final kind = code.contains(':') ? code.split(':').last : '';
    final current =
        List<String>.from(isHome ? session.alsoHome : session.alsoAway);
    if (current.contains(kind)) {
      current.remove(kind);
    } else {
      current.add(kind);
    }
    session = isHome
        ? session.copyWith(alsoHome: current)
        : session.copyWith(alsoAway: current);
    final wantAlso = current.contains(kind);
    _hold(
      'also:$code',
      matches: (s) =>
          (isHome ? s.alsoHome : s.alsoAway).contains(kind) == wantAlso,
      apply: (s) {
        final next = List<String>.from(isHome ? s.alsoHome : s.alsoAway)
          ..remove(kind);
        if (wantAlso) next.add(kind);
        return isHome ? s.copyWith(alsoHome: next) : s.copyWith(alsoAway: next);
      },
    );
    notifyListeners();
    return send(RemoteCommand.also(code));
  }

  Future<void> selectVerb(String key) {
    // Tap again on the active verb → clear (same as roster tiles).
    if (session.selectedVerb == key) {
      session = session.copyWith(clearSelectedVerb: true);
      _holdVerb(null);
      notifyListeners();
      return send(RemoteCommand.verb(key));
    }
    // Catalog pick clears the custom phrase (host stashes lastCustomVerb).
    final custom = session.customVerb.trim();
    session = session.copyWith(
      selectedVerb: key,
      customVerb: '',
      lastCustomVerb: custom.isNotEmpty ? custom : session.lastCustomVerb,
    );
    _holdVerb(key);
    notifyListeners();
    return send(RemoteCommand.verb(key));
  }

  Future<void> toggleVerbPin(String key) => send(RemoteCommand.verbPin(key));

  Future<void> toggleVerbFavorite(String key) =>
      send(RemoteCommand.verbFavorite(key));

  Future<void> toggleQuickVerb(String key) {
    final keys = List<String>.from(session.quickVerbs);
    if (!keys.remove(key)) {
      keys.insert(0, key);
      if (keys.length > 10) keys.removeRange(10, keys.length);
    }
    session = session.copyWith(quickVerbs: keys);
    notifyListeners();
    return send(RemoteCommand.verbQuick(key));
  }

  Future<void> setWheelCategories(List<WheelCategory> categories) {
    final cats = categories.take(6).toList(growable: false);
    session = session.copyWith(wheelCategories: cats);
    notifyListeners();
    return send(
      RemoteCommand.setWheelCategories(
        jsonEncode(encodeWheelCategories(cats)),
      ),
    );
  }

  Future<void> clearCaption() => send(RemoteCommand.clear);

  /// Latest caption text waiting to ride the next free BLE write.
  String? _pendingCaption;
  bool _captionSendInFlight = false;

  /// Latest custom verb waiting to ride the next free BLE write.
  String? _pendingCustomVerb;
  bool _customVerbSendInFlight = false;

  Future<void> setCaption(String text) {
    session = session.copyWith(captionPreview: text);
    notifyListeners();
    _pendingCaption = text;
    return _flushPendingCaption();
  }

  Future<void> _flushPendingCaption() async {
    if (_captionSendInFlight) return;
    final text = _pendingCaption;
    if (text == null) return;
    _pendingCaption = null;
    _captionSendInFlight = true;
    try {
      await send(RemoteCommand.setCaption(text));
    } finally {
      _captionSendInFlight = false;
      if (_pendingCaption != null) {
        unawaited(_flushPendingCaption());
      }
    }
  }

  Future<void> setCustomVerb(String text) {
    final trimmed = text.trim();
    session = session.copyWith(
      customVerb: text,
      clearSelectedVerb: trimmed.isNotEmpty,
      lastCustomVerb: trimmed.isNotEmpty ? trimmed : session.lastCustomVerb,
      customVerbPinned: trimmed.isEmpty ? false : session.customVerbPinned,
    );
    notifyListeners();
    // Coalesce keystrokes — only the latest phrase hits the wire.
    _pendingCustomVerb = text;
    return _flushPendingCustomVerb();
  }

  Future<void> _flushPendingCustomVerb() async {
    if (_customVerbSendInFlight) return;
    final text = _pendingCustomVerb;
    if (text == null) return;
    _pendingCustomVerb = null;
    _customVerbSendInFlight = true;
    try {
      await send(RemoteCommand.setCustomVerb(text));
    } finally {
      _customVerbSendInFlight = false;
      if (_pendingCustomVerb != null) {
        unawaited(_flushPendingCustomVerb());
      }
    }
  }

  Future<void> toggleCustomVerbPin() {
    final custom = session.customVerb.trim();
    final last = session.lastCustomVerb.trim();
    if (custom.isEmpty && last.isEmpty) {
      return send(RemoteCommand.toggleCustomVerbPin);
    }
    final phrase = custom.isNotEmpty ? custom : last;
    final nextPinned = !session.customVerbPinned;
    session = session.copyWith(
      customVerb: phrase,
      customVerbPinned: nextPinned,
      lastCustomVerb: phrase,
      clearSelectedVerb: nextPinned,
    );
    notifyListeners();
    return send(RemoteCommand.toggleCustomVerbPin);
  }

  Future<void> useLastCustomVerb() {
    final last = session.lastCustomVerb.trim();
    if (last.isNotEmpty) {
      session = session.copyWith(
        customVerb: last,
        clearSelectedVerb: true,
        customVerbPinned: false,
      );
      notifyListeners();
    }
    return send(RemoteCommand.useLastCustomVerb);
  }

  Future<void> copyCaption() => send(RemoteCommand.copy);
  Future<void> pasteCaption() => send(RemoteCommand.paste);
  Future<void> pasteLastCaption() => send(RemoteCommand.pasteLast);

  Future<void> refreshCaption() {
    session = session.copyWith(
      freeformMode: false,
      captionPreview: '',
      selectedCodes: const [],
      selectedStaffCodes: const [],
      alsoHome: const [],
      alsoAway: const [],
      clearSelectedVerb: true,
      customVerb: '',
      customVerbPinned: false,
    );
    notifyListeners();
    return send(RemoteCommand.refresh);
  }

  Future<void> setFreeform(bool on) {
    session = session.copyWith(freeformMode: on);
    notifyListeners();
    return send(RemoteCommand.setFreeform(on));
  }

  Future<void> selectCaptionHistory(int index) =>
      send(RemoteCommand.historySelect(index));
  Future<void> nextFrame() => send(RemoteCommand.next);
  Future<void> prevFrame() => send(RemoteCommand.prev);
  Future<void> save() => send(RemoteCommand.save);

  /// Save current frame and FTP on the desktop (same as the Mac FTP button).
  Future<void> saveAndFtp() {
    final pinnedCode = pinnedPlayerCodeOrNull;
    final pinnedVerbKey = session.pinnedVerb;
    final keepCustom =
        session.customVerbPinned && session.customVerb.trim().isNotEmpty;
    final nextIndex = session.frameCount <= 0
        ? session.frameIndex
        : (session.frameIndex + 1).clamp(0, session.frameCount - 1);
    session = session.copyWith(
      selectedCodes: [
        if (pinnedCode != null) pinnedCode,
      ],
      selectedVerb: keepCustom ? null : pinnedVerbKey,
      clearSelectedVerb:
          keepCustom || pinnedVerbKey == null || pinnedVerbKey.isEmpty,
      customVerb: keepCustom ? session.customVerb : '',
      captionPreview: '',
      frameIndex: nextIndex,
    );
    notifyListeners();
    return send(RemoteCommand.ftp);
  }

  void _optimisticSaveStep({required bool next}) {
    final before = session.frameIndex;
    final pinnedCode = pinnedPlayerCodeOrNull;
    final pinnedVerbKey = session.pinnedVerb;
    final keepCustom =
        session.customVerbPinned && session.customVerb.trim().isNotEmpty;
    final nextIndex = session.frameCount <= 0
        ? session.frameIndex
        : next
            ? (session.frameIndex + 1).clamp(0, session.frameCount - 1)
            : (session.frameIndex - 1).clamp(0, session.frameCount - 1);
    session = session.copyWith(
      selectedCodes: [
        if (pinnedCode != null) pinnedCode,
      ],
      selectedVerb: keepCustom ? null : pinnedVerbKey,
      clearSelectedVerb:
          keepCustom || pinnedVerbKey == null || pinnedVerbKey.isEmpty,
      customVerb: keepCustom ? session.customVerb : '',
      captionPreview: '',
      frameIndex: nextIndex,
    );
    // Selections from the frame being left no longer apply.
    _holds.clear();
    if (nextIndex != before) {
      final stepped = session;
      // Until the host reports the new frame, stale pushes of the old frame
      // would bounce the remote back to it.
      _hold(
        'frame',
        frameIndex: before,
        matches: (s) => s.frameIndex == nextIndex,
        apply: (s) => s.copyWith(
          frameIndex: stepped.frameIndex,
          selectedCodes: stepped.selectedCodes,
          selectedVerb: stepped.selectedVerb,
          clearSelectedVerb: stepped.selectedVerb == null,
          customVerb: stepped.customVerb,
          captionPreview: stepped.captionPreview,
        ),
      );
    }
    notifyListeners();
  }

  /// Instant Save › feedback: keep only pins, step frame, fire save&next.
  /// Host awaits save and acks failure (shown via [lastError]); state push
  /// restores the real frame if save refused.
  Future<void> saveAndAdvance() {
    _optimisticSaveStep(next: true);
    return send(RemoteCommand.save);
  }

  /// Instant ‹ Save feedback: keep only pins, step back, fire save&prev.
  Future<void> saveAndRetreat() {
    _optimisticSaveStep(next: false);
    return send(RemoteCommand.savePrev);
  }

  String? get pinnedPlayerCodeOrNull {
    final code = (session.pinnedPlayerCode ?? '').trim();
    return code.isEmpty ? null : code;
  }

  /// Tell the desktop the Remote UI is open (enter Big Picture).
  Future<void> notifyRemoteOpen() => send(RemoteCommand.remoteOpen);

  /// Tell the desktop the Remote UI was left; the pair stays up.
  Future<void> notifyRemoteClosed() => send(RemoteCommand.remoteClose);

  /// Tell the desktop which Remote page is showing so it can mirror it.
  Future<void> sendView(RemoteViewState view) => send(RemoteCommand.view(view));

  /// Optimistic taps (player, staff, also, verb, save step) are held over
  /// incoming host state until the host echoes them. A push built before the
  /// host handled the tap would otherwise un-select it for a moment and the
  /// echo would select it again ("ghost" flicker). One hold per [key]; the
  /// newest tap on a key wins. Holds drop on match, on timeout, or when the
  /// host reports a different frame than the one the tap was made on.
  final List<_OptimisticHold> _holds = [];

  void _hold(
    String key, {
    required bool Function(RemoteSessionState s) matches,
    required RemoteSessionState Function(RemoteSessionState s) apply,
    int? frameIndex,
  }) {
    _holds.removeWhere((h) => h.key == key);
    _holds.add(_OptimisticHold(
      key: key,
      matches: matches,
      apply: apply,
      frameIndex: frameIndex ?? session.frameIndex,
      until: DateTime.now().add(const Duration(seconds: 5)),
    ));
  }

  RemoteSessionState _applyHolds(RemoteSessionState incoming) {
    var out = _holdPendingPeriod(incoming);
    if (_holds.isEmpty) return out;
    final now = DateTime.now();
    // In order: the frame hold (if any) is first, so later holds are checked
    // against the frame the phone is actually showing.
    final keep = <_OptimisticHold>[];
    for (final h in _holds) {
      if (now.isAfter(h.until) ||
          out.frameIndex != h.frameIndex ||
          h.matches(out)) {
        continue;
      }
      out = h.apply(out);
      keep.add(h);
    }
    _holds
      ..clear()
      ..addAll(keep);
    return out;
  }

  void _holdCodeMembership(String code, bool want) {
    _hold(
      'player:$code',
      matches: (s) => s.selectedCodes.contains(code) == want,
      apply: (s) {
        final codes = List<String>.from(s.selectedCodes)..remove(code);
        if (want) codes.add(code);
        return s.copyWith(selectedCodes: codes);
      },
    );
  }

  void _holdVerb(String? want) {
    _hold(
      'verb',
      matches: (s) => s.selectedVerb == want,
      apply: (s) => want == null
          ? s.copyWith(clearSelectedVerb: true)
          : s.copyWith(selectedVerb: want, customVerb: ''),
    );
  }

  // Period taps update the phone at once (same rules as the desktop
  // controller); the host's next state push confirms or corrects it.
  void _optimisticPeriod(RemoteSessionState next) {
    session = next;
    _pendingPeriod = next;
    // Long enough to outlast a full roster dump already streaming over BLE
    // (hundreds of chunks); the hold clears as soon as the host echoes the
    // tapped period, so this is only the give-up time.
    _pendingPeriodUntil = DateTime.now().add(const Duration(seconds: 5));
    notifyListeners();
  }

  RemoteSessionState? _pendingPeriod;
  DateTime? _pendingPeriodUntil;

  static bool _samePeriod(RemoteSessionState a, RemoteSessionState b) =>
      a.inning == b.inning &&
      a.timingHalf == b.timingHalf &&
      a.preGame == b.preGame &&
      a.postGame == b.postGame;

  /// Pushes already in flight when the phone tapped a period still carry the
  /// old one; applying them made the highlight flick back and forth. Keep the
  /// tapped period until the host echoes it (or a short timeout passes).
  RemoteSessionState _holdPendingPeriod(RemoteSessionState incoming) {
    final want = _pendingPeriod;
    final until = _pendingPeriodUntil;
    if (want == null || until == null) return incoming;
    if (_samePeriod(incoming, want) || DateTime.now().isAfter(until)) {
      _pendingPeriod = null;
      _pendingPeriodUntil = null;
      return incoming;
    }
    return incoming.copyWith(
      inning: want.inning,
      timingHalf: want.timingHalf,
      clearTimingHalf: want.timingHalf == null,
      preGame: want.preGame,
      postGame: want.postGame,
    );
  }

  Future<void> setInning(int value) {
    _optimisticPeriod(session.copyWith(
      inning: value < 1 ? 1 : value,
      clearTimingHalf: true,
      preGame: false,
      postGame: false,
    ));
    return send(RemoteCommand.setInning(value));
  }

  Future<void> setHalf(String half) {
    _optimisticPeriod(session.copyWith(
      timingHalf: half,
      preGame: false,
      postGame: false,
    ));
    return send(RemoteCommand.setHalf(half));
  }

  Future<void> setQuarterMode(bool quarters) =>
      send(RemoteCommand.setQuarterMode(quarters));

  Future<void> setPre(bool on) {
    _optimisticPeriod(on
        ? session.copyWith(
            preGame: true, postGame: false, clearTimingHalf: true)
        : session.copyWith(preGame: false));
    return send(RemoteCommand.setPre(on));
  }

  Future<void> setPost(bool on) {
    _optimisticPeriod(on
        ? session.copyWith(
            postGame: true, preGame: false, clearTimingHalf: true)
        : session.copyWith(postGame: false));
    return send(RemoteCommand.setPost(on));
  }

  Future<void> disconnect() async {
    await _txSub?.cancel();
    _txSub = null;
    await _connSub?.cancel();
    _connSub = null;
    try {
      await _tx?.notifications.unsubscribe();
    } catch (_) {}
    try {
      await _device?.disconnect();
    } catch (_) {}
    _device = null;
    _rx = null;
    _tx = null;
    connected = false;
    connecting = false;
    authed = false;
    _expectedPin = null;
    connectedName = null;
    lastStateAt = null;
    notifyListeners();
  }

  /// Tear down BLE without disposing the shared [ChangeNotifier].
  Future<void> shutdown() async {
    stopPresenceWatch(stopScanning: false);
    await stopScan();
    await disconnect();
  }

  @override
  void dispose() {
    // Shared singleton — UI pages must not tear this down.
  }
}

class _OptimisticHold {
  const _OptimisticHold({
    required this.key,
    required this.matches,
    required this.apply,
    required this.frameIndex,
    required this.until,
  });

  final String key;
  final bool Function(RemoteSessionState s) matches;
  final RemoteSessionState Function(RemoteSessionState s) apply;
  final int frameIndex;
  final DateTime until;
}
