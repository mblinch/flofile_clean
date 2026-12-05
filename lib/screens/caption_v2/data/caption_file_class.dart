import 'dart:convert';

import 'package:crypto/crypto.dart';

/// How a file's existing caption should be treated on open.
enum CaptionFileClass {
  /// FloFile saved this caption (mark + hash match).
  floSaved,

  /// No caption text.
  blank,

  /// Template / taught boilerplate (not a real caption).
  boilerplate,

  /// Real caption from Photo Mechanic or another app.
  external,
}

/// Shared normalize + classify helpers for folder caption policy.
class CaptionFileClassifiers {
  CaptionFileClassifiers._();

  static const kBurstGapSeconds = 5;

  static String normalizeExact(String s) {
    var out = s.replaceAll('\u00A0', ' ').trim();
    out = out.replaceAll(RegExp(r'[“”]'), '"').replaceAll(RegExp(r"[‘’]"), "'");
    out = out.replaceAll(RegExp(r'\s+'), ' ');
    return out;
  }

  static String normalizeLoose(String s) {
    return normalizeExact(s).replaceAll(RegExp(r'\d+'), '#');
  }

  static String sha1Exact(String caption) {
    return sha1.convert(utf8.encode(normalizeExact(caption))).toString();
  }

  static bool looksLikeUnexpandedTemplate(String caption) {
    final exact = normalizeExact(caption);
    if (exact.contains('XXXX')) return true;
    return RegExp(r'\{[^}]+\}').hasMatch(exact);
  }

  /// Contiguous burst: sorted by capture time, every gap ≤ [kBurstGapSeconds].
  static bool isContiguousBurst(
    List<DateTime?> timesInPathOrder,
  ) {
    final times = <DateTime>[
      for (final t in timesInPathOrder)
        if (t != null) t,
    ]..sort();
    if (times.length < 2) return false;
    for (var i = 1; i < times.length; i++) {
      final gap = times[i].difference(times[i - 1]).inSeconds.abs();
      if (gap > kBurstGapSeconds) return false;
    }
    return true;
  }
}

/// One file's caption + Flo mark metadata used for classification.
class CaptionFileProbe {
  const CaptionFileProbe({
    required this.path,
    required this.caption,
    this.captionSaved = false,
    this.captionHash = '',
    this.captionMode = '',
    this.captionLead = '',
    this.captionPeriod = '',
    this.captureTime,
  });

  final String path;
  final String caption;
  final bool captionSaved;
  final String captionHash;
  final String captionMode;
  final String captionLead;
  final String captionPeriod;
  final DateTime? captureTime;
}

/// Classifies every probe. First match wins per file. [sessionTemplateCaption]
/// and [taughtBoilerplateLoose] feed BOILERPLATE detection.
Map<String, CaptionFileClass> classifyCaptionFiles({
  required List<CaptionFileProbe> probes,
  String sessionTemplateCaption = '',
  Iterable<String> taughtBoilerplateLoose = const [],
}) {
  final taught = {
    for (final t in taughtBoilerplateLoose)
      if (t.trim().isNotEmpty) CaptionFileClassifiers.normalizeLoose(t),
  };
  final templateLoose = CaptionFileClassifiers.normalizeLoose(
    sessionTemplateCaption,
  );

  final out = <String, CaptionFileClass>{};
  final candidates = <CaptionFileProbe>[];

  for (final p in probes) {
    final caption = p.caption;
    final exact = CaptionFileClassifiers.normalizeExact(caption);
    final loose = CaptionFileClassifiers.normalizeLoose(caption);

    // Flo mark: matching hash, or legacy CaptionSaved with no hash yet.
    // Hash present but wrong → edited outside FloFile → keep classifying.
    if (p.captionSaved && exact.isNotEmpty) {
      final hash = p.captionHash.trim();
      if (hash.isEmpty ||
          hash == CaptionFileClassifiers.sha1Exact(caption)) {
        out[p.path] = CaptionFileClass.floSaved;
        continue;
      }
    }
    if (exact.isEmpty) {
      out[p.path] = CaptionFileClass.blank;
      continue;
    }
    if ((templateLoose.isNotEmpty && loose == templateLoose) ||
        taught.contains(loose) ||
        CaptionFileClassifiers.looksLikeUnexpandedTemplate(caption)) {
      out[p.path] = CaptionFileClass.boilerplate;
      continue;
    }
    candidates.add(p);
  }

  // Shared boilerplate among non-FLO / non-BLANK remaining candidates.
  if (candidates.length >= 2) {
    final byLoose = <String, List<CaptionFileProbe>>{};
    for (final p in candidates) {
      final loose = CaptionFileClassifiers.normalizeLoose(p.caption);
      byLoose.putIfAbsent(loose, () => []).add(p);
    }
    final pool = candidates.length;
    for (final entry in byLoose.entries) {
      final group = entry.value;
      if (group.length < 2) continue;
      if (group.length < (pool * 0.5)) continue;
      final times = [for (final p in group) p.captureTime];
      if (CaptionFileClassifiers.isContiguousBurst(times)) {
        // Real PM burst caption — leave as EXTERNAL below.
        continue;
      }
      for (final p in group) {
        out[p.path] = CaptionFileClass.boilerplate;
      }
    }
  }

  for (final p in candidates) {
    out.putIfAbsent(p.path, () => CaptionFileClass.external);
  }

  // Accidental select-all Save: same Flo caption on most of the folder, but
  // not a contiguous burst → EXTERNAL so Needs caption still lists them.
  final probeByPath = {for (final p in probes) p.path: p};
  final floByExact = <String, List<CaptionFileProbe>>{};
  for (final e in out.entries) {
    if (e.value != CaptionFileClass.floSaved) continue;
    final probe = probeByPath[e.key];
    if (probe == null) continue;
    final exact = CaptionFileClassifiers.normalizeExact(probe.caption);
    floByExact.putIfAbsent(exact, () => []).add(probe);
  }
  final pool = probes.length;
  for (final group in floByExact.values) {
    if (group.length < 2) continue;
    if (group.length < pool * 0.5) continue;
    final times = [for (final p in group) p.captureTime];
    if (CaptionFileClassifiers.isContiguousBurst(times)) continue;
    for (final p in group) {
      out[p.path] = CaptionFileClass.external;
    }
  }

  return out;
}
