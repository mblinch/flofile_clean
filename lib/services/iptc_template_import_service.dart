import 'dart:convert';
import 'dart:io';

import '../metadata/jpeg/dart_jpeg_metadata_reader.dart';
import '../metadata/xmp_sidecar_reader.dart';
import 'flofile_storage_service.dart';
import '../utils/exiftool_helper.dart';

class _GettyIimParseResult {
  const _GettyIimParseResult({required this.values, required this.skippedCount});

  final Map<String, String> values;
  final int skippedCount;
}

class _IimLineParse {
  const _IimLineParse({required this.dataset, required this.value});

  final int dataset;
  final String value;
}

/// Result of importing an external IPTC template (Getty .txt, Photo Mechanic .xmp, etc.).
class IptcTemplateImportResult {
  const IptcTemplateImportResult({
    required this.values,
    this.sourceLabel,
    this.skippedFieldCount = 0,
  });

  final Map<String, String> values;
  final String? sourceLabel;
  final int skippedFieldCount;

  bool get isEmpty => values.isEmpty;
}

/// Parses Getty GIFT / IIM text templates and XMP sidecars into FloFile panel keys.
class IptcTemplateImportService {
  IptcTemplateImportService._();

  static const _supportedExtensions = ['txt', 'xmp', 'jpg', 'jpeg'];

  /// IPTC-IIM dataset → FloFile startup panel storage key.
  static const Map<int, String> _iimDatasetToPanelKey = {
    10: 'Urgency',
    15: 'Category',
    25: 'Keywords',
    40: 'Special Instructions',
    55: 'Time and Date',
    80: 'Creator',
    85: 'Job Title',
    90: 'City',
    92: 'Stadium',
    95: 'Province/State',
    100: 'Country Code',
    101: 'Country',
    103: 'MEID',
    105: 'Headline',
    110: 'Credit',
    115: 'Source',
    116: 'Copyright',
    118: 'Description Writers',
    120: 'Caption',
  };

  static Future<IptcTemplateImportResult?> importFromPath(String filePath) async {
    final ext = filePath.split('.').last.toLowerCase();
    if (!_supportedExtensions.contains(ext)) {
      throw FormatException(
        'Unsupported file type ".$ext". Use .txt (Getty), .xmp, or .jpg.',
      );
    }

    if (ext == 'txt') {
      final content = await File(filePath).readAsString();
      final parsed = parseGettyIimText(content);
      return IptcTemplateImportResult(
        values: parsed.values,
        sourceLabel: 'Getty template',
        skippedFieldCount: parsed.skippedCount,
      );
    }

    // iOS/Android have no ExifTool: read XMP sidecars and JPEGs in Dart.
    // On desktop, fall back to the Dart reader if ExifTool fails.
    Map<String, dynamic>? meta;
    if (!FloFileStorage.isMobilePlatform) {
      meta = await _readMetadataViaExiftool(filePath);
    }
    if (meta == null || meta.isEmpty) {
      final dartMeta = ext == 'xmp'
          ? await XmpSidecarReader.readFile(filePath)
          : await DartJpegMetadataReader.readFile(filePath);
      if (dartMeta != null && dartMeta.isNotEmpty) meta = dartMeta;
    }
    if (meta == null) {
      throw Exception('Could not read metadata from file.');
    }
    final values = panelValuesFromExiftool(meta);
    return IptcTemplateImportResult(
      values: values,
      sourceLabel: ext == 'xmp' ? 'XMP template' : 'Image metadata',
    );
  }

  /// Parses `2:dataset:maxBytes:value` lines (Getty GIFT / standard IIM export).
  static _GettyIimParseResult parseGettyIimText(String content) {
    final values = <String, String>{};
    final supplemental = <String>[];
    var skipped = 0;

    for (final line in content.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

      final parsed = _parseIimLine(trimmed);
      if (parsed == null) {
        skipped++;
        continue;
      }

      final dataset = parsed.dataset;
      final value = parsed.value.trim();
      if (value.isEmpty) continue;

      if (dataset == 20) {
        supplemental.add(value);
        continue;
      }

      final key = _iimDatasetToPanelKey[dataset];
      if (key == null) {
        skipped++;
        continue;
      }

      if (key == 'Time and Date') {
        values[key] = _formatIimDate(value);
      } else if (key == 'Urgency') {
        values[key] = value;
      } else {
        values[key] = value;
      }
    }

    for (var i = 0; i < supplemental.length && i < 3; i++) {
      values['Supp Cat ${i + 1}'] = supplemental[i];
    }

    return _GettyIimParseResult(values: values, skippedCount: skipped);
  }

  static _IimLineParse? _parseIimLine(String line) {
    // Format: 2:dataset:maxBytes:value (value may contain colons)
    final match = RegExp(r'^2:(\d+):\d+:(.*)$').firstMatch(line);
    if (match == null) return null;
    final dataset = int.tryParse(match.group(1)!);
    if (dataset == null) return null;
    return _IimLineParse(dataset: dataset, value: match.group(2)!);
  }

  static String _formatIimDate(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 8) {
      return '${digits.substring(0, 4)}-${digits.substring(4, 6)}-${digits.substring(6, 8)}';
    }
    return raw;
  }

  static Future<Map<String, dynamic>?> _readMetadataViaExiftool(
    String filePath,
  ) async {
    final proc = await ExiftoolHelper.run(['-a', '-j', ...applyCompareTags, filePath]);
    if (!proc.isSuccess) return null;
    final List data = jsonDecode(proc.stdoutText);
    if (data.isEmpty) return null;
    return data.first as Map<String, dynamic>;
  }

  /// Tags read before apply-on-import to detect unchanged fields.
  static const applyCompareTags = [
      '-IPTC:Description',
      '-Description',
      '-IPTC:By-line',
      '-By-line',
      '-Creator',
      '-XMP-dc:Creator',
      '-XMP:Creator',
      '-Artist',
      '-EXIF:Artist',
      '-XMP-tiff:Artist',
      '-IPTC:OriginalTransmissionReference',
      '-OriginalTransmissionReference',
      '-TransmissionReference',
      '-MEID',
      '-CaptionWriter',
      '-XMP-photoshop:CaptionWriter',
      '-Writer-Editor',
      '-IPTC:Writer-Editor',
      '-IPTC:By-lineTitle',
      '-By-lineTitle',
      '-AuthorsPosition',
      '-IPTC:CopyrightNotice',
      '-CopyrightNotice',
      '-Copyright',
      '-XMP:Rights',
      '-XMP-dc:Rights',
      '-IPTC:Credit',
      '-Credit',
      '-IPTC:Source',
      '-Source',
      '-XMP:Source',
      '-IPTC:Headline',
      '-Headline',
      '-XMP:Title',
      '-IPTC:Keywords',
      '-Keywords',
      '-Subject',
      '-IPTC:Category',
      '-Category',
      '-IPTC:SupplementalCategories',
      '-SupplementalCategories',
      '-XMP-photoshop:SupplementalCategories',
      '-IPTC:ObjectName',
      '-ObjectName',
      '-IPTC:SubLocation',
      '-SubLocation',
      '-Sub-location',
      '-IPTC:Sub-location',
      '-Location',
      '-XMP:Location',
      '-XMP-iptcCore:Location',
      '-LocationShownSublocation',
      '-LocationCreatedSublocation',
      '-IPTC:City',
      '-City',
      '-IPTC:ProvinceState',
      '-ProvinceState',
      '-Province-State',
      '-IPTC:Province-State',
      '-State',
      '-XMP:State',
      '-XMP-photoshop:State',
      '-IPTC:CountryPrimaryLocationName',
      '-IPTC:Country-PrimaryLocationName',
      '-CountryPrimaryLocationName',
      '-Country-PrimaryLocationName',
      '-Country',
      '-XMP:Country',
      '-XMP-photoshop:Country',
      '-IPTC:CountryPrimaryLocationCode',
      '-IPTC:Country-PrimaryLocationCode',
      '-CountryPrimaryLocationCode',
      '-Country-PrimaryLocationCode',
      '-CountryCode',
      '-XMP:CountryCode',
      '-XMP-iptcCore:CountryCode',
      '-IPTC:SpecialInstructions',
      '-SpecialInstructions',
      '-XMP:Instructions',
      '-XMP-photoshop:Instructions',
      '-Instructions',
      '-XMP-getty:Personality',
      '-Personality',
      '-XMP:Personality',
      '-IPTC:Urgency',
      '-Urgency',
      '-XMP-photomech:CreatorIdentity',
      '-XMP:CreatorIdentity',
      '-CreatorIdentity',
      // Date/time — needed for "Already in files" city+date coverage and panel Time and Date.
      '-DateTimeOriginal',
      '-CreateDate',
      '-ModifyDate',
      '-SubSecTimeOriginal',
      '-IPTC:DateCreated',
      '-DateCreated',
      '-IPTC:TimeCreated',
      '-TimeCreated',
      '-XMP:DateCreated',
      '-XMP-photoshop:DateCreated',
    ];

  /// Reads metadata from [filePath] for apply skip-if-unchanged checks.
  static Future<Map<String, dynamic>?> readMetadata(String filePath) async {
    if (FloFileStorage.isMobilePlatform) {
      return DartJpegMetadataReader.readFile(filePath);
    }
    return _readMetadataViaExiftool(filePath);
  }

  /// One ExifTool pass for many files (used before batch IPTC apply on import).
  /// On mobile, reads each JPEG via the pure-Dart IPTC/XMP parser.
  static Future<Map<String, Map<String, dynamic>>> readMetadataBatch(
    List<String> filePaths,
  ) async {
    if (filePaths.isEmpty) return {};
    if (FloFileStorage.isMobilePlatform) {
      final out = <String, Map<String, dynamic>>{};
      for (final path in filePaths) {
        final meta = await DartJpegMetadataReader.readFile(path);
        if (meta == null || meta.isEmpty) continue;
        out[path] = meta;
        out[path.replaceAll('\\', '/')] = meta;
      }
      return out;
    }
    final proc = await ExiftoolHelper.run([
      '-a',
      '-j',
      ...applyCompareTags,
      ...filePaths,
    ]);
    // ExifTool often exits 1 on warnings while still returning usable JSON.
    final stdout = proc.stdoutText.trim();
    if (stdout.isEmpty) return {};
    try {
      final start = stdout.indexOf('[');
      final end = stdout.lastIndexOf(']');
      if (start < 0 || end <= start) return {};
      final List data = jsonDecode(stdout.substring(start, end + 1));
      final out = <String, Map<String, dynamic>>{};
      void index(String key, Map<String, dynamic> item) {
        if (key.isEmpty) return;
        out[key] = item;
        // ExifTool SourceFile spelling can differ from the path we passed in.
        final norm = key.replaceAll('\\', '/');
        out[norm] = item;
        if (norm.startsWith('./')) out[norm.substring(2)] = item;
      }

      for (var i = 0; i < data.length; i++) {
        final item = data[i];
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final source = map['SourceFile']?.toString();
        if (source != null && source.isNotEmpty) {
          index(source, map);
        }
        // Prefer stable lookup by the path we asked for (same order when possible).
        if (i < filePaths.length) {
          out[filePaths[i]] = map;
        }
      }
      // Also map each requested path to the matching SourceFile entry.
      final aliases = <String, Map<String, dynamic>>{};
      final knownKeys = out.keys.toList(growable: false);
      for (final path in filePaths) {
        if (out.containsKey(path)) continue;
        final base = path.split(Platform.pathSeparator).last;
        for (final key in knownKeys) {
          final keyBase = key.contains('\\')
              ? key.split('\\').last
              : key.split('/').last;
          if (key == path || key.endsWith(base) || keyBase == base) {
            aliases[path] = out[key]!;
            break;
          }
        }
      }
      out.addAll(aliases);
      return out;
    } catch (_) {
      return {};
    }
  }

  /// Maps ExifTool JSON (from .xmp, .jpg, etc.) to startup panel storage keys.
  static Map<String, String> panelValuesFromExiftool(Map<String, dynamic> meta) {
    final supplemental = _supplementalCategories(meta);
    final out = <String, String>{
      'Creator': _first(meta, [
        'IPTC:By-line',
        'By-line',
        'Creator',
        'XMP-dc:Creator',
        'XMP:Creator',
        'Artist',
        'EXIF:Artist',
        'XMP-tiff:Artist',
      ]),
      'MEID': _first(meta, [
        'IPTC:OriginalTransmissionReference',
        'OriginalTransmissionReference',
        'TransmissionReference',
        'MEID',
        'JobID',
      ]),
      'Description Writers': _first(meta, [
        'CaptionWriter',
        'XMP-photoshop:CaptionWriter',
        'IPTC:Writer-Editor',
        'Writer-Editor',
      ]),
      'Job Title': _first(meta, [
        'IPTC:By-lineTitle',
        'By-lineTitle',
        'AuthorsPosition',
        "Creator's Job Title",
      ]),
      'Copyright': _first(meta, [
        'IPTC:CopyrightNotice',
        'CopyrightNotice',
        'Copyright',
        // ExifTool -j without -G1 returns the short tag name for XMP-dc:Rights.
        'Rights',
        'XMP:Rights',
        'XMP-dc:Rights',
      ]),
      'Credit': _first(meta, ['IPTC:Credit', 'Credit']),
      'Source': _first(meta, ['IPTC:Source', 'Source', 'XMP:Source']),
      'Headline': _first(meta, ['IPTC:Headline', 'Headline']),
      'Keywords': _keywords(meta),
      'Personality': _personality(meta),
      'Caption': _first(meta, [
        'IPTC:Description',
        'Description',
        'XMP:Description',
        'XMP-dc:Description',
        'Caption-Abstract',
        'IPTC:Caption-Abstract',
      ]),
      'Object Name': _first(meta, [
        'IPTC:ObjectName',
        'ObjectName',
        'XMP:Title',
      ]),
      'Category': _first(meta, ['IPTC:Category', 'Category']),
      'Special Instructions': _first(meta, [
        'IPTC:SpecialInstructions',
        'SpecialInstructions',
        'XMP-photoshop:Instructions',
        'XMP:Instructions',
        'Instructions',
      ]),
      'Stadium': _first(meta, [
        'IPTC:SubLocation',
        'IPTC:Sub-location',
        'SubLocation',
        'Sub-location',
        'Location',
        'XMP:Location',
        'XMP-iptcCore:Location',
        'LocationShownSublocation',
        'LocationCreatedSublocation',
      ]),
      'City': _first(meta, ['IPTC:City', 'City']),
      'Province/State': _first(meta, [
        'IPTC:ProvinceState',
        'IPTC:Province-State',
        'ProvinceState',
        'Province-State',
        'State',
        'XMP:State',
        'XMP-photoshop:State',
      ]),
      'Country': _first(meta, [
        'IPTC:CountryPrimaryLocationName',
        'IPTC:Country-PrimaryLocationName',
        'CountryPrimaryLocationName',
        'Country-PrimaryLocationName',
        'Country',
        'XMP:Country',
        'XMP-photoshop:Country',
      ]),
      'Country Code': _first(meta, [
        'IPTC:CountryPrimaryLocationCode',
        'IPTC:Country-PrimaryLocationCode',
        'CountryPrimaryLocationCode',
        'Country-PrimaryLocationCode',
        'CountryCode',
        'XMP:CountryCode',
        'XMP-iptcCore:CountryCode',
      ]),
      "Creator's Identity": _firstScalar(meta, [
        'XMP-photomech:CreatorIdentity',
        'XMP:CreatorIdentity',
        'CreatorIdentity',
      ]),
      'Time and Date': _formatExifDateTime(meta),
      'Urgency': _first(meta, ['IPTC:Urgency', 'Urgency']),
    };

    if (supplemental.isNotEmpty) out['Supp Cat 1'] = supplemental[0];
    if (supplemental.length > 1) out['Supp Cat 2'] = supplemental[1];
    if (supplemental.length > 2) out['Supp Cat 3'] = supplemental[2];

    // Panel UI key is Location; Exiftool maps SubLocation → Stadium historically.
    final stadium = out['Stadium']?.trim() ?? '';
    if (stadium.isNotEmpty) {
      out.putIfAbsent('Location', () => stadium);
    }

    out.removeWhere((_, v) => v.trim().isEmpty);
    return out;
  }

  /// Getty often repeats each name in the XMP bag. Keep the first copy.
  static String _personality(Map<String, dynamic> meta) {
    for (final key in const [
      'XMP-getty:Personality',
      'Personality',
      'XMP:Personality',
    ]) {
      final raw = meta[key];
      if (raw == null) continue;
      final parts = <String>[];
      void addPiece(String value) {
        for (final piece in value.split(RegExp(r'[;|]'))) {
          final trimmed = piece.trim();
          if (trimmed.isNotEmpty) parts.add(trimmed);
        }
      }

      if (raw is List) {
        for (final item in raw) {
          addPiece(item.toString());
        }
      } else {
        addPiece(raw.toString());
      }
      final seen = <String>{};
      final unique = <String>[
        for (final part in parts)
          if (seen.add(part.toLowerCase())) part,
      ];
      if (unique.isNotEmpty) return unique.join(';');
    }
    return '';
  }

  /// Photographer tags Photo Mechanic shows for Creator / By-line.
  ///
  /// Intentionally excludes EXIF/TIFF Artist — a camera Artist value must not
  /// make Fill Gaps skip writing IPTC:By-line / XMP-dc:Creator.
  static String creatorPrimaryFromExiftool(Map<String, dynamic> meta) {
    return _first(meta, const [
      'IPTC:By-line',
      'By-line',
      'Creator',
      'XMP-dc:Creator',
      'XMP:Creator',
      'Photographer',
      'IPTC:Photographer',
      'XMP:Photographer',
    ]);
  }

  /// Copyright stores Photo Mechanic shows (IPTC notice + XMP rights).
  ///
  /// Intentionally excludes IFD0/EXIF Copyright — a leftover camera Copyright
  /// must not make Fill Gaps skip writing IPTC:CopyrightNotice / XMP-dc:Rights.
  static String copyrightPrimaryFromExiftool(Map<String, dynamic> meta) {
    return _first(meta, const [
      'IPTC:CopyrightNotice',
      'CopyrightNotice',
      'XMP-dc:Rights',
      'XMP:Rights',
      'Rights',
    ]);
  }

  static String _first(Map<String, dynamic> meta, List<String> keys) {
    for (final key in keys) {
      final raw = meta[key];
      if (raw == null) continue;
      if (raw is List) {
        final parts = raw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (parts.isNotEmpty) return parts.join(', ');
      } else {
        final v = raw.toString().trim();
        if (v.isNotEmpty) return v;
      }
    }
    return '';
  }

  /// Like [_first] but uses only the first list item (avoids duplicate bag values).
  static String _firstScalar(Map<String, dynamic> meta, List<String> keys) {
    for (final key in keys) {
      final raw = meta[key];
      if (raw == null) continue;
      if (raw is List) {
        for (final item in raw) {
          final v = item.toString().trim();
          if (v.isNotEmpty) return v;
        }
      } else {
        final v = raw.toString().trim();
        if (v.isNotEmpty) return v;
      }
    }
    return '';
  }

  static String _keywords(Map<String, dynamic> meta) {
    final raw = meta['IPTC:Keywords'] ??
        meta['Keywords'] ??
        meta['Subject'] ??
        meta['XMP:Subject'];
    if (raw == null) return '';
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .join(', ');
    }
    var s = raw.toString().trim();
    if (s.startsWith('[') && s.endsWith(']')) {
      s = s.substring(1, s.length - 1);
    }
    return s
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .join(', ');
  }

  static List<String> _supplementalCategories(Map<String, dynamic> meta) {
    final values = <String>[];
    void collect(dynamic v) {
      if (v == null) return;
      if (v is List) {
        values.addAll(
          v.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
        );
      } else {
        final s = v.toString().trim();
        if (s.contains(',')) {
          values.addAll(
            s.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
          );
        } else if (s.isNotEmpty) {
          values.add(s);
        }
      }
    }

    collect(meta['IPTC:SupplementalCategories']);
    collect(meta['SupplementalCategories']);
    collect(meta['XMP-photoshop:SupplementalCategories']);

    final seen = <String>{};
    return values.where((e) => seen.add(e)).toList(growable: false);
  }

  /// IPTC panel value for the "Time and Date" field.
  static String formatExifDateTimeForPanel(Map<String, dynamic> meta) =>
      _formatExifDateTime(meta);

  static const _dateTimeTagKeys = [
    'DateTimeOriginal',
    'CreateDate',
    'ModifyDate',
    'IPTC:DateCreated',
    'DateCreated',
    'XMP:DateCreated',
    'XMP-photoshop:DateCreated',
  ];

  static String _formatExifDateTime(Map<String, dynamic> meta) {
    final dt = parseExifDateTimeFromMeta(meta);
    if (dt == null) {
      final raw = _first(meta, _dateTimeTagKeys);
      final time = _first(meta, ['IPTC:TimeCreated', 'TimeCreated']);
      if (raw.isEmpty) return '';
      if (time.isEmpty) return raw;
      return '$raw $time';
    }
    final datePart =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final timePart = _formatClockTime(
      hour: dt.hour,
      minute: dt.minute,
      second: dt.second,
      use24Hour: true,
    );
    return '$datePart $timePart';
  }

  /// Parses EXIF date/time from metadata, truncating sub-second precision to ms.
  static DateTime? parseExifDateTimeFromMeta(Map<String, dynamic> meta) {
    final raw = _first(meta, _dateTimeTagKeys);
    if (raw.isEmpty) return null;
    final subSec = _first(meta, ['SubSecTimeOriginal']);
    try {
      // IPTC DateCreated is often YYYYMMDD or YYYY:MM:DD without a time.
      final normalized = raw.contains(' ')
          ? raw
          : () {
              final time = _first(meta, ['IPTC:TimeCreated', 'TimeCreated']);
              if (time.isEmpty) return raw;
              return '$raw $time';
            }();
      return _parseExifDateTimeString(normalized, subSec);
    } catch (_) {
      return null;
    }
  }

  /// Compact date for UI previews: `May 27, 2026`.
  static String formatExifDateHeading(Map<String, dynamic> meta) {
    final dt = parseExifDateTimeFromMeta(meta);
    if (dt == null) return '';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  /// Compact time for UI previews: `3:45:12 PM`.
  static String formatExifTimeHeading(Map<String, dynamic> meta) {
    final dt = parseExifDateTimeFromMeta(meta);
    if (dt == null) return '';
    return _formatClockTime(
      hour: dt.hour,
      minute: dt.minute,
      second: dt.second,
      use24Hour: false,
    );
  }

  static String _formatClockTime({
    required int hour,
    required int minute,
    required int second,
    required bool use24Hour,
  }) {
    final minuteStr = minute.toString().padLeft(2, '0');
    final secondStr = second.toString().padLeft(2, '0');

    if (use24Hour) {
      final hourStr = hour.toString().padLeft(2, '0');
      return '$hourStr:$minuteStr:$secondStr';
    }

    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    final ampm = hour >= 12 ? 'PM' : 'AM';
    return '$displayHour:$minuteStr:$secondStr $ampm';
  }

  static DateTime _parseExifDateTimeString(String dateStr, [String? subSecTime]) {
    var normalized = dateStr.trim().replaceFirst('T', ' ');
    normalized = normalized.replaceFirst(RegExp(r'[+-]\d{2}:\d{2}$'), '');
    normalized = normalized.replaceFirst(RegExp(r'Z$'), '');

    var isoStr = normalized.replaceFirst(':', '-').replaceFirst(':', '-');

    int milliseconds = 0;
    String baseStr = isoStr;

    if (isoStr.contains('.')) {
      final dotIndex = isoStr.indexOf('.');
      baseStr = isoStr.substring(0, dotIndex);
      milliseconds = _subSecToMilliseconds(isoStr.substring(dotIndex + 1));
    } else if (subSecTime != null && subSecTime.isNotEmpty) {
      milliseconds = _subSecToMilliseconds(subSecTime);
    }

    final baseDateTime = DateTime.parse(baseStr);
    return DateTime(
      baseDateTime.year,
      baseDateTime.month,
      baseDateTime.day,
      baseDateTime.hour,
      baseDateTime.minute,
      baseDateTime.second,
      milliseconds,
    );
  }

  /// Sub-second EXIF values may include microseconds or more; display only ms.
  static int _subSecToMilliseconds(String subSec) {
    final digits = subSec.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return 0;
    if (digits.length <= 3) return int.parse(digits);
    return int.parse(digits.substring(0, 3));
  }
}
