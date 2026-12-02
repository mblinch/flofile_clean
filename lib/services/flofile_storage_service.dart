import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// App-owned Flo File working folder for mobile (not the system Photos library).
///
/// Does **not** appear in the Apple/Google Photos apps — only in Files / a
/// file manager under the app’s shared documents area.
///
/// - **iOS:** `On My iPhone/iPad → Flo File → FloFile/` (Files app when
///   `UIFileSharingEnabled` is on).
/// - **Android:** under app-specific storage (`getExternalStorageDirectory`
///   when available, else app documents), as `FloFile/`.
///
/// Session photos live under `FloFile/games/YYYY-MM-DD Matchup/` so shoots
/// sort by date in Files.
///
/// Desktop keeps user-picked folders; this helper is for iOS/Android defaults.
class FloFileStorage {
  FloFileStorage._();

  /// Session images + card ingest land here, inside the app Documents root.
  static const folderName = 'FloFile';

  /// Dated game folders live under `FloFile/games/`.
  static const gamesFolderName = 'games';

  static bool get isMobilePlatform =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Creates `FloFile/` under the platform app documents root if needed.
  ///
  /// Returns the absolute path to that directory.
  static Future<String> ensureRoot() async {
    final base = await _platformDocumentsRoot();
    final flo = Directory(p.join(base.path, folderName));
    if (!await flo.exists()) {
      await flo.create(recursive: true);
    }
    return flo.path;
  }

  /// Creates `FloFile/games/` if needed. Returns its absolute path.
  static Future<String> ensureGamesRoot() async {
    final flo = await ensureRoot();
    final games = Directory(p.join(flo, gamesFolderName));
    if (!await games.exists()) {
      await games.create(recursive: true);
    }
    return games.path;
  }

  /// `YYYY-MM-DD Home vs Away` (or a single team) — date-first so Files sorts.
  static String gameFolderName({
    required DateTime date,
    required String homeTeam,
    String awayTeam = '',
  }) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    final stamp = '$y-$m-$d';
    final home = sanitizeFolderSegment(homeTeam);
    final away = sanitizeFolderSegment(awayTeam);
    if (home.isEmpty && away.isEmpty) return stamp;
    if (away.isEmpty) return '$stamp $home';
    if (home.isEmpty) return '$stamp $away';
    return '$stamp $home vs $away';
  }

  /// Strip characters that break folder names on iOS/Android/macOS.
  static String sanitizeFolderSegment(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Keep names readable in Files; truncate extreme lengths.
    if (s.length > 80) s = s.substring(0, 80).trim();
    return s;
  }

  /// Creates `FloFile/games/<date> <matchup>/` if needed and returns its path.
  static Future<String> ensureGameFolder({
    required DateTime date,
    required String homeTeam,
    String awayTeam = '',
  }) async {
    final games = await ensureGamesRoot();
    final name = gameFolderName(
      date: date,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
    );
    final dir = Directory(p.join(games, name));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  /// True when [path] is the FloFile root or the shared `games/` container
  /// (not a specific dated game folder).
  static Future<bool> isFloFileManagedRoot(String path) async {
    final normalized = _normalize(path);
    if (normalized.isEmpty) return false;
    final flo = _normalize(await ensureRoot());
    final games = _normalize(p.join(flo, gamesFolderName));
    return normalized == flo || normalized == games;
  }

  /// True when [path] is inside `FloFile/games/` (a dated game folder or the
  /// games root itself).
  static Future<bool> isUnderGames(String path) async {
    final normalized = _normalize(path);
    if (normalized.isEmpty) return false;
    final games = _normalize(await ensureGamesRoot());
    if (normalized == games) return true;
    final prefix = '$games${Platform.pathSeparator}';
    return normalized.startsWith(prefix);
  }

  static String _normalize(String path) {
    var normalized = p.normalize(path.trim());
    if (normalized.length > 1 &&
        (normalized.endsWith('/') || normalized.endsWith('\\'))) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static Future<Directory> _platformDocumentsRoot() async {
    if (Platform.isAndroid) {
      // App-specific external files dir — readable via file managers under
      // Android/data/<package>/files without broad storage permission.
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    }
    return getApplicationDocumentsDirectory();
  }
}
