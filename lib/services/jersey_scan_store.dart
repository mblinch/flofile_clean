import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'jersey_ocr_channel.dart';

/// Jersey-number reads for one photo folder, kept on disk so a session that
/// is closed and opened again doesn't scan its photos a second time.
///
/// One small JSON file per folder in the app support folder; nothing is
/// written beside the photos. A read counts only while the photo keeps its
/// modified time (caption saves keep it, a new picture changes it).
class JerseyScanStore {
  JerseyScanStore._(this.folder, this._gameKey, this._file);

  /// Raise when the jersey reader improves enough that old reads should be
  /// done again.
  static const int readerVersion = 2;

  /// Folders remembered; the ones not touched for longest go first.
  static const int _maxFolders = 60;

  static const Duration _writeDelay = Duration(seconds: 1);

  /// Replaces the app support folder in tests.
  @visibleForTesting
  static Directory? debugRoot;

  final String folder;
  final String _gameKey;
  final File? _file;
  final Map<String, ({int mtimeMs, List<JerseyOcrHit> hits})> _reads = {};
  Timer? _timer;
  Future<void> _writing = Future.value();

  /// Opens the saved reads for [folder]. Reads made for another sport or
  /// other teams are left out: the reader is steered by the roster.
  static Future<JerseyScanStore> open({
    required String folder,
    required String gameKey,
  }) async {
    final dir = p.normalize(p.absolute(folder));
    File? file;
    try {
      final root = debugRoot ?? await getApplicationSupportDirectory();
      final name = sha1.convert(utf8.encode(dir)).toString();
      file = File(p.join(root.path, 'jersey_scans', '$name.json'));
    } catch (_) {
      // No support folder: works for this run, saves nothing.
    }
    final store = JerseyScanStore._(dir, gameKey, file);
    await store._load();
    return store;
  }

  Future<void> _load() async {
    final file = _file;
    if (file == null) return;
    try {
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString()) as Map;
      if (json['version'] != readerVersion || json['game'] != _gameKey) return;
      for (final entry in (json['photos'] as Map).entries) {
        final value = entry.value as Map;
        _reads[entry.key as String] = (
          mtimeMs: value['mtime'] as int,
          hits: [
            for (final hit in value['hits'] as List)
              JerseyOcrHit.fromMap(hit as Map),
          ],
        );
      }
    } catch (e) {
      // A damaged file only costs a new scan.
      _reads.clear();
      debugPrint('JerseyScanStore: could not read $folder: $e');
    }
  }

  String? _nameFor(String path) {
    final full = p.normalize(p.absolute(path));
    return p.isWithin(folder, full) ? p.relative(full, from: folder) : null;
  }

  /// The saved read for [path], if the photo hasn't changed since.
  Future<({int mtimeMs, List<JerseyOcrHit> hits})?> readFor(
    String path,
  ) async {
    final read = _reads[_nameFor(path)];
    if (read == null) return null;
    try {
      final modified = await File(path).lastModified();
      return modified.millisecondsSinceEpoch == read.mtimeMs ? read : null;
    } catch (_) {
      return null;
    }
  }

  void put(String path, int mtimeMs, List<JerseyOcrHit> hits) {
    final name = _nameFor(path);
    if (name == null) return;
    _reads[name] = (mtimeMs: mtimeMs, hits: hits);
    _scheduleWrite();
  }

  void remove(String path) {
    if (_reads.remove(_nameFor(path)) != null) _scheduleWrite();
  }

  void rename(String from, String to) {
    final read = _reads.remove(_nameFor(from));
    if (read == null) return;
    final name = _nameFor(to);
    if (name != null) _reads[name] = read;
    _scheduleWrite();
  }

  void _scheduleWrite() {
    if (_file == null) return;
    _timer ??= Timer(_writeDelay, () => unawaited(flush()));
  }

  /// Writes what's waiting now. Called when the session closes.
  Future<void> flush() {
    final waiting = _timer;
    final file = _file;
    if (waiting == null || file == null) return _writing;
    waiting.cancel();
    _timer = null;
    final text = jsonEncode({
      'version': readerVersion,
      'game': _gameKey,
      'folder': folder,
      'photos': {
        for (final entry in _reads.entries)
          entry.key: {
            'mtime': entry.value.mtimeMs,
            'hits': [for (final hit in entry.value.hits) hit.toMap()],
          },
      },
    });
    return _writing = _writing.then((_) => _write(file, text));
  }

  static Future<void> _write(File file, String text) async {
    try {
      await file.parent.create(recursive: true);
      // Written aside and swapped in, so quitting midway can't damage it.
      final temp = File('${file.path}.$pid.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(file.path);
      await _prune(file.parent);
    } catch (e) {
      debugPrint('JerseyScanStore: could not save: $e');
    }
  }

  static Future<void> _prune(Directory dir) async {
    final files = [
      await for (final item in dir.list())
        if (item is File && item.path.endsWith('.json')) item,
    ];
    if (files.length <= _maxFolders) return;
    final dated = [
      for (final file in files) (file: file, at: await file.lastModified()),
    ]..sort((a, b) => b.at.compareTo(a.at));
    for (final old in dated.skip(_maxFolders)) {
      await old.file.delete();
    }
  }
}
