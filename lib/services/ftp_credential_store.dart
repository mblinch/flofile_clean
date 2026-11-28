import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores FTP profile passwords in the OS keychain / credential locker.
///
/// Profile metadata (host, user, paths) stays in SharedPreferences and may sync
/// to Firebase. Passwords never leave the device.
class FtpCredentialStore {
  FtpCredentialStore._();

  static final FtpCredentialStore instance = FtpCredentialStore._();

  static const _keyPrefix = 'ftp_password_';

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock),
    wOptions: WindowsOptions(),
  );

  String _keyFor(String profileName) => '$_keyPrefix$profileName';

  Future<String?> readPassword(String profileName) async {
    final name = profileName.trim();
    if (name.isEmpty) return null;
    try {
      return await _storage.read(key: _keyFor(name));
    } catch (e) {
      debugPrint('[FtpCredentialStore] read failed for "$name": $e');
      return null;
    }
  }

  Future<void> writePassword(String profileName, String password) async {
    final name = profileName.trim();
    if (name.isEmpty) return;
    try {
      if (password.isEmpty) {
        await _storage.delete(key: _keyFor(name));
      } else {
        await _storage.write(key: _keyFor(name), value: password);
      }
    } catch (e) {
      debugPrint('[FtpCredentialStore] write failed for "$name": $e');
      rethrow;
    }
  }

  Future<void> deletePassword(String profileName) async {
    final name = profileName.trim();
    if (name.isEmpty) return;
    try {
      await _storage.delete(key: _keyFor(name));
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
