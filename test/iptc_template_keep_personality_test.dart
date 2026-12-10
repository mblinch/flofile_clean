import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/iptc_template_apply_service.dart';
import 'package:quick_cap/services/iptc_template_import_service.dart';
import 'package:quick_cap/utils/exiftool_helper.dart';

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

Future<bool> _exiftoolAvailable() async {
  final which = await Process.run('which', ['exiftool']);
  return which.exitCode == 0 && (which.stdout as String).trim().isNotEmpty;
}

Future<File> _jpegFile(Directory dir, String name) async {
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(_minimalJpeg());
  return file;
}

Future<void> _seedMeta(String path, Map<String, String> tags) async {
  final args = <String>[
    for (final e in tags.entries) '-${e.key}=${e.value}',
    '-overwrite_original',
    path,
  ];
  final proc = await ExiftoolHelper.run(args);
  expect(proc.isSuccess, isTrue, reason: proc.stderrText);
}

Future<Map<String, String>> _panel(String path) async {
  final meta = await IptcTemplateImportService.readMetadata(path);
  expect(meta, isNotNull);
  return IptcTemplateImportService.panelValuesFromExiftool(meta!);
}

/// Personality lives in a Getty XMP tag the app's own writer knows about.
Future<void> _seedPersonality(String path) async {
  final seeded = await IptcTemplateApplyService.applyToImage(
    path,
    const {'Personality': 'Jonatan Clase'},
  );
  expect(seeded.success, isTrue);
  expect((await _panel(path))['Personality'], 'Jonatan Clase');
}

void main() {
  const template = {
    'Personality': 'Template Person',
    'Headline': 'Template Headline',
    'City': 'Toronto',
  };

  test(
    'template apply on load keeps the Personality of a captioned photo',
    () async {
      if (!await _exiftoolAvailable()) return;
      final dir = await Directory.systemTemp.createTemp('iptc_keep_pers_');
      addTearDown(() => dir.delete(recursive: true));

      final captioned = await _jpegFile(dir, 'captioned.jpg');
      await _seedMeta(captioned.path, {
        'IPTC:Caption-Abstract': 'Jonatan Clase #8 hits a double.',
        'IPTC:Headline': 'Old Headline',
      });
      await _seedPersonality(captioned.path);
      final blank = await _jpegFile(dir, 'blank.jpg');

      for (final file in [captioned, blank]) {
        final result = await IptcTemplateApplyService.applyToImage(
          file.path,
          template,
          replaceExisting: true,
          preserveOnLoad: true,
          keepCaptionedPersonality: true,
        );
        expect(result.success, isTrue);
      }

      final kept = await _panel(captioned.path);
      expect(kept['Personality'], 'Jonatan Clase');
      final caption = await ExiftoolHelper.run(
        ['-s3', '-IPTC:Caption-Abstract', captioned.path],
      );
      expect(caption.stdoutText.trim(), 'Jonatan Clase #8 hits a double.');
      expect(kept['Headline'], 'Template Headline');

      final filled = await _panel(blank.path);
      expect(filled['Personality'], 'Template Person');
    },
  );

  test('without the flag the template Personality still replaces', () async {
    if (!await _exiftoolAvailable()) return;
    final dir = await Directory.systemTemp.createTemp('iptc_keep_pers_off_');
    addTearDown(() => dir.delete(recursive: true));
    final captioned = await _jpegFile(dir, 'captioned.jpg');
    await _seedMeta(captioned.path, {
      'IPTC:Caption-Abstract': 'Jonatan Clase #8 hits a double.',
    });
    await _seedPersonality(captioned.path);
    final result = await IptcTemplateApplyService.applyToImage(
      captioned.path,
      template,
      replaceExisting: true,
      preserveOnLoad: true,
    );
    expect(result.success, isTrue);
    expect((await _panel(captioned.path))['Personality'], 'Template Person');
  });
}
