import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One dated game folder under `FloFile/games/`.
class FloFileGameFolder {
  const FloFileGameFolder({
    required this.path,
    required this.name,
    required this.modified,
    this.photoCount = 0,
  });

  /// Absolute path to the folder.
  final String path;

  /// Folder basename, e.g. `2026-11-30 Toronto Raptors vs Boston Celtics`.
  final String name;

  /// Last modified time from the filesystem.
  final DateTime modified;

  /// Image files directly in this folder (jpg/jpeg/tif/tiff/png).
  final int photoCount;
}

/// Parsed `YYYY-MM-DD Home vs Away` folder basename.
class FloFileGameMatchup {
  const FloFileGameMatchup({
    required this.rawName,
    this.dateStamp,
    this.homeTeam,
    this.awayTeam,
  });

  final String rawName;

  /// `YYYY-MM-DD` when the name starts with a date.
  final String? dateStamp;

  /// Full home team name from the folder (before `vs`).
  final String? homeTeam;

  /// Full away team name from the folder (after `vs`).
  final String? awayTeam;
}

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

  static const _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.tif',
    '.tiff',
    '.png',
  };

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

  /// Parse `YYYY-MM-DD Home vs Away` (or date-only / single team).
  ///
  /// Folder storage keeps **home before away**; UI listings flip that for
  /// display (away @ home).
  static FloFileGameMatchup parseGameFolderName(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return FloFileGameMatchup(rawName: rawName);

    final dateMatch = RegExp(r'^(\d{4}-\d{2}-\d{2})(?:\s+(.*))?$').firstMatch(name);
    if (dateMatch == null) {
      return FloFileGameMatchup(rawName: rawName);
    }
    final stamp = dateMatch.group(1);
    final rest = (dateMatch.group(2) ?? '').trim();
    if (rest.isEmpty) {
      return FloFileGameMatchup(rawName: rawName, dateStamp: stamp);
    }

    final vs = RegExp(r'\s+vs\s+', caseSensitive: false).firstMatch(rest);
    if (vs == null) {
      return FloFileGameMatchup(
        rawName: rawName,
        dateStamp: stamp,
        homeTeam: rest,
      );
    }
    final home = rest.substring(0, vs.start).trim();
    final away = rest.substring(vs.end).trim();
    return FloFileGameMatchup(
      rawName: rawName,
      dateStamp: stamp,
      homeTeam: home.isEmpty ? null : home,
      awayTeam: away.isEmpty ? null : away,
    );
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

  /// True when [path] is a direct child of `FloFile/games/` (a dated session).
  static Future<bool> isGameFolder(String path) async {
    final normalized = _normalize(path);
    if (normalized.isEmpty) return false;
    final games = _normalize(await ensureGamesRoot());
    if (normalized == games) return false;
    return _normalize(p.dirname(normalized)) == games;
  }

  /// Lists dated game folders under `FloFile/games/`, newest name first.
  static Future<List<FloFileGameFolder>> listGameFolders() async {
    final gamesPath = await ensureGamesRoot();
    final games = Directory(gamesPath);
    if (!await games.exists()) return const [];

    final out = <FloFileGameFolder>[];
    await for (final entity in games.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (name.isEmpty || name.startsWith('.')) continue;
      DateTime modified;
      try {
        modified = (await entity.stat()).modified.toLocal();
      } catch (_) {
        modified = DateTime.fromMillisecondsSinceEpoch(0);
      }
      final photoCount = await countImagesInFolder(entity.path);
      out.add(
        FloFileGameFolder(
          path: entity.path,
          name: name,
          modified: modified,
          photoCount: photoCount,
        ),
      );
    }
    // Date-first names → lexicographic desc puts newest shoots first.
    out.sort((a, b) {
      final byName = b.name.compareTo(a.name);
      if (byName != 0) return byName;
      return b.modified.compareTo(a.modified);
    });
    return out;
  }

  /// Count image files directly inside [path] (non-recursive).
  static Future<int> countImagesInFolder(String path) async {
    try {
      final dir = Directory(path);
      if (!await dir.exists()) return 0;
      var count = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.') || name.startsWith('._')) continue;
        final lower = name.toLowerCase();
        if (lower.startsWith('tmp.') || lower.endsWith('.tmp')) continue;
        if (_imageExtensions.contains(p.extension(lower))) count++;
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  /// Deletes a direct child of `FloFile/games/`. Refuses the games root and
  /// anything outside that tree.
  static Future<void> deleteGameFolder(String path) async {
    final target = await _resolvedDirectory(path);
    final normalized = _normalize(target.path);
    if (normalized.isEmpty) {
      throw ArgumentError('Folder path is empty');
    }
    final gamesDir = await _resolvedDirectory(await ensureGamesRoot());
    final games = _normalize(gamesDir.path);
    if (normalized == games) {
      throw StateError('Cannot delete the FloFile games root');
    }
    if (_normalize(p.dirname(normalized)) != games) {
      throw StateError('Only top-level FloFile game folders can be deleted');
    }
    if (await target.exists()) {
      await target.delete(recursive: true);
    }
  }

  /// Resolve symlinks / `/private` so iOS `/var` and `/private/var` match.
  static Future<Directory> _resolvedDirectory(String path) async {
    final dir = Directory(path);
    try {
      final resolved = await dir.resolveSymbolicLinks();
      return Directory(resolved);
    } catch (_) {
      return Directory(_normalize(path));
    }
  }

  static String _normalize(String path) {
    var normalized = p.normalize(path.trim());
    if (normalized.length > 1 &&
        (normalized.endsWith('/') || normalized.endsWith('\\'))) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    // iOS often surfaces Documents as /var/... while resolveSymbolicLinks
    // returns /private/var/... — treat them as the same.
    if (normalized.startsWith('/private/var/')) {
      normalized = normalized.substring('/private'.length);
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
