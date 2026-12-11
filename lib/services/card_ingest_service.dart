import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../metadata/jpeg/jpeg_pick_flags.dart';
import '../utils/camera_ingest_bridge.dart';
import '../utils/native_file_picker.dart';
import 'crash_reporting_service.dart';

/// Result of a filtered SD/USB card ingest into the session folder.
class CardIngestResult {
  const CardIngestResult({
    required this.scanned,
    required this.matched,
    required this.copiedPaths,
    required this.skippedExisting,
    this.cancelled = false,
    this.error,
    this.declined = 0,
  });

  final int scanned;
  final int matched;
  final List<String> copiedPaths;
  final int skippedExisting;

  /// Locked photos on the card the user declined (now or on an earlier
  /// import) and that were not imported.
  final int declined;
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

enum CardIngestItemPhase { copying, copied, skipped, failed }

/// One locked photo the ingest screen is showing.
class CardIngestItem {
  const CardIngestItem({
    required this.sourcePath,
    required this.name,
    required this.phase,
    this.destPath,
    this.error,
  });

  final String sourcePath;
  final String name;
  final CardIngestItemPhase phase;
  final String? destPath;

  /// Why a [CardIngestItemPhase.failed] row failed, e.g. `Read: …` / `Write: …`.
  final String? error;

  CardIngestItem copyWith({
    CardIngestItemPhase? phase,
    String? destPath,
    String? error,
  }) {
    return CardIngestItem(
      sourcePath: sourcePath,
      name: name,
      phase: phase ?? this.phase,
      destPath: destPath ?? this.destPath,
      error: error ?? this.error,
    );
  }
}

typedef CardIngestItemUpdate = void Function(CardIngestItem item);

/// A locked photo offered in the review step before anything is copied.
class CardReviewPhoto {
  const CardReviewPhoto({
    required this.sourcePath,
    required this.name,
  });

  final String sourcePath;
  final String name;
}

/// What the review step shows: photos never offered before, plus ones the
/// user declined earlier (only shown on request).
class CardReviewRequest {
  const CardReviewRequest({
    required this.fresh,
    required this.declined,
    this.thumbnail,
  });

  final List<CardReviewPhoto> fresh;
  final List<CardReviewPhoto> declined;

  /// Preview bytes for a source path, when Dart cannot read the card
  /// itself (iOS camera or card). Null means [File] reads work.
  final Future<Uint8List?> Function(String sourcePath)? thumbnail;
}

/// Asks which photos to import. Returns the chosen source paths, or null
/// when the user backs out (nothing is copied or declined then).
typedef CardIngestReview = Future<Set<String>?> Function(
  CardReviewRequest request,
);

/// Copies a batch of card files and reports each one as it finishes.
typedef CardBatchImport = Future<List<CardCopyOutcome>> Function(
  List<CardCopyJob> jobs,
  void Function(CardCopyOutcome outcome) onOutcome,
);

/// Remembers card photos already copied into a session (`name|size`).
///
/// Survives a rename inside the session, so the same card file is not
/// imported again.
class CardIngestLedger {
  CardIngestLedger._();

  static const fileName = '.flofile_card_ingested';

  static String id(String fileName, int size) => '$fileName|$size';

  static Future<Set<String>> load(String folder) async {
    final file = File(p.join(folder, fileName));
    if (!await file.exists()) return <String>{};
    try {
      final lines = await file.readAsLines();
      return {
        for (final line in lines)
          if (line.trim().isNotEmpty) line.trim(),
      };
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> save(String folder, Set<String> ids) async {
    final file = File(p.join(folder, fileName));
    final sorted = ids.toList()..sort();
    await file.writeAsString(sorted.isEmpty ? '' : '${sorted.join('\n')}\n');
  }
}

/// Locked card photos the user chose not to import (`name|size`). They are
/// not offered again unless the user opens the declined list.
class CardDeclinedLedger {
  CardDeclinedLedger._();

  static const fileName = '.flofile_card_declined';

  static Future<Set<String>> load(String folder) async {
    final file = File(p.join(folder, fileName));
    if (!await file.exists()) return <String>{};
    try {
      final lines = await file.readAsLines();
      return {
        for (final line in lines)
          if (line.trim().isNotEmpty) line.trim(),
      };
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> save(String folder, Set<String> ids) async {
    final file = File(p.join(folder, fileName));
    final sorted = ids.toList()..sort();
    await file.writeAsString(sorted.isEmpty ? '' : '${sorted.join('\n')}\n');
  }
}

/// Copies locked (camera Protect) JPEGs from an attached USB/SD card into
/// [destFolder].
///
/// Prefers auto-discovered removable volumes (Android). On iOS the Files
/// picker grants the card (Locations → the card folder → Open). Only locked
/// photos are copied, and a photo already recorded for this session is skipped.
class CardIngestService {
  CardIngestService._();

  static const _jpegExt = {'.jpg', '.jpeg', '.JPG', '.JPEG'};

  /// Scan every attached removable card. Opens a picker only when the platform
  /// cannot list USB/SD volumes (iOS), and then only for the card itself.
  static Future<CardIngestResult> ingestAttachedCard({
    required String destFolder,
    CardIngestProgress? onProgress,
    CardIngestItemUpdate? onItem,
    VoidCallback? onVolumeReady,
    void Function(String cameraName)? onCamera,
    bool forcePicker = false,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    await NativeFilePicker.ensureMediaReadPermission();

    // A Canon / Nikon / Sony plugged in over USB (PTP) beats the Files picker.
    if (CameraIngestBridge.supported) {
      List<ConnectedCamera> cameras;
      try {
        cameras = await CameraIngestBridge.findCameras();
      } on PlatformException catch (e) {
        cameras = const [];
        if (e.code == 'denied') {
          debugPrint('Camera ingest: access denied, falling back to Files');
        }
      }
      if (cameras.isNotEmpty) {
        onCamera?.call(cameras.first.name);
        return ingestFromCamera(
          camera: cameras.first,
          destFolder: destFolder,
          onProgress: onProgress,
          onItem: onItem,
          onVolumeReady: onVolumeReady,
          review: review,
          alwaysReview: alwaysReview,
        );
      }
    }

    if (!forcePicker) {
      final autoRoots = await discoverRemovableCardRoots();
      if (autoRoots.isNotEmpty) {
        onVolumeReady?.call();
        return ingestFromRoots(
          sourceRoots: autoRoots,
          destFolder: destFolder,
          onProgress: onProgress,
          onItem: onItem,
          review: review,
          alwaysReview: alwaysReview,
        );
      }
    }

    // iOS (and locked-down Android): OS requires an explicit volume grant.
    // iOS uses a dedicated card-volume channel that remembers the reader and
    // keeps security-scoped access alive for the scan.
    if (!kIsWeb && Platform.isIOS) {
      final picked = await NativeFilePicker.pickCardVolume(
        forcePicker: forcePicker,
      );
      if (picked == null || picked.isEmpty) {
        return CardIngestResult.cancelledResult;
      }
      try {
        onVolumeReady?.call();
        // Native walks the granted folder (volume root → DCIM/**/*.JPG).
        // Dart cannot read those security-scoped paths, so copies stay native.
        var entries = await NativeFilePicker.listCardJpegEntries();
        if (entries.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          entries = await NativeFilePicker.listCardJpegEntries();
        }
        if (entries.isEmpty) {
          await NativeFilePicker.clearSavedCardVolume();
          return const CardIngestResult(
            scanned: 0,
            matched: 0,
            copiedPaths: [],
            skippedExisting: 0,
            error:
                'Could not read photos from this card. In Files, tap Locations, select the card, then tap Open on the card folder.',
          );
        }
        // Must await: the finally below releases the card scope.
        return await ingestJpegPaths(
          sourcePaths: [for (final e in entries) e.path],
          destFolder: destFolder,
          onProgress: onProgress,
          onItem: onItem,
          lockedOnly: true,
          lockedByPath: {
            for (final e in entries) e.path: e.locked,
          },
          sizeByPath: {
            for (final e in entries) e.path: e.size,
          },
          importFiles: (jobs, onOutcome) => NativeFilePicker.importCardJpegs(
            destFolder: destFolder,
            jobs: jobs,
            onOutcome: onOutcome,
          ),
          review: review,
          alwaysReview: alwaysReview,
          thumbnail: NativeFilePicker.cardThumbnail,
        );
      } finally {
        await NativeFilePicker.releaseCardVolumeAccess();
      }
    }

    final picked = await NativeFilePicker.pickDirectory(
      dialogTitle: 'Select the USB or SD card',
    );
    if (picked == null || picked.isEmpty) {
      return CardIngestResult.cancelledResult;
    }

    onVolumeReady?.call();
    final cardRoot = await resolveCardRoot(picked);
    return ingestFromFolder(
      sourceRoot: cardRoot,
      destFolder: destFolder,
      onProgress: onProgress,
      onItem: onItem,
      review: review,
      alwaysReview: alwaysReview,
    );
  }

  /// Copies locked JPEGs straight off a USB-attached camera (iOS PTP).
  static Future<CardIngestResult> ingestFromCamera({
    required ConnectedCamera camera,
    required String destFolder,
    CardIngestProgress? onProgress,
    CardIngestItemUpdate? onItem,
    VoidCallback? onVolumeReady,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    try {
      onVolumeReady?.call();
      final entries = await CameraIngestBridge.listJpegs(camera);
      if (entries.isEmpty) {
        return CardIngestResult(
          scanned: 0,
          matched: 0,
          copiedPaths: const [],
          skippedExisting: 0,
          error:
              'No photos found on ${camera.name}. Make sure a card is in the camera and the camera is on.',
        );
      }
      return await ingestJpegPaths(
        sourcePaths: [for (final e in entries) e.path],
        destFolder: destFolder,
        onProgress: onProgress,
        onItem: onItem,
        lockedOnly: true,
        lockedByPath: {for (final e in entries) e.path: e.locked},
        sizeByPath: {for (final e in entries) e.path: e.size},
        importFiles: (jobs, onOutcome) => CameraIngestBridge.importJpegs(
          destFolder: destFolder,
          jobs: jobs,
          onOutcome: onOutcome,
        ),
        review: review,
        alwaysReview: alwaysReview,
        thumbnail: CameraIngestBridge.thumbnail,
      );
    } on PlatformException catch (e) {
      if (e.code == 'empty' && e.details is Map) {
        unawaited(CrashReportingService.reportCameraEmpty(
          Map<String, dynamic>.from(e.details as Map),
        ));
      }
      return CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: const [],
        skippedExisting: 0,
        error: e.message ?? 'Could not read ${camera.name}',
      );
    } finally {
      await CameraIngestBridge.release();
    }
  }

  /// Opens the platform folder picker for the card volume, then scans it.
  /// Prefer [ingestAttachedCard] so Android can skip the picker.
  static Future<CardIngestResult> ingestFromUsbPicker({
    required String destFolder,
    CardIngestProgress? onProgress,
  }) =>
      ingestAttachedCard(destFolder: destFolder, onProgress: onProgress);

  /// Removable USB/SD roots the process can already read (mainly Android).
  /// Empty on iOS — Apple does not expose OTG mounts as plain paths.
  static Future<List<String>> discoverRemovableCardRoots() async {
    if (kIsWeb || Platform.isIOS) return const [];

    final found = <String>{};

    if (Platform.isMacOS) {
      // Mounted cards show up under /Volumes; only take ones with DCIM/M4ROOT
      // so the boot disk and backup drives are never scanned.
      final volumes = Directory('/Volumes');
      try {
        await for (final entity in volumes.list(followLinks: false)) {
          if (entity is! Directory) continue;
          if (_looksLikeCameraCard(entity)) found.add(entity.path);
        }
      } catch (_) {}
      return found.toList()..sort();
    }

    Future<void> consider(String path) async {
      final dir = Directory(path);
      if (!await dir.exists()) return;
      // Skip phone internal / emulated storage.
      final lower = path.toLowerCase();
      if (lower.contains('/emulated') ||
          lower.endsWith('/self') ||
          lower.contains('/self/')) {
        return;
      }
      try {
        // Must be listable to be useful.
        await dir.list(followLinks: false).first;
      } catch (_) {
        // Empty but mounted is still fine.
      }
      if (_looksLikeCameraCard(dir) || _looksLikeRemovableMount(path)) {
        found.add(dir.path);
      }
    }

    if (Platform.isAndroid) {
      final storage = Directory('/storage');
      if (await storage.exists()) {
        try {
          await for (final entity in storage.list(followLinks: false)) {
            if (entity is! Directory) continue;
            final name = p.basename(entity.path);
            if (name == 'emulated' || name == 'self') continue;
            await consider(entity.path);
          }
        } catch (_) {}
      }
      for (final path in const [
        '/mnt/media_rw',
        '/mnt/usb',
        '/mnt/usbdisk',
      ]) {
        final parent = Directory(path);
        if (!await parent.exists()) continue;
        try {
          await for (final entity in parent.list(followLinks: false)) {
            if (entity is Directory) await consider(entity.path);
          }
        } catch (_) {}
        await consider(path);
      }
    }

    return found.toList()..sort();
  }

  /// Walk up from [picked] to the camera-card root when possible
  /// (folder that contains `DCIM` / `M4ROOT`, or the volume root).
  static Future<String> resolveCardRoot(String picked) async {
    var current = Directory(picked);
    if (!await current.exists()) return picked;

    // If they picked a file path somehow, start at its parent.
    final stat = await current.stat();
    if (stat.type != FileSystemEntityType.directory) {
      current = current.parent;
    }

    Directory? best;
    var dir = current;
    for (var i = 0; i < 12; i++) {
      if (_looksLikeCameraCard(dir)) {
        best = dir;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      // Stop when we can no longer list the parent (iOS security scope).
      try {
        await parent.list(followLinks: false).isEmpty;
      } catch (_) {
        break;
      }
      dir = parent;
    }

    return best?.path ?? current.path;
  }

  static bool _looksLikeCameraCard(Directory dir) {
    final dcim = Directory(p.join(dir.path, 'DCIM'));
    final m4 = Directory(p.join(dir.path, 'M4ROOT'));
    return dcim.existsSync() || m4.existsSync();
  }

  static bool _looksLikeRemovableMount(String path) {
    final name = p.basename(path);
    // Android USB/SD volumes are often UUID-style: XXXX-XXXX
    final uuid = RegExp(r'^[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$');
    return uuid.hasMatch(name);
  }

  /// Camera-card junk folders (thumbnails, Sony PRIVATE, trash).
  ///
  /// iOS resolves the card under `/private/var/...`. A substring check for
  /// `/private/` drops every JPEG on that volume.
  static bool _isCameraJunkPath(String path) {
    final parts = p.split(path);
    var start = 0;
    if (parts.length >= 3 &&
        parts[1].toLowerCase() == 'private' &&
        parts[2] == 'var') {
      start = 3;
    }
    for (var i = start; i < parts.length; i++) {
      final lower = parts[i].toLowerCase();
      if (lower == '.trash' ||
          lower == '@eadir' ||
          lower == 'thmbnl' ||
          lower == 'private' ||
          lower.startsWith('.spotlight')) {
        return true;
      }
    }
    return false;
  }

  static Future<CardIngestResult> ingestFromRoots({
    required List<String> sourceRoots,
    required String destFolder,
    CardIngestProgress? onProgress,
    CardIngestItemUpdate? onItem,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    if (sourceRoots.isEmpty) {
      return const CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: [],
        skippedExisting: 0,
        error: 'No USB or SD card found',
      );
    }

    var scanned = 0;
    var matched = 0;
    var skippedExisting = 0;
    var declined = 0;
    final copied = <String>[];

    for (final root in sourceRoots) {
      final baseScanned = scanned;
      final baseMatched = matched;
      final baseCopied = copied.length;
      final part = await ingestFromFolder(
        sourceRoot: root,
        destFolder: destFolder,
        onItem: onItem,
        review: review,
        alwaysReview: alwaysReview,
        onProgress: ({
          required int scanned,
          required int matched,
          required int copied,
          required String? currentName,
        }) {
          onProgress?.call(
            scanned: baseScanned + scanned,
            matched: baseMatched + matched,
            copied: baseCopied + copied,
            currentName: currentName,
          );
        },
      );
      if (part.error != null &&
          sourceRoots.length == 1 &&
          copied.isEmpty &&
          scanned == 0) {
        return part;
      }
      if (part.cancelled) return part;
      declined += part.declined;
      scanned += part.scanned;
      matched += part.matched;
      skippedExisting += part.skippedExisting;
      copied.addAll(part.copiedPaths);
    }

    return CardIngestResult(
      scanned: scanned,
      matched: matched,
      copiedPaths: copied,
      skippedExisting: skippedExisting,
      declined: declined,
    );
  }

  static Future<CardIngestResult> ingestFromFolder({
    required String sourceRoot,
    required String destFolder,
    CardIngestProgress? onProgress,
    CardIngestItemUpdate? onItem,
    CardIngestReview? review,
    bool alwaysReview = false,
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
          error: 'Card not found',
        );
      }

      final candidates = await _listJpegsRecursive(source);
      return await ingestJpegPaths(
        sourcePaths: candidates,
        destFolder: destFolder,
        onProgress: onProgress,
        onItem: onItem,
        lockedOnly: true,
        review: review,
        alwaysReview: alwaysReview,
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

  /// Copy locked JPEGs from [sourcePaths] into [destFolder].
  ///
  /// When [lockedOnly] is set, tagged or rated files are left on the card.
  /// [lockedByPath] is the iOS card enumerator (camera Protect). iOS copies
  /// go through [importFiles] as one batch because Dart cannot read the
  /// security-scoped card. A file already in the session, or recorded in
  /// [CardIngestLedger], is skipped. A failed row carries the native error.
  static Future<CardIngestResult> ingestJpegPaths({
    required List<String> sourcePaths,
    required String destFolder,
    CardIngestProgress? onProgress,
    CardIngestItemUpdate? onItem,
    Map<String, bool>? lockedByPath,
    Map<String, int>? sizeByPath,
    bool lockedOnly = false,
    CardBatchImport? importFiles,
    CardIngestReview? review,
    bool alwaysReview = false,
    Future<Uint8List?> Function(String sourcePath)? thumbnail,
  }) async {
    try {
      final dest = Directory(destFolder);
      if (!await dest.exists()) {
        await dest.create(recursive: true);
      }
      final ledger = await CardIngestLedger.load(destFolder);
      var ledgerDirty = false;
      final declinedIds = review == null
          ? <String>{}
          : await CardDeclinedLedger.load(destFolder);
      var declinedDirty = false;
      var declinedLeft = 0;

      var scanned = 0;
      var matched = 0;
      var skippedExisting = 0;
      final copied = <String>[];
      final jobs = <CardCopyJob>[];
      final plannedDests = <String>{};
      final identityBySource = <String, String>{};

      for (final srcPath in sourcePaths) {
        scanned++;
        final name = p.basename(srcPath);
        onProgress?.call(
          scanned: scanned,
          matched: matched,
          copied: copied.length,
          currentName: name,
        );

        if (lockedOnly &&
            lockedByPath != null &&
            lockedByPath[srcPath] != true) {
          continue;
        }

        if (!lockedOnly || lockedByPath?[srcPath] != true) {
          JpegPickFlags flags;
          try {
            final hint = lockedByPath?[srcPath];
            flags = await JpegPickFlagsReader.readFile(
              srcPath,
              lockedHint: hint == true ? true : null,
            );
          } catch (_) {
            continue;
          }
          final take = lockedOnly ? flags.locked : flags.isPick;
          if (!take) continue;
        }
        matched++;

        var size = sizeByPath?[srcPath] ?? 0;
        if (size <= 0 &&
            (lockedByPath?[srcPath] != true || importFiles == null)) {
          try {
            size = await File(srcPath).length();
          } catch (_) {}
        }
        final identity = CardIngestLedger.id(name, size);
        final destPath = p.join(destFolder, name);
        final already = ledger.contains(identity) ||
            plannedDests.contains(destPath) ||
            await File(destPath).exists();
        if (already) {
          skippedExisting++;
          if (ledger.add(identity)) ledgerDirty = true;
          onItem?.call(
            CardIngestItem(
              sourcePath: srcPath,
              name: name,
              phase: CardIngestItemPhase.skipped,
            ),
          );
          continue;
        }

        plannedDests.add(destPath);
        jobs.add(CardCopyJob(source: srcPath, dest: destPath));
        identityBySource[srcPath] = identity;
      }

      // Review: the user imports all new locked photos or picks some. New
      // ones left out are declined and not offered again; declined ones are
      // shown only when the user asks for them.
      if (review != null && jobs.isNotEmpty) {
        final fresh = <CardReviewPhoto>[];
        final declined = <CardReviewPhoto>[];
        for (final job in jobs) {
          final photo = CardReviewPhoto(
            sourcePath: job.source,
            name: p.basename(job.source),
          );
          if (declinedIds.contains(identityBySource[job.source])) {
            declined.add(photo);
          } else {
            fresh.add(photo);
          }
        }
        Set<String> chosen;
        if (fresh.isEmpty && !alwaysReview) {
          chosen = const {};
        } else {
          final picked = await review(CardReviewRequest(
            fresh: fresh,
            declined: declined,
            thumbnail: thumbnail,
          ));
          if (picked == null) {
            if (ledgerDirty) await CardIngestLedger.save(destFolder, ledger);
            return CardIngestResult.cancelledResult;
          }
          chosen = picked;
          for (final photo in fresh) {
            if (chosen.contains(photo.sourcePath)) continue;
            if (declinedIds.add(identityBySource[photo.sourcePath]!)) {
              declinedDirty = true;
            }
          }
          for (final photo in declined) {
            if (!chosen.contains(photo.sourcePath)) continue;
            if (declinedIds.remove(identityBySource[photo.sourcePath])) {
              declinedDirty = true;
            }
          }
        }
        declinedLeft = jobs.where((j) => !chosen.contains(j.source)).length;
        jobs.removeWhere((j) => !chosen.contains(j.source));
      }

      for (final job in jobs) {
        onItem?.call(
          CardIngestItem(
            sourcePath: job.source,
            name: p.basename(job.source),
            phase: CardIngestItemPhase.copying,
          ),
        );
      }

      final handled = <String>{};
      Future<void> finish(CardCopyOutcome outcome) async {
        if (!handled.add(outcome.source)) return;
        final job = jobs.firstWhere((j) => j.source == outcome.source);
        final name = p.basename(job.source);
        String? error = outcome.ok ? null : (outcome.error ?? 'Copy failed');
        if (error == null && !await File(job.dest).exists()) {
          error = 'Write: file missing in session folder after import';
        }
        if (error != null) {
          onItem?.call(
            CardIngestItem(
              sourcePath: job.source,
              name: name,
              phase: CardIngestItemPhase.failed,
              error: error,
            ),
          );
          return;
        }
        copied.add(job.dest);
        if (ledger.add(identityBySource[job.source]!)) ledgerDirty = true;
        onItem?.call(
          CardIngestItem(
            sourcePath: job.source,
            name: name,
            phase: CardIngestItemPhase.copied,
            destPath: job.dest,
          ),
        );
        onProgress?.call(
          scanned: scanned,
          matched: matched,
          copied: copied.length,
          currentName: name,
        );
      }

      if (jobs.isNotEmpty) {
        final pending = <Future<void>>[];
        final batch = importFiles ??
            (jobs, onOutcome) => NativeFilePicker.importCardJpegs(
                  destFolder: destFolder,
                  jobs: jobs,
                  onOutcome: onOutcome,
                );
        final outcomes = await batch(jobs, (o) => pending.add(finish(o)));
        await Future.wait(pending);
        for (final outcome in outcomes) {
          await finish(outcome);
        }
        for (final job in jobs) {
          await finish(CardCopyOutcome(
            source: job.source,
            ok: false,
            error: 'Copy: no result for this file',
          ));
        }
      }

      if (ledgerDirty) {
        await CardIngestLedger.save(destFolder, ledger);
      }
      if (declinedDirty) {
        await CardDeclinedLedger.save(destFolder, declinedIds);
      }

      return CardIngestResult(
        scanned: scanned,
        matched: matched,
        copiedPaths: copied,
        skippedExisting: skippedExisting,
        declined: declinedLeft,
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

  static Future<List<String>> _listJpegsRecursive(Directory root) async {
    final out = <String>[];
    try {
      await for (final entity
          in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path);
        if (!_jpegExt.contains(ext)) continue;
        // Skip sidecar / trash / video-thumb folders common on cards.
        if (_isCameraJunkPath(entity.path)) continue;
        out.add(entity.path);
      }
    } catch (_) {}
    out.sort();
    return out;
  }
}
