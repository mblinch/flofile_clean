import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/verb_suggestion_ranker.dart';

List<String> _goalLeadsToCelebration(String verb) =>
    verb == 'Scores' ? const ['Celebrates a Goal'] : const [];

void main() {
  test('no clues, no suggestions', () {
    expect(VerbSuggestionRanker.rank(), isEmpty);
  });

  test('photo guesses rank by confidence and drop noise', () {
    final out = VerbSuggestionRanker.rank(photo: const [
      PhotoGuess('Skates', 0.30),
      PhotoGuess('Battles', 0.55),
      PhotoGuess('Faceoff', 0.05),
    ]);
    expect(out.map((r) => r.verb), ['Battles', 'Skates']);
    expect(out.first.reason, 'looks like it (55%)');
  });

  test('a goal just before lifts a celebration over a stronger photo guess',
      () {
    final out = VerbSuggestionRanker.rank(
      nearby: const [NearbyVerb('Scores', -6)],
      photo: const [
        PhotoGuess('Skates', 0.50),
        PhotoGuess('Celebrates a Goal', 0.40),
      ],
      followUpsOf: _goalLeadsToCelebration,
    );
    expect(out.first.verb, 'Celebrates a Goal');
    expect(out.first.reason, contains('looks like it (40%)'));
    expect(out.first.reason, contains('follows Scores 6s before'));
  });

  test('follow-ups only come from earlier photos', () {
    final out = VerbSuggestionRanker.rank(
      nearby: const [NearbyVerb('Scores', 6)],
      followUpsOf: _goalLeadsToCelebration,
    );
    expect(out.map((r) => r.verb), ['Scores']);
  });

  test('follow-ups reach further back than same-moment matches', () {
    final out = VerbSuggestionRanker.rank(
      nearby: const [NearbyVerb('Scores', -30)],
      followUpsOf: _goalLeadsToCelebration,
    );
    // 30 s is past the same-moment window but inside the follow-up window.
    expect(out.map((r) => r.verb), ['Celebrates a Goal']);
  });

  test('closer nearby photos count more, and each verb counts once', () {
    final out = VerbSuggestionRanker.rank(nearby: const [
      NearbyVerb('Skates', -12),
      NearbyVerb('Skates', -11),
      NearbyVerb('Skates', -10),
      NearbyVerb('Battles', -2),
    ]);
    expect(out.map((r) => r.verb), ['Battles', 'Skates']);
    expect(out[1].reason, 'used on a photo 10s before');
  });

  test('burst verb leads, and limit caps the list', () {
    final out = VerbSuggestionRanker.rank(
      burstVerb: 'Shoots',
      photo: const [
        PhotoGuess('Skates', 0.9),
        PhotoGuess('Battles', 0.6),
        PhotoGuess('Faceoff', 0.5),
      ],
      limit: 3,
    );
    expect(out.map((r) => r.verb), ['Shoots', 'Skates', 'Battles']);
  });

  test('labels are used in reasons', () {
    final out = VerbSuggestionRanker.rank(
      nearby: const [NearbyVerb('scores_key', -4)],
      followUpsOf: (v) => v == 'scores_key' ? const ['celebrate_key'] : [],
      labelOf: (v) => v == 'scores_key' ? 'Scores' : v,
    );
    final celebrate = out.firstWhere((r) => r.verb == 'celebrate_key');
    expect(celebrate.reason, 'follows Scores 4s before');
  });
}
