import 'dart:convert';
import 'dart:io';

import '../utils/exiftool_helper.dart';

/// FloFile caption provenance stored in the JPG (XMP-flofile:*).
///
/// Travels with the file — not a sidecar. Used to tell Flo-saved captions
/// from Photo Mechanic / template boilerplate on reopen.
class FloCaptionMark {
  FloCaptionMark._();

  static const value = '1';
  static const tag = 'XMP-flofile:CaptionSaved';
  static const hashTag = 'XMP-flofile:CaptionHash';
  static const modeTag = 'XMP-flofile:CaptionMode';
  static const leadTag = 'XMP-flofile:CaptionLead';
  static const periodTag = 'XMP-flofile:CaptionPeriod';

  static const modeFreeform = 'freeform';
  static const modeVerb = 'verb';

  /// Bump when the ExifTool config schema changes so the temp file rewrites.
  static const _configVersion = '2';

  static const protectedFieldKeys = {
    'Caption',
    'Personality',
    'Keywords',
  };

  static Map<String, String> withoutProtectedFields(
    Map<String, String> preset,
  ) {
    return Map<String, String>.from(preset)..removeWhere(
        (key, _) => protectedFieldKeys.contains(key),
      );
  }

  static Set<String> withoutProtectedClears(Set<String> cleared) {
    return cleared.where((key) => !protectedFieldKeys.contains(key)).toSet();
  }

  static const _config = r'''
%Image::ExifTool::UserDefined = (
    'Image::ExifTool::XMP::Main' => {
        flofile => {
            SubDirectory => {
                TagTable => 'Image::ExifTool::UserDefined::flofile',
            },
        },
    },
);

%Image::ExifTool::UserDefined::flofile = (
    GROUPS => { 0 => 'XMP', 1 => 'XMP-flofile', 2 => 'Image' },
    NAMESPACE => { 'flofile' => 'http://ns.flofilecaptions.com/flofile/1.0/' },
    WRITABLE => 'string',
    CaptionSaved => { },
    CaptionHash => { },
    CaptionMode => { },
    CaptionLead => { },
    CaptionPeriod => { },
);

1;
''';

  static Future<String> configPath() => _configPath();

  static Future<String> _configPath() async {
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'flofile_exiftool_v$_configVersion.config',
    );
    if (!await file.exists() || await file.length() == 0) {
      await file.writeAsString(_config);
    }
    return file.path;
  }

  /// Writes CaptionSaved=1 plus optional hash/mode/lead/period.
  static Future<void> markSaved(
    Iterable<String> paths, {
    String? captionHash,
    String? captionMode,
    String? captionLead,
    String? captionPeriod,
    bool clearFreeformFields = false,
  }) async {
    final files = paths.where((path) => path.trim().isNotEmpty).toList();
    if (files.isEmpty) return;
    try {
      final config = await _configPath();
      for (final path in files) {
        final args = <String>[
          '-config',
          config,
          '-$tag=$value',
        ];
        if (captionHash != null) {
          args.add(
            captionHash.isEmpty ? '-$hashTag=' : '-$hashTag=$captionHash',
          );
        }
        if (captionMode != null) {
          args.add(
            captionMode.isEmpty ? '-$modeTag=' : '-$modeTag=$captionMode',
          );
        }
        if (clearFreeformFields) {
          args.addAll(['-$leadTag=', '-$periodTag=']);
        } else {
          if (captionLead != null) {
            args.add(
              captionLead.isEmpty ? '-$leadTag=' : '-$leadTag=$captionLead',
            );
          }
          if (captionPeriod != null) {
            args.add(
              captionPeriod.isEmpty
                  ? '-$periodTag='
                  : '-$periodTag=$captionPeriod',
            );
          }
        }
        args.addAll(['-overwrite_original', '-P', path]);
        await ExiftoolHelper.run(args);
      }
    } catch (_) {}
  }

  /// Removes all Flo caption marks so a wiped file is not treated as captioned.
  static Future<void> clearSaved(Iterable<String> paths) async {
    final files = paths.where((path) => path.trim().isNotEmpty).toList();
    if (files.isEmpty) return;
    try {
      final config = await _configPath();
      for (final path in files) {
        await ExiftoolHelper.run([
          '-config',
          config,
          '-$tag=',
          '-$hashTag=',
          '-$modeTag=',
          '-$leadTag=',
          '-$periodTag=',
          '-overwrite_original',
          path,
        ]);
      }
    } catch (_) {}
  }

  static Future<bool> isSaved(String path) async {
    final saved = await savedPaths([path]);
    return saved.contains(path);
  }

  /// Paths whose file already carries a FloFile caption-saved mark.
  static Future<Set<String>> savedPaths(Iterable<String> paths) async {
    final meta = await readMeta(paths);
    return {
      for (final e in meta.entries)
        if (e.value.saved) e.key,
    };
  }

  /// Batch-read Flo XMP caption fields for [paths].
  static Future<Map<String, FloCaptionFileMeta>> readMeta(
    Iterable<String> paths,
  ) async {
    final files = paths.where((path) => path.trim().isNotEmpty).toList();
    if (files.isEmpty) return const {};
    final found = <String, FloCaptionFileMeta>{};
    try {
      final config = await _configPath();
      const chunk = 40;
      for (var i = 0; i < files.length; i += chunk) {
        final end = i + chunk > files.length ? files.length : i + chunk;
        final slice = files.sublist(i, end);
        final proc = await ExiftoolHelper.run([
          '-config',
          config,
          '-j',
          '-$tag',
          '-$hashTag',
          '-$modeTag',
          '-$leadTag',
          '-$periodTag',
          ...slice,
        ]);
        if (!proc.isSuccess || proc.stdoutText.trim().isEmpty) continue;
        final decoded = jsonDecode(proc.stdoutText);
        if (decoded is! List) continue;
        for (final item in decoded) {
          if (item is! Map) continue;
          final source = item['SourceFile']?.toString();
          if (source == null || source.isEmpty) continue;
          found[source] = FloCaptionFileMeta(
            saved: item['CaptionSaved']?.toString().trim() == value,
            hash: item['CaptionHash']?.toString().trim() ?? '',
            mode: item['CaptionMode']?.toString().trim() ?? '',
            lead: item['CaptionLead']?.toString() ?? '',
            period: item['CaptionPeriod']?.toString().trim() ?? '',
          );
        }
      }
    } catch (_) {}
    return found;
  }
}

/// Flo XMP caption fields read from one JPG.
class FloCaptionFileMeta {
  const FloCaptionFileMeta({
    this.saved = false,
    this.hash = '',
    this.mode = '',
    this.lead = '',
    this.period = '',
  });

  final bool saved;
  final String hash;
  final String mode;
  final String lead;
  final String period;
}
