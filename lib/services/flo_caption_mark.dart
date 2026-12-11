import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../metadata/jpeg/dart_jpeg_caption_writer.dart';
import '../metadata/jpeg/jpeg_segments.dart';
import '../metadata/jpeg/xmp_packet.dart';
import '../utils/exiftool_helper.dart';
import 'flofile_storage_service.dart';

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

  /// Who checked the caption: [reviewAi] = written by an AI (Claude
  /// connector) and not checked yet; [reviewVerified] = checked by the
  /// photographer. Empty for captions written by hand.
  static const reviewTag = 'XMP-flofile:CaptionReview';
  static const reviewAi = 'ai';
  static const reviewVerified = 'verified';

  static const modeFreeform = 'freeform';
  static const modeVerb = 'verb';

  /// Bump when the ExifTool config schema changes so the temp file rewrites.
  static const _configVersion = '3';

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
    CaptionReview => { },
);

1;
''';

  static Future<String> configPath() => _configPath();

  /// Phones have no ExifTool: the marks are read and written in Dart there,
  /// like the caption itself (DartJpegCaptionWriter).
  @visibleForTesting
  static bool? useDartOverride;

  static bool get _useDart =>
      useDartOverride ?? FloFileStorage.isMobilePlatform;

  /// Sets (non-empty) or clears (empty) one flofile tag, by its local name.
  static void _set(XmpPacket xmp, String name, String value) =>
      xmp.setScalar(XmpPacket.flofileKey(name), value);

  /// Tag constants are `XMP-flofile:<name>`; XmpPacket keys use the name.
  static String _name(String tagConst) => tagConst.split(':').last;

  static Future<void> _updateEach(
    List<String> files,
    void Function(XmpPacket xmp) update,
  ) async {
    for (final path in files) {
      try {
        await DartJpegCaptionWriter.updateXmpFile(path, update);
      } catch (_) {}
    }
  }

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
    if (_useDart) {
      await _updateEach(files, (xmp) {
        _set(xmp, _name(tag), value);
        if (captionHash != null) _set(xmp, _name(hashTag), captionHash);
        if (captionMode != null) _set(xmp, _name(modeTag), captionMode);
        if (clearFreeformFields) {
          _set(xmp, _name(leadTag), '');
          _set(xmp, _name(periodTag), '');
        } else {
          if (captionLead != null) _set(xmp, _name(leadTag), captionLead);
          if (captionPeriod != null) {
            _set(xmp, _name(periodTag), captionPeriod);
          }
        }
      });
      return;
    }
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
    if (_useDart) {
      await _updateEach(files, (xmp) {
        for (final t in [tag, hashTag, modeTag, leadTag, periodTag, reviewTag]) {
          _set(xmp, _name(t), '');
        }
      });
      return;
    }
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
          '-$reviewTag=',
          '-overwrite_original',
          path,
        ]);
      }
    } catch (_) {}
  }

  /// Writes the review state ([reviewAi], [reviewVerified] or '' to clear).
  static Future<void> setReview(Iterable<String> paths, String review) async {
    final files = paths.where((path) => path.trim().isNotEmpty).toList();
    if (files.isEmpty) return;
    if (_useDart) {
      await _updateEach(files, (xmp) => _set(xmp, _name(reviewTag), review));
      return;
    }
    try {
      final config = await _configPath();
      for (final path in files) {
        await ExiftoolHelper.run([
          '-config',
          config,
          '-$reviewTag=$review',
          '-overwrite_original',
          '-P',
          path,
        ]);
      }
    } catch (_) {}
  }

  /// The Flo marks in [jpegBytes] (all empty when it has none).
  static FloCaptionFileMeta metaFromJpegBytes(Uint8List jpegBytes) {
    final xml = JpegSegments.parse(jpegBytes).readXmpXml();
    if (xml == null) return const FloCaptionFileMeta();
    final fields = XmpPacket.parse(xml).fields;
    String f(String tagConst) =>
        (fields[XmpPacket.flofileKey(_name(tagConst))] as String?) ?? '';
    return FloCaptionFileMeta(
      saved: f(tag).trim() == value,
      hash: f(hashTag).trim(),
      mode: f(modeTag).trim(),
      lead: f(leadTag),
      period: f(periodTag).trim(),
      review: f(reviewTag).trim(),
    );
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
    if (_useDart) return _readMetaDart(files);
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
          '-$reviewTag',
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
            review: item['CaptionReview']?.toString().trim() ?? '',
          );
        }
      }
    } catch (_) {}
    return found;
  }
}

Future<Map<String, FloCaptionFileMeta>> _readMetaDart(
  List<String> files,
) async {
  final found = <String, FloCaptionFileMeta>{};
  for (final path in files) {
    try {
      if (!DartJpegCaptionWriter.isJpegPath(path)) continue;
      found[path] = FloCaptionMark.metaFromJpegBytes(
        await File(path).readAsBytes(),
      );
    } catch (_) {}
  }
  return found;
}

/// Flo XMP caption fields read from one JPG.
class FloCaptionFileMeta {
  const FloCaptionFileMeta({
    this.saved = false,
    this.hash = '',
    this.mode = '',
    this.lead = '',
    this.period = '',
    this.review = '',
  });

  final bool saved;
  final String hash;
  final String mode;
  final String lead;
  final String period;

  /// [FloCaptionMark.reviewTag]: 'ai', 'verified' or ''.
  final String review;
}
