import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// One JPEG found on an iOS card volume, with camera Protect when detectable.
class CardJpegEntry {
  const CardJpegEntry({
    required this.path,
    this.locked = false,
    this.size = 0,
  });

  final String path;

  /// True when DCF/camera Protect was visible (immutable / no-write).
  final bool locked;

  /// Byte size from the card listing. Used to skip the same photo later.
  final int size;
}

/// One card file to import: card [source] path → session [dest] path.
class CardCopyJob {
  const CardCopyJob({required this.source, required this.dest});

  final String source;
  final String dest;
}

/// Native result for one [CardCopyJob]. [error] reads like
/// `Read: NSCocoaErrorDomain 257 …` or `Write: …` when [ok] is false.
class CardCopyOutcome {
  const CardCopyOutcome({required this.source, required this.ok, this.error});

  final String source;
  final bool ok;
  final String? error;

  static CardCopyOutcome? fromNative(Object? raw) {
    if (raw is! Map) return null;
    final source = raw['source']?.toString() ?? '';
    if (source.isEmpty) return null;
    final error = raw['error']?.toString();
    return CardCopyOutcome(
      source: source,
      ok: raw['ok'] == true,
      error: error == null || error.isEmpty ? null : error,
    );
  }
}

class NativeFilePicker {
  static const MethodChannel _filePickerChannel =
      MethodChannel('caption_writer/file_picker');
  static const MethodChannel _cardVolumeChannel =
      MethodChannel('caption_writer/card_volume');

  /// Pick a directory. macOS keeps the AppleScript dialog; other platforms
  /// use [file_picker] so Android/iOS work.
  ///
  /// On iOS/Android, a connected USB/SD reader appears in the system Files /
  /// SAF picker — use [dialogTitle] like "Choose USB or SD card".
  static Future<String?> pickDirectory({
    String? initialDirectory,
    String dialogTitle = 'Choose images folder',
  }) async {
    if (!kIsWeb && Platform.isMacOS) {
      return _pickDirectoryMacOS(
        initialDirectory: initialDirectory,
        prompt: dialogTitle,
      );
    }
    try {
      // iOS UIDocumentPicker / Android SAF grant the volume themselves.
      // Do NOT gate on Photos library permission — that blocks USB/SD card
      // ingest and can kill the iOS app when NSPhotoLibraryUsageDescription
      // is missing (tap Ingest → nothing / instant crash).
      if (!kIsWeb && Platform.isAndroid) {
        if (!await ensureMediaReadPermission()) {
          print('Directory picker: media permission denied');
          return null;
        }
      }
      final path = await FilePicker.platform.getDirectoryPath(
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
      );
      if (path == null || path.isEmpty) return null;
      return path;
    } catch (e) {
      print('Directory picker exception: $e');
      return null;
    }
  }

  /// iOS USB/SD card volume for ingest.
  ///
  /// Uses a security-scoped bookmark when the same reader is still mounted
  /// (no picker). Otherwise opens the system folder picker, starting on the
  /// last card volume when known. Call [releaseCardVolumeAccess] when done.
  static Future<String?> pickCardVolume({bool forcePicker = false}) async {
    if (kIsWeb || !Platform.isIOS) {
      return pickDirectory(dialogTitle: 'Select the USB or SD card');
    }
    try {
      if (!forcePicker) {
        final saved =
            await _cardVolumeChannel.invokeMethod<String>('resolveSavedCard');
        if (saved != null && saved.isNotEmpty) return saved;
      }
      final picked =
          await _cardVolumeChannel.invokeMethod<String>('pickCardVolume');
      if (picked == null || picked.isEmpty) return null;
      return picked;
    } on MissingPluginException {
      return pickDirectory(dialogTitle: 'Select the USB or SD card');
    } catch (e) {
      print('Card volume picker exception: $e');
      return null;
    }
  }

  /// True when iOS already has a usable saved card bookmark (reader still up).
  /// Does not open or release the active card session.
  static Future<bool> hasSavedCardVolume() async {
    if (kIsWeb || !Platform.isIOS) return false;
    try {
      final saved = await _cardVolumeChannel.invokeMethod<bool>('hasSavedCard');
      return saved == true;
    } catch (_) {
      return false;
    }
  }

  /// JPEG paths under the active iOS card security scope (full tree).
  /// Empty on non-iOS or when no volume is open.
  static Future<List<String>> listCardJpegs() async {
    final entries = await listCardJpegEntries();
    return [for (final e in entries) e.path];
  }

  /// Small JPEG preview of a card photo under the active iOS card scope.
  static Future<Uint8List?> cardThumbnail(String path) async {
    if (kIsWeb || !Platform.isIOS) return null;
    try {
      return await _cardVolumeChannel
          .invokeMethod<Uint8List>('thumbnail', {'path': path});
    } catch (_) {
      return null;
    }
  }

  /// JPEGs + camera Protect flags under the active iOS card security scope.
  static Future<List<CardJpegEntry>> listCardJpegEntries() async {
    if (kIsWeb || !Platform.isIOS) return const [];
    try {
      final raw =
          await _cardVolumeChannel.invokeMethod<List<dynamic>>('listJpegs');
      if (raw == null || raw.isEmpty) return const [];
      final out = <CardJpegEntry>[];
      for (final item in raw) {
        if (item is String && item.isNotEmpty) {
          out.add(CardJpegEntry(path: item));
          continue;
        }
        if (item is Map) {
          final path = item['path']?.toString() ?? '';
          if (path.isEmpty) continue;
          final locked = item['locked'] == true;
          final size = item['size'];
          out.add(
            CardJpegEntry(
              path: path,
              locked: locked,
              size: size is int ? size : int.tryParse('$size') ?? 0,
            ),
          );
        }
      }
      return out;
    } catch (e) {
      print('Card volume listJpegs exception: $e');
      return const [];
    }
  }

  /// Copy one JPEG off the open iOS card into the app sandbox.
  ///
  /// Dart [File.copy] cannot read Files / Locations security scopes. The native
  /// side copies with the URL from the listing still held open.
  static Future<bool> copyCardFile({
    required String source,
    required String dest,
  }) async {
    if (kIsWeb || !Platform.isIOS) {
      try {
        await File(source).copy(dest);
        return true;
      } catch (_) {
        return false;
      }
    }
    try {
      final copied = await _cardVolumeChannel.invokeMethod<bool>(
        'copyCardFile',
        {'source': source, 'dest': dest},
      );
      return copied == true;
    } catch (e) {
      print('Card volume copyCardFile exception: $e');
      return false;
    }
  }

  /// Import card JPEGs into [destFolder] in one native batch (iOS).
  ///
  /// Native holds the card scope on one serial queue, reads each file into
  /// the app temp folder, then moves it into the session. [onOutcome] fires
  /// as each file finishes. Off iOS this is a plain per-file copy.
  static Future<List<CardCopyOutcome>> importCardJpegs({
    required String destFolder,
    required List<CardCopyJob> jobs,
    void Function(CardCopyOutcome outcome)? onOutcome,
  }) async {
    if (jobs.isEmpty) return const [];
    final reported = <String>{};
    final outcomes = <CardCopyOutcome>[];
    void report(CardCopyOutcome outcome) {
      if (!reported.add(outcome.source)) return;
      outcomes.add(outcome);
      onOutcome?.call(outcome);
    }

    if (kIsWeb || !Platform.isIOS) {
      for (final job in jobs) {
        try {
          await File(job.source).copy(job.dest);
          report(CardCopyOutcome(source: job.source, ok: true));
        } catch (e) {
          report(CardCopyOutcome(
              source: job.source, ok: false, error: 'Copy: $e'));
        }
      }
      return outcomes;
    }

    _cardVolumeChannel.setMethodCallHandler((call) async {
      if (call.method == 'importProgress') {
        final outcome = CardCopyOutcome.fromNative(call.arguments);
        if (outcome != null) report(outcome);
      }
      return null;
    });
    try {
      final raw = await _cardVolumeChannel.invokeMethod<List<dynamic>>(
        'importLockedJpegs',
        {
          'destFolder': destFolder,
          'items': [
            for (final job in jobs) {'source': job.source, 'dest': job.dest},
          ],
        },
      );
      for (final item in raw ?? const []) {
        final outcome = CardCopyOutcome.fromNative(item);
        if (outcome != null) report(outcome);
      }
      for (final job in jobs) {
        report(CardCopyOutcome(
          source: job.source,
          ok: false,
          error: 'Native: no result for this file',
        ));
      }
    } on MissingPluginException {
      for (final job in jobs) {
        report(CardCopyOutcome(
          source: job.source,
          ok: false,
          error: 'Native: importLockedJpegs missing in this build',
        ));
      }
    } on PlatformException catch (e) {
      for (final job in jobs) {
        report(CardCopyOutcome(
          source: job.source,
          ok: false,
          error: 'Native: ${e.code} ${e.message ?? ''}'.trim(),
        ));
      }
    } catch (e) {
      for (final job in jobs) {
        report(CardCopyOutcome(
            source: job.source, ok: false, error: 'Native: $e'));
      }
    } finally {
      _cardVolumeChannel.setMethodCallHandler(null);
    }
    return outcomes;
  }

  /// Native Darwin Protect probe (immutable / owner-write). iOS only.
  static Future<bool> probeCardFileLocked(String path) async {
    if (kIsWeb || !Platform.isIOS || path.isEmpty) return false;
    try {
      final locked = await _cardVolumeChannel.invokeMethod<bool>(
        'probeFileLocked',
        path,
      );
      return locked == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> releaseCardVolumeAccess() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _cardVolumeChannel.invokeMethod<void>('releaseAccess');
    } catch (_) {}
  }

  static Future<void> clearSavedCardVolume() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _cardVolumeChannel.invokeMethod<void>('clearSavedCard');
    } catch (_) {}
  }

  /// Pick a file. macOS keeps AppleScript; other platforms use [file_picker].
  static Future<String?> pickFile({
    List<String>? allowedExtensions,
    String? initialDirectory,
  }) async {
    if (!kIsWeb && Platform.isMacOS) {
      return _pickFileMacOS(
        allowedExtensions: allowedExtensions,
        initialDirectory: initialDirectory,
      );
    }
    try {
      if (!await ensureMediaReadPermission()) {
        print('File picker: media permission denied');
        return null;
      }
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose file',
        initialDirectory: initialDirectory,
        type: allowedExtensions == null || allowedExtensions.isEmpty
            ? FileType.any
            : FileType.custom,
        allowedExtensions: allowedExtensions,
      );
      if (result == null || result.files.isEmpty) return null;
      return result.files.single.path;
    } catch (e) {
      print('File picker exception: $e');
      return null;
    }
  }

  /// Pick a macOS `.app` (or executable path on other platforms).
  ///
  /// On macOS uses a native [NSOpenPanel] via MethodChannel so `.app` bundles
  /// are selectable and we avoid AppleScript deadlocks with Flutter dialogs.
  static Future<String?> pickApplication({
    String? initialDirectory,
  }) async {
    if (!kIsWeb && Platform.isMacOS) {
      return _pickApplicationMacOS();
    }
    return pickFile(
      allowedExtensions: Platform.isWindows ? ['exe'] : null,
      initialDirectory:
          initialDirectory ?? (Platform.isLinux ? '/usr/bin' : null),
    );
  }

  /// Android needs runtime media/storage access for auto-discovered card mounts.
  ///
  /// iOS always returns true: session folders and UIDocumentPicker security
  /// scopes do not use the Photos library. Requesting [Permission.photos] on
  /// iOS without `NSPhotoLibraryUsageDescription` terminates the process.
  static Future<bool> ensureMediaReadPermission() async {
    if (kIsWeb) return true;
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      return true;
    }
    if (Platform.isIOS) {
      return true;
    }
    if (Platform.isAndroid) {
      final photos = await Permission.photos.request();
      if (photos.isGranted || photos.isLimited) return true;
      final storage = await Permission.storage.request();
      return storage.isGranted;
    }
    return true;
  }

  static Future<String?> _pickDirectoryMacOS({
    String? initialDirectory,
    String? prompt,
  }) async {
    try {
      String script = 'set chosenFolder to choose folder';
      if (prompt != null && prompt.trim().isNotEmpty) {
        script += ' with prompt ${_appleScriptString(prompt.trim())}';
      }

      if (initialDirectory != null && initialDirectory.isNotEmpty) {
        String normalizedPath = _normalizePath(initialDirectory);

        if (Directory(normalizedPath).existsSync()) {
          final appleScriptPath = _appleScriptString(normalizedPath);
          script += ' default location (POSIX file $appleScriptPath as alias)';
        } else {
          print('Initial directory does not exist, ignoring: $normalizedPath');
        }
      }

      script += '\nreturn POSIX path of chosenFolder';

      final result = await Process.run('osascript', ['-e', script]);

      if (result.exitCode == 0) {
        final path = result.stdout.toString().trim();
        return path.isEmpty ? null : path;
      } else {
        print('Directory picker error: ${result.stderr}');
        return null;
      }
    } catch (e) {
      print('Directory picker exception: $e');
      return null;
    }
  }

  static Future<String?> _pickFileMacOS({
    List<String>? allowedExtensions,
    String? initialDirectory,
  }) async {
    try {
      String script = 'set chosenFile to choose file';

      if (allowedExtensions != null && allowedExtensions.isNotEmpty) {
        final extensions = allowedExtensions.map((ext) {
          final token = ext.trim();
          if (token.contains('.') && !token.startsWith('.')) {
            return '"$token"';
          }
          final dotted = token.startsWith('.') ? token : '.$token';
          return '"$dotted"';
        }).join(', ');
        script += ' of type {$extensions}';
      }

      if (initialDirectory != null && initialDirectory.isNotEmpty) {
        String normalizedPath = _normalizePath(initialDirectory);

        if (Directory(normalizedPath).existsSync()) {
          final appleScriptPath = _appleScriptString(normalizedPath);
          script += ' default location (POSIX file $appleScriptPath as alias)';
        } else {
          print('Initial directory does not exist, ignoring: $normalizedPath');
        }
      }

      script += '\nreturn POSIX path of chosenFile';

      final result = await Process.run('osascript', ['-e', script]);

      if (result.exitCode == 0) {
        final path = result.stdout.toString().trim();
        return path.isEmpty ? null : path;
      } else {
        print('File picker error: ${result.stderr}');
        return null;
      }
    } catch (e) {
      print('File picker exception: $e');
      return null;
    }
  }

  static Future<String?> _pickApplicationMacOS() async {
    try {
      final path =
          await _filePickerChannel.invokeMethod<String>('pickApplication');
      if (path == null || path.isEmpty) return null;
      return path;
    } on MissingPluginException {
      // Fallback for tests / older builds without the native channel.
      return _pickApplicationMacOSAppleScriptFallback();
    } on PlatformException catch (e) {
      print('Application picker error: $e');
      return null;
    } catch (e) {
      print('Application picker exception: $e');
      return null;
    }
  }

  static Future<String?> _pickApplicationMacOSAppleScriptFallback() async {
    try {
      const script = '''
set chosenApp to choose application with prompt "Choose Photoshop"
return POSIX path of (path to chosenApp)
''';
      final result = await Process.run('osascript', ['-e', script]);
      if (result.exitCode == 0) {
        final path = result.stdout.toString().trim();
        return path.isEmpty ? null : path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Normalize a path to ensure it's a valid POSIX path
  /// Converts HFS+ style paths (colon-separated) to POSIX (slash-separated)
  static String _normalizePath(String path) {
    if (path.contains(':') && !path.contains('/')) {
      List<String> parts = path.split(':');
      parts = parts.where((part) => part.isNotEmpty).toList();

      if (parts.isNotEmpty) {
        String volumeName = parts[0];
        List<String> subdirs = parts.sublist(1);

        if (subdirs.isEmpty) {
          return '/Volumes/$volumeName';
        } else {
          return '/Volumes/$volumeName/${subdirs.join('/')}';
        }
      }
    }

    return path;
  }

  static String _appleScriptString(String value) {
    final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }
}
