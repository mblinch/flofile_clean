import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

/// Pure-Dart reader for standalone `.xmp` files (Photo Mechanic / Imagn /
/// Getty templates and sidecars), used where ExifTool is not available (iOS).
///
/// Returns ExifTool-style short tag names (`City`, `Credit`, `Creator`, …)
/// plus `XMP-<group>:<Tag>` aliases, so the map feeds straight into
/// [IptcTemplateImportService.panelValuesFromExiftool].
///
/// Handles both XMP serializations: properties as child elements
/// (`<photoshop:City>Toronto</photoshop:City>`) and as attributes on
/// `rdf:Description` (`photoshop:City="Toronto"`).
class XmpSidecarReader {
  XmpSidecarReader._();

  static const _nsRdf = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#';
  static const _nsXml = 'http://www.w3.org/XML/1998/namespace';
  static const _nsXmlns = 'http://www.w3.org/2000/xmlns/';

  /// Namespace URI → ExifTool group name for the `XMP-<group>:` alias.
  static const _groups = {
    'http://purl.org/dc/elements/1.1/': 'dc',
    'http://ns.adobe.com/photoshop/1.0/': 'photoshop',
    'http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/': 'iptcCore',
    'http://iptc.org/std/Iptc4xmpExt/2008-02-29/': 'iptcExt',
    'http://xmp.gettyimages.com/gift/1.0/': 'getty',
    'http://ns.photomechanic.com/1.0/': 'photomech',
    'http://ns.adobe.com/tiff/1.0/': 'tiff',
    'http://ns.adobe.com/xap/1.0/': 'xmp',
    'http://ns.adobe.com/xap/1.0/rights/': 'xmpRights',
  };

  /// ExifTool renames a few XMP properties; mirror that for the short key.
  static const _shortNameOverrides = {
    'dc:title': 'Title',
    'dc:description': 'Description',
    'dc:rights': 'Rights',
    'dc:creator': 'Creator',
    'dc:subject': 'Subject',
  };

  static Future<Map<String, dynamic>?> readFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      return readBytes(await file.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  /// Parses XMP bytes. Returns null when the bytes are not XMP/XML at all.
  static Map<String, dynamic>? readBytes(Uint8List bytes) {
    final text = _decode(bytes);
    final start = text.indexOf('<');
    if (start < 0) return null;
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(text.substring(start));
    } on XmlException {
      return null;
    }

    final out = <String, dynamic>{};
    void put(String? nsUri, String local, dynamic value) {
      if (nsUri == null || nsUri == _nsRdf || nsUri == _nsXml ||
          nsUri == _nsXmlns) {
        return;
      }
      if (value is String) {
        if (value.trim().isEmpty) return;
        value = value.trim();
      } else if (value is List<String>) {
        if (value.isEmpty) return;
      } else {
        return;
      }
      final group = _groups[nsUri];
      final short = _shortNameOverrides['$group:$local'] ??
          (local.isEmpty
              ? local
              : '${local[0].toUpperCase()}${local.substring(1)}');
      out.putIfAbsent(short, () => value);
      if (group != null) {
        out.putIfAbsent('XMP-$group:$short', () => value);
      }
      out.putIfAbsent('XMP:$short', () => value);
    }

    for (final desc in doc.findAllElements('Description', namespace: _nsRdf)) {
      for (final attr in desc.attributes) {
        put(attr.name.namespaceUri, attr.name.local, attr.value);
      }
      for (final child in desc.childElements) {
        final value = _valueOf(child);
        if (value != null) {
          put(child.name.namespaceUri, child.name.local, value);
        }
      }
    }
    return out;
  }

  /// `rdf:Bag`/`rdf:Seq`/`rdf:Alt` → list of `rdf:li` texts (Alt → first
  /// value only); plain leaf element → its text; structs are skipped.
  static dynamic _valueOf(XmlElement el) {
    final container = el.childElements.where((e) =>
        e.name.namespaceUri == _nsRdf &&
        (e.name.local == 'Bag' ||
            e.name.local == 'Seq' ||
            e.name.local == 'Alt'));
    if (container.isNotEmpty) {
      final c = container.first;
      final items = c.childElements
          .where((e) => e.name.namespaceUri == _nsRdf && e.name.local == 'li')
          .map((e) => e.innerText.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (items.isEmpty) return null;
      return c.name.local == 'Alt' ? items.first : items;
    }
    if (el.childElements.isNotEmpty) return null; // struct
    final t = el.innerText.trim();
    return t.isEmpty ? null : t;
  }

  static String _decode(Uint8List bytes) {
    if (bytes.length >= 2) {
      // UTF-16 with BOM (some Windows tools save XMP this way).
      if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
        return String.fromCharCodes(_u16(bytes.sublist(2), little: true));
      }
      if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
        return String.fromCharCodes(_u16(bytes.sublist(2), little: false));
      }
    }
    var s = utf8.decode(bytes, allowMalformed: true);
    if (s.startsWith('﻿')) s = s.substring(1);
    return s;
  }

  static List<int> _u16(Uint8List b, {required bool little}) => [
        for (var i = 0; i + 1 < b.length; i += 2)
          little ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1],
      ];
}
