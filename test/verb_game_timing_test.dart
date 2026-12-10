import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/verb_game_timing.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/services/mlb_api_service.dart';

Player _p(String name, String number) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
    );

void main() {
  test('defaults: game action is during play, ceremonies before', () {
    expect(VerbGameTiming.defaults('Scores', category: 'Offense'),
        {GamePhase.live});
    expect(VerbGameTiming.defaults('National Anthem'), {GamePhase.pre});
    expect(VerbGameTiming.defaults('Post Game Win'), {GamePhase.post});
    expect(VerbGameTiming.defaults('Looks On'), VerbGameTiming.all);
    // Custom verbs: any time until narrowed.
    expect(VerbGameTiming.defaults('Fist Bump', isCustom: true),
        VerbGameTiming.all);
    // Named ceremonies keep their timing even as published custom verbs.
    expect(VerbGameTiming.defaults('Player Intros', isCustom: true),
        {GamePhase.pre});
    expect(VerbGameTiming.defaults('Player Introductions'), {GamePhase.pre});
    expect(VerbGameTiming.defaults('Three Stars', isCustom: true),
        {GamePhase.post});
    expect(VerbGameTiming.defaults('Tunnel Walk', category: 'Pre-Game'),
        {GamePhase.pre});
  });

  test('stored gameTiming wins over defaults', () {
    expect(
      VerbGameTiming.fromRecord(
        {'gameTiming': ['pre', 'post']},
        key: 'Scores',
        category: 'Offense',
      ),
      {GamePhase.pre, GamePhase.post},
    );
    expect(
      VerbGameTiming.toJson({GamePhase.post, GamePhase.pre}),
      ['pre', 'post'],
    );
  });

  test('a verb that does not fit the game timing cannot be picked', () {
    final a = _p('Bo Bichette', '11');
    final c = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'Boston Red Sox'
      ..homeRoster = [a];
    c.selectPlayer(a, isHome: true);
    c.setPre(true);
    expect(c.verbFitsTiming('Single'), isFalse);
    c.selectVerb('Single');
    expect(c.selectedVerb, isNull);
    expect(c.statusMessage, contains("can't be used before the game"));

    c.setInning(3);
    expect(c.verbFitsTiming('Single'), isTrue);
    c.selectVerb('Single');
    expect(c.selectedVerb, 'Single');
  });
}
