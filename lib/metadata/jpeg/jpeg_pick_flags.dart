import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'iptc_iim.dart';
import 'jpeg_segments.dart';
import 'photoshop_irb.dart';

/// Camera / Photo Mechanic pick signals used for card ingest filtering.
///
/// A file is a pick when [isPick] is true:
/// - rated: XMP/EXIF star rating > 0
/// - tagged: Photo Mechanic `Tagged` / `PMKeep` / `Prefs` (XMP or IPTC 2:221)
/// - locked: camera Protect / DCF FAT read-only (immutable or owner-write
///   cleared), or XMP Protect
///
/// Limitation: Protect is a filesystem attribute (DCF), not MakerNotes. When
/// the mount (e.g. some iOS LIFS grants) does not expose immutable / no-write,
/// locked stays false and only PM Tagged / rating still select picks.
class JpegPickFlags {
  const JpegPickFlags({
    this.rating = 0,
    this.tagged = false,
    this.locked = false,
    this.label,
  });

  final int rating;
  final bool tagged;
  final bool locked;
  final String? label;

  bool get rated => rating > 0;

  /// Ingest when tagged, locked (protected), or rated.
  bool get isPick => tagged || locked || rated;

  JpegPickFlags copyWith({
    int? rating,
    bool? tagged,
    bool? locked,
    String? label,
  }) {
    return JpegPickFlags(
      rating: rating ?? this.rating,
      tagged: tagged ?? this.tagged,
      locked: locked ?? this.locked,
      label: label ?? this.label,
    );
  }
}

/// Reads pick flags from a JPEG without ExifTool (mobile-safe).
class JpegPickFlagsReader {
  JpegPickFlagsReader._();

  /// How many leading bytes to load when scanning a card (APP* + SOS).
  static const int headerReadBytes = 512 * 1024;

  /// Reads pick flags from [path].
  ///
  /// [lockedHint] comes from the iOS card enumerator (immutable / FAT RO /
  /// lstat flags — same Protect signals Mac card runner sees). When set, it is
  /// OR'd with POSIX owner-write, Darwin `uchg`, and XMP Protect — never
  /// replaces PM Tagged / rating detection.
  static Future<JpegPickFlags> readFile(
    String path, {
    bool? lockedHint,
  }) async {
    final file = File(path);
    var locked = lockedHint == true;
    try {
      final stat = await file.stat();
      locked = locked || _ownerWriteCleared(stat);
    } catch (_) {}
    // Mac volume mounts often keep FAT Protect as UF_IMMUTABLE while mode
    // still shows owner-write — match card runner / `ls -lO` uchg.
    if (!locked) {
      locked = await _darwinImmutable(path);
    }

    Uint8List bytes;
    try {
      bytes = await _readHeader(file);
    } catch (_) {
      return JpegPickFlags(locked: locked);
    }

    final fromMeta = readBytes(bytes);
    return fromMeta.copyWith(locked: locked || fromMeta.locked);
  }

  /// Parse pick flags from JPEG bytes (full file or header prefix).
  static JpegPickFlags readBytes(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return const JpegPickFlags();
    }

    var rating = 0;
    var tagged = false;
    var locked = false;
    String? label;

    final xmpXml = _extractXmpXml(bytes);
    if (xmpXml != null) {
      final xmp = _parseXmpPickFlags(xmpXml);
      if (xmp.rating > rating) rating = xmp.rating;
      tagged = tagged || xmp.tagged;
      locked = locked || xmp.locked;
      label ??= xmp.label;
    }

    // Classic CaptionBuilder / PM also stores Tagged in IPTC Prefs (2:221).
    if (!tagged && _readIptcPrefsTagged(bytes)) {
      tagged = true;
    }

    final exifRating = _readExifRating(bytes);
    if (exifRating != null && exifRating > rating) {
      rating = exifRating;
    }

    return JpegPickFlags(
      rating: rating,
      tagged: tagged,
      locked: locked,
      label: label,
    );
  }

  static Future<Uint8List> _readHeader(File file) async {
    final raf = await file.open();
    try {
      final length = await raf.length();
      final take = length < headerReadBytes ? length : headerReadBytes;
      return await raf.read(take);
    } finally {
      await raf.close();
    }
  }

  /// Classic CaptionBuilder / Mac card runner: FAT Protect clears owner-write.
  /// On modern Darwin exFAT mounts Protect is frequently UF_IMMUTABLE instead
  /// (mode still shows `w`) — see [_darwinImmutable] / iOS [lockedHint].
  static bool _ownerWriteCleared(FileStat stat) {
    final modeStr = stat.modeString(); // e.g. rw-r--r-- or r--r--r--
    if (modeStr.length >= 2) {
      return modeStr[1] != 'w';
    }
    // Numeric fallback when modeString is unavailable (S_IWUSR = 0x80).
    return (stat.mode & 0x80) == 0;
  }

  /// Darwin `UF_IMMUTABLE` (`uchg`) — how macOS surfaces camera Protect on
  /// many exFAT cards. iOS uses the native card enumerator instead.
  static Future<bool> _darwinImmutable(String path) async {
    if (!Platform.isMacOS) return false;
    try {
      final result = await Process.run('stat', ['-f', '%Sf', path]);
      if (result.exitCode != 0) return false;
      final flags = (result.stdout as String).toLowerCase();
      return flags.contains('uchg') || flags.contains('schg');
    } catch (_) {
      return false;
    }
  }

  static Uint8List? _extractXmpXml(Uint8List bytes) {
    try {
      // Prefer full segment parse when SOS is present in the buffer.
      final jpeg = JpegSegments.parse(bytes);
      return jpeg.readXmpXml();
    } catch (_) {
      // Partial card reads often stop before SOS — scan APP1 manually.
      return _scanApp1Xmp(bytes);
    }
  }

  static Uint8List? _scanApp1Xmp(Uint8List bytes) {
    final sig = utf8.encode(JpegSegments.xmpNamespace);
    var i = 2;
    while (i + 4 < bytes.length) {
      if (bytes[i] != 0xFF) break;
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i];
      i++;
      if (marker == JpegSegments.sos || marker == JpegSegments.eoi) break;
      if (i + 1 >= bytes.length) break;
      final len = (bytes[i] << 8) | bytes[i + 1];
      if (len < 2 || i + len > bytes.length) break;
      final payloadStart = i + 2;
      final payloadEnd = i + len;
      if (marker == JpegSegments.app1) {
        final payloadLen = payloadEnd - payloadStart;
        if (payloadLen >= sig.length) {
          var match = true;
          for (var s = 0; s < sig.length; s++) {
            if (bytes[payloadStart + s] != sig[s]) {
              match = false;
              break;
            }
          }
          if (match) {
            return Uint8List.sublistView(
              bytes,
              payloadStart + sig.length,
              payloadEnd,
            );
          }
        }
      }
      i = payloadEnd;
    }
    return null;
  }

  static JpegPickFlags _parseXmpPickFlags(Uint8List xmlBytes) {
    final text = utf8.decode(xmlBytes, allowMalformed: true);
    XmlDocument doc;
    try {
      doc = XmlDocument.parse(text);
    } catch (_) {
      return const JpegPickFlags();
    }

    var rating = 0;
    var tagged = false;
    var locked = false;
    String? label;

    bool asBool(String? raw) {
      if (raw == null) return false;
      final v = raw.trim().toLowerCase();
      return v == 'true' || v == '1' || v == 'yes';
    }

    int? asRating(String? raw) {
      if (raw == null || raw.trim().isEmpty) return null;
      return int.tryParse(raw.trim());
    }

    void considerName(String localName, String? value) {
      switch (localName) {
        case 'Rating':
          final r = asRating(value);
          if (r != null && r > rating) rating = r;
          break;
        case 'Tagged':
        case 'PMKeep':
        case 'Keep':
          if (asBool(value)) tagged = true;
          break;
        case 'Prefs':
          // Camera Bits compact: "1:0:0:009435" or verbose "Tagged:1, ..."
          if (_prefsIndicatesTagged(value)) tagged = true;
          break;
        case 'Label':
          if (value != null && value.trim().isNotEmpty) {
            label ??= value.trim();
          }
          break;
        case 'Protect':
        case 'Protected':
        case 'Protection':
          if (asBool(value)) locked = true;
          break;
      }
    }

    // Walk every element: Photo Mechanic / Adobe put Rating & Tagged either as
    // rdf:Description attributes or as child elements (any namespace).
    for (final el in doc.descendantElements) {
      for (final attr in el.attributes) {
        considerName(attr.name.local, attr.value);
      }
      var value = el.innerText.trim();
      if (value.isEmpty) {
        final li = el.findAllElements('li').map((e) => e.innerText.trim());
        value = li.where((s) => s.isNotEmpty).join(';');
      }
      // Only treat direct text as a value when this element is a leaf-ish
      // pick flag node (avoid rdf:Description dumping all descendants).
      final local = el.name.local;
      if (local == 'Description' || local == 'RDF' || local == 'xmpmeta') {
        continue;
      }
      considerName(local, value.isEmpty ? null : value);
    }

    return JpegPickFlags(
      rating: rating,
      tagged: tagged,
      locked: locked,
      label: label,
    );
  }

  /// Photo Mechanic Prefs: compact `1:0:0:009435` or verbose `Tagged:1, ...`.
  static bool _prefsIndicatesTagged(String? raw) {
    if (raw == null) return false;
    final v = raw.trim();
    if (v.isEmpty) return false;

    final compact = RegExp(r'^(\d+)\s*:').firstMatch(v);
    if (compact != null) {
      return compact.group(1) != '0';
    }

    final tagged = RegExp(
      r'tagged\s*:\s*([01]|true|false|yes|no)',
      caseSensitive: false,
    ).firstMatch(v);
    if (tagged != null) {
      final t = tagged.group(1)!.toLowerCase();
      return t == '1' || t == 'true' || t == 'yes';
    }
    return false;
  }

  /// IPTC 2:221 Prefs via Photoshop APP13 (classic CaptionBuilder card path).
  static bool _readIptcPrefsTagged(Uint8List bytes) {
    try {
      Uint8List? app13Payload;
      try {
        final jpeg = JpegSegments.parse(bytes);
        app13Payload = jpeg.readPhotoshopApp13Payload();
      } catch (_) {
        app13Payload = _scanApp13Photoshop(bytes);
      }
      if (app13Payload == null) return false;
      final irb = PhotoshopIrb.parseApp13Payload(app13Payload);
      final iptcBytes = irb.iptcBytes();
      if (iptcBytes == null) return false;
      final prefs = IptcIim.parse(iptcBytes).firstValue(IptcIim.dsPrefs);
      return _prefsIndicatesTagged(prefs);
    } catch (_) {
      return false;
    }
  }

  static Uint8List? _scanApp13Photoshop(Uint8List bytes) {
    final sig = utf8.encode(JpegSegments.photoshopSig);
    var i = 2;
    while (i + 4 < bytes.length) {
      if (bytes[i] != 0xFF) break;
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i];
      i++;
      if (marker == JpegSegments.sos || marker == JpegSegments.eoi) break;
      if (i + 1 >= bytes.length) break;
      final len = (bytes[i] << 8) | bytes[i + 1];
      if (len < 2 || i + len > bytes.length) break;
      final payloadStart = i + 2;
      final payloadEnd = i + len;
      if (marker == JpegSegments.app13) {
        final payloadLen = payloadEnd - payloadStart;
        if (payloadLen >= sig.length) {
          var match = true;
          for (var s = 0; s < sig.length; s++) {
            if (bytes[payloadStart + s] != sig[s]) {
              match = false;
              break;
            }
          }
          if (match) {
            return Uint8List.sublistView(bytes, payloadStart, payloadEnd);
          }
        }
      }
      i = payloadEnd;
    }
    return null;
  }

  /// EXIF IFD0 Rating (0x4746) when present in APP1 Exif.
  static int? _readExifRating(Uint8List bytes) {
    const exifHeader = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]; // Exif\0\0
    var i = 2;
    while (i + 4 < bytes.length) {
      if (bytes[i] != 0xFF) break;
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i];
      i++;
      if (marker == JpegSegments.sos || marker == JpegSegments.eoi) break;
      if (i + 1 >= bytes.length) break;
      final len = (bytes[i] << 8) | bytes[i + 1];
      if (len < 2 || i + len > bytes.length) break;
      final payloadStart = i + 2;
      final payloadEnd = i + len;
      if (marker == JpegSegments.app1) {
        final pLen = payloadEnd - payloadStart;
        if (pLen > exifHeader.length + 8) {
          var isExif = true;
          for (var s = 0; s < exifHeader.length; s++) {
            if (bytes[payloadStart + s] != exifHeader[s]) {
              isExif = false;
              break;
            }
          }
          if (isExif) {
            final tiff = Uint8List.sublistView(
              bytes,
              payloadStart + exifHeader.length,
              payloadEnd,
            );
            final rating = _ratingFromTiff(tiff);
            if (rating != null) return rating;
          }
        }
      }
      i = payloadEnd;
    }
    return null;
  }

  static int? _ratingFromTiff(Uint8List tiff) {
    if (tiff.length < 8) return null;
    final littleEndian = tiff[0] == 0x49 && tiff[1] == 0x49;
    final bigEndian = tiff[0] == 0x4D && tiff[1] == 0x4D;
    if (!littleEndian && !bigEndian) return null;

    int u16(int offset) {
      if (offset + 1 >= tiff.length) return 0;
      if (littleEndian) {
        return tiff[offset] | (tiff[offset + 1] << 8);
      }
      return (tiff[offset] << 8) | tiff[offset + 1];
    }

    int u32(int offset) {
      if (offset + 3 >= tiff.length) return 0;
      if (littleEndian) {
        return tiff[offset] |
            (tiff[offset + 1] << 8) |
            (tiff[offset + 2] << 16) |
            (tiff[offset + 3] << 24);
      }
      return (tiff[offset] << 24) |
          (tiff[offset + 1] << 16) |
          (tiff[offset + 2] << 8) |
          tiff[offset + 3];
    }

    final ifd0 = u32(4);
    if (ifd0 <= 0 || ifd0 + 2 > tiff.length) return null;
    final count = u16(ifd0);
    var entry = ifd0 + 2;
    // Rating = 0x4746, RatingPercent = 0x4749
    for (var n = 0; n < count; n++) {
      if (entry + 12 > tiff.length) break;
      final tag = u16(entry);
      final type = u16(entry + 2);
      final valueOrOffset = u32(entry + 8);
      if (tag == 0x4746) {
        // SHORT or LONG — value inlined in valueOrOffset for SHORT.
        if (type == 3) {
          return littleEndian
              ? (valueOrOffset & 0xFFFF)
              : ((valueOrOffset >> 16) & 0xFFFF);
        }
        return valueOrOffset;
      }
      if (tag == 0x4749) {
        // Percent 0–100 → map to 1–5 stars when > 0.
        final pct = type == 3
            ? (littleEndian
                ? (valueOrOffset & 0xFFFF)
                : ((valueOrOffset >> 16) & 0xFFFF))
            : valueOrOffset;
        if (pct <= 0) return 0;
        if (pct >= 100) return 5;
        return ((pct + 19) ~/ 20).clamp(1, 5);
      }
      entry += 12;
    }
    return null;
  }
}
