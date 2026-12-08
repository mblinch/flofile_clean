import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where Tag → FTP keeps the photos it copies off the card.
///
/// Phone: `<app Documents>/TagToFTP/YYYY-MM-DD/` — visible in Files /
/// file managers, and the date-first names sort in date order.
/// Desktop: whatever folder the user picks; the last pick is remembered.
class TagToFtpStorage {
  TagToFtpStorage._();

  static const rootFolderName = 'TagToFTP';
  static const _lastDesktopFolderKey = 'tag_to_ftp_last_desktop_folder';

  /// `YYYY-MM-DD` with zero padding so names sort the same as dates.
  static String datedFolderName(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Creates and returns `TagToFTP/<today>` under the phone's app documents.
  static Future<String> ensurePhoneDatedFolder({DateTime? now}) async {
    final base = await _phoneDocumentsRoot();
    final dir = Directory(
      p.join(base.path, rootFolderName, datedFolderName(now ?? DateTime.now())),
    );
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  /// `TagToFTP/<today>` inside the cloud folder (always `/`-separated).
  static String cloudSubfolder({DateTime? now}) =>
      '$rootFolderName/${datedFolderName(now ?? DateTime.now())}';

  /// `TagToFTP/<today>` for display, before the folder exists.
  static String phoneDatedLabel({DateTime? now}) =>
      '$rootFolderName/${datedFolderName(now ?? DateTime.now())}';

  static Future<String?> lastDesktopFolder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString(_lastDesktopFolderKey);
      if (path == null || path.isEmpty) return null;
      return await Directory(path).exists() ? path : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> rememberDesktopFolder(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastDesktopFolderKey, path);
    } catch (_) {}
  }

  static Future<Directory> _phoneDocumentsRoot() async {
    if (Platform.isAndroid) {
      // Same place FloFile/ lives — readable under Android/data/<pkg>/files.
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    }
    return getApplicationDocumentsDirectory();
  }
}
