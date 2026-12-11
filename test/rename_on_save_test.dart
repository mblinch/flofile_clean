import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/iptc_caption_writer.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:quick_cap/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reports every path as written without touching the file.
class _OkWriter extends IptcCaptionWriter {
  @override
  Future<List<String>> writeCaptionToPaths({
    required List<String> paths,
    required Map<String, String> values,
  }) async =>
      List<String>.from(paths);
}

Player _player(String name, String number) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
    );

/// Copies the photos to rename into a fresh temp folder. Set
/// FLO_RENAME_SAMPLE_DIR to use real JPGs; otherwise small stand-in files.
Future<List<String>> _sampleFiles() async {
  final dir = await Directory.systemTemp.createTemp('flo_rename_');
  addTearDown(() => dir.delete(recursive: true));
  final source = Platform.environment['FLO_RENAME_SAMPLE_DIR'];
  if (source != null && source.isNotEmpty) {
    final jpgs = Directory(source)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jpg'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final f in jpgs.take(3))
        (await f.copy(p.join(dir.path, p.basename(f.path)))).path,
    ];
  }
  return [
    for (final n in ['A-100.jpg', 'A-101.jpg', 'A-102.jpg'])
      (await File(p.join(dir.path, n)).writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]))
          .path,
  ];
}

/// The app keeps one SharedPreferences instance, so later tests write
/// through it as well as setting the mock store.
Future<void> _prefs({required bool onSave}) async {
  final values = <String, Object>{
    'flutter.file_renaming_enabled': true,
    'flutter.file_rename_on_save': onSave,
    'flutter.rename_initials': 'MDB',
    'flutter.current_ftp_profile': 'Test',
    'flutter.ftp_profiles': jsonEncode({
      'Test': {'renameAs': '{initials}-{date}-{n}'},
    }),
  };
  SharedPreferences.setMockInitialValues(values);
  final prefs = await PreferencesService.getInstance();
  await prefs.saveRenameWhen(
    onSave
        ? PreferencesService.renameWhenSave
        : PreferencesService.renameWhenFtp,
  );
}

Future<CaptionV2Controller> _controller(List<String> paths) async {
  final bo = _player('Bo Bichette', '11');
  final c = CaptionV2Controller(writer: _OkWriter())
    ..imagePaths = List<String>.from(paths)
    ..homeTeam = 'Toronto Blue Jays'
    ..awayTeam = 'New York Yankees'
    ..homeRoster = [bo]
    ..photographerName = 'Mark Blinch';
  c.selectPlayer(bo, isHome: true);
  c.selectVerb('Single');
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('first save renames the original file in the folder', () async {
    await _prefs(onSave: true);
    final files = await _sampleFiles();
    final c = await _controller(files);

    final result = await c.savePaths([files.first]);
    expect(result.anySucceeded, isTrue);

    final moved = result.pathAfterSave(files.first);
    expect(moved, isNot(files.first));
    expect(p.basename(moved), matches(RegExp(r'^MDB-\d+-\d+\.jpg$')));
    expect(File(files.first).existsSync(), isFalse);
    expect(File(moved).existsSync(), isTrue);
    expect(c.imagePaths.first, moved);
    expect(c.savedImages, contains(moved));
    expect(c.captionedImages, contains(moved));
    expect(result.succeededPaths, [moved]);
    // Real JPGs: the FloFile saved mark was written before the move.
    if ((Platform.environment['FLO_RENAME_SAMPLE_DIR'] ?? '').isNotEmpty) {
      final mark = await Process.run(
        'exiftool',
        ['-s3', '-XMP-flofile:CaptionSaved', moved],
      );
      expect(mark.stdout.toString().trim(), isNotEmpty);
    }
    // The others are untouched.
    expect(File(files[1]).existsSync(), isTrue);
    expect(File(files[2]).existsSync(), isTrue);

    // Saving it again does not rename it a second time.
    c.selectPlayer(_player('Bo Bichette', '11'), isHome: true);
    c.selectVerb('Double');
    final again = await c.savePaths([moved]);
    expect(again.renamedPaths, isEmpty);
    expect(File(moved).existsSync(), isTrue);

    // Next photo gets the next number.
    c.goToIndex(1);
    c.photographerName = 'Mark Blinch';
    c.selectPlayer(_player('Bo Bichette', '11'), isHome: true);
    c.selectVerb('Single');
    final second = await c.savePaths([files[1]]);
    final moved2 = second.pathAfterSave(files[1]);
    expect(moved2, isNot(files[1]));
    expect(moved2, isNot(moved));
    expect(File(moved2).existsSync(), isTrue);
  });

  test('On FTP upload keeps the original file name on save', () async {
    await _prefs(onSave: false);
    final files = await _sampleFiles();
    final c = await _controller(files);

    final result = await c.savePaths([files.first]);
    expect(result.anySucceeded, isTrue);
    expect(result.renamedPaths, isEmpty);
    expect(File(files.first).existsSync(), isTrue);
  });
}
