import 'dart:io';

import 'package:path/path.dart' as p;

import '../metadata/jpeg/jpeg_pick_flags.dart';
import '../utils/native_file_picker.dart';

/// Result of a filtered SD/USB card ingest into the session folder.
class CardIngestResult {
  const CardIngestResult({
    required this.scanned,
    required this.matched,
    required this.copiedPaths,
    required this.skippedExisting,
    this.cancelled = false,
    this.error,
  });

  final int scanned;
  final int matched;
  final List<String> copiedPaths;
  final int skippedExisting;
  final bool cancelled;
  final String? error;

  int get copied => copiedPaths.length;

  static const cancelledResult = CardIngestResult(
    scanned: 0,
    matched: 0,
    copiedPaths: [],
    skippedExisting: 0,
    cancelled: true,
  );
}

typedef CardIngestProgress = void Function({
  required int scanned,
  required int matched,
  required int copied,
  required String? currentName,
});

/// Copies tagged / locked / rated JPEGs from a USB/SD volume into [destFolder].
///
/// iOS and Android expose the card through the system folder picker (Files /
/// SAF) once a USB reader is attached — there is no raw POSIX mount path on iOS.
class CardIngestService {
  CardIngestService._();

  static const _jpegExt = {'.jpg', '.jpeg', '.JPG', '.JPEG'};

  /// Opens the platform folder picker so the user can choose the USB/SD volume
  /// (or its DCIM folder), then copies pick-flagged JPEGs into [destFolder].
  static Future<CardIngestResult> ingestFromUsbPicker({
    required String destFolder,
    CardIngestProgress? onProgress,
  }) async {
    final root = await NativeFilePicker.pickDirectory(
      dialogTitle: 'Choose USB or SD card',
    );
    if (root == null || root.isEmpty) {
      return CardIngestResult.cancelledResult;
    }
    return ingestFromFolder(
      sourceRoot: root,
      destFolder: destFolder,
      onProgress: onProgress,
    );
  }

  static Future<CardIngestResult> ingestFromFolder({
    required String sourceRoot,
    required String destFolder,
    CardIngestProgress? onProgress,
  }) async {
    try {
      await NativeFilePicker.ensureMediaReadPermission();
      final source = Directory(sourceRoot);
      if (!await source.exists()) {
        return const CardIngestResult(
          scanned: 0,
          matched: 0,
          copiedPaths: [],
          skippedExisting: 0,
          error: 'Card folder not found',
        );
      }

      final dest = Directory(destFolder);
      if (!await dest.exists()) {
        await dest.create(recursive: true);
      }

      final scanRoot = await _preferDcim(source);
      final candidates = await _listJpegsRecursive(scanRoot);

      var scanned = 0;
      var matched = 0;
      var skippedExisting = 0;
      final copied = <String>[];

      for (final srcPath in candidates) {
        scanned++;
        final name = p.basename(srcPath);
        onProgress?.call(
          scanned: scanned,
          matched: matched,
          copied: copied.length,
          currentName: name,
        );

        JpegPickFlags flags;
        try {
          flags = await JpegPickFlagsReader.readFile(srcPath);
        } catch (_) {
          continue;
        }
        if (!flags.isPick) continue;
        matched++;

        final destPath = await _uniqueDestPath(destFolder, name);
        if (destPath == null) {
          skippedExisting++;
          continue;
        }

        try {
          await File(srcPath).copy(destPath);
          copied.add(destPath);
          onProgress?.call(
            scanned: scanned,
            matched: matched,
            copied: copied.length,
            currentName: name,
          );
        } catch (_) {
          // Skip unreadable / busy files on flaky USB mounts.
        }
      }

      return CardIngestResult(
        scanned: scanned,
        matched: matched,
        copiedPaths: copied,
        skippedExisting: skippedExisting,
      );
    } catch (e) {
      return CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: const [],
        skippedExisting: 0,
        error: e.toString(),
      );
    }
  }

  /// Prefer `DCIM` (or nested `DCIM`) when the user picked the volume root.
  static Future<Directory> _preferDcim(Directory root) async {
    final direct = Directory(p.join(root.path, 'DCIM'));
    if (await direct.exists()) return direct;

    try {
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        if (p.basename(entity.path).toUpperCase() != 'DCIM') continue;
        return entity;
      }
    } catch (_) {}
    return root;
  }

  static Future<List<String>> _listJpegsRecursive(Directory root) async {
    final out = <String>[];
    try {
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path);
        if (!_jpegExt.contains(ext)) continue;
        // Skip sidecar / trash style folders common on cards.
        final lower = entity.path.toLowerCase();
        if (lower.contains('${p.separator}.trash') ||
            lower.contains('${p.separator}@eadir${p.separator}') ||
            lower.contains('${p.separator}.spotlight-')) {
          continue;
        }
        out.add(entity.path);
      }
    } catch (_) {}
    out.sort();
    return out;
  }

  /// Returns a destination path, or null when an identical name already exists
  /// and we should treat it as already ingested (same basename).
  static Future<String?> _uniqueDestPath(String destFolder, String fileName) async {
    final primary = p.join(destFolder, fileName);
    if (!await File(primary).exists()) return primary;

    // Same name already in session — skip (folder watch already has it).
    return null;
  }
}
