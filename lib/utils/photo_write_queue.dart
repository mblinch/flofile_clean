import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// One write at a time per photo.
///
/// Every save rewrites the whole file through a temp file that then replaces
/// the photo. When two ExifTool writes to one photo overlap, the second can
/// find its temp file already taken and delete the photo to make room for
/// it, leaving nothing. So everything that writes, moves or trashes a photo
/// goes through [run]; different photos still run side by side.
///
/// Not reentrant: [run] for a path inside [run] for the same path never
/// finishes.
class PhotoWriteQueue {
  PhotoWriteQueue._();

  static final Map<String, Future<void>> _tails = {};

  /// Runs [action] once every earlier write to any of [paths] has finished.
  static Future<T> run<T>(
    Iterable<String> paths,
    Future<T> Function() action,
  ) async {
    final keys = paths.map(_key).toSet();
    if (keys.isEmpty) return action();
    // Taken together, with no await in between, so two multi-photo writes
    // can never wait on each other.
    final before = [
      for (final key in keys)
        if (_tails[key] case final tail?) tail,
    ];
    final done = Completer<void>();
    for (final key in keys) {
      _tails[key] = done.future;
    }
    try {
      await Future.wait(before);
      return await action();
    } finally {
      for (final key in keys) {
        if (identical(_tails[key], done.future)) _tails.remove(key);
      }
      done.complete();
    }
  }

  static String _key(String path) =>
      p.normalize(p.absolute(path)).toLowerCase();

  /// Puts [staged] in place of the photo at [path] in one step, so the photo
  /// is never missing in between.
  static Future<void> replace(File staged, String path) async {
    try {
      await staged.rename(path);
    } on FileSystemException {
      // Some platforms refuse to rename over an existing file.
      final target = File(path);
      if (!await staged.exists() || !await target.exists()) rethrow;
      await target.delete();
      await staged.rename(path);
    }
  }
}
