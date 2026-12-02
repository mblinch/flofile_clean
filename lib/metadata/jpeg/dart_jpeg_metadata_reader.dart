import 'dart:io';
import 'dart:typed_data';

import 'iptc_iim.dart';
import 'jpeg_segments.dart';
import 'photoshop_irb.dart';
import 'xmp_packet.dart';

/// Pure-Dart JPEG IPTC/XMP reader (no ExifTool).
///
/// Returns short/IPTC-style keys compatible with
/// [IptcTemplateImportService.panelValuesFromExiftool].
class DartJpegMetadataReader {
  DartJpegMetadataReader._();

  static Future<Map<String, dynamic>?> readFile(String path) async {
    final lower = path.toLowerCase();
    if (!(lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.jpe'))) {
      return null;
    }
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      final bytes = await file.readAsBytes();
      return readBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> readBytes(Uint8List jpegBytes) {
    final out = <String, dynamic>{};
    if (jpegBytes.length < 4 ||
        jpegBytes[0] != 0xFF ||
        jpegBytes[1] != 0xD8) {
      return out;
    }

    try {
      final jpeg = JpegSegments.parse(jpegBytes);
      final app13 = jpeg.readPhotoshopApp13Payload();
      if (app13 != null) {
        final irb = PhotoshopIrb.parseApp13Payload(app13);
        final iptcBytes = irb.iptcBytes();
        if (iptcBytes != null) {
          _mergeIptc(IptcIim.parse(iptcBytes), out);
        }
      }
      final xmpXml = jpeg.readXmpXml();
      if (xmpXml != null) {
        _mergeXmp(XmpPacket.parse(xmpXml), out);
      }
    } catch (_) {
      // Incomplete / nonstandard JPEG — return whatever we gathered.
    }
    return out;
  }

  static void _mergeIptc(IptcIim iptc, Map<String, dynamic> out) {
    void put(String key, String? value) {
      if (value == null) return;
      final t = value.trim();
      if (t.isEmpty) return;
      out.putIfAbsent(key, () => t);
    }

    put('IPTC:ObjectName', iptc.firstValue(IptcIim.dsObjectName));
    put('ObjectName', iptc.firstValue(IptcIim.dsObjectName));
    put('IPTC:Urgency', iptc.firstValue(IptcIim.dsUrgency));
    put('Urgency', iptc.firstValue(IptcIim.dsUrgency));
    put('IPTC:Category', iptc.firstValue(IptcIim.dsCategory));
    put('Category', iptc.firstValue(IptcIim.dsCategory));

    final supp = iptc.valuesOf(IptcIim.dsSupplementalCategories);
    if (supp.isNotEmpty) {
      out['IPTC:SupplementalCategories'] = supp;
      out['SupplementalCategories'] = supp;
    }

    final keywords = iptc.valuesOf(IptcIim.dsKeywords);
    if (keywords.isNotEmpty) {
      out['IPTC:Keywords'] = keywords;
      out['Keywords'] = keywords;
    }

    put('IPTC:SpecialInstructions',
        iptc.firstValue(IptcIim.dsSpecialInstructions));
    put('SpecialInstructions', iptc.firstValue(IptcIim.dsSpecialInstructions));
    put('IPTC:By-line', iptc.firstValue(IptcIim.dsByLine));
    put('By-line', iptc.firstValue(IptcIim.dsByLine));
    put('IPTC:By-lineTitle', iptc.firstValue(IptcIim.dsByLineTitle));
    put('By-lineTitle', iptc.firstValue(IptcIim.dsByLineTitle));
    put('IPTC:City', iptc.firstValue(IptcIim.dsCity));
    put('City', iptc.firstValue(IptcIim.dsCity));
    put('IPTC:Sub-location', iptc.firstValue(IptcIim.dsSubLocation));
    put('IPTC:SubLocation', iptc.firstValue(IptcIim.dsSubLocation));
    put('Sub-location', iptc.firstValue(IptcIim.dsSubLocation));
    put('SubLocation', iptc.firstValue(IptcIim.dsSubLocation));
    put('IPTC:Province-State', iptc.firstValue(IptcIim.dsProvinceState));
    put('IPTC:ProvinceState', iptc.firstValue(IptcIim.dsProvinceState));
    put('Province-State', iptc.firstValue(IptcIim.dsProvinceState));
    put('ProvinceState', iptc.firstValue(IptcIim.dsProvinceState));
    put('IPTC:Country-PrimaryLocationCode',
        iptc.firstValue(IptcIim.dsCountryCode));
    put('Country-PrimaryLocationCode', iptc.firstValue(IptcIim.dsCountryCode));
    put('CountryCode', iptc.firstValue(IptcIim.dsCountryCode));
    put('IPTC:Country-PrimaryLocationName',
        iptc.firstValue(IptcIim.dsCountryName));
    put('IPTC:CountryPrimaryLocationName',
        iptc.firstValue(IptcIim.dsCountryName));
    put('Country-PrimaryLocationName', iptc.firstValue(IptcIim.dsCountryName));
    put('CountryPrimaryLocationName', iptc.firstValue(IptcIim.dsCountryName));
    put('Country', iptc.firstValue(IptcIim.dsCountryName));
    put('IPTC:OriginalTransmissionReference',
        iptc.firstValue(IptcIim.dsTransmissionRef));
    put('OriginalTransmissionReference',
        iptc.firstValue(IptcIim.dsTransmissionRef));
    put('TransmissionReference', iptc.firstValue(IptcIim.dsTransmissionRef));
    put('IPTC:Headline', iptc.firstValue(IptcIim.dsHeadline));
    put('Headline', iptc.firstValue(IptcIim.dsHeadline));
    put('IPTC:Credit', iptc.firstValue(IptcIim.dsCredit));
    put('Credit', iptc.firstValue(IptcIim.dsCredit));
    put('IPTC:Source', iptc.firstValue(IptcIim.dsSource));
    put('Source', iptc.firstValue(IptcIim.dsSource));
    put('IPTC:CopyrightNotice', iptc.firstValue(IptcIim.dsCopyright));
    put('CopyrightNotice', iptc.firstValue(IptcIim.dsCopyright));
    put('IPTC:Caption-Abstract', iptc.firstValue(IptcIim.dsCaption));
    put('Caption-Abstract', iptc.firstValue(IptcIim.dsCaption));
    put('IPTC:Description', iptc.firstValue(IptcIim.dsCaption));
    put('Description', iptc.firstValue(IptcIim.dsCaption));
    put('IPTC:Writer-Editor', iptc.firstValue(IptcIim.dsWriterEditor));
    put('Writer-Editor', iptc.firstValue(IptcIim.dsWriterEditor));
  }

  static void _mergeXmp(XmpPacket xmp, Map<String, dynamic> out) {
    void put(String key, dynamic value) {
      if (value == null) return;
      if (value is String) {
        final t = value.trim();
        if (t.isEmpty) return;
        out.putIfAbsent(key, () => t);
      } else if (value is List) {
        final list = value
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (list.isEmpty) return;
        out.putIfAbsent(key, () => list);
      }
    }

    final f = xmp.fields;
    put('XMP:Description', f['description']);
    put('XMP-dc:Description', f['description']);
    put('Description', f['description']);
    put('XMP:Title', f['title']);
    put('ObjectName', f['title']);
    put('XMP-dc:Rights', f['rights']);
    put('Rights', f['rights']);
    put('XMP:Rights', f['rights']);
    put('Headline', f['headline']);
    put('XMP-photoshop:Headline', f['headline']);
    put('CaptionWriter', f['captionWriter']);
    put('XMP-photoshop:CaptionWriter', f['captionWriter']);
    put('XMP:Instructions', f['instructions']);
    put('XMP-photoshop:Instructions', f['instructions']);
    put('SpecialInstructions', f['instructions']);
    put('Credit', f['credit']);
    put('Source', f['source']);
    put('XMP:Source', f['source']);
    put('City', f['city']);
    put('State', f['state']);
    put('XMP:State', f['state']);
    put('XMP-photoshop:State', f['state']);
    put('Country', f['country']);
    put('XMP:Country', f['country']);
    put('XMP-photoshop:Country', f['country']);
    put('CountryCode', f['countryCode']);
    put('XMP:CountryCode', f['countryCode']);
    put('XMP-iptcCore:CountryCode', f['countryCode']);
    put('Location', f['location']);
    put('XMP:Location', f['location']);
    put('XMP-iptcCore:Location', f['location']);
    put('SubLocation', f['location']);

    final creators = f['creator'];
    if (creators is List && creators.isNotEmpty) {
      put('XMP-dc:Creator', creators);
      put('Creator', creators.first.toString());
      put('By-line', creators.first.toString());
    } else if (creators is String) {
      put('XMP-dc:Creator', creators);
      put('Creator', creators);
      put('By-line', creators);
    }

    final subjects = f['subject'];
    if (subjects is List && subjects.isNotEmpty) {
      put('XMP-dc:Subject', subjects);
      put('XMP:Subject', subjects);
      put('Keywords', subjects);
    }

    final supp = f['supplementalCategories'];
    if (supp is List && supp.isNotEmpty) {
      put('SupplementalCategories', supp);
      put('XMP-photoshop:SupplementalCategories', supp);
    }

    put('XMP-getty:Personality', f['personality']);
    put('Personality', f['personality']);
  }
}
