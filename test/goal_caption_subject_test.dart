import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Player _player(String name, String number, String position) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
      position: position,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final matthews = _player('Auston Matthews', '34', 'C');
  final woll = _player('Joseph Woll', '60', 'G');
  final bobrovsky = _player('Sergei Bobrovsky', '72', 'G');
  final ekblad = _player('Aaron Ekblad', '5', 'D');

  Future<CaptionV2Controller> loaded({String sport = 'hockey'}) async {
    final c = CaptionV2Controller();
    await c.bootstrap();
    c
      ..sport = sport
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..homeRoster = [matthews, woll]
      ..awayRoster = [bobrovsky, ekblad]
      ..imagePaths = ['/p1.jpg']
      ..currentIndex = 0;
    await c.reloadVerbCatalog();
    c.setInning(1);
    return c;
  }

  String lead(CaptionV2Controller c) =>
      c.subjectPlayers.first.player.fullName;

  test('the scorer leads when the goalie was picked first', () async {
    final c = await loaded();
    c.selectPlayer(bobrovsky, isHome: false);
    c.selectPlayer(matthews, isHome: true);
    c.selectVerb('Scores');
    final caption = c.buildCaptionSentence();
    expect(
      caption,
      matches(RegExp('Auston Matthews.*Toronto Maple Leafs scores.*'
          'Sergei Bobrovsky.*Florida Panthers')),
    );

    // Same when the verb comes first.
    final verbFirst = await loaded();
    verbFirst.selectVerb('Scores');
    verbFirst.selectPlayer(bobrovsky, isHome: false);
    verbFirst.selectPlayer(matthews, isHome: true);
    expect(verbFirst.buildCaptionSentence(), caption);
  });

  test('a defender beside the beaten goalie is not the scorer', () async {
    final c = await loaded();
    c.selectPlayer(bobrovsky, isHome: false);
    c.selectPlayer(ekblad, isHome: false);
    c.selectPlayer(matthews, isHome: true);
    c.selectVerb('Scores');
    expect(lead(c), 'Auston Matthews');
    expect(c.opposingPlayers.map((r) => r.player.fullName),
        ['Sergei Bobrovsky', 'Aaron Ekblad']);
  });

  test('goal celebrations and custom scoring wording count too', () async {
    final c = await loaded();
    c.selectPlayer(woll, isHome: true);
    c.selectPlayer(matthews, isHome: true);
    c.selectVerb('Celebrates a Goal');
    expect(lead(c), 'Auston Matthews');
    c.setCustomVerbPhrase('scores the overtime winner');
    expect(lead(c), 'Auston Matthews');
  });

  test('other verbs keep the goalie first, also after Scores', () async {
    final c = await loaded();
    c.selectPlayer(bobrovsky, isHome: false);
    c.selectPlayer(matthews, isHome: true);
    c.selectVerb('Scores');
    c.selectVerb('Saves');
    expect(lead(c), 'Sergei Bobrovsky');
    c.setCustomVerbPhrase('looks on after allowing a goal');
    expect(lead(c), 'Sergei Bobrovsky');
  });

  test('a goalie picked alone stays in the caption', () async {
    final c = await loaded();
    c.selectPlayer(bobrovsky, isHome: false);
    c.selectVerb('Scores');
    expect(lead(c), 'Sergei Bobrovsky');
  });

  test('a basketball guard is not a goalie', () async {
    final c = await loaded(sport: 'basketball');
    c.selectPlayer(bobrovsky, isHome: false);
    c.selectPlayer(matthews, isHome: true);
    c.setCustomVerbPhrase('scores');
    expect(lead(c), 'Sergei Bobrovsky');
  });
}
