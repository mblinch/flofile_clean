import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/metadata/jpeg/dart_jpeg_caption_writer.dart';
import 'package:quick_cap/metadata/jpeg/dart_jpeg_metadata_reader.dart';
import 'package:quick_cap/services/iptc_template_import_service.dart';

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
  test('DartJpeg writer+reader round-trip headline and creator', () async {
    final dir = await Directory.systemTemp.createTemp('flofile-dart-iptc');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/shot.jpg');
    await file.writeAsBytes(_minimalJpeg());

    final ok = await const DartJpegCaptionWriter().writeToFile(file.path, {
      'IPTC:Headline': 'Leafs win',
      'Headline': 'Leafs win',
      'IPTC:By-line': 'Mark Blinch',
      'XMP-dc:Creator': 'Mark Blinch',
      'IPTC:City': 'Toronto',
      'City': 'Toronto',
      'IPTC:Caption-Abstract': 'Auston Matthews celebrates.',
      'Description': 'Auston Matthews celebrates.',
    });
    expect(ok, isTrue);

    final meta = await DartJpegMetadataReader.readFile(file.path);
    expect(meta, isNotNull);
    final panel = IptcTemplateImportService.panelValuesFromExiftool(meta!);
    expect(panel['Headline'], 'Leafs win');
    expect(panel['Creator'], 'Mark Blinch');
    expect(panel['City'], 'Toronto');
    expect(panel['Caption'], 'Auston Matthews celebrates.');
  });

  test('caption-only write preserves existing Keywords', () async {
    final dir = await Directory.systemTemp.createTemp('flofile-dart-kw-keep');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/shot.jpg');
    await file.writeAsBytes(_minimalJpeg());

    final writer = const DartJpegCaptionWriter();
    expect(
      await writer.writeToFile(file.path, {
        'IPTC:Keywords': 'hockey, nhl',
        'Keywords': 'hockey, nhl',
        'XMP-dc:Subject': 'hockey, nhl',
      }),
      isTrue,
    );

    expect(
      await writer.writeToFile(file.path, {
        'IPTC:Caption-Abstract': 'A player scores.',
        'Caption-Abstract': 'A player scores.',
        'XMP:Description': 'A player scores.',
      }),
      isTrue,
    );

    final meta = await DartJpegMetadataReader.readFile(file.path);
    expect(meta, isNotNull);
    expect(meta!['IPTC:Keywords'], ['hockey', 'nhl']);
    expect(meta['Keywords'], ['hockey', 'nhl']);
    expect(meta['XMP-dc:Subject'], ['hockey', 'nhl']);
    expect(meta['Caption-Abstract'], 'A player scores.');
  });

  test('empty Keywords keys clear existing Keywords', () async {
    final dir = await Directory.systemTemp.createTemp('flofile-dart-kw-clear');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/shot.jpg');
    await file.writeAsBytes(_minimalJpeg());

    final writer = const DartJpegCaptionWriter();
    await writer.writeToFile(file.path, {
      'IPTC:Keywords': 'hockey, nhl',
      'Keywords': 'hockey, nhl',
    });
    await writer.writeToFile(file.path, {
      'IPTC:Keywords': '',
      'Keywords': '',
      'XMP-dc:Subject': '',
    });

    final meta = await DartJpegMetadataReader.readFile(file.path);
    expect(meta, isNotNull);
    expect(meta!.containsKey('IPTC:Keywords'), isFalse);
    expect(meta.containsKey('Keywords'), isFalse);
    expect(meta.containsKey('XMP-dc:Subject'), isFalse);
  });

  test('DartJpeg writer+reader round-trip Getty Personality', () async {
    final dir = await Directory.systemTemp.createTemp('flofile-dart-personality');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/shot.jpg');
    await file.writeAsBytes(_minimalJpeg());

    const personality = 'Auston Matthews;William Nylander';
    final ok = await const DartJpegCaptionWriter().writeToFile(file.path, {
      'XMP-getty:Personality': personality,
    });
    expect(ok, isTrue);

    final meta = await DartJpegMetadataReader.readFile(file.path);
    expect(meta, isNotNull);
    expect(meta!['XMP-getty:Personality'], personality);
    expect(meta['Personality'], personality);
    final panel = IptcTemplateImportService.panelValuesFromExiftool(meta);
    expect(panel['Personality'], personality);
  });
}
