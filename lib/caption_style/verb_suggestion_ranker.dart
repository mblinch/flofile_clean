/// Blends the clues for "which verb is this photo?" into a short ranked list.
///
/// Clues, all optional:
/// - the verb remembered for this burst,
/// - verbs already used on photos taken a few seconds before or after,
/// - follow-ups: a goal a few seconds earlier makes a celebration likely,
/// - the on-device photo model's guesses (what the frame looks like).
///
/// Clues for the same verb add up, so "looks like a celebration" plus "a goal
/// 8 s earlier" outranks either alone. Pure: verb ids in, verb ids out.
class VerbSuggestionRanker {
  VerbSuggestionRanker._();

  /// Photos further apart than this don't count as the same moment.
  static const nearbyWindowSeconds = 15;

  /// A celebration can come well after the goal itself.
  static const followUpWindowSeconds = 45;

  /// Model guesses below this are noise.
  static const minPhotoConfidence = 0.15;

  static const _burstWeight = 1.2;
  static const _nearbyWeight = 0.7;
  static const _followUpWeight = 0.6;

  static List<RankedVerb> rank({
    String? burstVerb,
    List<NearbyVerb> nearby = const [],
    List<PhotoGuess> photo = const [],
    List<String> Function(String verb)? followUpsOf,
    String Function(String verb)? labelOf,
    int limit = 3,
  }) {
    String label(String v) => labelOf?.call(v) ?? v;
    final scores = <String, double>{};
    final parts = <String, List<(double, String)>>{};
    void add(String verb, double score, String why) {
      if (verb.trim().isEmpty || score <= 0) return;
      scores[verb] = (scores[verb] ?? 0) + score;
      (parts[verb] ??= []).add((score, why));
    }

    if (burstVerb != null) add(burstVerb, _burstWeight, 'used in this burst');

    // Strongest nearby use per verb only, so ten frames of one verb don't
    // swamp everything else.
    final bestNearby = <String, NearbyVerb>{};
    for (final n in nearby) {
      final abs = n.dtSeconds.abs();
      if (abs == 0 || abs > nearbyWindowSeconds) continue;
      final prev = bestNearby[n.verb];
      if (prev == null || abs < prev.dtSeconds.abs()) bestNearby[n.verb] = n;
    }
    for (final n in bestNearby.values) {
      final abs = n.dtSeconds.abs();
      add(
        n.verb,
        _nearbyWeight * (1 - abs / (nearbyWindowSeconds + 1)),
        'used on a photo ${abs}s ${n.dtSeconds < 0 ? 'before' : 'after'}',
      );
    }

    if (followUpsOf != null) {
      final bestFollow = <String, (double, String)>{};
      for (final n in nearby) {
        // Only earlier photos lead to a follow-up.
        if (n.dtSeconds >= 0 || -n.dtSeconds > followUpWindowSeconds) continue;
        final weight =
            _followUpWeight * (1 - -n.dtSeconds / (followUpWindowSeconds + 1));
        for (final next in followUpsOf(n.verb)) {
          final prev = bestFollow[next];
          if (prev != null && prev.$1 >= weight) continue;
          bestFollow[next] =
              (weight, 'follows ${label(n.verb)} ${-n.dtSeconds}s before');
        }
      }
      bestFollow.forEach((verb, p) => add(verb, p.$1, p.$2));
    }

    for (final g in photo) {
      if (g.confidence < minPhotoConfidence) continue;
      add(g.verb, g.confidence, 'looks like it (${(g.confidence * 100).round()}%)');
    }

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final e in ranked.take(limit))
        RankedVerb(
          e.key,
          e.value,
          ((parts[e.key]!..sort((a, b) => b.$1.compareTo(a.$1)))
                  .map((p) => p.$2))
              .join(' · '),
        ),
    ];
  }
}

class NearbyVerb {
  const NearbyVerb(this.verb, this.dtSeconds);
  final String verb;

  /// Negative: that photo was taken before this one.
  final int dtSeconds;
}

class PhotoGuess {
  const PhotoGuess(this.verb, this.confidence);
  final String verb;
  final double confidence;
}

class RankedVerb {
  const RankedVerb(this.verb, this.score, this.reason);
  final String verb;
  final double score;

  /// Strongest clue first, e.g. "looks like it (82%) · follows Scores 8s before".
  final String reason;
}
