import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Player _player(String name, String number) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
    );

CaptionV2Controller _baseball() => CaptionV2Controller()
  ..sport = 'baseball'
  ..homeTeam = 'Toronto Blue Jays'
  ..awayTeam = 'New York Yankees'
  ..homeRoster = [_player('Vladimir Guerrero Jr.', '27')]
  ..awayRoster = [_player('Aaron Judge', '99')]
  ..setSearchOpen(true);

/// Types like the text field does: the field's text plus one more key.
void _type(CaptionV2Controller c, String keys) {
  for (var i = 0; i < keys.length; i++) {
    c.setSearchQuery(c.searchQuery + keys[i]);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('home run asks its type, then the reaction', () {
    final c = _baseball();
    _type(c, '27 hr ');
    expect(c.firebarOptionPrompt, 'Home run type?');
    expect(c.firebarOptions.map((o) => o.label), ['1R', '2R', '3R', 'GS']);

    _type(c, '2');
    expect(c.rbi, 2);
    expect(c.firebarOptionPrompt, 'Reaction?');
    expect(c.buildCaptionBody(), contains('hits a two-run home run'));

    _type(c, 'n');
    expect(c.firebarOptions, isEmpty);
    expect(c.celebrationType, isNull);
  });

  test('GS is a grand slam home run', () {
    final c = _baseball();
    _type(c, '27 hr g');
    expect(c.selectedVerb, 'Home Run');
    expect(c.buildCaptionBody(), contains('hits a grand slam home run'));
  });

  test('hits ask for RBI; one RBI reads "an RBI"', () {
    final c = _baseball();
    _type(c, '27 sac ');
    expect(c.firebarOptionPrompt, 'How many RBI?');
    _type(c, '1');
    expect(c.buildCaptionBody(), contains('hits an RBI sacrifice fly'));
  });

  test('running verbs ask which base', () {
    final c = _baseball();
    _type(c, '27 steals ');
    expect(c.firebarOptionPrompt, 'Which base?');
    _type(c, 'h');
    expect(c.selectedBase, 'Home');
    expect(c.buildCaptionBody(), contains('steals home'));
  });

  test('Space skips a follow-up', () {
    final c = _baseball();
    _type(c, '27 single ');
    expect(c.firebarOptionPrompt, 'How many RBI?');
    _type(c, ' ');
    expect(c.firebarOptions, isEmpty);
    expect(c.selectedVerb, 'Single');
  });

  test('a key that answers nothing closes the question and types on', () {
    final c = _baseball();
    _type(c, '27 single 99');
    expect(c.firebarOptions, isEmpty);
    expect(
      c.selectedPlayers.map((row) => row.player.fullName),
      ['Vladimir Guerrero Jr.', 'Aaron Judge'],
    );
    expect(c.buildCaptionBody(), contains('hits a single against Aaron Judge'));
  });

  test('a whole verb name wins on Space over longer names', () {
    final c = _baseball();
    _type(c, '27 double ');
    expect(c.selectedVerb, 'Double');
    _type(c, ' ');
    final d = _baseball();
    _type(d, '27 triple ');
    expect(d.selectedVerb, 'Triple');
  });

  test('Tags names the runner, or the club after the phrase', () {
    final c = _baseball();
    _type(c, '27 tags ');
    expect(
      c.buildCaptionBody(),
      contains('tags a runner out against the New York Yankees'),
    );
    _type(c, '99');
    expect(
      c.buildCaptionBody(),
      contains('tags Aaron Judge #99 of the New York Yankees out'),
    );
  });
}
