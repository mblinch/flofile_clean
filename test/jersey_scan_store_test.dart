import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/services/jersey_scan_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory photos;
  late Directory support;
  late List<String> scanned;
  const channel = MethodChannel('caption_writer/jersey_ocr');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    photos = await Directory.systemTemp.createTemp('flo_scan_photos_');
    support = await Directory.systemTemp.createTemp('flo_scan_support_');
    JerseyScanStore.debugRoot = support;
    scanned = [];
    for (var i = 0; i < 5; i++) {
      final file = File(p.join(photos.path, 'A-$i.jpg'));
      await file.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
      await file.setLastModified(DateTime(2026));
    }
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'recognize') return null;
      final path = (call.arguments as Map)['path'] as String;
      scanned.add(p.basename(path));
      // A-4 has no number in it: that counts as read too.
      if (path.endsWith('A-4.jpg')) return <dynamic>[];
      return <dynamic>[
        {
          'text': '88',
          'confidence': 0.9,
          'boundingBox': {'x': 0.1, 'y': 0.2, 'width': 0.3, 'height': 0.4},
          'jerseyTone': 'dark',
          'region': 'torso',
          'onPerson': true,
          'focus': 0.5,
        },
      ];
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    JerseyScanStore.debugRoot = null;
    debugDefaultTargetPlatformOverride = null;
    await photos.delete(recursive: true);
    await support.delete(recursive: true);
  });

  /// Opens the folder, backs out, and returns the photos that were scanned.
  Future<Set<String>> session({
    String away = 'Florida Panthers',
    Future<void> Function(CaptionV2Controller c)? during,
  }) async {
    scanned.clear();
    final c = CaptionV2Controller()
      ..sessionReady = true
      ..sport = 'nhl'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = away
      ..jerseyOcrEnabled = true;
    await c.loadFolder(photos.path);
    await during?.call(c);
    c.resetToStartup();
    c.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return scanned.toSet();
  }

  test('a reopened session keeps its scan', () async {
    expect(await session(), hasLength(5));
    expect(
      await session(
        during: (c) async {
          final result = await c.runOcrTestScan(force: false);
          expect(result.hits.single.text, '88');
          expect(result.hits.single.width, 0.3);
          expect(result.hits.single.onPerson, isTrue);
          expect(result.hits.single.jerseyTone, 'dark');
        },
      ),
      isEmpty,
    );
  });

  test('a changed or new photo is scanned again, the rest are not', () async {
    await session();
    await File(p.join(photos.path, 'A-2.jpg'))
        .setLastModified(DateTime(2026, 2));
    final added = File(p.join(photos.path, 'B-0.jpg'));
    await added.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
    await added.setLastModified(DateTime(2026));
    expect(await session(), {'A-2.jpg', 'B-0.jpg'});
  });

  test('a renamed photo keeps its scan', () async {
    await session(
      during: (c) async {
        final path = p.join(photos.path, 'A-1.jpg');
        expect(await c.renameImage(path, 'Renamed.jpg'), isTrue);
      },
    );
    expect(await session(), isEmpty);
  });

  test('other teams, or a damaged file, scan again', () async {
    await session();
    expect(await session(away: 'Boston Bruins'), hasLength(5));
    final saved = Directory(p.join(support.path, 'jersey_scans'))
        .listSync()
        .whereType<File>()
        .single;
    await saved.writeAsString('{not json');
    expect(await session(away: 'Boston Bruins'), hasLength(5));
  });

  test('photos landing together are all scanned, and counted', () async {
    final calls = <Map<dynamic, dynamic>>[];
    var running = 0;
    var most = 0;
    final c = CaptionV2Controller()
      ..sessionReady = true
      ..sport = 'nhl'
      ..jerseyOcrEnabled = true;
    addTearDown(c.dispose);
    await c.loadFolder(photos.path);
    expect(c.arrivalScanTotal, 0);

    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'recognize') return null;
      calls.add(call.arguments as Map);
      running++;
      if (running > most) most = running;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      running--;
      return <dynamic>[];
    });
    final counts = <(int, int, bool)>{};
    c.addListener(
      () => counts.add(
        (c.arrivalScanDone, c.arrivalScanTotal, c.arrivalScanActive),
      ),
    );
    for (var i = 0; i < 9; i++) {
      final file = File(p.join(photos.path, 'N-$i.jpg'));
      // Long enough to pass as a photo that finished copying.
      await file.writeAsBytes([
        0xFF,
        0xD8,
        ...List.filled(40, 0),
        0xFF,
        0xD9,
      ]);
      await file.setLastModified(DateTime(2026));
    }
    await c.refreshOpenFolder();
    for (var i = 0; i < 100 && (c.arrivalScanActive || calls.isEmpty); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    final arrivals = calls
        .where((call) => p.basename(call['path'] as String).startsWith('N-'))
        .toList();
    expect(arrivals.map((call) => call['path']).toSet(), hasLength(9));
    // Never on the frame lane, where each read cancels the one before.
    expect(arrivals.every((call) => call['batch'] == true), isTrue);
    expect(most, lessThanOrEqualTo(4));
    expect(counts.any((s) => s.$3 && s.$1 < s.$2), isTrue);
    expect(c.arrivalScanDone, c.arrivalScanTotal);
    // "Scanned" clears by itself.
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(c.arrivalScanTotal, 0);
  });
}
