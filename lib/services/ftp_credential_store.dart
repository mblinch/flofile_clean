import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores FTP profile passwords in the OS keychain / credential locker.
///
/// Profile metadata (host, user, paths) stays in SharedPreferences on this
/// device only. Nothing FTP-related is uploaded to Firebase or a sync server.
class FtpCredentialStore {
  FtpCredentialStore._();

  static final FtpCredentialStore instance = FtpCredentialStore._();

  static const _keyPrefix = 'ftp_password_';

  /// Login keychain. Survives an app update.
  ///
  /// The plugin default (`usesDataProtectionKeychain: true`) writes into the
  /// macOS data-protection keychain, which drops items when the app is updated
  /// or re-signed. 2.0.67–2.0.69 used that default, so those passwords are read
  /// back via [_legacyMac] and copied here.
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.first_unlock,
      usesDataProtectionKeychain: false,
    ),
    wOptions: WindowsOptions(),
  );

  static const FlutterSecureStorage _legacyMac = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.first_unlock,
      usesDataProtectionKeychain: true,
    ),
  );

  String _keyFor(String profileName) => '$_keyPrefix$profileName';

  Future<String?> readPassword(String profileName) async {
    final name = profileName.trim();
    if (name.isEmpty) return null;
    final key = _keyFor(name);
    try {
      final primary = await _storage.read(key: key);
      if (primary != null && primary.isNotEmpty) return primary;
    } catch (e) {
      debugPrint('[FtpCredentialStore] read failed for "$name": $e');
    }
    if (!Platform.isMacOS) return null;
    try {
      final legacy = await _legacyMac.read(key: key);
      if (legacy == null || legacy.isEmpty) return null;
      try {
        await _storage.write(key: key, value: legacy);
        final copied = await _storage.read(key: key);
        if (copied == legacy) {
          await _legacyMac.delete(key: key);
        }
      } catch (e) {
        debugPrint('[FtpCredentialStore] legacy copy failed for "$name": $e');
      }
      return legacy;
    } catch (e) {
      debugPrint('[FtpCredentialStore] legacy read failed for "$name": $e');
      return null;
    }
  }

  Future<void> writePassword(String profileName, String password) async {
    final name = profileName.trim();
    if (name.isEmpty) return;
    final key = _keyFor(name);
    try {
      if (password.isEmpty) {
        await _storage.delete(key: key);
        if (Platform.isMacOS) {
          await _legacyMac.delete(key: key);
        }
      } else {
        await _storage.write(key: key, value: password);
        final stored = await _storage.read(key: key);
        if (stored != password) {
          throw StateError('Keychain did not return the FTP password');
        }
      }
    } catch (e) {
      debugPrint('[FtpCredentialStore] write failed for "$name": $e');
      rethrow;
    }
  }

  Future<void> deletePassword(String profileName) async {
    final name = profileName.trim();
    if (name.isEmpty) return;
    final key = _keyFor(name);
    try {
      await _storage.delete(key: key);
      if (Platform.isMacOS) {
        await _legacyMac.delete(key: key);
      }
    } catch (e) {
      debugPrint('[FtpCredentialStore] delete failed for "$name": $e');
    }
  }

  /// Drop passwords for profile names that no longer exist.
  Future<void> retainOnly(Iterable<String> profileNames) async {
    final keep = profileNames.map((n) => n.trim()).where((n) => n.isNotEmpty).toSet();
    try {
      final all = await _storage.readAll();
      for (final key in all.keys) {
        if (!key.startsWith(_keyPrefix)) continue;
        final name = key.substring(_keyPrefix.length);
        if (!keep.contains(name)) {
          await _storage.delete(key: key);
        }
      }
    } catch (e) {
      debugPrint('[FtpCredentialStore] retainOnly failed: $e');
    }
  }

  /// Cloud snapshot merged onto this device's profiles.
  ///
  /// Non-empty local host / user / path fields win over a blank cloud value.
  /// A password already on this device wins. A password that only exists in an
  /// older cloud backup (from before passwords stayed on-device) is kept so an
  /// update does not throw away the only remaining copy.
  static Map<String, Map<String, dynamic>> mergeProfiles({
    required Map<String, Map<String, dynamic>> local,
    required Map<String, Map<String, dynamic>> cloud,
  }) {
    const textFields = [
      'host',
      'username',
      'remotePath',
      'renameAs',
      'duplicateFolder',
    ];
    final merged = <String, Map<String, dynamic>>{};
    for (final name in {...cloud.keys, ...local.keys}) {
      final cloudData = cloud[name];
      final localData = local[name];
      if (cloudData == null) {
        merged[name] = Map<String, dynamic>.from(localData!);
        continue;
      }
      if (localData == null) {
        merged[name] = Map<String, dynamic>.from(cloudData);
        continue;
      }
      final data = Map<String, dynamic>.from(cloudData);
      for (final field in textFields) {
        final cloudVal = data[field]?.toString().trim() ?? '';
        final localVal = localData[field]?.toString().trim() ?? '';
        if (cloudVal.isEmpty && localVal.isNotEmpty) {
          data[field] = localData[field];
        }
      }
      if (data['port'] == null && localData['port'] != null) {
        data['port'] = localData['port'];
      }
      if (data['passiveMode'] == null && localData['passiveMode'] != null) {
        data['passiveMode'] = localData['passiveMode'];
      }
      final localPassword = localData['password']?.toString() ?? '';
      final cloudPassword = cloudData['password']?.toString() ?? '';
      data.remove('password');
      if (localPassword.isNotEmpty) {
        data['password'] = localPassword;
      } else if (cloudPassword.isNotEmpty) {
        data['password'] = cloudPassword;
      }
      merged[name] = data;
    }
    return merged;
  }

  /// Copy of [profiles] with password fields removed (safe for cloud sync).
  static Map<String, Map<String, dynamic>> stripPasswords(
    Map<String, Map<String, dynamic>> profiles,
  ) {
    return profiles.map((name, data) {
      final copy = Map<String, dynamic>.from(data);
      copy.remove('password');
      return MapEntry(name, copy);
    });
  }
}
