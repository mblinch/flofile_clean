import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:quick_cap/dev/detection_test/answer_key.dart';
import 'package:quick_cap/dev/detection_test/detection_test_runner.dart';
import 'package:quick_cap/dev/detection_test/report_writer.dart';
import 'package:quick_cap/dev/detection_test/scoring.dart';
import 'package:quick_cap/services/jersey_ocr_channel.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _rosterJson = '''
{
  "sport": "hockey",
  "league": "NHL",
  "home": {"team": "Harbour City Owls", "abbr": "HCO", "players": [
    {"name": "Alex Stone", "number": "34"},
    {"name": "Marc-André Côté", "number": "29"},
    {"name": "Tom Reilly Jr.", "number": "08"},
    {"name": "Dana  O'Neill", "number": ""}
  ]},
  "visitor": {"team": "Lakeside Foxes", "abbr": "LKF", "players": [
    {"name": "Ben Carter", "number": "12"},
    {"name": "Luis Peña", "number": "34"}
  ]}
}
''';

/// Canned Vision reads per file, so the pipeline runs without macOS Vision.
class _StubBackend implements DetectionBackend {
  final List<String> thumbnails = [];

  static const _hits = <String, List<JerseyOcrHit>>{
    '001_home34.jpg': [
      JerseyOcrHit(
          text: '34', confidence: 0.9, x: .4, y: .3, width: .2, height: .3),
      JerseyOcrHit(
          text: 'STONE',
          confidence: 0.8,
          x: .4,
          y: .65,
          width: .2,
          height: .06),
    ],
    '002_visitor12.jpg': [
      JerseyOcrHit(
          text: '12', confidence: 0.9, x: .4, y: .3, width: .2, height: .3),
      // A stray read of another roster number: a wrong player.
      JerseyOcrHit(
          text: '91', confidence: 0.5, x: .05, y: .1, width: .06, height: .08),
      // Scoreboard noise: on neither roster.
      JerseyOcrHit(
          text: '77', confidence: 0.4, x: .85, y: .5, width: .05, height: .06),
    ],
    '003_two_home.jpg': [
      JerseyOcrHit(
          text: '29', confidence: 0.9, x: .15, y: .3, width: .2, height: .3),
      JerseyOcrHit(
          text: '8', confidence: 0.8, x: .65, y: .3, width: .12, height: .3),
    ],
  };

  @override
  Future<JerseyOcrTimedResult?> recognize(
    String path, {
    required int longEdge,
    required List<String> customWords,
    required String sport,
    required String engine,
  }) async =>
      JerseyOcrTimedResult(
        hits: _hits[p.basename(path)] ?? const [],
        loaded: true,
        loadMs: 12,
        detectMs: 100,
      );

  @override
  Future<bool> writeThumbnail(String path, String outPath) async {
    thumbnails.add(p.basename(path));
    File(path).copySync(outPath);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('answer key', () {
    final roster = TestGameRoster.fromJsonString(_rosterJson);

    test('roster codes use h/v and the jersey number', () {
      expect(roster.entries.map((e) => e.code), [
        'h34',
        'h29',
        'h8',
        'h?',
        'v12',
        'v34',
      ]);
      expect(roster.allNumbers, {'34', '29', '8', '12'});
    });

    test('players sharing a number on one side get distinct codes', () {
      final r = TestGameRoster.fromJsonString('''
        {"home": [{"name": "Al One", "number": "7"},
                  {"name": "Bo Two", "number": "7"}],
         "away": [{"name": "Cy Three", "number": "7"}]}''');
      expect(r.entries.map((e) => e.code), ['h7:al-one', 'h7:bo-two', 'v7']);
    });

    test('parses a semicolon list and drops blanks and duplicates', () {
      expect(parsePersonality(' Alex Stone ;; Ben  Carter;alex stone; '),
          ['Alex Stone', 'Ben Carter']);
      expect(parsePersonality(null), isEmpty);
      expect(parsePersonality('  '), isEmpty);
    });

    test('folds case, accents, spaces, punctuation and suffixes', () {
      expect(normalizePersonName('  MARC-ANDRÉ   CÔTÉ '), 'marc andre cote');
      expect(normalizePersonName('Tom Reilly Jr.'), 'tom reilly');
      expect(normalizePersonName('Tom Reilly, Sr'), 'tom reilly');
      expect(normalizePersonName('Ken Griffey III'), 'ken griffey');
      expect(normalizePersonName("Dana O’Neill"), 'dana oneill');
    });

    test('matches names to roster codes', () {
      final key = buildAnswerKey(
        'marc-andre cote;TOM REILLY;Luis Pena;Dana ONeill',
        roster,
      );
      expect(key.expectedCodes, {'h29', 'h8', 'v34', 'h?'});
      expect(key.unmatchedNames, isEmpty);
    });

    test('names off the roster are listed, not expected', () {
      final key = buildAnswerKey('Alex Stone;Pat Quinn;Alx Stone', roster);
      expect(key.expectedCodes, {'h34'});
      expect(key.unmatchedNames, ['Pat Quinn', 'Alx Stone']);
      expect(key.isEmpty, isFalse);
    });

    test('an empty field gives an empty key', () {
      expect(buildAnswerKey('', roster).isEmpty, isTrue);
      expect(buildAnswerKey(' ; ', roster).isEmpty, isTrue);
    });

    test('roster.json round-trips through the export format', () {
      final again = TestGameRoster.fromJsonString(roster.toPrettyJson());
      expect(
          again.entries.map((e) => e.code), roster.entries.map((e) => e.code));
      expect(again.homeTeam, 'Harbour City Owls');
      expect(again.sport, 'hockey');
    });

    test('a roster with no players is rejected', () {
      expect(() => TestGameRoster.fromJsonString('{"home": {}, "visitor": {}}'),
          throwsFormatException);
    });
  });

  group('frame scoring', () {
    test('top-1 correct with no wrong player', () {
      final s = scoreFrame(expectedCodes: {'h34'}, chipCodes: ['h34']);
      expect(s.top1Correct, isTrue);
      expect(s.hit, isTrue);
      expect(s.wrongPlayer, isFalse);
      expect(s.noSuggestion, isFalse);
    });

    test('a hit lower in the chips is not top-1 and flags the wrong chip', () {
      final s = scoreFrame(
        expectedCodes: {'h34'},
        chipCodes: ['v12', 'h34', 'v91'],
      );
      expect(s.top1Correct, isFalse);
      expect(s.hit, isTrue);
      expect(s.wrongPlayer, isTrue);
      expect(s.wrongCodes, ['v12', 'v91']);
    });

    test('any expected player counts for top-1', () {
      final s = scoreFrame(
        expectedCodes: {'h29', 'h8'},
        chipCodes: ['h8', 'h29'],
      );
      expect(s.top1Correct, isTrue);
      expect(s.wrongPlayer, isFalse);
    });

    test('no chips is a no-suggestion frame', () {
      final s = scoreFrame(expectedCodes: {'h34'}, chipCodes: const []);
      expect(s.noSuggestion, isTrue);
      expect(s.hit, isFalse);
      expect(s.wrongPlayer, isFalse);
    });

    test('numbers seen: expected-number-detected and off-roster noise', () {
      final seen = numbersSeen(['#34', 'JUDGE 99', '07', 'B', '2026', '4-1']);
      expect(seen, {'34', '99', '7', '4', '1'});
      final s = scoreFrame(
        expectedCodes: {'h34'},
        chipCodes: const [],
        expectedNumbers: {'34'},
        rosterNumbers: {'34', '12'},
        seenNumbers: seen,
      );
      expect(s.expectedNumberDetected, isTrue);
      expect(s.unmatchedNumbers, ['1', '4', '7', '99']);
    });

    test('metrics, percentile and targets', () {
      FrameResult frame(String file, FrameScore? score, double ms,
              [FrameStatus status = FrameStatus.scored]) =>
          FrameResult(
            file: file,
            game: 'g',
            league: 'NHL',
            path: file,
            status: status,
            score: score,
            detectMs: ms,
          );
      final good = scoreFrame(
        expectedCodes: {'h1'},
        chipCodes: ['h1'],
        expectedNumbers: {'1'},
        seenNumbers: {'1'},
      );
      final bad = scoreFrame(expectedCodes: {'h1'}, chipCodes: ['v2']);
      final m = DetectionMetrics([
        frame('a', good, 100),
        frame('b', good, 200),
        frame('c', good, 300),
        frame('d', bad, 400),
        frame('e', null, 0, FrameStatus.emptyPersonality),
      ]);
      expect(m.scored, 4);
      expect(m.excluded, 1);
      expect(m.top1Rate, 0.75);
      expect(m.wrongRate, 0.25);
      expect(m.top1WhenNumberDetectedRate, 1.0);
      expect(m.avgDetectMs, 250);
      expect(m.p95DetectMs, 400);
      expect(m.passTop1, isTrue);
      expect(m.passWrong, isFalse);
      expect(m.passTime, isTrue);
      expect(percentile(const [], 0.95), 0);
      expect(percentile([5, 1, 3], 0.5), 3);
    });
  });

  test('CSV cells with commas and quotes round-trip', () {
    final rows = parseCsv('a,b\n"x, ""y""",2\n\n');
    expect(rows, [
      {'a': 'x, "y"', 'b': '2'},
    ]);
  });

  group('pipeline smoke test on the fixture game', () {
    const fixture = 'test/fixtures/detection';
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('flofile_detection_');
      final game = Directory(p.join(fixture, '2026-01-01_LKF-HCO_NHL'));
      final copy = Directory(p.join(temp.path, p.basename(game.path)))
        ..createSync();
      for (final f in game.listSync().whereType<File>()) {
        f.copySync(p.join(copy.path, p.basename(f.path)));
      }
    });
    tearDown(() => temp.deleteSync(recursive: true));

    Future<DetectionRunResult> run(DateTime now,
            {DetectionSettings settings = const DetectionSettings()}) =>
        runDetectionTest(
          rootPath: temp.path,
          settings: settings,
          backend: _StubBackend(),
          personalityReader: readPersonalityDartOnly,
          appBuild: 'test',
          machine: 'test machine',
          now: now,
        );

    test('scores frames and writes the report', () async {
      final before = {
        for (final f in temp.listSync(recursive: true).whereType<File>())
          f.path: f.readAsBytesSync().length,
      };
      final result = await run(DateTime(2026, 12, 10, 9, 0, 0));
      final m = result.metrics;
      expect(m.total, 4);
      expect(m.scored, 3);
      expect(m.emptyPersonality, 1);
      expect(m.unmatchedNames, 1);
      expect(m.top1, 3);
      expect(m.hit, 3);
      expect(m.wrong, 1);
      expect(m.none, 0);
      expect(m.avgDetectMs, greaterThanOrEqualTo(100));

      final byFile = {for (final f in result.frames) f.file: f};
      // Name + number agree, so the visitor's #34 is not offered.
      expect(byFile['001_home34.jpg']!.chips.map((c) => c.code), ['h34']);
      expect(byFile['002_visitor12.jpg']!.chips.first.code, 'v12');
      expect(byFile['002_visitor12.jpg']!.score!.wrongCodes, ['v91']);
      expect(byFile['002_visitor12.jpg']!.score!.unmatchedNumbers, ['77']);
      expect(byFile['002_visitor12.jpg']!.unmatchedNames, ['Pat Quinn']);
      expect(byFile['003_two_home.jpg']!.expectedCodes, ['h29', 'h8']);
      expect(byFile['004_crowd.jpg']!.status, FrameStatus.emptyPersonality);

      final dir = result.reportDir;
      expect(dir, p.join(temp.path, '_reports', '2026-12-10_09-00-00'));
      for (final name in [
        'summary.md',
        'frames.csv',
        'wrong-player.html',
        'summary.json',
        'thumbs/0001_002_visitor12.jpg',
      ]) {
        expect(File(p.join(dir, name)).existsSync(), isTrue, reason: name);
      }
      expect(File(p.join(dir, 'compare.md')).existsSync(), isFalse);

      final summary = File(p.join(dir, 'summary.md')).readAsStringSync();
      expect(summary, contains('WRONG PLAYER SUGGESTED on 1 of 3'));
      expect(summary, contains('Pat Quinn'));
      expect(summary, contains('| NHL |'));
      final csv = parseCsv(File(p.join(dir, 'frames.csv')).readAsStringSync());
      expect(csv, hasLength(4));
      expect(csv[1]['chips'], startsWith('v12@'));
      expect(csv[1]['wrong_player'], '1');
      final html = File(p.join(dir, 'wrong-player.html')).readAsStringSync();
      expect(html, contains('002_visitor12.jpg'));
      expect(html, isNot(contains('001_home34.jpg')));

      // Photos and rosters are untouched; only _reports was added.
      for (final entry in before.entries) {
        expect(File(entry.key).readAsBytesSync().length, entry.value);
      }
    });

    test('same folder and settings give the same numbers; compare.md follows',
        () async {
      final first = await run(DateTime(2026, 12, 10, 9, 0, 0));
      final second = await run(DateTime(2026, 12, 10, 9, 5, 0));
      // Everything but the timing column must match exactly.
      List<Map<String, String>> csv(DetectionRunResult r) => [
            for (final row in parseCsv(
                File(p.join(r.reportDir, 'frames.csv')).readAsStringSync()))
              {...row}..remove('ms'),
          ];
      expect(csv(second), csv(first));
      expect(second.comparedTo, '2026-12-10_09-00-00');
      final same =
          File(p.join(second.reportDir, 'compare.md')).readAsStringSync();
      expect(same, contains('Frames that got worse (0)'));
      expect(same, contains('Frames that got better (0)'));

      // One chip only: the stray #91 drops off, so that frame gets better.
      final third = await run(
        DateTime(2026, 12, 10, 9, 10, 0),
        settings: const DetectionSettings(maxChips: 1),
      );
      expect(third.metrics.wrong, 0);
      final compare =
          File(p.join(third.reportDir, 'compare.md')).readAsStringSync();
      expect(compare, contains('maxChips 6 → 1'));
      expect(compare, contains('Frames that got better (1)'));
      expect(compare, contains('002_visitor12.jpg'));
      expect(compare, contains('wrong player gone'));
    });

    test('a single game folder reports into the parent _reports', () async {
      final result = await runDetectionTest(
        rootPath: p.join(temp.path, '2026-01-01_LKF-HCO_NHL'),
        backend: _StubBackend(),
        personalityReader: readPersonalityDartOnly,
        now: DateTime(2026, 12, 10, 9, 0, 0),
        machine: 'test machine',
      );
      expect(p.dirname(result.reportDir), p.join(temp.path, '_reports'));
      expect(result.metrics.scored, 3);
    });

    test('a folder with no roster.json is an error', () async {
      final empty = Directory(p.join(temp.path, 'empty'))..createSync();
      expect(
        () => runDetectionTest(rootPath: empty.path, backend: _StubBackend()),
        throwsStateError,
      );
    });
  });
}
