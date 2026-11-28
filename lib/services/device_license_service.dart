import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/billing_config.dart';
import 'auth_service.dart';
import 'billing_models.dart';

/// Registers this install against the account seat limits.
class DeviceLicenseService {
  DeviceLicenseService._();
  static final DeviceLicenseService instance = DeviceLicenseService._();

  static const _deviceIdKey = 'flofile_device_id';
  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock),
    wOptions: WindowsOptions(),
  );

  String? _cachedDeviceId;

  static bool get isAvailable => Firebase.apps.isNotEmpty;

  String get platformWire {
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    if (Platform.isLinux) return 'linux';
    return 'desktop';
  }

  String get deviceDisplayName {
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isWindows) return 'Windows PC';
    if (Platform.isIOS) return 'iPhone / iPad';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isLinux) return 'Linux';
    return 'Desktop';
  }

  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null) return _cachedDeviceId!;
    try {
      final fromSecure = await _secure.read(key: _deviceIdKey);
      if (fromSecure != null && fromSecure.isNotEmpty) {
        _cachedDeviceId = fromSecure;
        return fromSecure;
      }
    } catch (e) {
      debugPrint('[DeviceLicense] secure read: $e');
    }

    final prefs = await SharedPreferences.getInstance();
    final fromPrefs = prefs.getString(_deviceIdKey);
    if (fromPrefs != null && fromPrefs.isNotEmpty) {
      _cachedDeviceId = fromPrefs;
      try {
        await _secure.write(key: _deviceIdKey, value: fromPrefs);
      } catch (_) {}
      return fromPrefs;
    }

    final id = const Uuid().v4();
    _cachedDeviceId = id;
    try {
      await _secure.write(key: _deviceIdKey, value: id);
    } catch (_) {}
    await prefs.setString(_deviceIdKey, id);
    return id;
  }

  /// Call after sign-in. Soft-fails when Functions are unreachable.
  Future<DeviceRegisterResult> registerThisDevice() async {
    if (!isAvailable || !AuthService.instance.isSignedIn) {
      return DeviceRegisterResult.skipped('Not signed in');
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return DeviceRegisterResult.skipped('No uid');

    final deviceId = await getOrCreateDeviceId();
    try {
      final callable = FirebaseFunctions.instance.httpsCallable(
        'registerDevice',
      );
      final result = await callable.call(<String, dynamic>{
        'deviceId': deviceId,
        'platform': platformWire,
        'name': deviceDisplayName,
      });
      final data = Map<String, dynamic>.from(result.data as Map? ?? {});
      if (data['ok'] == true) {
        return DeviceRegisterResult.ok(
          deviceId: deviceId,
          created: data['created'] == true,
        );
      }
      return DeviceRegisterResult.rejected(
        message: data['message']?.toString() ?? 'Device limit reached',
        devices: _parseDevices(data['devices'], deviceId),
      );
    } on FirebaseFunctionsException catch (e) {
      debugPrint('[DeviceLicense] register: ${e.code} ${e.message}');
      if (e.code == 'failed-precondition' || e.code == 'resource-exhausted') {
        final details = e.details;
        final map = details is Map
            ? Map<String, dynamic>.from(details)
            : <String, dynamic>{};
        return DeviceRegisterResult.rejected(
          message: e.message ?? 'Device limit reached',
          devices: _parseDevices(map['devices'], deviceId),
        );
      }
      return DeviceRegisterResult.failed(e.message ?? e.code);
    } catch (e) {
      debugPrint('[DeviceLicense] register failed: $e');
      return DeviceRegisterResult.failed(e.toString());
    }
  }

  Future<List<LicensedDevice>> listDevices() async {
    if (!isAvailable || !AuthService.instance.isSignedIn) return const [];
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const [];
    final thisId = await getOrCreateDeviceId();
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('devices')
        .get();
    return snap.docs
        .map((d) => LicensedDevice.fromMap(d.id, d.data(), thisDeviceId: thisId))
        .toList()
      ..sort((a, b) {
        if (a.isThisDevice != b.isThisDevice) {
          return a.isThisDevice ? -1 : 1;
        }
        return (b.lastSeenAt ?? DateTime(0))
            .compareTo(a.lastSeenAt ?? DateTime(0));
      });
  }

  Future<bool> deactivateDevice(String deviceId) async {
    if (!isAvailable || !AuthService.instance.isSignedIn) return false;
    try {
      final callable = FirebaseFunctions.instance.httpsCallable(
        'deactivateDevice',
      );
      await callable.call(<String, dynamic>{'deviceId': deviceId});
      return true;
    } catch (e) {
      debugPrint('[DeviceLicense] deactivate failed: $e');
      return false;
    }
  }

  List<LicensedDevice> _parseDevices(Object? raw, String thisId) {
    if (raw is! List) return const [];
    final out = <LicensedDevice>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = map['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      out.add(LicensedDevice.fromMap(id, map, thisDeviceId: thisId));
    }
    return out;
  }

  static String seatSummary(List<LicensedDevice> devices) {
    final active = devices.where((d) => d.active).toList();
    final desktop = active
        .where((d) => d.kind == DevicePlatformKind.desktop)
        .length;
    final ios =
        active.where((d) => d.kind == DevicePlatformKind.ios).length;
    final android =
        active.where((d) => d.kind == DevicePlatformKind.android).length;
    return 'Computers $desktop/$kMaxDesktopDevices · '
        'iOS $ios/$kMaxIosDevices · '
        'Android $android/$kMaxAndroidDevices';
  }
}

class DeviceRegisterResult {
  const DeviceRegisterResult._({
    required this.kind,
    this.deviceId,
    this.created = false,
    this.message,
    this.devices = const [],
  });

  final _DeviceRegisterKind kind;
  final String? deviceId;
  final bool created;
  final String? message;
  final List<LicensedDevice> devices;

  factory DeviceRegisterResult.ok({
    required String deviceId,
    required bool created,
  }) =>
      DeviceRegisterResult._(
        kind: _DeviceRegisterKind.ok,
        deviceId: deviceId,
        created: created,
      );

  factory DeviceRegisterResult.skipped(String message) =>
      DeviceRegisterResult._(
        kind: _DeviceRegisterKind.skipped,
        message: message,
      );

  factory DeviceRegisterResult.rejected({
    required String message,
    List<LicensedDevice> devices = const [],
  }) =>
      DeviceRegisterResult._(
        kind: _DeviceRegisterKind.rejected,
        message: message,
        devices: devices,
      );

  factory DeviceRegisterResult.failed(String message) =>
      DeviceRegisterResult._(
        kind: _DeviceRegisterKind.failed,
        message: message,
      );

  bool get isOk => kind == _DeviceRegisterKind.ok;
  bool get isRejected => kind == _DeviceRegisterKind.rejected;
}

enum _DeviceRegisterKind { ok, skipped, rejected, failed }
