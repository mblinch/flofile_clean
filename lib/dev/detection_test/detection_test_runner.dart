// Developer-only: jersey detection test harness. Debug builds only.
//
// Runs the app's own jersey detection (Vision OCR in JerseyOcrPlugin, then
// the caption controller's roster matcher) over folders of captioned photos
// and scores the suggestions against each file's IPTC Personality field.
//
// Read-only on photos, no network: rosters come from each game's roster.json.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../metadata/jpeg/dart_jpeg_metadata_reader.dart';
import '../../screens/caption_v2/data/caption_v2_controller.dart';
import '../../services/jersey_ocr_channel.dart';
import '../../utils/exiftool_helper.dart';
import 'answer_key.dart';
import 'report_writer.dart';
import 'scoring.dart';

const String kDetectorLabel =
    'JerseyOcrChannel (Vision) + CaptionV2Controller roster matcher';

const Set<String> kTestImageExtensions = {
  '.jpg', '.jpeg', '.tif', '.tiff', '.png', '.heic', //
  '.nef', '.arw', '.cr2', '.cr3', '.raf', '.orf', '.rw2', '.dng',
};

const Map<String, String> _leagueSport = {
  'NHL': 'hockey',
  'AHL': 'hockey',
  'PWHL': 'hockey',
  'MLB': 'baseball',
  'NBA': 'basketball',
  'WNBA': 'wnba',
  'NFL': 'football',
  'CFL': 'football',
  'MLS': 'soccer',
  'NWSL': 'soccer',
};

/// Raw reads + timing for one file. Swapped for a stub in unit tests.
abstract class DetectionBackend {
  Future<JerseyOcrTimedResult?> recognize(
    String path, {
    required int longEdge,
    required List<String> customWords,
    required String sport,
    required String engine,
  });

  /// Writes an oriented JPEG preview of [path] to [outPath].
  Future<bool> writeThumbnail(String path, String outPath);
}

/// The app's Vision pass (macOS, debug builds).
class VisionDetectionBackend implements DetectionBackend {
  const VisionDetectionBackend();

  @override
  Future<JerseyOcrTimedResult?> recognize(
    String path, {
    required int longEdge,
    required List<String> customWords,
    required String sport,
    required String engine,
  }) =>
      JerseyOcrChannel.recognizeTimed(
        path: path,
        maxPixelDimension: longEdge,
        customWords: customWords,
        sport: sport,
        engine: engine,
      );

  @override
  Future<bool> writeThumbnail(String path, String outPath) =>
      JerseyOcrChannel.writeThumbnail(path: path, outPath: outPath);
}

Map<String, dynamic> _hitToMap(JerseyOcrHit h) => {
      'text': h.text,
      'confidence': h.confidence,
      'boundingBox': {'x': h.x, 'y': h.y, 'width': h.width, 'height': h.height},
      if (h.jerseyTone != null) 'jerseyTone': h.jerseyTone,
      if (h.jerseyRed != null) 'jerseyRed': h.jerseyRed,
      if (h.jerseyGreen != null) 'jerseyGreen': h.jerseyGreen,
      if (h.jerseyBlue != null) 'jerseyBlue': h.jerseyBlue,
      if (h.region != null) 'region': h.region,
      if (h.onPerson) 'onPerson': true,
      if (h.focus != null) 'focus': h.focus,
    };

/// Replays the raw reads saved in an earlier report's hits.json, so a change
/// to ranking or matching can be scored in seconds without running Vision.
class ReplayDetectionBackend implements DetectionBackend {
  ReplayDetectionBackend(String hitsJsonPath)
      : _frames = (jsonDecode(File(hitsJsonPath).readAsStringSync()) as Map)
            .cast<String, dynamic>();

  final Map<String, dynamic> _frames;

  @override
  Future<JerseyOcrTimedResult?> recognize(
    String path, {
    required int longEdge,
    required List<String> customWords,
    required String sport,
    required String engine,
  }) async {
    final key = '${p.basename(p.dirname(path))}/${p.basename(path)}';
    final frame = _frames[key];
    if (frame is! Map) return null;
    return JerseyOcrTimedResult(
      hits: [
        for (final h in (frame['hits'] as List? ?? const []))
          if (h is Map) JerseyOcrHit.fromMap(h),
      ],
      loaded: true,
      loadMs: (frame['loadMs'] as num?)?.toDouble() ?? 0,
      detectMs: (frame['detectMs'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  Future<bool> writeThumbnail(String path, String outPath) async => false;
}

/// Personality value per file name for the image files in [dir].
typedef PersonalityReader = Future<Map<String, String>> Function(
  String dir,
  List<String> fileNames,
);

String _personalityText(dynamic value) {
  if (value is List) {
    return value.map((v) => '$v'.trim()).where((v) => v.isNotEmpty).join(';');
  }
  return value == null ? '' : '$value'.trim();
}

/// ExifTool, as the desktop app reads frames (covers RAW and XMP sidecars).
/// Falls back to the app's pure-Dart JPEG reader when ExifTool is missing.
Future<Map<String, String>> readPersonalityFromFiles(
  String dir,
  List<String> fileNames,
) async {
  final out = <String, String>{};
  final sidecars = <String, String>{};
  ExiftoolResult? proc;
  try {
    proc = await ExiftoolHelper.run([
      '-j',
      '-q',
      '-XMP-getty:Personality',
      '-Personality',
      for (final ext in kTestImageExtensions) ...['-ext', ext.substring(1)],
      '-ext',
      'xmp',
      dir,
    ]);
  } catch (_) {}
  final wanted = fileNames.toSet();
  if (proc != null && proc.stdoutText.trim().startsWith('[')) {
    final rows = jsonDecode(proc.stdoutText) as List;
    for (final row in rows) {
      if (row is! Map) continue;
      final name = p.basename('${row['SourceFile'] ?? ''}');
      final value = _personalityText(row['Personality']);
      if (value.isEmpty) continue;
      if (wanted.contains(name)) {
        out[name] = value;
      } else if (p.extension(name).toLowerCase() == '.xmp') {
        sidecars[p.basenameWithoutExtension(name).toLowerCase()] = value;
      }
    }
  } else {
    for (final name in fileNames) {
      final ext = p.extension(name).toLowerCase();
      if (ext != '.jpg' && ext != '.jpeg') continue;
      out[name] = await readPersonalityWithDartReader(p.join(dir, name));
    }
  }
  for (final name in fileNames) {
    if ((out[name] ?? '').isNotEmpty) continue;
    final side = sidecars[p.basenameWithoutExtension(name).toLowerCase()];
    if (side != null) out[name] = side;
  }
  return out;
}

/// The app's pure-Dart JPEG reader (what mobile uses).
Future<String> readPersonalityWithDartReader(String path) async {
  try {
    final meta = await DartJpegMetadataReader.readFile(path);
    return _personalityText(
        meta?['XMP-getty:Personality'] ?? meta?['Personality']);
  } catch (_) {
    return '';
  }
}

Future<Map<String, String>> readPersonalityDartOnly(
  String dir,
  List<String> fileNames,
) async =>
    {
      for (final name in fileNames)
        name: await readPersonalityWithDartReader(p.join(dir, name)),
    };

class DetectionRunResult {
  const DetectionRunResult({
    required this.info,
    required this.frames,
    required this.reportDir,
    required this.summaryMarkdown,
    required this.comparedTo,
  });

  final DetectionRunInfo info;
  final List<FrameResult> frames;
  final String reportDir;
  final String summaryMarkdown;

  /// Timestamp of the earlier run compare.md was written against, if any.
  final String? comparedTo;

  DetectionMetrics get metrics => DetectionMetrics(frames);
}

class _Game {
  _Game(this.dir, this.name, this.roster, this.meta);
  final String dir;
  final String name;
  final TestGameRoster roster;
  final Map<String, dynamic> meta;

  String get league {
    final fromMeta = '${meta['league'] ?? ''}'.trim();
    if (fromMeta.isNotEmpty) return fromMeta.toUpperCase();
    if (roster.league.isNotEmpty) return roster.league.toUpperCase();
    // "2026-11-30_CHA-TOR_NHL" → NHL
    final tail = name.split('_').last.toUpperCase();
    return _leagueSport.containsKey(tail) ? tail : '';
  }

  String get sport {
    final fromMeta = '${meta['sport'] ?? ''}'.trim().toLowerCase();
    if (fromMeta.isNotEmpty) return fromMeta;
    if (roster.sport.isNotEmpty) return roster.sport;
    return _leagueSport[league] ?? '';
  }
}

String formatRunTimestamp(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}_'
      '${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
}

String describeMachine() {
  String sysctl(String key) {
    try {
      final r = Process.runSync('/usr/sbin/sysctl', ['-n', key]);
      return r.exitCode == 0 ? '${r.stdout}'.trim() : '';
    } catch (_) {
      return '';
    }
  }

  final parts = <String>[
    if (Platform.isMacOS) sysctl('hw.model'),
    if (Platform.isMacOS) sysctl('machdep.cpu.brand_string'),
    '${Platform.numberOfProcessors} cores',
    '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
  ];
  return parts.where((s) => s.isNotEmpty).join(', ');
}

/// Runs the test over [rootPath]: one game folder (has roster.json) or a
/// folder of game folders. Writes the report and returns it.
///
/// Throws [StateError] when no game folder is found.
Future<DetectionRunResult> runDetectionTest({
  required String rootPath,
  DetectionSettings settings = const DetectionSettings(),
  DetectionBackend backend = const VisionDetectionBackend(),
  PersonalityReader personalityReader = readPersonalityFromFiles,
  String appBuild = 'unknown',
  String? machine,
  DateTime? now,
  String? reportsRootOverride,
  void Function(int done, int total, String label)? onProgress,
}) async {
  final root = p.normalize(p.absolute(rootPath));
  if (!Directory(root).existsSync()) {
    throw StateError('Folder not found: $root');
  }

  final skipped = <String>[];
  final games = <_Game>[];

  _Game? loadGame(String dir) {
    final name = p.basename(dir);
    final rosterFile = File(p.join(dir, 'roster.json'));
    if (!rosterFile.existsSync()) {
      skipped.add('`$name`: no roster.json');
      return null;
    }
    try {
      final roster =
          TestGameRoster.fromJsonString(rosterFile.readAsStringSync());
      var meta = const <String, dynamic>{};
      final gameFile = File(p.join(dir, 'game.json'));
      if (gameFile.existsSync()) {
        final decoded = jsonDecode(gameFile.readAsStringSync());
        if (decoded is Map) meta = decoded.cast<String, dynamic>();
      }
      return _Game(dir, name, roster, meta);
    } catch (e) {
      skipped.add('`$name`: $e');
      return null;
    }
  }

  String reportsRoot;
  if (File(p.join(root, 'roster.json')).existsSync()) {
    final game = loadGame(root);
    if (game != null) games.add(game);
    reportsRoot = p.join(p.dirname(root), '_reports');
  } else {
    final dirs = Directory(root)
        .listSync(followLinks: false)
        .whereType<Directory>()
        .map((d) => d.path)
        .where((d) {
      final name = p.basename(d);
      return !name.startsWith('_') && !name.startsWith('.');
    }).toList()
      ..sort();
    for (final dir in dirs) {
      final game = loadGame(dir);
      if (game != null) games.add(game);
    }
    reportsRoot = p.join(root, '_reports');
  }
  if (reportsRootOverride != null) reportsRoot = reportsRootOverride;
  if (games.isEmpty) {
    throw StateError(
      'No game folder with a roster.json under $root'
      '${skipped.isEmpty ? '' : ' (${skipped.join('; ')})'}',
    );
  }

  // File lists first, so progress has a total.
  final filesByGame = <_Game, List<String>>{};
  var total = 0;
  for (final game in games) {
    final names = Directory(game.dir)
        .listSync(followLinks: false)
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .where((n) =>
            !n.startsWith('.') &&
            kTestImageExtensions.contains(p.extension(n).toLowerCase()))
        .toList()
      ..sort();
    filesByGame[game] = names;
    total += names.length;
  }

  final frames = <FrameResult>[];
  final gameNotes = <String, String>{};
  var done = 0;

  for (final game in games) {
    final names = filesByGame[game]!;
    final roster = game.roster;
    final sport = game.sport;
    final league = game.league;
    gameNotes[game.name] = '${league.isEmpty ? 'league unknown' : league}, '
        'sport `${sport.isEmpty ? 'unset' : sport}`, '
        '${roster.home.length} home / ${roster.visitor.length} visitor players, '
        '${names.length} files';

    // A fresh controller per game: the app's matcher with no session history
    // (no picks, no shift continuity), so every run starts from the same state.
    final controller = CaptionV2Controller()
      ..homeTeam = roster.homeTeam
      ..awayTeam = roster.visitorTeam
      ..homeRoster = roster.home
      ..awayRoster = roster.visitor;
    if (sport.isNotEmpty) controller.sport = sport;
    final dark = game.meta['homeWearsDark'];
    if (dark is bool) controller.setHomeWearsDark(dark);
    final customWords = controller.ocrCustomWordsForDetectionTest();
    final rosterNumbers = roster.allNumbers;

    final personality = await personalityReader(game.dir, names);

    try {
      for (final name in names) {
        final path = p.join(game.dir, name);
        onProgress?.call(done, total, '${game.name}/$name');
        done++;
        final key = buildAnswerKey(personality[name], roster);

        FrameResult excluded(FrameStatus status) => FrameResult(
              file: name,
              game: game.name,
              league: league,
              path: path,
              status: status,
              expectedCodes: [for (final e in key.expected) e.code],
              expectedNames: [for (final e in key.expected) e.player.fullName],
              unmatchedNames: key.unmatchedNames,
            );

        if (key.isEmpty) {
          frames.add(excluded(FrameStatus.emptyPersonality));
          continue;
        }
        if (key.expected.isEmpty) {
          frames.add(excluded(FrameStatus.noRosterPlayers));
          continue;
        }

        final read = await backend.recognize(
          path,
          longEdge: settings.longEdge,
          customWords: customWords,
          sport: sport,
          engine: settings.engine,
        );
        if (read == null || !read.loaded) {
          frames.add(excluded(FrameStatus.loadFailed));
          continue;
        }

        final matchWatch = Stopwatch()..start();
        final suggestions =
            controller.matchJerseyOcrHitsForDetectionTest(read.hits);
        matchWatch.stop();

        final chips = <DetectionChip>[];
        for (final s in suggestions) {
          if (chips.length >= settings.maxChips) break;
          if (s.confidence < settings.minConfidence) continue;
          final entry = roster.entryFor(s.player);
          if (entry == null) continue;
          chips.add(DetectionChip(
            code: entry.code,
            name: s.player.fullName,
            confidence: s.confidence,
            kind: s.matchKind.name,
            matchedText: s.matchedText,
            x: s.box?.x ?? 0,
            y: s.box?.y ?? 0,
            width: s.box?.width ?? 0,
            height: s.box?.height ?? 0,
            confirmed: s.confirmed,
          ));
        }

        final score = scoreFrame(
          expectedCodes: key.expectedCodes,
          chipCodes: [for (final c in chips) c.code],
          expectedNumbers: {
            for (final e in key.expected)
              if (normalizeJerseyNumber(e.player.jerseyNumber) != null)
                normalizeJerseyNumber(e.player.jerseyNumber)!,
          },
          rosterNumbers: rosterNumbers,
          seenNumbers: numbersSeen(read.hits.map((h) => h.text)),
        );

        frames.add(FrameResult(
          file: name,
          game: game.name,
          league: league,
          path: path,
          status: FrameStatus.scored,
          expectedCodes: [for (final e in key.expected) e.code],
          expectedNames: [for (final e in key.expected) e.player.fullName],
          unmatchedNames: key.unmatchedNames,
          chips: chips,
          boxes: [
            for (final h in read.hits)
              DetectionBox(
                text: h.text,
                confidence: h.confidence,
                x: h.x,
                y: h.y,
                width: h.width,
                height: h.height,
              ),
          ],
          score: score,
          detectMs: read.detectMs + matchWatch.elapsedMicroseconds / 1000.0,
          loadMs: read.loadMs,
          rawHits: read.hits,
        ));
      }
    } finally {
      controller.dispose();
    }
  }
  onProgress?.call(total, total, 'Writing report');

  // Report folder. Only _reports is ever written to.
  var timestamp = formatRunTimestamp(now ?? DateTime.now());
  var reportDir = p.join(reportsRoot, timestamp);
  for (var n = 2; Directory(reportDir).existsSync(); n++) {
    reportDir = p.join(reportsRoot, '$timestamp-$n');
  }
  timestamp = p.basename(reportDir);

  String? previousName;
  final reportsDir = Directory(reportsRoot);
  if (reportsDir.existsSync()) {
    final earlier = reportsDir
        .listSync(followLinks: false)
        .whereType<Directory>()
        .map((d) => p.basename(d.path))
        .where((n) =>
            n.compareTo(timestamp) < 0 &&
            File(p.join(reportsRoot, n, 'summary.json')).existsSync() &&
            File(p.join(reportsRoot, n, 'frames.csv')).existsSync())
        .toList()
      ..sort();
    if (earlier.isNotEmpty) previousName = earlier.last;
  }

  Directory(reportDir).createSync(recursive: true);
  final info = DetectionRunInfo(
    timestamp: timestamp,
    rootPath: root,
    settings: settings,
    appBuild: appBuild,
    machine: machine ?? describeMachine(),
    detector: kDetectorLabel,
    skippedFolders: skipped,
    gameNotes: gameNotes,
  );

  final thumbs = <String, String>{};
  final wrong = [
    for (final f in frames)
      if (f.score?.wrongPlayer ?? false) f,
  ];
  if (wrong.isNotEmpty) {
    final thumbDir = p.join(reportDir, 'thumbs');
    Directory(thumbDir).createSync(recursive: true);
    for (var i = 0; i < wrong.length; i++) {
      final f = wrong[i];
      final safe = p
          .basenameWithoutExtension(f.file)
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
      final fileName = '${(i + 1).toString().padLeft(4, '0')}_$safe.jpg';
      var ok = false;
      try {
        ok = await backend.writeThumbnail(f.path, p.join(thumbDir, fileName));
      } catch (_) {}
      if (ok) thumbs[f.key] = 'thumbs/$fileName';
    }
  }

  final summary = buildSummaryMarkdown(info, frames);
  File(p.join(reportDir, 'summary.md')).writeAsStringSync(summary);
  File(p.join(reportDir, 'frames.csv'))
      .writeAsStringSync(buildFramesCsv(frames));
  File(p.join(reportDir, 'summary.json'))
      .writeAsStringSync(buildSummaryJson(info, frames));
  File(p.join(reportDir, 'hits.json')).writeAsStringSync(jsonEncode({
    for (final f in frames)
      if (f.isScored)
        f.key: {
          'loadMs': f.loadMs,
          'detectMs': f.detectMs,
          'hits': [for (final h in f.rawHits) _hitToMap(h)],
        },
  }));
  File(p.join(reportDir, 'wrong-player.html')).writeAsStringSync(
    buildWrongPlayerHtml(info: info, frames: frames, thumbs: thumbs),
  );

  String? comparedTo;
  if (previousName != null) {
    try {
      final prevDir = p.join(reportsRoot, previousName);
      final prevSummary =
          jsonDecode(File(p.join(prevDir, 'summary.json')).readAsStringSync());
      final prevFrames =
          parseCsv(File(p.join(prevDir, 'frames.csv')).readAsStringSync());
      File(p.join(reportDir, 'compare.md')).writeAsStringSync(
        buildCompareMarkdown(
          info: info,
          frames: frames,
          previousTimestamp: previousName,
          previousSummary: (prevSummary as Map).cast<String, dynamic>(),
          previousFrames: prevFrames,
        ),
      );
      comparedTo = previousName;
    } catch (_) {
      // An unreadable earlier report must not fail this run.
    }
  }

  return DetectionRunResult(
    info: info,
    frames: frames,
    reportDir: reportDir,
    summaryMarkdown: summary,
    comparedTo: comparedTo,
  );
}
