import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/metadata/jpeg/dart_jpeg_caption_writer.dart';
import 'package:quick_cap/metadata/jpeg/xmp_packet.dart';
import 'package:quick_cap/services/flo_caption_mark.dart';

/// Minimal valid JPEG used by metadata writer compare tests.
Uint8List _minimalJpeg() {
  return Uint8List.fromList(const [
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xDB, 0x00, 0x43,
    0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09,
    0x09, 0x08, 0x0A, 0x0C, 0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12,
    0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20,
    0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29,
    0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27, 0x39, 0x3D, 0x38, 0x32,
    0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01,
    0x00, 0x01, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xC4, 0x00, 0x14, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x08, 0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00,
    0x7F, 0xFF, 0xD9,
  ]);
}


void main() {
  test('already-captioned files keep caption, personality, and keywords', () {
    final preset = FloCaptionMark.withoutProtectedFields({
      'Caption': 'New template caption',
      'Personality': 'Someone Else',
      'Keywords': 'baseball, template',
      'Credit': 'Getty Images',
      'City': 'Cincinnati',
    });
    final cleared = FloCaptionMark.withoutProtectedClears({
      'Caption',
      'Keywords',
      'Headline',
    });

    expect(preset.keys, ['Credit', 'City']);
    expect(cleared, {'Headline'});
  });

  group('Dart path (phones, no ExifTool)', () {
    late Directory dir;
    late String path;

    setUp(() async {
      FloCaptionMark.useDartOverride = true;
      dir = await Directory.systemTemp.createTemp('flo_mark_test');
      path = '${dir.path}/shot.jpg';
      await File(path).writeAsBytes(_minimalJpeg());
    });

    tearDown(() async {
      FloCaptionMark.useDartOverride = null;
      await dir.delete(recursive: true);
    });

    test('markSaved then readMeta round-trips every field', () async {
      await FloCaptionMark.markSaved(
        [path],
        captionHash: 'abc123',
        captionMode: FloCaptionMark.modeFreeform,
        captionLead: ' Lead with & <chars> ',
        captionPeriod: 'second period',
      );
      await FloCaptionMark.setReview([path], FloCaptionMark.reviewAi);

      final meta = (await FloCaptionMark.readMeta([path]))[path]!;
      expect(meta.saved, isTrue);
      expect(meta.hash, 'abc123');
      expect(meta.mode, FloCaptionMark.modeFreeform);
      expect(meta.lead, ' Lead with & <chars> ');
      expect(meta.period, 'second period');
      expect(meta.review, FloCaptionMark.reviewAi);
      expect(await FloCaptionMark.isSaved(path), isTrue);
    });

    test('a caption write keeps the marks', () async {
      await FloCaptionMark.markSaved([path], captionHash: 'h1');
      await const DartJpegCaptionWriter().writeToFile(path, {
        'Caption-Abstract': 'A new caption',
      });
      final meta = (await FloCaptionMark.readMeta([path]))[path]!;
      expect(meta.saved, isTrue);
      expect(meta.hash, 'h1');
    });

    test('clearFreeformFields and clearSaved remove marks', () async {
      await FloCaptionMark.markSaved([path],
          captionLead: 'lead', captionPeriod: 'p');
      await FloCaptionMark.markSaved([path], clearFreeformFields: true);
      var meta = (await FloCaptionMark.readMeta([path]))[path]!;
      expect(meta.saved, isTrue);
      expect(meta.lead, '');
      expect(meta.period, '');

      await FloCaptionMark.clearSaved([path]);
      meta = (await FloCaptionMark.readMeta([path]))[path]!;
      expect(meta.saved, isFalse);
      expect(meta.hash, '');
    });

    test('unmarked JPEG still gets an (empty) entry', () async {
      final meta = await FloCaptionMark.readMeta([path]);
      expect(meta.keys, [path]);
      expect(meta[path]!.saved, isFalse);
    });
  });

  test('reads ExifTool-written flofile XMP', () {
    const xml = '''<x:xmpmeta xmlns:x='adobe:ns:meta/'>
<rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>
 <rdf:Description rdf:about=''
  xmlns:flofile='http://ns.flofilecaptions.com/flofile/1.0/'>
  <flofile:CaptionSaved>1</flofile:CaptionSaved>
  <flofile:CaptionReview>verified</flofile:CaptionReview>
 </rdf:Description>
</rdf:RDF>
</x:xmpmeta>''';
    final fields =
        XmpPacket.parse(Uint8List.fromList(utf8.encode(xml))).fields;
    expect(fields[XmpPacket.flofileKey('CaptionSaved')], '1');
    expect(fields[XmpPacket.flofileKey('CaptionReview')], 'verified');
  });
}
