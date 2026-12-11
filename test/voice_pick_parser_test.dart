import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:quick_cap/services/voice_pick_parser.dart';
import 'package:flutter_test/flutter_test.dart';

Player _p(String first, String last, String jersey) => Player(
      fullName: '$first $last',
      firstName: first,
      jerseyNumber: jersey,
      displayName: '$first $last',
    );

final _home = [
  _p('Auston', 'Matthews', '34'),
  _p('William', 'Nylander', '88'),
  _p('Morgan', 'Rielly', '44'),
  _p('John', 'Tavares', '91'),
];
final _away = [
  _p('Connor', 'McDavid', '97'),
  _p('Leon', 'Draisaitl', '29'),
  _p('Zach', 'Hyman', '18'),
  _p('Evan', 'Bouchard', '44'),
];

const _verbs = [
  VoiceVerbOption(key: 'Scores', phrases: ['Scores', 'score', 'scoring']),
  VoiceVerbOption(key: 'Celebrates', phrases: ['Celebrates', 'celebrate']),
  VoiceVerbOption(
    key: 'Celebrates a Goal',
    phrases: ['Celebrates a Goal', 'celebrate a goal'],
  ),
  VoiceVerbOption(key: 'Shoots', phrases: ['Shoots', 'shoot', 'shooting']),
  VoiceVerbOption(key: 'Blocks', phrases: ['Blocks', 'block a shot']),
  VoiceVerbOption(key: 'Three-Pointer', phrases: ['Three-Pointer']),
];

VoicePickResult _parse(String text, {List<Player>? away}) =>
    VoicePickParser.parse(
      text,
      homeRoster: _home,
      awayRoster: away ?? _away,
      verbs: _verbs,
      homeTeam: 'Toronto Maple Leafs',
      awayTeam: 'Edmonton Oilers',
    );

List<String> _names(VoicePickResult r) =>
    [for (final p in r.players) p.player.fullName];

void main() {
  test('last name and verb', () {
    final r = _parse('Matthews scores');
    expect(_names(r), ['Auston Matthews']);
    expect(r.unusedWords, isEmpty);
    expect(r.players.single.isHome, isTrue);
    expect(r.verbKey, 'Scores');
  });

  test('jersey number in digits and words', () {
    expect(_names(_parse('number 97 shooting')), ['Connor McDavid']);
    expect(_parse('number 97 shooting').verbKey, 'Shoots');
    expect(_names(_parse('eighty eight')), ['William Nylander']);
    expect(_names(_parse('twenty-nine celebrates')), ['Leon Draisaitl']);
  });

  test('number on both teams needs a side', () {
    final r = _parse('44 blocks');
    expect(r.players, isEmpty);
    expect(r.notes.single, contains('both teams'));
    expect(r.ambiguousNumbers, [44]);
    expect(r.unusedWords, isNot(contains('44')));
    expect(VoicePickParser.sideIn('home'), isTrue);
    expect(VoicePickParser.sideIn('the visitors'), isFalse);
    expect(VoicePickParser.sideIn('Matthews scores'), isNull);
    expect(r.verbKey, 'Blocks');

    expect(_names(_parse('home 44')), ['Morgan Rielly']);
    expect(_names(_parse('away 44')), ['Evan Bouchard']);
    expect(_names(_parse('Oilers 44')), ['Evan Bouchard']);
    expect(_names(_parse('Leafs number 44')), ['Morgan Rielly']);
  });

  test('number and name of the same player picks once', () {
    final r = _parse('34 Matthews');
    expect(_names(r), ['Auston Matthews']);
  });

  test('several players keep spoken order', () {
    final r = _parse('McDavid and Matthews');
    expect(_names(r), ['Connor McDavid', 'Auston Matthews']);
  });

  test('close spelling of a name still matches', () {
    expect(_names(_parse('Mathews scoring')), ['Auston Matthews']);
    expect(_names(_parse('Mc David shooting')), ['Connor McDavid']);
    expect(_names(_parse('Draisaitle')), ['Leon Draisaitl']);
  });

  test('most specific verb wins', () {
    expect(_parse('Hyman celebrates a goal').verbKey, 'Celebrates a Goal');
    expect(_parse('Hyman celebrating').verbKey, 'Celebrates');
  });

  test('verb words are not read as numbers', () {
    final r = _parse('Tavares three pointer');
    expect(r.verbKey, 'Three-Pointer');
    expect(_names(r), ['John Tavares']);
  });

  test('homophone after "number"', () {
    final roster = [_p('Test', 'Player', '2')];
    final r = VoicePickParser.parse(
      'number to',
      homeRoster: roster,
      awayRoster: const [],
      verbs: _verbs,
    );
    expect(_names(r), ['Test Player']);
  });

  test('unknown number is reported', () {
    final r = _parse('number 12');
    expect(r.players, isEmpty);
    expect(r.notes.single, 'No player wearing #12');
  });

  test('single team: away words ignored, home roster only', () {
    final r = _parse('44 scores', away: const []);
    expect(_names(r), ['Morgan Rielly']);
  });

  test('stem', () {
    for (final w in ['scores', 'scored', 'scoring', 'score']) {
      expect(VoicePickParser.stem(w), 'scor', reason: w);
    }
    expect(VoicePickParser.stem('hitting'), VoicePickParser.stem('hits'));
    expect(VoicePickParser.stem('passes'), VoicePickParser.stem('passing'));
  });

  test('commands', () {
    VoiceCommand? cmd(String t, {bool asking = false}) =>
        VoicePickParser.command(t, asking: asking)?.command;
    expect(cmd('Save'), VoiceCommand.save);
    expect(cmd('save and next'), VoiceCommand.save);
    expect(cmd('yes'), isNull);
    expect(cmd('yes', asking: true), VoiceCommand.save);
    expect(cmd('use last caption'), VoiceCommand.last);
    expect(cmd('copy'), VoiceCommand.copy);
    expect(cmd('paste it'), VoiceCommand.paste);
    expect(cmd('Clear caption'), VoiceCommand.clear);
    expect(cmd('start over'), VoiceCommand.clear);
    expect(cmd('clear the caption'), VoiceCommand.clear);
    expect(cmd('Same as last'), VoiceCommand.last);
    expect(cmd('last'), VoiceCommand.last);
    expect(cmd('Matthews last shot'), isNull);
    expect(cmd('not yet', asking: true), VoiceCommand.dismiss);
    expect(cmd('send it'), VoiceCommand.send);
    expect(cmd('start over'), VoiceCommand.clear);
    expect(cmd('next photo'), VoiceCommand.skip);
    expect(cmd('Bobrovsky saves'), isNull);
    final tail = VoicePickParser.command('Matthews scores save it')!;
    expect(tail.command, VoiceCommand.save);
    expect(tail.rest, 'matthews scores');
  });

  group('timing', () {
    VoiceTiming? timing(String text, {String sport = 'hockey'}) =>
        VoicePickParser.parse(
          text,
          homeRoster: _home,
          awayRoster: _away,
          verbs: _verbs,
          sport: sport,
        ).timing;

    test('pre / in / post game', () {
      for (final t in ['pregame', 'pre-game', 'Pre game', 'before the game']) {
        expect(timing(t)?.kind, VoiceTimingKind.pre, reason: t);
      }
      for (final t in ['postgame', 'post game', 'after the game']) {
        expect(timing(t)?.kind, VoiceTimingKind.post, reason: t);
      }
      expect(timing('in game')?.kind, VoiceTimingKind.game);
    });

    test('periods, innings, quarters', () {
      final p = timing('second period')!;
      expect((p.kind, p.number, p.unit), (VoiceTimingKind.period, 2, 'period'));
      expect(timing('2nd period')?.number, 2);
      expect(timing('period three')?.number, 3);
      expect(timing('Matthews scores in the third')?.number, 3);
      expect(timing('first')?.number, 1);
      expect(timing('seventh inning', sport: 'baseball')?.number, 7);
      expect(timing('top of the 9th', sport: 'baseball')?.number, 9);
      expect(timing('bottom of the seventh', sport: 'baseball')?.number, 7);
      expect(timing('third quarter', sport: 'basketball')?.unit, 'quarter');
      expect(timing('Q4', sport: 'basketball')?.number, 4);
      final h = timing('second half', sport: 'soccer')!;
      expect((h.kind, h.number), (VoiceTimingKind.half, 2));
    });

    test('overtime', () {
      for (final t in ['overtime', 'OT', 'extra innings', 'shootout']) {
        expect(timing(t)?.kind, VoiceTimingKind.overtime, reason: t);
      }
    });

    test('ordinals about other things are left alone', () {
      expect(timing('Matthews first goal'), isNull);
      expect(timing('slides into second', sport: 'baseball'), isNull);
      expect(timing('second base', sport: 'baseball'), isNull);
    });

    test('timing words are not jersey numbers', () {
      final r = VoicePickParser.parse(
        'period two Matthews scores',
        homeRoster: _home,
        awayRoster: _away,
        verbs: _verbs,
        sport: 'hockey',
      );
      expect(r.timing?.number, 2);
      expect(_names(r), ['Auston Matthews']);
      expect(r.verbKey, 'Scores');
      expect(r.notes, isEmpty);
    });
  });

  test('words not used for the caption are reported', () {
    final r = _parse('Matthews banana scores 99');
    expect(_names(r), ['Auston Matthews']);
    expect(r.unusedWords, containsAll(['banana', '99']));
    expect(r.unusedWords, isNot(contains('matthews')));
  });

  test('part of a verb phrase picks it when only one fits', () {
    expect(_parse('Matthews goal').verbKey, 'Celebrates a Goal');
    expect(_parse('34 pointer').verbKey, 'Three-Pointer');
    // Whole verbs still win.
    expect(_parse('Matthews celebrates').verbKey, 'Celebrates');
    // "shot" is only in Blocks' phrases.
    expect(_parse('shot').verbKey, 'Blocks');
    expect(_parse('Matthews').verbKey, isNull);
  });

  test('a word close to a verb is taken as it, and says so', () {
    final r = _parse('Matthews scorz');
    expect(r.verbKey, 'Scores');
    expect(r.notes.single, contains('Took “scorz” as Scores'));
    expect(_names(r), ['Auston Matthews']);
    // Nothing close: nothing picked.
    expect(_parse('Matthews banana').verbKey, isNull);
  });
}
