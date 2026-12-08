import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/native_file_picker.dart';

/// Tag → FTP "Also save to" folder — usually inside Dropbox or Google Drive.
///
/// - iOS: a folder picked in Files (Dropbox / Google Drive File Provider),
///   kept as a security-scoped bookmark; native code writes into it.
/// - Android: a Storage Access Framework folder tree, kept as a persisted
///   permission; native code writes into it.
/// - Desktop: a plain folder (e.g. ~/Dropbox or the Google Drive folder);
///   the desktop sync client uploads it.
///
/// The cloud app does the uploading; Flo File only writes the files.
class CloudFolderService {
  CloudFolderService._();

  static const _channel = MethodChannel('caption_writer/cloud_folder');
  static const _desktopPathKey = 'cloud_folder_desktop_path';

  static bool get _native =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Label for the chosen folder ("Dropbox › Photos"), or null when off.
  static Future<String?> savedName() async {
    if (_native) {
      try {
        return await _channel.invokeMethod<String>('savedName');
      } on MissingPluginException {
        return null;
      }
    }
    final path = await _desktopPath();
    return path == null ? null : labelForPath(path);
  }

  /// Opens the folder picker. Returns the new label, or null if cancelled.
  static Future<String?> pick() async {
    if (_native) {
      return _channel.invokeMethod<String>('pick');
    }
    final prefs = await SharedPreferences.getInstance();
    final picked = await NativeFilePicker.pickDirectory(
      initialDirectory: prefs.getString(_desktopPathKey),
      dialogTitle: 'Choose a folder in Dropbox or Google Drive',
    );
    if (picked == null || picked.isEmpty) return null;
    await prefs.setString(_desktopPathKey, picked);
    return labelForPath(picked);
  }

  static Future<void> clear() async {
    if (_native) {
      await _channel.invokeMethod<void>('clear');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_desktopPathKey);
  }

  /// Copies [paths] into `<cloud folder>/<subfolder>/`. Returns the error per
  /// path that failed (empty map when everything copied). Files already there
  /// with the same size count as copied.
  static Future<Map<String, String>> copyFiles(
    List<String> paths, {
    required String subfolder,
  }) async {
    if (paths.isEmpty) return const {};
    if (_native) {
      final raw = await _channel.invokeMethod<List<dynamic>>('copyFiles', {
        'paths': paths,
        'subfolder': subfolder,
      });
      final failed = <String, String>{};
      for (final item in raw ?? const []) {
        if (item is! Map) continue;
        if (item['ok'] == true) continue;
        final path = item['path']?.toString() ?? '';
        failed[path] = item['error']?.toString() ?? 'Copy failed';
      }
      return failed;
    }

    final root = await _desktopPath();
    if (root == null) {
      return {for (final path in paths) path: 'Choose the cloud folder again'};
    }
    final failed = <String, String>{};
    final dest = Directory(p.joinAll([root, ...p.posix.split(subfolder)]));
    try {
      await dest.create(recursive: true);
    } catch (e) {
      return {for (final path in paths) path: 'Folder: $e'};
    }
    for (final path in paths) {
      try {
        final source = File(path);
        final target = File(p.join(dest.path, p.basename(path)));
        if (await target.exists() &&
            await target.length() == await source.length()) {
          continue;
        }
        await source.copy(target.path);
      } catch (e) {
        failed[path] = e.toString();
      }
    }
    return failed;
  }

  static Future<String?> _desktopPath() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString(_desktopPathKey);
      if (path == null || path.isEmpty) return null;
      return await Directory(path).exists() ? path : null;
    } catch (_) {
      return null;
    }
  }

  /// "Dropbox › Games" / "Google Drive › Games" from a desktop path.
  @visibleForTesting
  static String labelForPath(String path) {
    final name = p.basename(p.normalize(path));
    final lower = path.toLowerCase();
    String? provider;
    if (lower.contains('dropbox')) {
      provider = 'Dropbox';
    } else if (lower.contains('googledrive') ||
        lower.contains('google drive') ||
        lower.contains('my drive')) {
      provider = 'Google Drive';
    } else if (lower.contains('mobile documents') ||
        lower.contains('icloud')) {
      provider = 'iCloud Drive';
    }
    if (provider == null || name.toLowerCase() == provider.toLowerCase()) {
      return provider ?? name;
    }
    return '$provider › $name';
  }
}
