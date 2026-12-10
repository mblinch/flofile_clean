// Developer-only: jersey detection test harness. Debug builds only.
//
// Per-frame scoring and the headline metrics. Pure Dart, no I/O.

import '../../services/jersey_ocr_channel.dart';

/// Pass / fail targets for a run.
class DetectionTargets {
  const DetectionTargets._();

  /// Top-1 correct, on frames where an expected player's number was read.
  static const double top1WhenNumberDetectedMin = 0.80;

  /// Share of scored frames with a wrong roster player among the chips.
  static const double wrongPlayerMax = 0.05;

  /// Average detection time per frame.
  static const double avgDetectMsMax = 300;
}

/// Thresholds for one run. Defaults are what the app itself uses.
class DetectionSettings {
  const DetectionSettings({
    this.minConfidence = appMinConfidence,
    this.maxChips = kJerseyOcrMaxChips,
    this.longEdge = JerseyOcrChannel.defaultMaxPixelDimension,
    this.engine = appEngine,
  });

  /// The reader the app uses. `legacy` is the earlier multi-pass reader,
  /// kept for comparison runs.
  static const String appEngine = 'tiles';

  /// `tiles` or `legacy`.
  final String engine;

  /// The app shows every ranked match, whatever its confidence.
  static const double appMinConfidence = 0;

  /// Suggestions under this confidence are dropped before chips are counted.
  final double minConfidence;

  /// Most suggestion chips kept per frame.
  final int maxChips;

  /// Long edge, in pixels, of the image handed to Vision.
  final int longEdge;

  bool get isAppDefault =>
      minConfidence == appMinConfidence &&
      maxChips == kJerseyOcrMaxChips &&
      longEdge == JerseyOcrChannel.defaultMaxPixelDimension &&
      engine == appEngine;

  Map<String, dynamic> toJson() => {
        'minConfidence': minConfidence,
        'maxChips': maxChips,
        'longEdge': longEdge,
        'engine': engine,
      };
}

/// One suggestion chip, in rank order.
class DetectionChip {
  const DetectionChip({
    required this.code,
    required this.name,
    required this.confidence,
    required this.kind,
    required this.matchedText,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.confirmed = false,
  });

  final String code;
  final String name;
  final double confidence;

  /// `jersey` or `name`.
  final String kind;
  final String matchedText;

  /// Vision-normalized box, origin bottom-left.
  final double x;
  final double y;
  final double width;
  final double height;
  final bool confirmed;

  String get label => '$code@${confidence.toStringAsFixed(2)}';
}

/// A raw text read, kept for the report's box overlay.
class DetectionBox {
  const DetectionBox({
    required this.text,
    required this.confidence,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final String text;
  final double confidence;
  final double x;
  final double y;
  final double width;
  final double height;
}

enum FrameStatus {
  scored,

  /// Personality is empty (crowd, anthem, freeform frames).
  emptyPersonality,

  /// Personality names nobody on either roster.
  noRosterPlayers,

  /// The image could not be decoded.
  loadFailed,
}

class FrameScore {
  const FrameScore({
    required this.top1Correct,
    required this.hit,
    required this.wrongPlayer,
    required this.wrongCodes,
    required this.noSuggestion,
    required this.expectedNumberDetected,
    required this.unmatchedNumbers,
  });

  final bool top1Correct;
  final bool hit;
  final bool wrongPlayer;
  final List<String> wrongCodes;
  final bool noSuggestion;

  /// A raw read equals the jersey number of an expected player.
  final bool expectedNumberDetected;

  /// Numbers read that are on neither roster, ascending.
  final List<String> unmatchedNumbers;
}

/// Standalone 1–2 digit numbers in the raw reads (`"#07"`, `"JUDGE 99"`).
Set<String> numbersSeen(Iterable<String> texts) {
  final out = <String>{};
  for (final text in texts) {
    for (final part in text.split(RegExp(r'[\s\-/]+'))) {
      final token = part.replaceAll('#', '').trim();
      if (RegExp(r'^\d{1,2}$').hasMatch(token)) {
        out.add(int.parse(token).toString());
      }
    }
  }
  return out;
}

/// Scores one frame's ranked [chipCodes] against [expectedCodes].
///
/// Every chip is a roster player, so a chip outside [expectedCodes] is a
/// wrong player.
FrameScore scoreFrame({
  required Set<String> expectedCodes,
  required List<String> chipCodes,
  Set<String> expectedNumbers = const {},
  Set<String> rosterNumbers = const {},
  Set<String> seenNumbers = const {},
}) {
  final wrong = <String>[
    for (final code in chipCodes)
      if (!expectedCodes.contains(code)) code,
  ];
  final unmatched = seenNumbers.difference(rosterNumbers).toList()
    ..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
  return FrameScore(
    top1Correct:
        chipCodes.isNotEmpty && expectedCodes.contains(chipCodes.first),
    hit: chipCodes.any(expectedCodes.contains),
    wrongPlayer: wrong.isNotEmpty,
    wrongCodes: wrong,
    noSuggestion: chipCodes.isEmpty,
    expectedNumberDetected:
        seenNumbers.intersection(expectedNumbers).isNotEmpty,
    unmatchedNumbers: unmatched,
  );
}

/// Everything recorded for one file.
class FrameResult {
  const FrameResult({
    required this.file,
    required this.game,
    required this.league,
    required this.path,
    required this.status,
    this.expectedCodes = const [],
    this.expectedNames = const [],
    this.unmatchedNames = const [],
    this.chips = const [],
    this.boxes = const [],
    this.score,
    this.detectMs = 0,
    this.loadMs = 0,
    this.rawHits = const [],
  });

  /// Every raw read for this frame, as the engine returned it. Saved to
  /// hits.json so ranking changes can be re-scored without running Vision.
  final List<JerseyOcrHit> rawHits;

  final String file;
  final String game;
  final String league;
  final String path;
  final FrameStatus status;
  final List<String> expectedCodes;
  final List<String> expectedNames;
  final List<String> unmatchedNames;
  final List<DetectionChip> chips;
  final List<DetectionBox> boxes;
  final FrameScore? score;
  final double detectMs;
  final double loadMs;

  bool get isScored => status == FrameStatus.scored;

  /// Stable id across runs.
  String get key => '$game/$file';
}

/// Headline numbers for a set of frames.
class DetectionMetrics {
  DetectionMetrics(Iterable<FrameResult> frames) {
    final detect = <double>[];
    final load = <double>[];
    for (final f in frames) {
      total++;
      switch (f.status) {
        case FrameStatus.emptyPersonality:
          emptyPersonality++;
        case FrameStatus.noRosterPlayers:
          noRosterPlayers++;
        case FrameStatus.loadFailed:
          loadFailed++;
        case FrameStatus.scored:
          scored++;
      }
      unmatchedNames += f.unmatchedNames.length;
      final s = f.score;
      if (!f.isScored || s == null) continue;
      detect.add(f.detectMs);
      load.add(f.loadMs);
      if (s.top1Correct) top1++;
      if (s.hit) hit++;
      if (s.wrongPlayer) wrong++;
      if (s.noSuggestion) none++;
      if (!s.noSuggestion && !s.top1Correct) top1Wrong++;
      if (s.expectedNumberDetected) {
        numberDetected++;
        if (s.top1Correct) top1WhenNumberDetected++;
      }
    }
    avgDetectMs = _mean(detect);
    p95DetectMs = percentile(detect, 0.95);
    avgLoadMs = _mean(load);
  }

  int total = 0;
  int scored = 0;
  int emptyPersonality = 0;
  int noRosterPlayers = 0;
  int loadFailed = 0;
  int unmatchedNames = 0;
  int top1 = 0;
  int hit = 0;
  int wrong = 0;
  int none = 0;

  /// Frames whose first chip is not an expected player. Unlike [wrong], a
  /// player lower in the chips who is in the frame but was not captioned
  /// does not count.
  int top1Wrong = 0;
  int numberDetected = 0;
  int top1WhenNumberDetected = 0;
  double avgDetectMs = 0;
  double p95DetectMs = 0;
  double avgLoadMs = 0;

  int get excluded => total - scored;

  double get top1Rate => _rate(top1, scored);
  double get hitRate => _rate(hit, scored);
  double get wrongRate => _rate(wrong, scored);
  double get noneRate => _rate(none, scored);
  double get top1WrongRate => _rate(top1Wrong, scored);
  double get top1WhenNumberDetectedRate =>
      _rate(top1WhenNumberDetected, numberDetected);

  /// Null when there is nothing to judge the target on.
  bool? get passTop1 => numberDetected == 0
      ? null
      : top1WhenNumberDetectedRate >=
          DetectionTargets.top1WhenNumberDetectedMin;
  bool? get passWrong =>
      scored == 0 ? null : wrongRate <= DetectionTargets.wrongPlayerMax;
  bool? get passTime =>
      scored == 0 ? null : avgDetectMs <= DetectionTargets.avgDetectMsMax;

  Map<String, dynamic> toJson() => {
        'total': total,
        'scored': scored,
        'emptyPersonality': emptyPersonality,
        'noRosterPlayers': noRosterPlayers,
        'loadFailed': loadFailed,
        'unmatchedNames': unmatchedNames,
        'top1': top1,
        'hit': hit,
        'wrong': wrong,
        'none': none,
        'numberDetected': numberDetected,
        'top1WhenNumberDetected': top1WhenNumberDetected,
        'top1Rate': top1Rate,
        'hitRate': hitRate,
        'wrongRate': wrongRate,
        'noneRate': noneRate,
        'top1Wrong': top1Wrong,
        'top1WrongRate': top1WrongRate,
        'top1WhenNumberDetectedRate': top1WhenNumberDetectedRate,
        'avgDetectMs': avgDetectMs,
        'p95DetectMs': p95DetectMs,
        'avgLoadMs': avgLoadMs,
      };

  static double _rate(int n, int of) => of == 0 ? 0 : n / of;
  static double _mean(List<double> v) =>
      v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;
}

/// Nearest-rank percentile. 0 for an empty list.
double percentile(List<double> values, double p) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  final rank = (p * sorted.length).ceil().clamp(1, sorted.length);
  return sorted[rank - 1];
}

/// Rounds for display so tiny float noise never changes a report.
String pct(double rate) => '${(rate * 100).toStringAsFixed(1)}%';
String ms(double value) => value.toStringAsFixed(0);
