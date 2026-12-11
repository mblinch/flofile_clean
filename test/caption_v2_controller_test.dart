import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_template.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_transfer_payload.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_file_class.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_caption_domain.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/team_abbrev.dart';
import 'package:quick_cap/screens/caption_v2/data/effective_verb_catalog.dart';
import 'package:quick_cap/screens/caption_v2/data/iptc_caption_writer.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Player player(String name, String number) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
    );

class _FakeCaptionWriter extends IptcCaptionWriter {
  _FakeCaptionWriter(this.succeedingPaths);

  final Set<String> succeedingPaths;
  int calls = 0;
  Map<String, String>? lastValues;
  List<String>? lastPaths;

  @override
  Future<List<String>> writeCaptionToPaths({
    required List<String> paths,
    required Map<String, String> values,
  }) async {
    calls++;
    lastPaths = List<String>.from(paths);
    lastValues = Map<String, String>.from(values);
    return paths.where(succeedingPaths.contains).toList();
  }
}

// Written for the Firebar as it worked before the shorthand rewrite (late
// November 2026): pop-up result lists, guided prompts and follow-up chips.
// The Firebar now applies a typed line as you type, so these are skipped
// until rewritten; test/firebar_shorthand_test.dart covers the new engine.
void _oldFirebarTest(String name, dynamic Function() body) =>
    test(name, body, skip: true);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('selects and toggles multiple players from the same team', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';
    final first = player('Bo Bichette', '11');
    final second = player('Vladimir Guerrero Jr.', '27');

    controller.selectPlayer(first, isHome: true);
    controller.selectPlayer(second, isHome: true);

    expect(controller.selectedPlayers, hasLength(2));
    expect(controller.personality, 'Bo Bichette;Vladimir Guerrero Jr.');
    expect(controller.isPlayerSelected(first, isHome: true), isTrue);
    expect(controller.isPlayerSelected(second, isHome: true), isTrue);

    controller.selectPlayer(first, isHome: true);
    expect(controller.selectedPlayers.single.player, same(second));
  });

  test('commitCustomPlayer adds, selects, and can pin a custom name', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [player('Bo Bichette', '11')];

    final error = controller.commitCustomPlayer(
      isHome: true,
      fullName: 'Jane Doe',
      jerseyNumber: '99',
      pin: true,
    );
    expect(error, isNull);
    expect(
      controller.homeRoster.any((p) => p.fullName == 'Jane Doe'),
      isTrue,
    );
    expect(controller.selectedPlayers.single.player.fullName, 'Jane Doe');
    expect(controller.pinnedPlayer?.player.fullName, 'Jane Doe');
    expect(controller.pinnedPlayer?.isHome, isTrue);
    expect(controller.lastCustomPlayerName, 'Jane Doe');
    expect(controller.lastCustomPlayerJersey, '99');
  });

  test('team players button captions the side as a group', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto FC'
      ..awayTeam = 'New York City FC';

    expect(controller.teamPlayersLabel(isHome: true), 'Toronto FC players');
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.players);
    controller.selectVerb('Celebrates');

    // Group subject: team name first ("Toronto FC players"), not "players of".
    expect(controller.buildCaptionBody(), startsWith('Toronto FC players'));
    expect(controller.displayedCaption, contains('Toronto FC players'));
    expect(controller.buildCaptionBody(), contains('celebrate against'));
    expect(
      controller.buildCaptionBody(),
      contains('against the New York City FC'),
    );
    expect(controller.personality, isEmpty);

    // Both sides Players: first click stays subject; second is opponent.
    controller.toggleTeamSubject(isHome: false, kind: TeamSubjectKind.players);
    expect(controller.teamPlayersIsHome, isTrue);
    expect(controller.opposingTeamPlayersIsHome, isFalse);
    expect(
      controller.buildCaptionBody(),
      startsWith('Toronto FC players'),
    );
    expect(
      controller.buildCaptionBody(),
      contains('against New York City FC players'),
    );

    // Reverse click order: away first, then home.
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.players);
    controller.toggleTeamSubject(isHome: false, kind: TeamSubjectKind.players);
    controller.toggleTeamSubject(isHome: false, kind: TeamSubjectKind.players);
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.players);
    expect(controller.teamPlayersIsHome, isFalse);
    expect(controller.opposingTeamPlayersIsHome, isTrue);
    expect(
      controller.buildCaptionBody(),
      startsWith('New York City FC players'),
    );
    expect(
      controller.buildCaptionBody(),
      contains('against Toronto FC players'),
    );

    // Home-only Players for the rest of the test.
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.players);
    controller.toggleTeamSubject(isHome: false, kind: TeamSubjectKind.players);
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.players);
    controller.selectVerb('Celebrates');
    expect(controller.buildCaptionBody(), startsWith('Toronto FC players'));

    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.name);
    expect(controller.buildCaptionBody(), startsWith('Toronto FC celebrates'));
    expect(controller.buildCaptionBody(), isNot(contains('players')));
    expect(controller.personality, isEmpty);

    // Teammates alone is a whole-side subject, like Players.
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.teammates);
    expect(controller.hasTeamPlayersSubject, isTrue);
    expect(controller.teamSubjectKind, TeamSubjectKind.teammates);
    expect(controller.buildCaptionBody(), startsWith('Toronto FC teammates'));
    expect(controller.personality, isEmpty);

    // Named pick + Teammates: fold into the lead like another player.
    controller.selectPlayer(player('Federico Bernardeschi', '10'),
        isHome: true);
    controller.toggleTeamSubject(isHome: true, kind: TeamSubjectKind.teammates);
    controller.selectVerb('Celebrates');
    expect(
      controller.buildCaptionBody(),
      contains('Federico Bernardeschi #10 and teammates of the Toronto FC'),
    );
    expect(controller.buildCaptionBody(), contains('celebrate against'));
    expect(controller.buildCaptionBody(), isNot(contains('with teammates')));
    expect(controller.personality, 'Federico Bernardeschi');
    expect(controller.playerChipLabel, contains('10'));
    expect(controller.playerChipLabel, contains('teammates'));

    // Celebrates a Goal still uses a trailing "with teammates" clause.
    controller.selectVerb('Celebrates a Goal');
    expect(controller.buildCaptionBody(), contains('Federico Bernardeschi'));
    expect(controller.buildCaptionBody(),
        contains('celebrates a goal with teammates'));
  });

  test('uses plural caption wording for multiple players', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectPlayer(
      player('Vladimir Guerrero Jr.', '27'),
      isHome: true,
    );
    controller.selectVerb('Celebrates');

    final body = controller.buildCaptionBody();
    expect(body, contains('Bo Bichette'));
    expect(body, contains('Vladimir Guerrero Jr.'));
    expect(body, contains('celebrate against'));
  });

  test('Celebrates a Goal keeps first player as scorer with teammates', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Montreal Canadiens';

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectPlayer(player('William Nylander', '88'), isHome: true);
    controller.selectPlayer(player('Mitch Marner', '16'), isHome: true);
    controller.selectVerb('Celebrates a Goal');

    final body = controller.buildCaptionBody();
    expect(body, startsWith('Auston Matthews'));
    expect(body, isNot(contains('Auston Matthews #34 and William')));
    expect(body, contains('celebrates a goal with'));
    expect(body, contains('William Nylander'));
    expect(body, contains('Mitch Marner'));
    expect(body, contains('against the Montreal Canadiens'));
    expect(body.toLowerCase(), isNot(contains('teammate')));
  });

  test(
      'withTeammates catalog flag shapes Speaks captions like Celebrates a Goal',
      () {
    final catalog = EffectiveVerbCatalog.merge(
      sport: 'hockey',
      categoryOrder: const ['Reactions'],
      verbOrder: const {
        'Reactions': ['Speaks'],
      },
      favorites: const {},
      customVerbs: const [
        {
          'label': 'Speaks',
          'verbPhrase': 'speaks',
          'pluralPhrase': 'speak',
          'category': 'Reactions',
          'withTeammates': true,
          'wantsOpponent': true,
          'isCustom': true,
        },
      ],
      customWordings: const {},
      overrides: const {},
      deletedVerbs: const {},
      catalogComplete: true,
    );
    expect(catalog.byKey['Speaks']!.withTeammates, isTrue);
  });

  test('Passes uses teammateJoiner to with full teammate name and team', () {
    final controller = CaptionV2Controller()
      ..sport = 'basketball'
      ..homeTeam = 'Toronto Raptors'
      ..awayTeam = 'Los Angeles Lakers'
      ..venue = 'Scotiabank Arena'
      ..city = 'Toronto'
      ..inning = 1;
    controller.showVerbBundle({
      'categoryOrder': ['Offense', 'Defense'],
      'verbOrder': {
        'Offense': ['Passes'],
        'Defense': ['Fouls'],
      },
      'verbOverrides': {
        'Passes': {
          'key': 'Passes',
          'label': 'Passes',
          'category': 'Offense',
          'verbPhrase': 'passes',
          'pluralPhrase': 'pass',
          'ingPhrase': 'passing',
          'wantsOpponent': false,
          'omitAgainst': true,
          'opponentJoiner': '',
          'withTeammates': true,
          'teammateJoiner': 'to',
          'isCustom': false,
        },
        'Fouls': {
          'key': 'Fouls',
          'label': 'Fouls',
          'category': 'Defense',
          'verbPhrase': 'fouls',
          'pluralPhrase': 'foul',
          'ingPhrase': 'fouling',
          'wantsOpponent': true,
          'omitAgainst': true,
          'opponentJoiner': '',
          'withTeammates': false,
          'isCustom': false,
        },
      },
    });

    controller.selectPlayer(player('Scottie Barnes', '4'), isHome: true);
    controller.selectVerb('Passes');
    // Time of game is only written once a period is picked.
    controller.timingPicked = true;
    final soloBody = controller.buildCaptionBody();
    expect(
      soloBody,
      'Scottie Barnes #4 of the Toronto Raptors passes against the '
      'Los Angeles Lakers during the first quarter',
    );

    controller.selectPlayer(player('Pascal Siakam', '43'), isHome: true);
    final passBody = controller.buildCaptionBody();
    expect(passBody, contains('Scottie Barnes #4 of the Toronto Raptors'));
    expect(passBody, isNot(contains('Scottie Barnes #4 and Pascal')));
    expect(
      passBody,
      contains(
        'passes to Pascal Siakam #43 of the Toronto Raptors',
      ),
    );
    expect(passBody.toLowerCase(), isNot(contains('passes with')));
    expect(passBody, isNot(contains('against')));
    expect(passBody, isNot(contains('Los Angeles Lakers')));

    // Toggle off the teammate, then pick an opposing player for Fouls.
    controller.selectPlayer(player('Pascal Siakam', '43'), isHome: true);
    controller.selectPlayer(player('LeBron James', '23'), isHome: false);
    controller.selectVerb('Fouls');
    final foulBody = controller.buildCaptionBody();
    expect(foulBody, contains('Scottie Barnes #4 of the Toronto Raptors'));
    expect(
        foulBody, contains('fouls LeBron James #23 of the Los Angeles Lakers'));
    expect(foulBody.toLowerCase(), isNot(contains('against')));
  });

  test('single team mode omits opponent clause from captions', () {
    final controller = CaptionV2Controller()
      ..singleTeamMode = true
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = '';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('Celebrates');

    final body = controller.buildCaptionBody();
    expect(body, contains('Bo Bichette'));
    expect(body, contains('celebrates'));
    expect(body.toLowerCase(), isNot(contains('against')));
    expect(controller.hasOpponentTeam, isFalse);
  });

  test('player-only selection still uses styled caption with date and byline',
      () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'Colorado Rockies'
      ..city = 'Toronto'
      ..country = 'Canada'
      ..venue = 'Rogers Centre'
      ..photographerName = 'Jane Doe'
      ..agencyName = 'Getty Images';

    controller.selectPlayer(player('Sean Keys', '20'), isHome: true);
    controller.selectPlayer(player('Jesus Sanchez', '12'), isHome: true);
    controller.selectPlayer(player('Nathan Lukes', '38'), isHome: true);
    controller.selectPlayer(player('Zac Veen', '13'), isHome: false);

    final body = controller.buildCaptionBody();
    expect(body, contains('Sean Keys'));
    expect(body, contains('Jesus Sanchez'));
    expect(body, contains('Nathan Lukes'));
    expect(body, contains('Zac Veen'));
    expect(body, contains('of the Colorado Rockies'));
    expect(body, isNot(contains('20 Keys +')));

    final caption = controller.buildCaptionSentence();
    expect(caption, isNot(contains('20 Keys +')));
    expect(caption.toLowerCase(), contains('toronto'));
    expect(caption, contains('Rogers Centre'));
    expect(caption, contains('Jane Doe'));
    expect(
      caption,
      anyOf(
        contains(RegExp(r'\d{4}')),
        contains(RegExp(
          r'(January|February|March|April|May|June|July|August|September|October|November|December)',
        )),
      ),
    );
  });

  test('uses an exact session-only custom verb phrase', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.setCustomVerbPhrase('poses with the trophy');

    expect(controller.selectedVerb, isNull);
    expect(controller.hasVerbSelection, isTrue);
    expect(controller.hasCompleteCaption, isTrue);
    expect(controller.verbChipLabel, 'poses with the trophy');
    expect(
      controller.buildCaptionBody(),
      contains('poses with the trophy against the New York Yankees'),
    );
  });

  test('freeform caption follows time of game after pill tap', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers';

    controller.setPre(true);
    // Blank frames stay in player-template empty state — not Freeform.
    expect(controller.freeformMode, isFalse);
    expect(controller.showsPlayerTemplateEmpty, isTrue);
    expect(controller.displayedCaption, isEmpty);

    controller.turnFreeformOn();
    expect(controller.freeformMode, isTrue);
    expect(
      controller.buildCaptionBody(),
      'before the game between the Florida Panthers and the Toronto Maple Leafs',
    );

    final baseline = controller.displayedCaption;
    controller.setManualCaption(
      baseline.replaceFirst(
        'before the game between',
        'Alan Doyle sings the national anthem before the game between',
      ),
    );

    expect(controller.hasFreeformLead, isTrue);
    expect(
      controller.freeformLead,
      'Alan Doyle sings the national anthem',
    );
    expect(controller.manualCaptionOverride, isNull);
    expect(controller.hasCompleteCaption, isTrue);
    expect(
      controller.buildCaptionBody(),
      'Alan Doyle sings the national anthem before the game between the '
      'Florida Panthers and the Toronto Maple Leafs',
    );

    controller.setPre(false);
    controller.setInning(1);
    expect(
      controller.buildCaptionBody(),
      'Alan Doyle sings the national anthem during the first period of the '
      'game between the Florida Panthers and the Toronto Maple Leafs',
    );

    controller.setPost(true);
    expect(
      controller.buildCaptionBody(),
      'Alan Doyle sings the national anthem after the game between the '
      'Florida Panthers and the Toronto Maple Leafs',
    );
  });

  test('freeform yields to player caption and can undo', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers';

    controller.setPre(true);
    controller.turnFreeformOn();
    final baseline = controller.displayedCaption;
    controller.setManualCaption(
      baseline.replaceFirst(
        'before the game between',
        'Waves to the crowd before the game between',
      ),
    );
    expect(controller.freeformLead, 'Waves to the crowd');

    final off = controller.turnFreeformOff();
    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    expect(controller.freeformMode, isFalse);
    expect(controller.buildCaptionBody(), contains('Matthews'));
    expect(controller.buildCaptionBody(), isNot(contains('between the')));

    controller.restoreCaptionUndoSnapshot(off.undo);
    expect(controller.freeformMode, isTrue);
    expect(controller.freeformLead, 'Waves to the crowd');
  });

  test('rewriting freeform matchup freezes the caption', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers';

    controller.setPre(true);
    controller.turnFreeformOn();
    controller.setManualCaption(
      'Something completely different with no matchup clause',
    );
    expect(controller.freeformFrozen, isTrue);
    expect(controller.manualCaptionOverride, isNotNull);
    final frozen = controller.displayedCaption;
    controller.setInning(2);
    expect(controller.displayedCaption, frozen);
  });

  test('external captions show From file, not Freeform', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..imagePaths = ['/game/one.jpg']
      ..currentIndex = 0;
    controller.captionClassByPath['/game/one.jpg'] = CaptionFileClass.external;
    controller.fileCaptionByPath['/game/one.jpg'] =
        'Auston Matthews #34 shoots against the Florida Panthers '
        'during the first period at Scotiabank Arena.';
    controller.currentIptcMeta = {
      'IPTC:Description': controller.fileCaptionByPath['/game/one.jpg']!,
    };

    expect(controller.freeformMode, isFalse);
    expect(controller.showsFileCaption, isTrue);
    expect(controller.fileCaptionLabel, 'From file');
    expect(controller.displayedCaption, contains('Auston Matthews'));
    expect(controller.showsPlayerTemplateEmpty, isFalse);
  });

  test('blank and boilerplate stay on the Player-chip empty state', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..imagePaths = ['/game/a.jpg', '/game/b.jpg']
      ..currentIndex = 0;
    controller.captionClassByPath['/game/a.jpg'] = CaptionFileClass.blank;
    controller.captionClassByPath['/game/b.jpg'] = CaptionFileClass.boilerplate;

    expect(controller.showsPlayerTemplateEmpty, isTrue);
    expect(controller.displayedCaption, isEmpty);
    expect(controller.freeformMode, isFalse);

    controller.currentIndex = 1;
    expect(controller.showsPlayerTemplateEmpty, isTrue);
  });

  test('classifyCaptionFiles marks shared non-burst text as boilerplate', () {
    final t0 = DateTime(2026, 1, 1, 12, 0, 0);
    final probes = [
      for (var i = 0; i < 4; i++)
        CaptionFileProbe(
          path: '/g/$i.jpg',
          caption: 'Same template on every file',
          captureTime: t0.add(Duration(minutes: i * 10)),
        ),
    ];
    final map = classifyCaptionFiles(probes: probes);
    expect(map.values.every((c) => c == CaptionFileClass.boilerplate), isTrue);
  });

  test('classifyCaptionFiles keeps contiguous burst captions as external', () {
    final t0 = DateTime(2026, 1, 1, 12, 0, 0);
    final probes = [
      for (var i = 0; i < 8; i++)
        CaptionFileProbe(
          path: '/burst/$i.jpg',
          caption: 'PM caption shared in a burst',
          captureTime: t0.add(Duration(milliseconds: i * 200)),
        ),
      for (var i = 0; i < 20; i++)
        CaptionFileProbe(
          path: '/other/$i.jpg',
          caption: 'Unique caption $i',
          captureTime: t0.add(Duration(minutes: 5 + i)),
        ),
    ];
    final map = classifyCaptionFiles(probes: probes);
    for (var i = 0; i < 8; i++) {
      expect(map['/burst/$i.jpg'], CaptionFileClass.external);
    }
  });

  test('flo-saved hash match wins over template-looking text', () {
    const caption =
        'Toronto Maple Leafs hockey. Mandatory Credit: Photographer';
    final hash = CaptionFileClassifiers.sha1Exact(caption);
    final map = classifyCaptionFiles(
      probes: [
        CaptionFileProbe(
          path: '/g/1.jpg',
          caption: caption,
          captionSaved: true,
          captionHash: hash,
        ),
      ],
      sessionTemplateCaption: caption,
    );
    expect(map['/g/1.jpg'], CaptionFileClass.floSaved);
  });

  test('flo-saved select-all paste demotes to external when not a burst', () {
    const caption =
        'TORONTO, CANADA - DECEMBER 3: Teddy Blueger goes to the net.';
    final hash = CaptionFileClassifiers.sha1Exact(caption);
    final t0 = DateTime(2026, 12, 3, 19, 0, 0);
    final probes = [
      for (var i = 0; i < 10; i++)
        CaptionFileProbe(
          path: '/g/$i.jpg',
          caption: caption,
          captionSaved: true,
          captionHash: hash,
          // Minutes apart — whole-game paste, not a burst.
          captureTime: t0.add(Duration(minutes: i * 3)),
        ),
    ];
    final map = classifyCaptionFiles(probes: probes);
    expect(
      map.values.every((c) => c == CaptionFileClass.external),
      isTrue,
    );
  });

  test('flo-saved identical burst captions stay flo-saved', () {
    const caption = 'Burst celebration caption';
    final hash = CaptionFileClassifiers.sha1Exact(caption);
    final t0 = DateTime(2026, 12, 3, 19, 0, 0);
    final probes = [
      for (var i = 0; i < 6; i++)
        CaptionFileProbe(
          path: '/burst/$i.jpg',
          caption: caption,
          captionSaved: true,
          captionHash: hash,
          captureTime: t0.add(Duration(milliseconds: i * 250)),
        ),
    ];
    final map = classifyCaptionFiles(probes: probes);
    expect(
      map.values.every((c) => c == CaptionFileClass.floSaved),
      isTrue,
    );
  });

  test('freeform empty lead blocks save', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..imagePaths = ['/game/one.jpg']
      ..currentIndex = 0;
    controller.turnFreeformOn();
    expect(controller.hasFreeformUserContent, isFalse);
  });

  test('freeform does not carry onto the next blank frame', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..imagePaths = ['/game/a.jpg', '/game/b.jpg']
      ..currentIndex = 0;
    controller.captionClassByPath['/game/a.jpg'] = CaptionFileClass.blank;
    controller.captionClassByPath['/game/b.jpg'] = CaptionFileClass.blank;

    controller.setPre(true);
    controller.turnFreeformOn();
    controller.freeformLead = 'Alan Doyle sings the national anthem';
    controller.captionSelectionStarted = true;
    expect(controller.freeformMode, isTrue);
    expect(controller.hasFreeformUserContent, isTrue);

    // Same path as Save & Next: clear board, open next blank frame.
    controller.goToIndex(1);
    expect(controller.freeformMode, isFalse);
    expect(controller.freeformLead, isEmpty);
    expect(controller.showsPlayerTemplateEmpty, isTrue);
    expect(controller.displayedCaption, isEmpty);
  });

  test('their team in a verb phrase names the other team', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'New York Islanders';

    controller.toggleTeamSubject(isHome: false, kind: TeamSubjectKind.players);
    controller.setCustomVerbPhrase('celebrate after their team');

    final body = controller.buildCaptionBody();
    expect(body, contains('New York Islanders players'));
    expect(body, contains('celebrate after the Toronto Maple Leafs'));
    expect(body.toLowerCase(), isNot(contains('their team')));
  });

  test('custom "after their team won" keeps subjects team and Post timing', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Philadelphia Flyers';
    controller.selectPlayer(player('Kirill Marchenko', '86'), isHome: true);
    controller.selectPlayer(player('Dakota Joshua', '81'), isHome: true);
    controller.setPost(true);
    controller.setCustomVerbPhrase('leave the ice after their team won');

    final body = controller.buildCaptionBody();
    expect(body, contains('leave the ice after their team won'));
    expect(body, contains('against the Philadelphia Flyers'));
    expect(body.toLowerCase(), isNot(contains('philadelphia flyers won')));
    expect(body.toLowerCase(), isNot(contains('won after the game')));
  });

  test('Post Game Win keeps authored wording and can name the opponent', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Minnesota Wild';
    controller.showVerbBundle({
      'verbOverrides': {
        'Post Game Win': {
          'label': 'Post Game Win',
          'verbPhrase': 'celebrates after their team won',
          'pluralPhrase': 'celebrate after their team won',
          'wantsOpponent': true,
          'opponentJoiner': 'against',
        },
        'Post Game Loss': {
          'label': 'Post Game Loss',
          'verbPhrase': 'reacts after their team lost',
          'pluralPhrase': 'react after their team lost',
          'wantsOpponent': true,
          'opponentJoiner': 'against',
        },
      },
    });

    controller.selectPlayer(player('Jesper Wallstedt', '30'), isHome: false);
    // Post Game Win is a post-game verb (blocked during play).
    controller.setPost(true);
    controller.selectVerb('Post Game Win');
    final winBody = controller.buildCaptionBody();
    expect(
      winBody,
      contains(
          'celebrates after their team won against the Toronto Maple Leafs'),
    );
    expect(winBody, isNot(contains('following the game')));
    expect(winBody, isNot(contains('after playing against')));

    controller.selectVerb('Post Game Loss');
    final lossBody = controller.buildCaptionBody();
    expect(
      lossBody,
      contains('reacts after their team lost against the Toronto Maple Leafs'),
    );
    expect(lossBody, isNot(contains('following the game')));
  });

  test('captions always name the other team', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'Cincinnati Reds';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('Single');
    expect(
      controller.buildCaptionBody(),
      contains('against the Cincinnati Reds'),
    );

    // Post Game Win names the other club.
    final postGame = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'Cincinnati Reds';
    postGame.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    postGame.setPost(true);
    postGame.selectVerb('Post Game Win');
    final postGameBody = postGame.buildCaptionBody();
    expect(postGameBody, contains('celebrates'));
    expect(postGameBody, isNot(contains('following the game')));
    expect(postGameBody.toLowerCase(), contains('against the cincinnati reds'));
  });

  test('custom verb supports pin and last-used session actions', () {
    final controller = CaptionV2Controller();

    controller.setCustomVerbPhrase('signs autographs');
    controller.toggleCustomVerbPin();
    expect(controller.customVerbPinned, isTrue);

    controller.setCustomVerbPhrase('');
    expect(controller.customVerbPinned, isFalse);
    controller.useLastCustomVerb();
    expect(controller.customVerbPhrase, 'signs autographs');

    controller.selectVerb('Celebrates');
    expect(controller.customVerbPhrase, isEmpty);
    expect(controller.customVerbPinned, isFalse);
  });

  test('unpinned custom verb clears on frame change; pinned survives', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.setCustomVerbPhrase('waves to fans');
    controller.goToIndex(1);
    expect(controller.customVerbPhrase, isEmpty);
    expect(controller.customVerbPinned, isFalse);

    controller.setCustomVerbPhrase('tips his cap');
    controller.toggleCustomVerbPin();
    controller.goToIndex(0);
    expect(controller.customVerbPinned, isTrue);
    expect(controller.customVerbPhrase, 'waves to fans');
  });

  test('celebration selector applies and toggles a celebration type', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('Celebrates');

    expect(controller.verbNeedsCelebration('Celebrates'), isTrue);
    expect(controller.celebrationOptionsFor('Celebrates'), contains('Scoring'));

    controller.setCelebrationType('Scoring');
    expect(controller.buildCaptionBody(), contains('celebrates scoring'));

    controller.setCelebrationType('Scoring');
    expect(controller.celebrationType, isNull);
  });

  test('hit verbs expose the V1 reaction mechanic', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('Double');

    expect(controller.verbNeedsCelebration('Double'), isTrue);
    expect(controller.celebrationOptionsFor('Double'), contains('Celebrates'));

    controller.setCelebrationType('Celebrates');
    expect(
      controller.buildCaptionBody(),
      contains('celebrates after hitting a double'),
    );
  });

  _oldFirebarTest('compound live search keeps jersey and verb matches visible',
      () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Vladimir Guerrero Jr.', '27')]
      ..awayRoster = [player('Away Player', '27')];

    controller.setSearchQuery('27 home run');

    expect(controller.searchHasJerseyAndVerb, isTrue);
    expect(controller.filteredHome.single.player.fullName,
        'Vladimir Guerrero Jr.');
    expect(controller.filteredAway.single.player.fullName, 'Away Player');
    expect(controller.filteredVerbs, contains('Home Run'));
    expect(
      controller.topSearchHits().map((hit) => hit.kind),
      containsAll(['player', 'verb']),
    );
    expect(
      controller
          .topSearchHits()
          .where((hit) => hit.kind == 'player')
          .map((hit) => hit.shortcutLabel),
      ['H', 'V'],
    );
  });

  test('standalone team prefix does not match players or verbs', () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Home Player', '27')]
      ..awayRoster = [player('Visiting Player', '27')]
      ..setSearchQuery('H');

    expect(controller.searchIsTeamPrefixOnly, isTrue);
    expect(controller.filteredHome, isEmpty);
    expect(controller.filteredAway, isEmpty);
    expect(controller.filteredVerbs, isEmpty);
  });

  test('verb search uses shortest prefixes and multi-word initials', () {
    final controller = CaptionV2Controller()
      ..setSearchOpen(true)
      ..selectPlayer(player('Home Player', '27'), isHome: true);

    controller.setSearchQuery('h');
    expect(controller.filteredVerbs, contains('Hit by Pitch'));
    expect(controller.filteredVerbs, isNot(contains('Single')));

    controller.setSearchQuery('hbp');
    expect(controller.filteredVerbs, ['Hit by Pitch']);

    controller.setSearchQuery('si');
    expect(controller.filteredVerbs, ['Single']);
  });

  test('RBI choices use their value as the shortcut label', () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Home Player', '27')];

    expect(controller.submitSearchCommand('27 single'), isTrue);
    expect(controller.guidedSearchPrompt, 'How many RBI?');
    expect(
      controller.topSearchHits().map((hit) => hit.shortcutLabel),
      ['0', '1', '2', '3'],
    );
  });

  test('opening Firebar preserves the active caption fields', () {
    final controller = CaptionV2Controller()
      ..manualCaptionOverride = 'Existing caption'
      ..personality = 'Existing Person'
      ..keywords = 'existing, keywords'
      ..selectedVerb = 'Double'
      ..rbi = 2;
    controller.selectedPlayers
        .add(RosterHit(player: player('Existing Player', '7'), isHome: true));
    controller.selectedPlayer = controller.selectedPlayers.first.player;

    controller.setSearchOpen(true);

    expect(controller.captionSelectionStarted, isFalse);
    expect(controller.selectedPlayers, hasLength(1));
    expect(controller.selectedPlayer?.fullName, 'Existing Player');
    expect(controller.selectedVerb, 'Double');
    expect(controller.manualCaptionOverride, 'Existing caption');
    expect(controller.personality, 'Existing Person');
    expect(controller.keywords, 'existing, keywords');
    expect(controller.rbi, 2);
    expect(controller.firebarCommitted, hasLength(2));
  });

  _oldFirebarTest('compound search asks for inning after player and verb', () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Vladimir Guerrero Jr.', '27')]
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.setSearchOpen(true);
    controller.setSearchQuery('27 celebrates');
    controller
        .topSearchHits()
        .firstWhere((hit) => hit.kind == 'player')
        .apply();
    controller.topSearchHits().firstWhere((hit) => hit.kind == 'verb').apply();

    expect(controller.guidedSearchPrompt, 'What inning?');
    controller.topSearchHits().firstWhere((hit) => hit.label == '3rd').apply();
    expect(controller.inning, 3);
    expect(controller.guidedSearchPrompt, 'Save or FTP?');
    expect(
      controller.topSearchHits().map((hit) => hit.label),
      containsAll(['Save', 'FTP']),
    );
  });

  test('basketball half selection uses half caption wording', () {
    final controller = CaptionV2Controller()
      ..sport = 'basketball'
      ..homeTeam = 'Toronto Raptors'
      ..awayTeam = 'New York Knicks';

    expect(controller.timingUnitTitle, 'Half/Quarter');
    controller.setTimingHalf('1H');
    expect(controller.timingHalf, '1H');
    expect(controller.timingCaptionClause, 'during the first half');

    controller.setInning(3);
    expect(controller.timingHalf, isNull);
    expect(controller.timingCaptionClause, 'during the third quarter');
  });

  test('pre writes before the game even when style has in-their game id', () {
    final controller = CaptionV2Controller()
      ..sport = 'wnba'
      ..homeTeam = 'New York Liberty'
      ..awayTeam = 'Las Vegas Aces'
      ..captionTemplate = CaptionTemplate.applyGameIdentifierText(
        CaptionTemplate.getty(),
        'in their WNBA game',
      );

    controller.selectPlayer(player('Breanna Stewart', '30'), isHome: true);
    controller.selectVerb('Celebrates');
    controller.setPre(true);

    expect(controller.timingCaptionClause, 'before the game');
    expect(controller.buildCaptionBody(), contains('before playing'));
    expect(
      controller.buildCaptionSentence(),
      contains('before playing'),
    );
    expect(
      controller.buildCaptionSentence(),
      contains('in their WNBA game'),
    );
    expect(
      controller.buildCaptionSentence(),
      isNot(contains('ahead of their WNBA game')),
    );
  });

  test('pre writes before the game on Imagn with no free-text game id slot',
      () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Ottawa Senators'
      ..captionTemplate = CaptionTemplate.imagn().copyWith(
        gameIdentifierText: 'in their NHL game',
      );

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Skates');
    controller.setPre(true);

    expect(controller.timingCaptionClause, 'before the game');
    expect(controller.buildCaptionBody(), contains('before playing'));
    expect(controller.buildCaptionSentence(), contains('before playing'));
  });

  test('pre writes before the game when style has no in-their game id', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Ottawa Senators'
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Skates');
    controller.setPre(true);

    expect(controller.timingCaptionClause, 'before the game');
    expect(controller.buildCaptionBody(), contains('before playing'));
    expect(controller.buildCaptionSentence(), contains('before playing'));
  });

  test('pre + verb + opponent uses before playing against once', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Utah Mammoth'
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Skates');
    controller.setPre(true);

    final body = controller.buildCaptionBody();
    expect(
      body,
      contains('before playing against the Utah Mammoth'),
    );
    expect(body, isNot(contains('against the Utah Mammoth before the game')));
    expect(RegExp(r'\bbefore\b').allMatches(body).length, 1);
  });

  test('pre + both-team players uses before the game without against', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Utah Mammoth'
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Sergei Bobrovsky', '72'), isHome: true);
    controller.selectPlayer(player('Dylan Guenther', '11'), isHome: false);
    controller.selectVerb('Skates');
    controller.setPre(true);

    final body = controller.buildCaptionBody();
    expect(body, contains('Sergei Bobrovsky'));
    expect(body, contains('Dylan Guenther'));
    expect(body, contains('and'));
    expect(body, contains('before the game'));
    expect(body, isNot(contains('against')));
    expect(body, isNot(contains('before playing against')));
    expect('before the game'.allMatches(body).length, 1);
  });

  test('post + verb + opponent uses after playing against once', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Utah Mammoth'
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Skates');
    controller.setPost(true);

    final body = controller.buildCaptionBody();
    expect(
      body,
      contains('after playing against the Utah Mammoth'),
    );
    expect(body, isNot(contains('against the Utah Mammoth after the game')));
    expect(body, isNot(contains('following the game')));
    expect(RegExp(r'\bafter\b').allMatches(body).length, 1);
  });

  test('post + both-team players uses after the game without against', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Utah Mammoth'
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Sergei Bobrovsky', '72'), isHome: true);
    controller.selectPlayer(player('Dylan Guenther', '11'), isHome: false);
    controller.selectVerb('Skates');
    controller.setPost(true);

    final body = controller.buildCaptionBody();
    expect(body, contains('Sergei Bobrovsky'));
    expect(body, contains('Dylan Guenther'));
    expect(body, contains('and'));
    expect(body, contains('after the game'));
    expect(body, isNot(contains('against')));
    expect(body, isNot(contains('after playing against')));
    expect(body, isNot(contains('following the game')));
    expect('after the game'.allMatches(body).length, 1);
  });

  test('post with no opponent keeps after the game alone', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Utah Mammoth'
      ..singleTeamMode = true
      ..captionTemplate = CaptionTemplate.getty().copyWith(
        gameIdentifierText: '',
        freeTextSnippets: const [''],
      );

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Skates');
    controller.setPost(true);

    expect(controller.timingCaptionClause, 'after the game');
    final body = controller.buildCaptionBody();
    expect(body, contains('after the game'));
    expect(body, isNot(contains('following the game')));
    expect(body, isNot(contains('against')));
    expect(body, isNot(contains('Utah Mammoth')));
  });

  test('typed inning previews immediately and completes without Enter', () {
    final controller = CaptionV2Controller();

    controller.previewCommandInning(1);
    expect(controller.inning, 1);
    controller.completeCommandInning(10);

    expect(controller.inning, 10);
    expect(controller.guidedSearchPrompt, 'Save or FTP?');
  });

  test('last command number sets the inning', () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Vladimir Guerrero Jr.', '27')]
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.setSearchOpen(true);
    expect(controller.submitSearchCommand('27 celebrates 6'), isTrue);

    expect(controller.selectedPlayer?.fullName, 'Vladimir Guerrero Jr.');
    expect(controller.selectedVerb, 'Celebrates');
    expect(controller.inning, 6);
    expect(controller.guidedSearchPrompt, 'Save or FTP?');
  });

  test('h and v command prefixes choose the home or visiting player', () {
    CaptionV2Controller buildController() => CaptionV2Controller()
      ..homeRoster = [player('Home Player', '27')]
      ..awayRoster = [player('Visiting Player', '27')];

    final home = buildController()..setSearchOpen(true);
    expect(home.submitSearchCommand('h 27 celebrates 6'), isTrue);
    expect(home.selectedPlayer?.fullName, 'Home Player');

    final visitor = buildController()..setSearchOpen(true);
    expect(visitor.submitSearchCommand('v27 celebrates 6'), isTrue);
    expect(visitor.selectedPlayer?.fullName, 'Visiting Player');
  });

  test('navigating to another frame clears the Firebar', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..setSearchOpen(true)
      ..setSearchQuery('27 celebrates 6');

    controller.nextFrame();

    expect(controller.currentIndex, 1);
    expect(controller.searchQuery, isEmpty);
    // The line clears but the Firebar stays open, ready for the next photo.
    expect(controller.searchOpen, isTrue);
    expect(controller.searchGuided, isFalse);
  });

  test('first selected team stays subject and opposing picks keep order', () {
    final controller = CaptionV2Controller();
    final homeOne = player('Home One', '1');
    final awayOne = player('Away One', '2');
    final homeTwo = player('Home Two', '3');
    final awayTwo = player('Away Two', '4');

    controller.selectPlayer(homeOne, isHome: true);
    controller.selectPlayer(awayOne, isHome: false);
    controller.selectPlayer(homeTwo, isHome: true);
    controller.selectPlayer(awayTwo, isHome: false);

    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Home One', 'Away One', 'Home Two', 'Away Two'],
    );
    expect(
      controller.subjectPlayers.map((row) => row.player.fullName),
      ['Home One', 'Home Two'],
    );
    expect(
      controller.opposingPlayers.map((row) => row.player.fullName),
      ['Away One', 'Away Two'],
    );
    expect(
      controller.personality,
      'Home One;Away One;Home Two;Away Two',
    );
  });

  test('manual caption overrides generated caption text', () {
    final controller = CaptionV2Controller()
      ..manualCaptionOverride = 'Edited caption text';

    expect(controller.buildCaptionSentence(), 'Edited caption text');
    expect(
      controller.captionValues()['IPTC:Caption-Abstract'],
      'Edited caption text',
    );
  });

  test('selectPlayerByCode selects home and visitor jerseys', () {
    final home = player('Home Ace', '34');
    final away = player('Away Ace', '88');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Home'
      ..awayTeam = 'Away'
      ..homeRoster = [home]
      ..awayRoster = [away];

    expect(controller.selectPlayerByCode('h34'), isTrue);
    expect(controller.selectedPlayers.single.player, same(home));
    expect(controller.selectedIsHome, isTrue);

    expect(controller.selectPlayerByCode('v88'), isTrue);
    expect(
      controller.selectedPlayers.map((row) => row.player).toList(),
      containsAll(<Player>[home, away]),
    );

    // Retype does not toggle off.
    expect(controller.selectPlayerByCode('h34'), isTrue);
    expect(controller.selectedPlayers.where((row) => row.isHome), hasLength(1));

    expect(controller.selectPlayerByCode('h99'), isFalse);
    expect(controller.statusMessage, 'No player wearing #99');
  });

  test('removeLastSelectedPlayer pops codes and clicks in order', () {
    final home = player('Home Ace', '34');
    final away = player('Away Ace', '28');
    final controller = CaptionV2Controller()
      ..homeRoster = [home]
      ..awayRoster = [away];

    controller.selectPlayerByCode('h34');
    controller.selectPlayer(away, isHome: false);
    expect(controller.removeLastSelectedPlayer(), isTrue);
    expect(controller.selectedPlayers.single.player, same(home));
    expect(controller.removeLastSelectedPlayer(), isTrue);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.removeLastSelectedPlayer(), isFalse);
  });

  test('goToIndex clears prior frame Creator before IPTC reload', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..photographerName = 'creator test'
      ..agencyName = 'Getty Images'
      ..currentIptcMeta = {'Creator': 'creator test'};

    controller.goToIndex(1);
    expect(controller.photographerName, isEmpty);
    expect(controller.agencyName, isEmpty);
    expect(controller.currentIptcMeta, isEmpty);
    expect(
      controller.currentGameInfoForCaption().photographerName,
      isEmpty,
    );
  });

  test('pin-only keeps embedded Personality until a real frame pick', () {
    final pinned = player('Pinned Player', '1');
    final other = player('Other Player', '2');
    final controller = CaptionV2Controller()
      ..showPersonalityField = true
      ..homeTeam = 'Toronto Blue Jays'
      ..homeRoster = [pinned, other];

    controller.setPersonality('Embedded From File');
    controller.togglePlayerPin(pinned, isHome: true);

    expect(controller.pinnedPlayer?.player.fullName, 'Pinned Player');
    expect(controller.personality, 'Embedded From File');

    controller.selectPlayer(other, isHome: true);
    expect(
      controller.personality,
      'Pinned Player;Other Player',
    );
  });

  test('goToIndex with pin leaves Personality empty until IPTC load', () {
    final pinned = player('Pinned Player', '1');
    final controller = CaptionV2Controller()
      ..showPersonalityField = true
      ..homeTeam = 'Toronto Blue Jays'
      ..homeRoster = [pinned]
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.togglePlayerPin(pinned, isHome: true);
    controller.setPersonality('Embedded From File');
    expect(controller.personality, 'Embedded From File');

    controller.goToIndex(1);

    expect(controller.selectedPlayers.single.player.fullName, 'Pinned Player');
    // Must not invent the pin name as Personality before frame IPTC arrives.
    expect(controller.personality, isEmpty);
  });

  test('photographerNameFromMetadata ignores EXIF Artist alone', () {
    expect(
      CaptionV2Controller.photographerNameFromMetadata({
        'Artist': 'creator test',
        'EXIF:Artist': 'creator test',
      }),
      isEmpty,
    );
    expect(
      CaptionV2Controller.photographerNameFromMetadata({
        'Artist': 'creator test',
        'By-line': 'Mark Blinch',
      }),
      'Mark Blinch',
    );
    expect(
      CaptionV2Controller.photographerNameFromMetadata({
        'Creator': 'Wire Creator',
      }),
      'Wire Creator',
    );
  });

  test('Artist-only frame byline uses Photographer placeholder, not Artist',
      () {
    final home = player('Home Ace', '34');
    final controller = CaptionV2Controller()
      ..homeRoster = [home]
      ..homeTeam = 'Home'
      ..awayTeam = 'Away'
      ..imagePaths = ['/empty.jpg']
      ..photographerName = ''
      ..agencyName = ''
      ..currentIptcMeta = {'Artist': 'creator test'};

    controller.selectPlayerByCode('h34');
    final caption = controller.buildCaptionSentence();
    expect(caption, isNot(contains('creator test')));
    expect(caption, contains('Photographer'));
  });

  test('caption box h34 / v88 expands to select roster players', () {
    final home = player('Home Ace', '34');
    final away = player('Away Ace', '88');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Home'
      ..awayTeam = 'Away'
      ..homeRoster = [home]
      ..awayRoster = [away];

    controller.setManualCaption('h34 ');
    expect(controller.selectedPlayers.single.player, same(home));
    expect(controller.selectedIsHome, isTrue);
    expect(controller.manualCaptionOverride, isNull);
    expect(controller.displayedCaption.toLowerCase(), contains('home ace'));

    controller.selectedPlayers.clear();
    controller.setManualCaption('v88 ');
    expect(controller.selectedPlayers.single.player, same(away));
    expect(controller.selectedIsHome, isFalse);
    expect(controller.manualCaptionOverride, isNull);

    controller.selectedPlayers.clear();
    controller.setManualCaption('Hello h34 there ');
    expect(controller.selectedPlayers.single.player, same(home));
    expect(controller.manualCaptionOverride, 'Hello Home Ace there ');
  });

  test('caption box unknown jersey leaves text and reports status', () {
    final controller = CaptionV2Controller()
      ..homeRoster = [player('Home Ace', '34')];

    controller.setManualCaption('h99 ');
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.manualCaptionOverride, 'h99 ');
    expect(controller.statusMessage, 'No player wearing #99');
  });

  test('caption values publish headline personality and keyword aliases', () {
    final controller = CaptionV2Controller()
      ..manualCaptionOverride = 'Caption'
      ..headline = 'Headline'
      ..showPersonalityField = true
      ..showKeywordsField = true
      ..personality = 'Manual Person;Player'
      ..keywords = 'manual, action';

    final values = controller.captionValues();

    expect(values['IPTC:Headline'], 'Headline');
    expect(values['XMP:Headline'], 'Headline');
    expect(values.containsKey('Personality'), isFalse);
    expect(values['XMP-getty:Personality'], 'Manual Person;Player');
    expect(values['IPTC:Keywords'], 'manual, action');
    expect(values['XMP-dc:Subject'], 'manual, action');
  });

  test('keyword mode off omits Keywords tags from caption values', () {
    final controller = CaptionV2Controller()
      ..showKeywordsField = false
      ..keywords = 'should, not, write';

    final values = controller.captionValues();
    expect(values.containsKey('IPTC:Keywords'), isFalse);
    expect(values.containsKey('Keywords'), isFalse);
    expect(values.containsKey('XMP:Subject'), isFalse);
    expect(values.containsKey('XMP-dc:Subject'), isFalse);
  });

  test('personality selection overwrites IPTC leftovers like PLAYERS IN FRAME',
      () {
    final controller = CaptionV2Controller()..showPersonalityField = true;
    // Simulate Photo Mechanic reminder text loaded from the file.
    controller.setPersonality('PLAYERS IN FRAME');
    expect(controller.personality, 'PLAYERS IN FRAME');

    final selected = player('Owen Beck', '62');
    controller.selectPlayer(selected, isHome: true);
    expect(controller.personality, 'Owen Beck');
    expect(controller.personality, isNot(contains('PLAYERS IN FRAME')));

    controller.selectPlayer(selected, isHome: true); // toggle off
    expect(controller.personality, isEmpty);

    final values = controller.captionValues();
    expect(values.containsKey('Personality'), isFalse);
    expect(values['XMP-getty:Personality'], '');
  });

  test('personality write toggle off omits Personality tags', () {
    final controller = CaptionV2Controller()
      ..showPersonalityField = false
      ..personality = 'PLAYERS IN FRAME';
    final values = controller.captionValues();
    expect(values.containsKey('Personality'), isFalse);
    expect(values.containsKey('XMP-getty:Personality'), isFalse);
  });

  test('keyword automation preserves manual values and dedupes case', () {
    final controller = CaptionV2Controller()
      ..showKeywordsField = true
      ..applyVerbKeywords = true
      ..applyPlayerNamesToKeywords = true;
    controller.setKeywords('Manual, HIT, manual');

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('Single');

    expect(controller.keywords, contains('Manual'));
    expect(
      controller.keywords
          .split(',')
          .where((value) => value.trim().toLowerCase() == 'hit'),
      hasLength(1),
    );
    expect(controller.keywords, contains('Bo Bichette'));
  });

  test('grand slam and celebration state add focused keywords', () {
    final controller = CaptionV2Controller()
      ..showKeywordsField = true
      ..applyVerbKeywords = true
      ..applyPlayerNamesToKeywords = false;

    controller.selectVerb('Grand Slam');
    expect(controller.keywords.toLowerCase(), contains('grand slam'));

    controller.selectVerb('Celebrates');
    expect(controller.keywords.toLowerCase(), contains('jubilation'));
    expect(controller.keywords.toLowerCase(), isNot(contains('grand slam')));
  });

  test('baseball names an opposing pitcher for a walk', () {
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectPlayer(player('Gerrit Cole', '45'), isHome: false);
    controller.selectVerb('Walks');

    final body = controller.buildCaptionBody();
    expect(body, contains('Bo Bichette'));
    expect(body, contains('takes a walk against Gerrit Cole'));
    expect(body, contains('of the New York Yankees'));
  });

  test('baseball applies plural hit and RBI wording to co-subjects only', () {
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';

    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectPlayer(player('Aaron Judge', '99'), isHome: false);
    controller.selectPlayer(
      player('Vladimir Guerrero Jr.', '27'),
      isHome: true,
    );
    controller.selectVerb('Double');
    controller.setRbi(2);

    final body = controller.buildCaptionBody();
    expect(body, contains('Bo Bichette'));
    expect(body, contains('Vladimir Guerrero Jr.'));
    expect(body, contains('hit a two-RBI double'));
    expect(body, contains('against Aaron Judge'));
  });

  test('hockey checks use plural agreement and named opponent', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Montreal Canadiens';

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectPlayer(player('Mitch Marner', '16'), isHome: true);
    controller.selectPlayer(player('Nick Suzuki', '14'), isHome: false);
    controller.selectVerb('Checks');

    final body = controller.buildCaptionBody();
    expect(body, contains('Matthews'));
    expect(body, contains('Marner'));
    expect(body, contains('check against Nick Suzuki'));
    expect(body, contains('of the Montreal Canadiens'));
  });

  test('hockey checks and fights agree for one and multiple players', () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Montreal Canadiens';

    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectPlayer(player('Nick Suzuki', '14'), isHome: false);

    controller.selectVerb('Checks');
    expect(
      controller.buildCaptionBody().toLowerCase(),
      contains('checks against nick suzuki'),
    );

    controller.selectVerb('Fights');
    expect(
      controller.buildCaptionBody().toLowerCase(),
      contains('fights against nick suzuki'),
    );

    controller.selectPlayer(player('Mitch Marner', '16'), isHome: true);
    controller.selectVerb('Fights');
    final fightBody = controller.buildCaptionBody().toLowerCase();
    expect(fightBody, contains('matthews'));
    expect(fightBody, contains('marner'));
    expect(fightBody, contains('fight against nick suzuki'));
  });

  test('a player added after the verb is named even without an opponent club',
      () {
    final gavin = player('Gavin McKenna', '92');
    final adam = player('Adam Pelech', '3');
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = ''
      ..homeRoster = [gavin]
      ..awayRoster = [adam]
      ..setSearchOpen(true);

    controller.selectPlayer(gavin, isHome: true);
    controller.selectVerb('Fights');
    controller.setSearchOpen(true);
    controller.commitFirebarResult(
      FirebarResult.player(player: adam, isHome: false),
    );
    controller.setSearchQuery('');

    final body = controller.buildCaptionBody().toLowerCase();
    expect(body, contains('gavin mckenna'));
    expect(body, contains('fights against adam pelech'));
    expect(controller.firebarCommitted.map((chip) => chip.player?.fullName),
        contains('Adam Pelech'));
  });

  test('basketball contest assigns the selected shooter role', () {
    final controller = CaptionV2Controller()
      ..sport = 'basketball'
      ..homeTeam = 'Toronto Raptors'
      ..awayTeam = 'New York Knicks';

    controller.selectPlayer(player('Scottie Barnes', '4'), isHome: true);
    controller.selectPlayer(player('Jalen Brunson', '11'), isHome: false);
    controller.selectVerb('Contests');

    expect(
      controller.buildCaptionBody(),
      contains('contests a shot by Jalen Brunson'),
    );
  });

  test('basketball steal uses selected opponent as source', () {
    final controller = CaptionV2Controller()
      ..sport = 'basketball'
      ..homeTeam = 'Toronto Raptors'
      ..awayTeam = 'New York Knicks';

    controller.selectPlayer(player('Scottie Barnes', '4'), isHome: true);
    controller.selectPlayer(player('Jalen Brunson', '11'), isHome: false);
    controller.selectVerb('Steals the Ball');

    expect(
      controller.buildCaptionBody(),
      contains('steals the ball from Jalen Brunson'),
    );
  });

  test('soccer battles retain V1 ball wording with opposing player', () {
    final controller = CaptionV2Controller()
      ..sport = 'soccer'
      ..homeTeam = 'Toronto FC'
      ..awayTeam = 'Inter Miami';

    controller.selectPlayer(player('Jonathan Osorio', '21'), isHome: true);
    controller.selectPlayer(player('Federico Bernardeschi', '10'),
        isHome: true);
    controller.selectPlayer(player('Lionel Messi', '10'), isHome: false);
    controller.selectVerb('Battles');

    expect(
      controller.buildCaptionBody(),
      contains('battle for the ball against Lionel Messi'),
    );
  });

  test('removing the first pick promotes the next ordered selection', () {
    final controller = CaptionV2Controller();
    final first = player('First Subject', '1');
    final opponent = player('Opponent', '2');
    final second = player('Second Subject', '3');
    controller.selectPlayer(first, isHome: true);
    controller.selectPlayer(opponent, isHome: false);
    controller.selectPlayer(second, isHome: true);

    controller.selectPlayer(first, isHome: true);

    expect(controller.selectedPlayer, same(opponent));
    expect(controller.selectedIsHome, isFalse);
    expect(controller.subjectPlayers.single.player, same(opponent));
    expect(controller.opposingPlayers.single.player, same(second));
  });

  test('selection edits clear stale manual caption and reset clears state', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Home'
      ..awayTeam = 'Away';
    controller.setManualCaption('Hand edited');
    controller.selectPlayer(player('Home Player', '1'), isHome: true);
    expect(controller.manualCaptionOverride, isNull);

    controller.selectVerb('Shoots');
    controller.setManualCaption('Another edit');
    controller.setRbi(2);
    expect(controller.manualCaptionOverride, isNull);

    controller.resetToStartup();
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
    expect(controller.personality, isEmpty);
    expect(controller.manualCaptionOverride, isNull);
  });

  test('setSelectedPlayers deduplicates while preserving role order', () {
    final controller = CaptionV2Controller();
    final home = RosterHit(player: player('Home Player', '1'), isHome: true);
    final away = RosterHit(player: player('Away Player', '2'), isHome: false);

    controller.setSelectedPlayers([away, home, away]);

    expect(controller.selectedPlayers, [away, home]);
    expect(controller.subjectPlayers, [away]);
    expect(controller.opposingPlayers, [home]);
  });

  test('reset restores embedded caption state without ending session', () {
    final controller = CaptionV2Controller()
      ..sessionReady = true
      ..currentIptcMeta = {
        'IPTC:Description': 'Embedded caption',
        'XMP-getty:Personality': 'Embedded person',
      };
    controller.selectPlayer(player('New Player', '1'), isHome: true);
    controller.selectVerb('Celebrates');
    controller.setManualCaption('Edited');

    controller.resetCurrentCaption();

    expect(controller.sessionReady, isTrue);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
    expect(controller.manualCaptionOverride, isNull);
    expect(controller.originalCaption, 'Embedded caption');
    expect(controller.personality, 'Embedded person');
  });

  test('publishes selected images in frame order', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg', '/three.jpg'];

    controller.setSelectedImagePaths(['/three.jpg', '/one.jpg']);

    expect(
      controller.orderedSelectedImagePaths,
      ['/one.jpg', '/three.jpg'],
    );
  });

  test('burst includes earlier frames; dock list starts at current', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..imagePaths = [
        '/before.jpg',
        '/anchor.jpg',
        '/burst.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 1
      ..captureByPath.addAll({
        '/before.jpg': start,
        '/anchor.jpg': start.add(const Duration(milliseconds: 200)),
        '/burst.jpg': start.add(const Duration(milliseconds: 400)),
        '/after.jpg': start.add(const Duration(seconds: 3)),
      });

    final chain = controller.forwardBurstChain;
    expect(chain, ['/before.jpg', '/anchor.jpg', '/burst.jpg']);
    expect(
      controller.forwardBurstChainForSaveDock,
      ['/anchor.jpg', '/before.jpg', '/burst.jpg'],
    );

    controller.advancePastHandledChain(chain);
    expect(controller.currentPath, '/after.jpg');
  });

  test('equal-timestamp burst is full group from any middle frame', () {
    final captured = DateTime(2026, 7, 22, 19, 16, 43);
    final paths = [
      '/73292.jpg',
      '/73293.jpg',
      '/73297.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ];
    final controller = CaptionV2Controller()
      ..imagePaths = List<String>.from(paths)
      ..captureByPath.addAll({for (final path in paths) path: captured});

    controller.currentIndex = 0;
    expect(controller.forwardBurstChain, paths);
    expect(controller.forwardBurstChainForSaveDock, paths);

    controller.currentIndex = 1;
    expect(controller.forwardBurstChain, paths);
    expect(
      controller.forwardBurstChainForSaveDock,
      [
        '/73293.jpg',
        '/73292.jpg',
        '/73297.jpg',
        '/73299.jpg',
        '/73300.jpg',
      ],
    );
  });

  test('save-to-burst defaults from middle include earlier frames', () {
    final captured = DateTime(2026, 7, 22, 19, 16, 43);
    final paths = [
      '/73292.jpg',
      '/73293.jpg',
      '/73297.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ];
    final controller = CaptionV2Controller()
      ..imagePaths = List<String>.from(paths)
      ..captureByPath.addAll({for (final path in paths) path: captured})
      ..currentIndex = 2; // middle frame

    final current = paths[2];
    final earliest = paths.first;
    final dock = controller.forwardBurstChainForSaveDock;
    expect(dock.first, current); // Original
    expect(dock, contains(earliest));

    final targets = controller.defaultBurstSaveTargets;
    expect(targets.first, current);
    expect(targets, contains(earliest));
    expect(targets, [
      '/73297.jpg',
      '/73292.jpg',
      '/73293.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ]);
  });

  test('partial burst save advances to first unselected frame', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..imagePaths = [
        '/a.jpg',
        '/b.jpg',
        '/c.jpg',
        '/d.jpg',
        '/e.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
        '/d.jpg': start.add(const Duration(milliseconds: 600)),
        '/e.jpg': start.add(const Duration(milliseconds: 800)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      });

    final chain = ['/a.jpg', '/b.jpg', '/c.jpg', '/d.jpg', '/e.jpg'];
    controller.advanceAfterBurstSelection(
      chain: chain,
      savedPaths: ['/a.jpg', '/c.jpg'],
    );
    expect(controller.currentPath, '/b.jpg');

    controller.currentIndex = 0;
    controller.advanceAfterBurstSelection(
      chain: chain,
      savedPaths: chain,
    );
    expect(controller.currentPath, '/after.jpg');
  });

  test('goToFrameAfter steps one folder frame, not to burst end', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..burstDetectionEnabled = true
      ..imagePaths = [
        '/before.jpg',
        '/b1.jpg',
        '/b2.jpg',
        '/b3.jpg',
        '/b4.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/before.jpg': start,
        '/b1.jpg': start.add(const Duration(milliseconds: 200)),
        '/b2.jpg': start.add(const Duration(milliseconds: 400)),
        '/b3.jpg': start.add(const Duration(milliseconds: 600)),
        '/b4.jpg': start.add(const Duration(milliseconds: 800)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      });

    controller.goToFrameAfter('/before.jpg');
    expect(controller.currentPath, '/b1.jpg');

    // Still inside the burst — advance one frame, do not snap back to first.
    controller.goToFrameAfter('/b1.jpg');
    expect(controller.currentPath, '/b2.jpg');
  });

  test('goToFrameAfter entering burst lands on first even if last is next', () {
    final start = DateTime(2026, 9, 7, 12);
    // Equal-second sorts used to put the last burst frame right after
    // [before]; Save & next must still open on the first of that burst.
    // Gap > 2s so [before] is not pulled into the burst under the V2 threshold.
    final burstStart = start.add(const Duration(seconds: 3));
    final controller = CaptionV2Controller()
      ..burstDetectionEnabled = true
      ..imagePaths = [
        '/before.jpg',
        '/b4.jpg',
        '/b1.jpg',
        '/b2.jpg',
        '/b3.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/before.jpg': start,
        '/b4.jpg': burstStart.add(const Duration(milliseconds: 800)),
        '/b1.jpg': burstStart.add(const Duration(milliseconds: 200)),
        '/b2.jpg': burstStart.add(const Duration(milliseconds: 400)),
        '/b3.jpg': burstStart.add(const Duration(milliseconds: 600)),
        '/after.jpg': burstStart.add(const Duration(seconds: 5)),
      });

    controller.goToFrameAfter('/before.jpg');
    expect(controller.currentPath, '/b1.jpg');
  });

  test('goToFrameAfter equal-second burst lands on basename-first', () {
    final start = DateTime(2026, 9, 7, 12);
    // Gap > 2s so [before] stays outside the equal-timestamp burst.
    final burstT = start.add(const Duration(seconds: 3));
    final controller = CaptionV2Controller()
      ..burstDetectionEnabled = true
      ..imagePaths = [
        '/before.jpg',
        '/IMG_004.jpg',
        '/IMG_001.jpg',
        '/IMG_002.jpg',
        '/IMG_003.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/before.jpg': start,
        '/IMG_004.jpg': burstT,
        '/IMG_001.jpg': burstT,
        '/IMG_002.jpg': burstT,
        '/IMG_003.jpg': burstT,
      });

    controller.goToFrameAfter('/before.jpg');
    expect(controller.currentPath, '/IMG_001.jpg');
  });

  test('burst save from first frame lands on next unfinished, not last', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..imagePaths = [
        '/a.jpg',
        '/b.jpg',
        '/c.jpg',
        '/d.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
        '/d.jpg': start.add(const Duration(milliseconds: 600)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      });

    // Only the original was written — must land on /b, never jump to /d.
    controller.advanceAfterBurstSelection(
      chain: ['/a.jpg', '/b.jpg', '/c.jpg', '/d.jpg'],
      savedPaths: ['/a.jpg'],
    );
    expect(controller.currentPath, '/b.jpg');
  });

  test('after leftover burst frame, Save & next skips done siblings', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..burstDetectionEnabled = true
      ..imagePaths = [
        '/a.jpg',
        '/b.jpg',
        '/c.jpg',
        '/d.jpg',
        '/e.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
        '/d.jpg': start.add(const Duration(milliseconds: 600)),
        '/e.jpg': start.add(const Duration(milliseconds: 800)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      });

    final chain = [
      '/a.jpg',
      '/b.jpg',
      '/c.jpg',
      '/d.jpg',
      '/e.jpg',
    ];

    // Saved all but middle /c — land on the missing frame.
    controller.captionedImages.addAll(['/a.jpg', '/b.jpg', '/d.jpg', '/e.jpg']);
    controller.advanceAfterBurstSelection(
      chain: chain,
      savedPaths: ['/a.jpg', '/b.jpg', '/d.jpg', '/e.jpg'],
    );
    expect(controller.currentPath, '/c.jpg');

    // Caption that leftover, then Save & next → past the burst, not /d.
    controller.captionedImages.add('/c.jpg');
    controller.goToFrameAfter('/c.jpg');
    expect(controller.currentPath, '/after.jpg');
  });

  test('multiple deselected burst frames are visited then exit', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..burstDetectionEnabled = true
      ..imagePaths = [
        '/a.jpg',
        '/b.jpg',
        '/c.jpg',
        '/d.jpg',
        '/e.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
        '/d.jpg': start.add(const Duration(milliseconds: 600)),
        '/e.jpg': start.add(const Duration(milliseconds: 800)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      });

    final chain = [
      '/a.jpg',
      '/b.jpg',
      '/c.jpg',
      '/d.jpg',
      '/e.jpg',
    ];

    // Deselected /b and /d — land on first leftover.
    controller.captionedImages.addAll(['/a.jpg', '/c.jpg', '/e.jpg']);
    controller.advanceAfterBurstSelection(
      chain: chain,
      savedPaths: ['/a.jpg', '/c.jpg', '/e.jpg'],
    );
    expect(controller.currentPath, '/b.jpg');

    // Save & next from /b → next leftover /d (skip already-saved /c).
    controller.captionedImages.add('/b.jpg');
    controller.goToFrameAfter('/b.jpg');
    expect(controller.currentPath, '/d.jpg');

    // Save & next from /d → outside the burst.
    controller.captionedImages.add('/d.jpg');
    controller.goToFrameAfter('/d.jpg');
    expect(controller.currentPath, '/after.jpg');
  });

  test('burst dock and post-save landing skip already-captioned frames', () {
    final start = DateTime(2026, 9, 7, 12);
    final controller = CaptionV2Controller()
      ..imagePaths = [
        '/a.jpg',
        '/b.jpg',
        '/c.jpg',
        '/d.jpg',
        '/after.jpg',
      ]
      ..currentIndex = 0
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
        '/d.jpg': start.add(const Duration(milliseconds: 600)),
        '/after.jpg': start.add(const Duration(seconds: 5)),
      })
      ..captionedImages.addAll(['/b.jpg']);

    expect(
      controller.forwardBurstChainForSaveDock,
      ['/a.jpg', '/c.jpg', '/d.jpg'],
    );
    expect(controller.forwardBurstChainForSaveDock, isNot(contains('/b.jpg')));
    expect(
      controller.defaultBurstSaveTargets,
      ['/a.jpg', '/c.jpg', '/d.jpg'],
    );

    // Dock chain only (uncaptioned). Saved /a — land on /c, skip captioned /b.
    controller.advanceAfterBurstSelection(
      chain: controller.forwardBurstChainForSaveDock,
      savedPaths: ['/a.jpg'],
    );
    expect(controller.currentPath, '/c.jpg');

    // Remaining frames are saved or captioned → advance past the burst.
    controller.currentIndex = 0;
    controller.captionedImages.addAll(['/b.jpg', '/c.jpg', '/d.jpg']);
    controller.advanceAfterBurstSelection(
      chain: ['/a.jpg', '/c.jpg', '/d.jpg'],
      savedPaths: ['/a.jpg'],
    );
    expect(controller.currentPath, '/after.jpg');
  });

  test('burst fixed-values save restores verb when reopening last frame',
      () async {
    final start = DateTime(2026, 9, 7, 12);
    final paths = ['/a.jpg', '/b.jpg', '/c.jpg'];
    final writer = _FakeCaptionWriter(paths.toSet());
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller(writer: writer)
      ..sport = 'baseball'
      ..imagePaths = List<String>.from(paths)
      ..currentIndex = 0
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo]
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
      })
      ..photographerName = 'Test Photographer';

    // Stale player-only visit on the last frame (no verb).
    controller.goToIndex(2);
    controller.selectPlayer(bo, isHome: true);
    expect(controller.selectedVerb, isNull);
    controller.goToIndex(0);

    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');
    expect(controller.selectedVerb, 'Single');
    expect(controller.commitBurstVerbGhost(), isFalse);

    const caption =
        'Bo Bichette #11 of the Toronto Blue Jays hits a single against the New York Yankees';
    final values = <String, String>{
      'IPTC:Caption-Abstract': caption,
      'Caption-Abstract': caption,
      'IPTC:Description': caption,
      'Description': caption,
      'XMP:Description': caption,
    };

    final result = await controller.savePathsWithFixedValues(paths, values);
    expect(result.succeededPaths, paths);
    expect(writer.calls, 1);

    // Reopen the last burst frame — must restore the stamped verb, not the
    // earlier player-only click memory.
    controller.goToIndex(2);
    expect(controller.selectedVerb, 'Single');
    expect(controller.selectedPlayers, isNotEmpty);
    expect(controller.buildCaptionBody().toLowerCase(), contains('single'));
  });

  test('burst fixed-values leaveUntouched skips write and click stamp',
      () async {
    final start = DateTime(2026, 9, 7, 12);
    final paths = ['/a.jpg', '/b.jpg', '/c.jpg'];
    final writer = _FakeCaptionWriter(paths.toSet());
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller(writer: writer)
      ..sport = 'baseball'
      ..imagePaths = List<String>.from(paths)
      ..currentIndex = 0
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo]
      ..captureByPath.addAll({
        '/a.jpg': start,
        '/b.jpg': start.add(const Duration(milliseconds: 200)),
        '/c.jpg': start.add(const Duration(milliseconds: 400)),
      })
      ..photographerName = 'Test Photographer';

    // Deselected middle frame already has a different verb in click memory.
    controller.goToIndex(1);
    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Double');
    expect(controller.selectedVerb, 'Double');
    controller.goToIndex(0);

    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');

    const caption =
        'Bo Bichette #11 of the Toronto Blue Jays hits a single against the New York Yankees';
    final values = <String, String>{
      'IPTC:Caption-Abstract': caption,
      'Caption-Abstract': caption,
      'IPTC:Description': caption,
      'Description': caption,
      'XMP:Description': caption,
    };

    final result = await controller.savePathsWithFixedValues(
      ['/a.jpg', '/b.jpg', '/c.jpg'],
      values,
      leaveUntouched: ['/b.jpg'],
    );
    expect(result.succeededPaths, ['/a.jpg', '/c.jpg']);
    expect(result.succeededPaths, isNot(contains('/b.jpg')));
    expect(writer.lastPaths, ['/a.jpg', '/c.jpg']);

    // Deselected frame keeps its prior verb; selected frames get Single.
    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Double');
    controller.goToIndex(2);
    expect(controller.selectedVerb, 'Single');
  });

  test('commitBurstVerbGhost promotes burst memory into selectedVerb', () {
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..imagePaths = ['/a.jpg', '/b.jpg']
      ..burstDetectionEnabled = true
      ..captureByPath.addAll({
        '/a.jpg': DateTime(2026, 9, 7, 12),
        '/b.jpg': DateTime(2026, 9, 7, 12, 0, 1),
      });
    controller.selectVerb('Single');
    expect(controller.burstMemoryVerb, 'Single');
    controller.clearSelectedVerbOnly();
    controller.verbGhostPreview = 'Single';
    expect(controller.selectedVerb, isNull);

    expect(controller.commitBurstVerbGhost(), isTrue);
    expect(controller.selectedVerb, 'Single');
  });

  test('pinned verb survives frame navigation while unpinned verb clears', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.selectVerb('Single');
    controller.goToIndex(1);
    expect(controller.selectedVerb, isNull);

    controller.goToIndex(0);
    controller.toggleVerbPin('Double');
    expect(controller.pinnedVerb, 'Double');
    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Double');

    controller.unpinVerb();
    controller.goToIndex(0);
    expect(controller.selectedVerb, isNull);
  });

  test('time of game is written only once a period is picked', () {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..homeRoster = [bo]
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';
    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');

    expect(controller.timingPicked, isFalse);
    expect(controller.pickedInning, 0);
    expect(controller.timingCaptionClause, isEmpty);
    expect(controller.buildCaptionBody(), isNot(contains('inning')));

    controller.pickInning(3);
    expect(controller.pickedInning, 3);
    expect(controller.timingCaptionClause, 'during the third inning');

    // Tapping the lit period again clears it.
    controller.pickInning(3);
    expect(controller.pickedInning, 0);
    expect(controller.timingCaptionClause, isEmpty);

    // Pre-game writes on its own, without a period picked.
    controller.setPre(true);
    expect(controller.timingCaptionClause, 'before the game');
  });

  test('last-used verb does not follow to the next photo without bursts', () {
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.selectVerb('Single');
    expect(controller.burstMemoryVerb, 'Single');
    controller.verbGhostPreview = 'Single';
    controller.goToIndex(1);

    expect(controller.selectedVerb, isNull);
    expect(controller.burstMemoryVerb, isNull);
    expect(controller.verbGhostPreview, isNull);
    expect(controller.commitBurstVerbGhost(), isFalse);
  });

  test('pinned verb wins over last-used burst memory ghost on next frame', () {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..sport = 'baseball'
      ..imagePaths = ['/a.jpg', '/b.jpg']
      ..burstDetectionEnabled = true
      ..homeRoster = [bo]
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..captureByPath.addAll({
        '/a.jpg': DateTime(2026, 9, 7, 12),
        '/b.jpg': DateTime(2026, 9, 7, 12, 0, 1),
      });

    controller.toggleVerbPin('Double');
    controller.selectPlayer(bo, isHome: true);
    // Use a different verb for this frame — becomes last-used / burst memory.
    controller.selectVerb('Single');
    expect(controller.burstMemoryVerb, 'Single');

    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Double');
    expect(controller.pinnedVerb, 'Double');
    expect(controller.verbGhostPreview, isNull);

    controller.selectPlayer(bo, isHome: true);
    final body = controller.buildCaptionBody();
    expect(body.toLowerCase(), contains('double'));
    expect(body.toLowerCase(), isNot(contains('single')));
  });

  test('Firebar hides verbs on photo land until Firebar is opened', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [player('Bo Bichette', '11')];

    controller.toggleVerbPin('Double');
    controller.setSearchOpen(true);
    expect(
      controller.firebarCommitted.any((c) => c.kind == FirebarResultKind.verb),
      isTrue,
    );

    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Double');
    expect(
      controller.firebarCommitted.any((c) => c.kind == FirebarResultKind.verb),
      isFalse,
    );

    controller.setSearchOpen(false);
    controller.setSearchOpen(true);
    expect(
      controller.firebarCommitted.any((c) => c.verbKey == 'Double'),
      isTrue,
    );
  });

  test('pinned player survives frame navigation while unpinned player clears',
      () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [bo, vlad];

    controller.selectPlayer(bo, isHome: true);
    controller.goToIndex(1);
    expect(controller.selectedPlayers, isEmpty);

    controller.goToIndex(0);
    expect(controller.selectedPlayer?.fullName, 'Bo Bichette');

    controller.togglePlayerPin(vlad, isHome: true);
    expect(controller.isPlayerPinned(vlad, isHome: true), isTrue);
    expect(controller.isPlayerSelected(vlad, isHome: true), isTrue);
    expect(controller.selectedPlayer?.fullName, 'Bo Bichette');
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette', 'Vladimir Guerrero Jr.'],
    );

    controller.goToIndex(1);
    expect(controller.isPlayerPinned(vlad, isHome: true), isTrue);
    expect(controller.selectedPlayers, hasLength(1));
    expect(controller.selectedPlayer?.fullName, 'Vladimir Guerrero Jr.');
    expect(controller.captionSelectionStarted, isTrue);

    controller.unpinPlayer();
    controller.goToIndex(0);
    expect(controller.selectedPlayer?.fullName, 'Bo Bichette');
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette', 'Vladimir Guerrero Jr.'],
    );
  });

  test('pinned player stays pinned after selecting another player', () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [bo, vlad];

    controller.togglePlayerPin(bo, isHome: true);
    expect(controller.isPlayerPinned(bo, isHome: true), isTrue);
    expect(controller.isPlayerSelected(bo, isHome: true), isTrue);

    controller.selectPlayer(vlad, isHome: true);
    expect(controller.isPlayerPinned(bo, isHome: true), isTrue);
    expect(controller.selectedPlayers, hasLength(2));

    controller.goToIndex(1);
    expect(controller.isPlayerPinned(bo, isHome: true), isTrue);
    expect(controller.selectedPlayers, hasLength(1));
    expect(controller.selectedPlayer?.fullName, 'Bo Bichette');
  });

  test('pinned catalog verb stays pinned after selecting another verb', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.toggleVerbPin('Single');
    expect(controller.pinnedVerb, 'Single');
    expect(controller.selectedVerb, 'Single');

    controller.selectVerb('Double');
    expect(controller.pinnedVerb, 'Single');
    expect(controller.selectedVerb, 'Double');

    controller.goToIndex(1);
    expect(controller.pinnedVerb, 'Single');
    expect(controller.selectedVerb, 'Single');
  });

  test('pinned verb waits for a player before writing caption', () {
    final bo = player('Bo Bichette', '11');
    const embedded = 'Embedded caption';
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [bo]
      ..currentIptcMeta = {'IPTC:Description': embedded};
    controller.captionClassByPath['/one.jpg'] = CaptionFileClass.external;
    controller.captionClassByPath['/two.jpg'] = CaptionFileClass.external;
    controller.fileCaptionByPath['/one.jpg'] = embedded;
    controller.fileCaptionByPath['/two.jpg'] = embedded;

    controller.toggleVerbPin('Single');
    expect(controller.pinDefersCaptionUntilPlayer, isTrue);
    expect(controller.displayedCaption, embedded);
    expect(controller.captionSelectionStarted, isFalse);

    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Single');
    expect(controller.pinDefersCaptionUntilPlayer, isTrue);
    // Frame IPTC is cleared on navigate; file-caption cache still shows it.
    expect(controller.displayedCaption, embedded);

    controller.selectPlayer(bo, isHome: true);
    expect(controller.pinDefersCaptionUntilPlayer, isFalse);
    expect(controller.displayedCaption.toLowerCase(), contains('bichette'));
    expect(controller.displayedCaption.toLowerCase(), contains('single'));
  });

  test('pin-only pair still shows original IPTC caption', () {
    final bo = player('Bo Bichette', '11');
    const original = 'Auston Matthews #34 of the Toronto Maple Leafs skates '
        'during the first period at Scotiabank Arena.';
    final controller = CaptionV2Controller()
      ..imagePaths = ['/game/one.jpg', '/game/two.jpg']
      ..homeRoster = [bo]
      ..currentIndex = 0;
    controller.captionClassByPath['/game/one.jpg'] = CaptionFileClass.external;
    controller.fileCaptionByPath['/game/one.jpg'] = original;
    controller.currentIptcMeta = {'IPTC:Caption-Abstract': original};

    controller.toggleVerbPin('Skates');
    controller.togglePlayerPin(bo, isHome: true);

    expect(controller.pinnedVerb, 'Skates');
    expect(controller.pinnedPlayer?.player.fullName, 'Bo Bichette');
    expect(controller.showsFileCaption, isTrue);
    expect(controller.displayedCaption, original);

    // A real pick beyond the pins composes over the file caption.
    controller.selectVerb('Scores');
    expect(controller.showsFileCaption, isFalse);
    expect(controller.displayedCaption.toLowerCase(), contains('bichette'));
    expect(controller.displayedCaption.toLowerCase(), contains('score'));
  });

  test('Firebar verb override keeps catalog pin for the next frame', () {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [bo];

    controller.toggleVerbPin('Single');
    controller.selectPlayer(bo, isHome: true);
    expect(controller.pinnedVerb, 'Single');
    expect(controller.selectedVerb, 'Single');

    controller.setSearchOpen(true);
    controller.setSearchQuery('double');
    expect(controller.firebarCanQuickSaveVerb, isTrue);
    // Typing offers Double in the pop-up; it applies when committed.
    expect(controller.firebarMenuResults.first.verbKey, 'Double');
    expect(controller.pinnedVerb, 'Single');

    controller.commitFirebarResult(const FirebarResult.verb('Double'));
    expect(controller.selectedVerb, 'Double');
    expect(controller.pinnedVerb, 'Single');
    expect(controller.displayedCaption.toLowerCase(), contains('double'));

    controller.goToIndex(1);
    expect(controller.pinnedVerb, 'Single');
    expect(controller.selectedVerb, 'Single');
  });

  test('custom verb does not unpin a catalog pin', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg'];

    controller.toggleVerbPin('Celebrates');
    expect(controller.pinnedVerb, 'Celebrates');

    controller.setCustomVerbPhrase('arrives');
    expect(controller.pinnedVerb, 'Celebrates');
    expect(controller.selectedVerb, isNull);
    expect(controller.customVerbPhrase, 'arrives');

    controller.goToIndex(1);
    expect(controller.pinnedVerb, 'Celebrates');
    expect(controller.selectedVerb, 'Celebrates');
    expect(controller.customVerbPhrase, isEmpty);
  });

  test('pinned custom verb survives selecting a catalog verb', () {
    final controller = CaptionV2Controller();

    controller.setCustomVerbPhrase('arrives');
    controller.toggleCustomVerbPin();
    expect(controller.customVerbPinned, isTrue);
    expect(controller.customVerbPhrase, 'arrives');

    controller.selectVerb('Celebrates');
    expect(controller.customVerbPinned, isTrue);
    expect(controller.lastCustomVerbPhrase, 'arrives');
    expect(controller.customVerbPhrase, isEmpty);
    expect(controller.selectedVerb, 'Celebrates');

    controller.imagePaths = ['/one.jpg', '/two.jpg'];
    controller.goToIndex(1);
    expect(controller.customVerbPinned, isTrue);
    expect(controller.customVerbPhrase, 'arrives');
    expect(controller.selectedVerb, isNull);
  });

  test('copy uses the same caption text shown in the strip', () {
    final controller = CaptionV2Controller()
      ..currentIptcMeta = {'IPTC:Description': 'Embedded caption'};

    expect(controller.displayedCaption, 'Embedded caption');

    controller.setManualCaption('Pasted caption');
    expect(controller.displayedCaption, 'Pasted caption');
  });

  test('paste restores matching clicks and skips players not on the roster',
      () async {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo];
    final payload = CaptionTransferPayload(
      caption: 'ignored when clicks match',
      clicks: CaptionClickSnapshot(
        players: [
          CaptionClickPlayer(
            fullName: 'Bo Bichette',
            jerseyNumber: '11',
            isHome: true,
          ),
          CaptionClickPlayer(
            fullName: 'Gone Guy',
            jerseyNumber: '99',
            isHome: true,
          ),
        ],
        verb: 'Single',
        inning: 6,
      ),
    );

    await controller.applyTransferredCaption(payload);

    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette'],
    );
    expect(controller.selectedVerb, 'Single');
    expect(controller.inning, 6);
    expect(controller.manualCaptionOverride, isNull);
  });

  test('button clicks stay with each picture and come back on paste', () async {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg', '/three.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo];

    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');
    controller.setInning(6);

    controller.goToIndex(1);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);

    final copied = controller.clicksForTransfer('/one.jpg');
    expect(copied?.verb, 'Single');
    expect(copied?.inning, 6);
    expect(copied?.players.single.fullName, 'Bo Bichette');

    controller.rememberClicks(['/two.jpg', '/three.jpg'], copied);
    expect(controller.selectedVerb, 'Single');
    expect(controller.inning, 6);
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette'],
    );

    controller.goToIndex(2);
    expect(controller.selectedVerb, 'Single');
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette'],
    );

    controller.goToIndex(0);
    expect(controller.clicksForTransfer('/one.jpg')?.verb, 'Single');
    expect(controller.clicksForTransfer('/two.jpg')?.inning, 6);

    controller.goToIndex(1);
    expect(controller.selectedVerb, 'Single');
    expect(controller.inning, 6);
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette'],
    );
  });

  test('opening a picture restores its players, verb, and main focus', () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo, vlad];

    controller.selectPlayer(bo, isHome: true);
    controller.selectPlayer(vlad, isHome: true);
    controller.selectVerb('Single');

    controller.goToIndex(1);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);

    controller.selectPlayer(vlad, isHome: true);
    controller.selectVerb('Double');

    controller.goToIndex(0);
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette', 'Vladimir Guerrero Jr.'],
    );
    expect(controller.selectedPlayer, same(bo));
    expect(controller.selectedVerb, 'Single');

    controller.goToIndex(1);
    expect(controller.selectedPlayer, same(vlad));
    expect(controller.selectedPlayers, hasLength(1));
    expect(controller.selectedVerb, 'Double');
  });

  test('opening a picture keeps the main focus ahead of other names', () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo, vlad]
      ..imagePaths = ['/one.jpg'];

    final applied = controller.applyCaptionClicks(
      const CaptionClickSnapshot(
        players: [
          CaptionClickPlayer(
            fullName: 'Gone Guy',
            jerseyNumber: '99',
            isHome: true,
          ),
          CaptionClickPlayer(
            fullName: 'Vladimir Guerrero Jr.',
            jerseyNumber: '27',
            isHome: true,
          ),
          CaptionClickPlayer(
            fullName: 'Bo Bichette',
            jerseyNumber: '11',
            isHome: true,
            primary: true,
          ),
        ],
        verb: 'Not A Real Verb',
      ),
    );

    expect(applied, isTrue);
    expect(controller.selectedPlayer, same(bo));
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette', 'Vladimir Guerrero Jr.'],
    );
    expect(controller.selectedVerb, isNull);
  });

  test('a caption without stored clicks does not invent button presses', () {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeRoster = [bo]
      ..currentIptcMeta = {'IPTC:Description': 'Older caption'};
    // The app keeps each photo's file caption per path; a frame change drops
    // the open photo's metadata and comes back to this.
    controller.fileCaptionByPath['/one.jpg'] = 'Older caption';
    controller.captionClassByPath['/one.jpg'] = CaptionFileClass.external;

    controller.goToIndex(1);
    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');
    controller.goToIndex(0);

    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
    expect(controller.displayedCaption, 'Older caption');
  });

  test('paste keeps the caption text when no click matches', () async {
    final controller = CaptionV2Controller()..homeRoster = const [];
    const payload = CaptionTransferPayload(
      caption: 'Exact caption',
      clicks: CaptionClickSnapshot(
        players: [
          CaptionClickPlayer(
            fullName: 'Nobody',
            jerseyNumber: '1',
            isHome: true,
          ),
        ],
        verb: 'Not A Real Verb',
      ),
    );

    await controller.applyTransferredCaption(payload);

    expect(controller.buildCaptionSentence(), 'Exact caption');
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
  });

  test('applies clipboard and previous captions exactly', () async {
    final controller = CaptionV2Controller();
    const payload = CaptionTransferPayload(
      caption: '  Exact edited caption  ',
      personality: 'Player One;Player Two',
      headline: 'Game story',
      keywords: 'baseball, sports',
    );

    await controller.applyTransferredCaption(payload);
    expect(controller.buildCaptionSentence(), '  Exact edited caption  ');
    expect(controller.personality, 'Player One;Player Two');
    expect(controller.headline, 'Game story');
    expect(controller.keywords, 'baseball, sports');

    controller.previousCaption = payload;
    controller.setManualCaption(null);
    expect(await controller.applyPreviousCaption(), isTrue);
    expect(controller.buildCaptionSentence(), '  Exact edited caption  ');
  });

  test('Paste last keeps player and verb after empty-frame Save & Next',
      () async {
    final bo = player('Bo Bichette', '11');
    final writer = _FakeCaptionWriter({'/one.jpg', '/two.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo]
      ..photographerName = 'Mark Blinch';

    controller.selectPlayer(bo, isHome: true);
    controller.selectVerb('Single');
    final saved = await controller.savePaths(['/one.jpg']);
    expect(saved.anySucceeded, isTrue);
    expect(controller.previousCaption?.clicks?.verb, 'Single');
    expect(
      controller.previousCaption?.clicks?.players.single.fullName,
      'Bo Bichette',
    );

    // Save & Next onto an untouched frame used to overwrite Paste last with
    // a no-op "success" and drop the stored button clicks.
    controller.goToIndex(1);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
    final skipped = await controller.savePaths(['/two.jpg']);
    expect(skipped.anySucceeded, isTrue);
    expect(writer.calls, 1);
    expect(controller.previousCaption?.clicks?.verb, 'Single');

    expect(await controller.applyPreviousCaption(), isTrue);
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      ['Bo Bichette'],
    );
    expect(controller.selectedVerb, 'Single');
  });

  test('paste keeps the destination photo photographer from IPTC', () async {
    final controller = CaptionV2Controller()..photographerName = 'Jane Doe';
    const payload = CaptionTransferPayload(
      caption: 'Alex Smith scores. (Photo by John Smith/Getty Images)',
      photographerName: 'John Smith',
    );

    await controller.applyTransferredCaption(payload);

    expect(
      controller.buildCaptionSentence(),
      'Alex Smith scores. (Photo by Jane Doe/Getty Images)',
    );
  });

  test('paste with clicks credits the destination photographer', () async {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo]
      ..photographerName = 'Jane Doe'
      ..agencyName = 'Getty Images';
    final payload = CaptionTransferPayload(
      caption: 'Bo Bichette singles. (Photo by John Smith/Getty Images)',
      photographerName: 'John Smith',
      clicks: CaptionClickSnapshot(
        players: [
          CaptionClickPlayer(
            fullName: 'Bo Bichette',
            jerseyNumber: '11',
            isHome: true,
          ),
        ],
        verb: 'Single',
      ),
    );

    await controller.applyTransferredCaption(payload);

    expect(controller.selectedVerb, 'Single');
    expect(controller.photographerName, 'Jane Doe');
    final caption = controller.buildCaptionSentence();
    expect(caption, contains('Jane Doe'));
    expect(caption, isNot(contains('John Smith')));
  });

  _oldFirebarTest('Firebar offers an unmatched phrase as a custom verb', () {
    final controller = CaptionV2Controller()..setSearchOpen(true);

    controller.setSearchQuery('double');
    expect(controller.firebarCustomVerbOffer, isNull);

    controller.setSearchQuery('dances through the rain');
    expect(controller.firebarCustomVerbOffer, 'dances through the rain');
    expect(
        controller.firebarSelectedResult?.verbKey, 'dances through the rain');

    controller.commitSelectedFirebarResult();
    expect(controller.customVerbPhrase, 'dances through the rain');
    expect(controller.searchQuery, isEmpty);
  });

  test('clicking a Firebar name exits and reopening keeps later picks', () {
    final bo = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..homeRoster = [bo]
      ..setSearchOpen(true);

    controller.commitFirebarResultAndClose(
      FirebarResult.player(player: bo, isHome: true),
    );

    expect(controller.searchOpen, isFalse);
    expect(controller.isPlayerSelected(bo, isHome: true), isTrue);

    controller.selectVerb('Single');
    controller.setSearchOpen(true);

    expect(controller.searchOpen, isTrue);
    expect(controller.selectedVerb, 'Single');
    expect(
      controller.firebarCommitted.map((chip) => chip.kind),
      containsAll([FirebarResultKind.player, FirebarResultKind.verb]),
    );
  });

  test('Firebar marks the caption text it inserted', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..setSearchOpen(true);
    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Single');

    final highlights = controller.firebarInsertedHighlights;
    expect(highlights, isNotEmpty);
    expect(controller.displayedCaption, contains(highlights.first));
    expect(highlights.first.toLowerCase(), contains('matthews'));
  });

  test('Firebar chips and caption fills stay off until Firebar opens', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';
    controller.selectPlayer(player('Auston Matthews', '34'), isHome: true);
    controller.selectVerb('Single');

    expect(controller.searchOpen, isFalse);
    expect(controller.firebarCommitted, isEmpty);
    expect(controller.firebarInsertedHighlights, isEmpty);
    expect(controller.firebarInsertedVerbHighlights, isEmpty);
    expect(
      controller.captionProvenanceSpans.where((s) => s.background != null),
      isEmpty,
    );

    controller.setSearchOpen(true);
    expect(controller.firebarCommitted, isNotEmpty);
    expect(
      controller.captionProvenanceSpans.where((s) => s.background != null),
      isNotEmpty,
    );
  });

  test('save with a player and no verb is refused', () async {
    final writer = _FakeCaptionWriter({'/one.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees';
    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);

    final result = await controller.savePaths(['/one.jpg']);

    expect(result.anySucceeded, isFalse);
    expect(writer.calls, 0);
    expect(controller.captionedImages, isEmpty);
    expect(controller.savedImages, isEmpty);
    expect(
      controller.statusMessage,
      CaptionV2Controller.incompleteCaptionWarning,
    );
    expect(controller.hasIncompleteCaptionSelection, isTrue);
  });

  test('allowIncomplete saves player-only caption', () async {
    final writer = _FakeCaptionWriter({'/one.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..photographerName = 'Mark Blinch';
    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);

    final result =
        await controller.savePaths(['/one.jpg'], allowIncomplete: true);

    expect(result.anySucceeded, isTrue);
    expect(writer.calls, 1);
    expect(controller.captionedImages, {'/one.jpg'});
    expect(controller.savedImages, {'/one.jpg'});
    expect(controller.statusMessage, 'Saved');
    final caption = writer.lastValues?['IPTC:Caption-Abstract'] ?? '';
    expect(caption.toLowerCase(), contains('bichette'));
  });

  test('save with caption but no Creator is refused', () async {
    final writer = _FakeCaptionWriter({'/one.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..photographerName = ''
      ..currentIptcMeta = {'Artist': 'creator test'};
    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('scores');

    final result = await controller.savePaths(['/one.jpg']);

    expect(result.anySucceeded, isFalse);
    expect(writer.calls, 0);
    expect(
      controller.statusMessage,
      CaptionV2Controller.missingPhotographerWarning,
    );
    expect(controller.hasMissingPhotographerForCaption, isTrue);
  });

  test('allowIncomplete saves when Creator is missing', () async {
    final writer = _FakeCaptionWriter({'/one.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..photographerName = '';
    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('scores');

    final result =
        await controller.savePaths(['/one.jpg'], allowIncomplete: true);

    expect(result.anySucceeded, isTrue);
    expect(writer.calls, 1);
    expect(controller.statusMessage, 'Saved');
  });

  test('bulk manual save marks only successful paths captioned', () async {
    final writer = _FakeCaptionWriter({'/one.jpg', '/three.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg', '/two.jpg', '/three.jpg']
      ..manualCaptionOverride = 'Manual caption';

    final result = await controller.savePaths(controller.imagePaths);

    expect(result.succeededPaths, ['/one.jpg', '/three.jpg']);
    expect(result.failedPaths, ['/two.jpg']);
    expect(controller.savedImages, {'/one.jpg', '/three.jpg'});
    expect(controller.captionedImages, {'/one.jpg', '/three.jpg'});
    expect(controller.statusMessage, 'Saved 2 of 3; 1 failed');
  });

  test('Mark As Needs Caption toggles captioned status without wiping text',
      () async {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..captionedImages.addAll(['/one.jpg'])
      ..personality = 'Bo Bichette'
      ..manualCaptionOverride = 'Keep this caption';

    await controller.setPathsNeedsCaption(['/one.jpg'], needsCaption: true);
    expect(controller.captionedImages, isEmpty);
    expect(controller.personality, 'Bo Bichette');
    expect(controller.manualCaptionOverride, 'Keep this caption');

    await controller.setPathsNeedsCaption(
      ['/one.jpg', '/two.jpg'],
      needsCaption: false,
    );
    expect(controller.captionedImages, {'/one.jpg', '/two.jpg'});
    expect(controller.savedImages, containsAll(['/one.jpg', '/two.jpg']));
  });

  test('Mark As Needs FTP toggles sent status', () {
    final controller = CaptionV2Controller()
      ..imagePaths = ['/one.jpg']
      ..sentImages.add('/one.jpg')
      ..savedImages.add('/one.jpg');

    controller.setPathsNeedsFtp(['/one.jpg'], needsFtp: true);
    expect(controller.sentImages, isEmpty);

    controller.setPathsNeedsFtp(['/one.jpg'], needsFtp: false);
    expect(controller.sentImages, {'/one.jpg'});
    expect(controller.savedImages, contains('/one.jpg'));
  });

  test('clearFrameCaption clears personality with caption selection', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..personality = 'Bo Bichette'
      ..manualCaptionOverride = 'A caption';
    controller.selectPlayer(player('Bo Bichette', '11'), isHome: true);
    controller.selectVerb('scores');

    controller.clearFrameCaption();

    expect(controller.personality, isEmpty);
    expect(controller.manualCaptionOverride, isNull);
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.selectedVerb, isNull);
  });

  test('untouched embedded caption saves template-only, not captioned',
      () async {
    final writer = _FakeCaptionWriter({});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..currentIptcMeta = {'IPTC:Description': 'Existing caption'};

    final result = await controller.savePaths(controller.imagePaths);

    expect(result.allSucceeded, isTrue);
    expect(writer.calls, 0);
    // Nothing was written, so the photos are not marked saved either.
    expect(controller.savedImages, isEmpty);
    expect(controller.captionedImages, isEmpty);
  });

  test('untouched empty caption allows save navigation without writing',
      () async {
    final writer = _FakeCaptionWriter({});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..currentIptcMeta = {};

    final result = await controller.savePaths(['/one.jpg']);

    expect(result.anySucceeded, isTrue);
    expect(writer.calls, 0);
    expect(controller.captionedImages, isEmpty);
    expect(controller.statusMessage, isNot('Select a player first'));
  });

  test('metadata-only save preserves the embedded caption', () async {
    final writer = _FakeCaptionWriter({'/one.jpg'});
    final controller = CaptionV2Controller(writer: writer)
      ..imagePaths = ['/one.jpg']
      ..currentIptcMeta = {'IPTC:Description': 'Embedded caption'};
    controller.setHeadline('Edited headline');

    final result = await controller.savePaths(['/one.jpg']);

    expect(result.allSucceeded, isTrue);
    expect(
      writer.lastValues?['IPTC:Caption-Abstract'],
      'Embedded caption',
    );
    expect(writer.lastValues?['IPTC:Headline'], 'Edited headline');
    expect(controller.captionedImages, isEmpty);
  });

  test('total bulk failure updates no saved or captioned paths', () async {
    final controller = CaptionV2Controller(
      writer: _FakeCaptionWriter({}),
    )
      ..imagePaths = ['/one.jpg', '/two.jpg']
      ..manualCaptionOverride = 'Manual caption';

    final result = await controller.savePaths(controller.imagePaths);

    expect(result.anySucceeded, isFalse);
    expect(controller.savedImages, isEmpty);
    expect(controller.captionedImages, isEmpty);
    expect(controller.statusMessage, 'Save failed for all 2 frames');
  });

  _oldFirebarTest('Firebar matching follows name, jersey, and verb rules', () {
    final sanchez = player('Jesús Sánchez', '4');
    final forty = player('Kazuma Okamoto', '40');
    final straw = player('Myles Straw', '3');
    final controller = CaptionV2Controller()
      ..homeRoster = [sanchez, forty]
      ..awayRoster = [straw]
      ..setSearchOpen(true);

    controller.setSearchQuery('sanchez');
    expect(controller.firebarHomeResults.single.player, same(sanchez));
    expect(controller.firebarAwayResults, isEmpty);

    controller.setSearchQuery('4');
    expect(
      controller.firebarHomeResults.map((result) => result.player),
      [sanchez],
    );
    expect(controller.firebarVerbResults, isEmpty);

    controller.setSearchQuery('40');
    expect(
      controller.firebarHomeResults.map((result) => result.player),
      [forty],
    );

    controller.setSearchQuery('h4');
    expect(
      controller.firebarHomeResults.map((result) => result.player),
      [sanchez],
    );
    expect(controller.firebarAwayResults, isEmpty);

    controller.setSearchQuery('v3');
    expect(controller.firebarHomeResults, isEmpty);
    expect(controller.firebarAwayResults.single.player, same(straw));

    controller.setSearchQuery('st');
    expect(controller.firebarAwayResults.single.player, same(straw));
    expect(
      controller.firebarVerbResults
          .map((result) => controller.verbDefinition(result.verbKey!)?.label),
      contains('Steals'),
    );

    controller.setSearchQuery('hr');
    final hrLabels = controller.firebarVerbResults
        .map((result) => controller.verbDefinition(result.verbKey!)?.label);
    expect(hrLabels, contains('Home Run'));
    expect(hrLabels, isNot(contains('Throws')));

    controller.setSearchQuery('hbp');

    expect(
      controller.firebarVerbResults
          .map((result) => controller.verbDefinition(result.verbKey!)?.label),
      contains('Hit by Pitch'),
    );
  });

  _oldFirebarTest(
      'Firebar space keeps a last name and starts a new word otherwise', () {
    final sanchez = player('Jesús Sánchez', '4');
    final controller = CaptionV2Controller()
      ..homeRoster = [sanchez]
      ..setSearchOpen(true);

    controller.setSearchQuery('jesus san');
    expect(controller.firebarHomeResults.single.player, same(sanchez));

    controller.setSearchQuery('jesus home');
    expect(controller.firebarHomeResults, isEmpty);
    expect(
      controller.firebarVerbResults
          .map((result) => controller.verbDefinition(result.verbKey!)?.label),
      contains('Home Run'),
    );
    expect(
      controller.firebarMenuResults
          .where((result) => result.kind == FirebarResultKind.verb)
          .map((result) => result.verbKey),
      contains('Home Run'),
    );
  });

  _oldFirebarTest('Firebar two jersey numbers apply both players immediately',
      () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..homeRoster = [bo, vlad]
      ..setSearchOpen(true);

    controller.setSearchQuery('11 27');
    expect(controller.selectedPlayers, hasLength(2));
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      containsAll(['Bo Bichette', 'Vladimir Guerrero Jr.']),
    );
    final caption = controller.displayedCaption.toLowerCase();
    expect(caption, contains('bichette'));
    expect(caption, contains('guerrero'));

    controller.setSearchQuery('11 2');
    expect(controller.selectedPlayers, isEmpty);

    controller.setSearchQuery('11 27');
    controller.commitSelectedFirebarResult();
    expect(controller.selectedPlayers, hasLength(2));
    expect(controller.searchQuery, isEmpty);
  });

  test('Firebar two jerseys plus verb previews Looks On', () {
    final nylander = player('William Nylander', '88');
    final knies = player('Matthew Knies', '92');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Montréal Canadiens'
      ..homeRoster = [nylander, knies]
      ..awayRoster = [player('Away Skater', '12')]
      ..setSearchOpen(true);

    controller.setSearchQuery('88 92 look');

    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      containsAll(['William Nylander', 'Matthew Knies']),
    );
    expect(controller.selectedVerb, 'Looks On');
    expect(
      controller.firebarVerbResults.map((result) => result.verbKey),
      contains('Looks On'),
    );
    final caption = controller.displayedCaption.toLowerCase();
    expect(caption, contains('nylander'));
    expect(caption, contains('knies'));
    expect(caption, contains('look'));

    controller.commitSelectedFirebarResult();
    expect(controller.selectedPlayers, hasLength(2));
    expect(controller.selectedVerb, 'Looks On');
    expect(controller.searchQuery, isEmpty);
  });

  test('Firebar jersey+verb query activates player and verb', () {
    final nylander = player('William Nylander', '88');
    final controller = CaptionV2Controller()
      ..sport = 'Hockey'
      ..homeRoster = [nylander]
      ..awayRoster = [player('Away Skater', '12')]
      ..setSearchOpen(true);

    // Unique jersey + unique verb both complete and chip in one line.
    controller.setSearchQuery('88 sing');

    expect(controller.selectedPlayers.single.player, same(nylander));
    expect(controller.selectedVerb, 'Single');
    expect(controller.searchQuery, isEmpty);
    expect(
      controller.firebarCommitted.map((chip) => chip.kind),
      containsAll([FirebarResultKind.player, FirebarResultKind.verb]),
    );
  });

  _oldFirebarTest('Firebar menu lists jersey+verb compound matches', () {
    final blankenburg = player('Nick Blankenburg', '3');
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'San Jose Sharks'
      ..homeRoster = [blankenburg]
      ..awayRoster = [player('Away Skater', '12')];
    // CaptionV2Controller defaults to baseball verbs until a session loads.
    controller.showVerbBundle(const {});
    controller.setSearchOpen(true);

    controller.setSearchQuery('3 battles');

    expect(controller.firebarMenuOpen, isTrue);
    expect(controller.firebarMenuLabel, 'Matches');
    expect(
      controller.firebarMenuResults.map((result) => result.player?.fullName),
      contains('Nick Blankenburg'),
    );
    expect(
      controller.firebarMenuResults
          .where((result) => result.kind == FirebarResultKind.verb)
          .map((result) => result.verbKey),
      contains('Battles'),
    );

    controller.commitFirebarMenu();
    expect(controller.selectedPlayers.single.player, same(blankenburg));
    expect(controller.selectedVerb, 'Battles');
    expect(controller.searchQuery, isEmpty);
  });

  _oldFirebarTest('Firebar menu ranks an exact jersey ahead of prefixes', () {
    final exact = player('Exact', '11');
    final prefix = player('Prefix', '110');
    final other = player('Other', '7');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto FC'
      ..awayTeam = 'CF Montreal'
      ..homeRoster = [prefix, other]
      ..awayRoster = [exact]
      ..setSearchOpen(true);

    controller.setSearchQuery('');
    expect(controller.firebarMenuOpen, isFalse);
    expect(controller.firebarMenuResults, isEmpty);

    controller.setSearchQuery('11');
    expect(controller.firebarMenuLabel, 'Jersey #11');
    expect(
      controller.firebarMenuResults.map((result) => result.player?.fullName),
      ['Exact', 'Prefix'],
    );

    controller.moveFirebarMenu(1);
    expect(controller.firebarMenuSelection?.player, same(prefix));
    controller.moveFirebarMenu(1);
    expect(controller.firebarMenuSelection?.player, same(exact));

    controller.setSearchQuery('zzqq');
    expect(controller.firebarMenuResults, isEmpty);
    controller.commitFirebarMenu();
    expect(controller.firebarCommitted.single.verbKey, 'zzqq');
    expect(controller.searchQuery, isEmpty);

    controller.backspaceFirebarChip();
    expect(controller.firebarChipCursor, 0);
    controller.backspaceFirebarChip();
    expect(controller.firebarCommitted, isEmpty);

    controller.setSearchQuery('war');
    expect(controller.firebarMenuResults, hasLength(1));
    expect(controller.firebarWordCompletion?.toLowerCase(), 'warm');
    controller.setSearchQuery('warm');
    expect(controller.firebarWordCompletion?.toLowerCase(), 'warm ups');

    controller.setSearchQuery('look');
    expect(controller.firebarMenuOpen, isTrue);
    expect(
      controller.firebarMenuResults
          .where((result) => result.kind == FirebarResultKind.verb)
          .map((result) => result.verbKey),
      contains('Looks On'),
    );

    controller.setSearchQuery('tor');
    expect(controller.firebarMenuOpen, isTrue);
    expect(
      controller.firebarMenuResults.map((result) => result.player?.fullName),
      containsAll(['Prefix', 'Other']),
    );
  });

  test('Firebar asks home or visitor when the same jersey is on both teams',
      () {
    final home = player('Home Ace', '9');
    final away = player('Away Ace', '9');
    final unique = player('Solo Star', '4');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Home'
      ..awayTeam = 'Away'
      ..homeRoster = [home, unique]
      ..awayRoster = [away]
      ..setSearchOpen(true);

    // Unique # confirms into a chip.
    controller.setSearchQuery('4');
    expect(controller.firebarOptions, isEmpty);
    expect(controller.selectedPlayers.single.player, same(unique));
    expect(controller.firebarCommitted, hasLength(1));
    expect(controller.searchQuery, isEmpty);

    controller.removeLastFirebarChip();
    expect(controller.firebarCommitted, isEmpty);
    expect(controller.selectedPlayers, isEmpty);

    // Typing alone stays in the field; Space opens the H/V prompt.
    controller.setSearchQuery('9');
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.searchQuery, '9');

    controller.setSearchQuery('9 ');
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    expect(controller.firebarOptionPrompt, 'Which #9?');
    expect(controller.searchQuery, '9');
    expect(
      controller.firebarOptions.map((o) => o.label).toList(),
      ['H - Ace', 'V - Ace'],
    );

    // Extra typing is ignored until H/V is chosen.
    controller.setSearchQuery('99');
    expect(controller.searchQuery, '9');
    expect(controller.firebarJerseySideChoiceOpen, isTrue);

    controller.chooseFirebarJerseySide(isHome: false);
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.selectedPlayers.single.player, same(away));
    expect(controller.selectedPlayers.single.isHome, isFalse);
    expect(controller.firebarCommitted.single.player, same(away));
    expect(controller.searchQuery, isEmpty);

    controller.removeLastFirebarChip();

    // Enter on a shared # also opens the prompt.
    controller.setSearchQuery('9');
    expect(controller.applyFirebarLine(), isFalse);
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    controller.chooseFirebarJerseySide(isHome: true);
    expect(controller.selectedPlayers.single.player, same(home));
    expect(controller.selectedPlayers.single.isHome, isTrue);
    expect(controller.firebarCommitted.single.player, same(home));

    controller.removeLastFirebarChip();

    // Space after number + verb still prompts, then keeps the rest of the line.
    controller.setSearchQuery('9 looks');
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.applyFirebarLine(), isFalse);
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    controller.chooseFirebarJerseySide(isHome: true);
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      contains('Home Ace'),
    );
    // "looks" now has one match at this timing (National Anthem is
    // pre-game only), so it may complete straight to Looks On.
    expect(
      controller.selectedVerb == 'Looks On' ||
          controller.searchQuery.toLowerCase().contains('look'),
      isTrue,
    );
  });

  test(
      'Firebar still asks home or visitor when a longer jersey shares the digits',
      () {
    final home = player('Home Ace', '9');
    final homeLong = player('Home Long', '90');
    final away = player('Away Ace', '9');
    final controller = CaptionV2Controller()
      ..homeRoster = [home, homeLong]
      ..awayRoster = [away]
      ..setSearchOpen(true);

    controller.setSearchQuery('9');
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.searchQuery, '9');

    controller.setSearchQuery('9 ');
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    expect(controller.searchQuery, '9');
    controller.chooseFirebarJerseySide(isHome: false);
    expect(controller.selectedPlayers.single.player, same(away));
    expect(controller.selectedPlayers.single.isHome, isFalse);
    expect(controller.firebarCommitted.single.player, same(away));
    expect(controller.searchQuery, isEmpty);

    controller.setSearchQuery('90');
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.firebarCommitted, hasLength(2));
    expect(
      controller.selectedPlayers.map((row) => row.player.fullName),
      containsAll(['Away Ace', 'Home Long']),
    );
  });

  test('Esc cancels H/V prompt and keeps the typed jersey number', () {
    final home = player('Home Ace', '9');
    final away = player('Away Ace', '9');
    final unique = player('Solo Star', '4');
    final controller = CaptionV2Controller()
      ..homeRoster = [home, unique]
      ..awayRoster = [away]
      ..setSearchOpen(true);
    addTearDown(controller.dispose);

    controller.setSearchQuery('4');
    expect(controller.firebarCommitted, hasLength(1));
    expect(controller.firebarCommitted.single.player, same(unique));

    controller.setSearchQuery('9 ');
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    expect(controller.searchQuery, '9');
    expect(controller.firebarCommitted, hasLength(1));

    controller.cancelFirebarJerseySidePrompt();
    expect(controller.firebarJerseySideChoiceOpen, isFalse);
    expect(controller.firebarOptions, isEmpty);
    expect(controller.searchQuery, '9');
    expect(controller.searchOpen, isTrue);
    expect(controller.firebarCommitted, hasLength(1));
    expect(controller.firebarCommitted.single.player, same(unique));
  });

  _oldFirebarTest(
      'Esc dismisses verb follow-up chips without clearing prior Firebar chips',
      () {
    final unique = player('Solo Star', '4');
    final controller = CaptionV2Controller()
      ..homeRoster = [unique]
      ..setSearchOpen(true);
    addTearDown(controller.dispose);

    controller.setSearchQuery('4');
    expect(controller.firebarCommitted, hasLength(1));

    controller.setSearchQuery('hr');
    final homeRun = controller.firebarVerbResults.singleWhere(
      (result) => result.verbKey == 'Home Run',
    );
    controller.commitFirebarResult(homeRun);
    expect(controller.firebarOptions, isNotEmpty);
    expect(controller.firebarCommitted, isNotEmpty);

    controller.dismissFirebarChoicePrompt();
    expect(controller.firebarOptions, isEmpty);
    expect(controller.searchOpen, isTrue);
    expect(
      controller.firebarCommitted.any((chip) => chip.player == unique),
      isTrue,
    );
  });

  test('Firebar leaves same-side duplicate jerseys on the existing path', () {
    final homeA = player('Home A', '7');
    final homeB = player('Home B', '7');
    final away = player('Away Ace', '7');
    final controller = CaptionV2Controller()
      ..homeRoster = [homeA, homeB]
      ..awayRoster = [away]
      ..setSearchOpen(true);

    controller.setSearchQuery('7');
    expect(controller.firebarOptionPrompt, isNull);
    expect(controller.firebarHomeResults, hasLength(2));
    expect(controller.firebarAwayResults, hasLength(1));
  });

  test('applyRosterEdits updates team names without restarting session', () {
    final bo = player('Bo Bichette', '11');
    final vlad = player('Vladimir Guerrero Jr.', '27');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [bo]
      ..awayRoster = [vlad]
      ..selectPlayer(bo, isHome: true);

    controller.applyRosterEdits(
      homeTeamName: 'Toronto Blue Jays',
      homePlayers: [bo],
      awayTeamName: 'Boston Red Sox',
      awayPlayers: [vlad],
    );

    expect(controller.homeTeam, 'Toronto Blue Jays');
    expect(controller.awayTeam, 'Boston Red Sox');
    expect(controller.homeAbbr, 'TOR');
    expect(controller.selectedPlayers.single.player, same(bo));
    expect(controller.displayedCaption.toLowerCase(), contains('bichette'));
  });

  test('team titles use three-letter abbreviations', () {
    expect(mlbTeamAbbreviation('Toronto Blue Jays'), 'TOR');
    expect(mlbTeamAbbreviation('Toronto Maple Leafs'), 'TOR');
    expect(mlbTeamAbbreviation('Maple Leafs'), 'TOR');
    expect(mlbTeamAbbreviation('Los Angeles Lakers'), 'LAL');
    expect(mlbTeamAbbreviation('New York Liberty'), 'NYL');
  });

  _oldFirebarTest(
      'Firebar jersey 1 does not offer 10 until the full number is typed', () {
    final one = player('Number One', '1');
    final ten = player('Number Ten', '10');
    final controller = CaptionV2Controller()
      ..homeTeam = 'Home'
      ..awayTeam = 'Away'
      ..homeRoster = [one, ten]
      ..setSearchOpen(true);

    controller.setSearchQuery('1');
    expect(
      controller.firebarHomeResults.map((result) => result.player),
      [one],
    );
    expect(controller.selectedPlayers.single.player, same(one));

    controller.setSearchQuery('1 looks');
    expect(controller.selectedPlayers.single.player, same(one));
    expect(controller.selectedVerb, 'Looks On');

    controller.setSearchQuery('10');
    expect(
      controller.firebarHomeResults.map((result) => result.player),
      [ten],
    );
    expect(controller.selectedPlayers.single.player, same(ten));
  });

  _oldFirebarTest('Firebar unique player match applies caption immediately',
      () {
    final sanchez = player('Jesús Sánchez', '4');
    final forty = player('Kazuma Okamoto', '40');
    final controller = CaptionV2Controller()
      ..homeRoster = [sanchez, forty]
      ..setSearchOpen(true);

    controller.setSearchQuery('4');
    expect(controller.selectedPlayers.single.player, same(sanchez));

    controller.setSearchQuery('40');
    expect(controller.selectedPlayers.single.player, same(forty));

    controller.setSearchQuery('sanchez');
    expect(controller.selectedPlayers.single.player, same(sanchez));
    expect(controller.displayedCaption.toLowerCase(), contains('sanchez'));

    controller.setSearchQuery('4');
    expect(controller.selectedPlayers.single.player, same(sanchez));

    controller.setSearchQuery('sanchez');
    controller.commitSelectedFirebarResult();
    expect(controller.selectedPlayers.single.player, same(sanchez));
    expect(controller.searchQuery, isEmpty);
  });

  _oldFirebarTest(
      'Firebar Shift+Enter quick-save commits name matches like jerseys', () {
    final sanchez = player('Jesús Sánchez', '4');
    final forty = player('Kazuma Okamoto', '40');
    final controller = CaptionV2Controller()
      ..homeRoster = [sanchez, forty]
      ..setSearchOpen(true);

    controller.setSearchQuery('4');
    expect(controller.firebarCanQuickSavePlayer, isTrue);
    expect(controller.commitFirebarForShiftEnterSave(), isFalse);
    expect(controller.selectedPlayers.single.player, same(sanchez));
    expect(controller.searchQuery, isEmpty);

    controller.selectedPlayers.clear();
    controller.setSearchOpen(true);
    controller.setSearchQuery('okamoto');
    expect(controller.firebarCanQuickSavePlayer, isTrue);
    expect(controller.firebarSelectedResult?.player, same(forty));
    expect(controller.commitFirebarForShiftEnterSave(), isFalse);
    expect(controller.selectedPlayers.single.player, same(forty));
    expect(controller.searchQuery, isEmpty);

    controller.selectedPlayers.clear();
    controller.setSearchOpen(true);
    controller.setSearchQuery('single');
    expect(controller.firebarCanQuickSavePlayer, isFalse);
  });

  _oldFirebarTest('Firebar uses one bounded selection across all three lanes',
      () {
    final active = player('Steven Home', '1');
    final other = player('Myles Straw', '3');
    final controller = CaptionV2Controller()
      ..homeRoster = [active]
      ..awayRoster = [other]
      ..setSearchOpen(true)
      ..setSearchQuery('st');

    expect(controller.firebarSelectedResult?.player, same(active));
    controller.moveFirebarSelection(1);
    expect(controller.firebarSelectedResult?.kind, FirebarResultKind.verb);

    for (var i = 0; i < 100; i++) {
      controller.moveFirebarSelection(1);
    }
    expect(controller.firebarSelectedResult?.player, same(other));
    controller.moveFirebarSelection(1);
    expect(controller.firebarSelectedResult?.player, same(other));
  });

  test('Firebar holds completed verb until Space so finishing letters absorb',
      () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeRoster = [player('Auston Matthews', '34')]
      ..setSearchOpen(true);

    // "sing" uniquely resolves Single in the default verb catalog.
    controller.setSearchQuery('sing');
    expect(controller.selectedVerb, 'Single');
    // Still in the field — not chipped yet — so extra letters can absorb.
    expect(controller.firebarCommitted, isEmpty);
    expect(
      controller.searchQuery.replaceAll('\u00A0', ' '),
      'Single',
    );

    controller.setSearchQuery('${controller.searchQuery}lex');
    expect(controller.selectedVerb, 'Single');
    expect(controller.firebarCommitted, isEmpty);
    expect(
      controller.searchQuery.replaceAll('\u00A0', ' '),
      'Single',
    );

    controller.setSearchQuery('${controller.searchQuery} ');
    expect(controller.firebarCommitted.single.verbKey, 'Single');
    expect(controller.searchQuery, isEmpty);
  });

  test('Firebar hides already-picked players from suggestions', () {
    final first = player('Auston Matthews', '34');
    final second = player('Mitch Marner', '16');
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeRoster = [first, second]
      ..setSearchOpen(true);

    controller.commitFirebarResult(
      FirebarResult.player(player: first, isHome: true),
    );
    expect(controller.firebarCommitted.single.player, same(first));

    controller.setSearchQuery('m');
    expect(
      controller.firebarMenuResults.map((r) => r.player?.fullName),
      isNot(contains('Auston Matthews')),
    );
    expect(
      controller.firebarMenuResults.map((r) => r.player?.fullName),
      contains('Mitch Marner'),
    );

    // Re-commit is a no-op — still only one Matthews chip.
    controller.commitFirebarResult(
      FirebarResult.player(player: first, isHome: true),
    );
    expect(controller.firebarCommitted, hasLength(1));
  });

  test('Firebar commits chips, clears query, and exits cleanly', () {
    final first = player('Bo Bichette', '11');
    final controller = CaptionV2Controller()
      ..homeRoster = [first]
      ..setSearchOpen(true)
      ..setSearchQuery('bo');

    controller.commitSelectedFirebarResult();
    expect(controller.selectedPlayers.single.player, same(first));
    expect(controller.firebarCommitted.single.player, same(first));
    expect(controller.searchQuery, isEmpty);

    controller.removeLastFirebarChip();
    expect(controller.selectedPlayers, isEmpty);
    expect(controller.firebarCommitted, isEmpty);
    expect(controller.captionSelectionStarted, isFalse);
    expect(controller.manualCaptionOverride, isNull);

    controller.setSearchQuery('single');
    controller.setSearchOpen(false);
    expect(controller.searchQuery, isEmpty);
    expect(controller.firebarSelectedResult, isNull);
    expect(controller.searchOpen, isFalse);
  });

  test('Firebar inning shorthand updates the inning selector', () {
    final controller = CaptionV2Controller()
      ..setSearchOpen(true)
      ..setPre(true);

    controller.setSearchQuery('i6');
    expect(controller.inning, 6);
    expect(controller.preGame, isFalse);
    expect(controller.searchQuery, isEmpty);

    controller.setSearchQuery('8i');
    expect(controller.inning, 8);
    expect(controller.searchQuery, isEmpty);
  });

  test('baseball extras select real innings through 27', () {
    final controller = CaptionV2Controller();

    expect(controller.timingMaxInning, 27);
    controller.setInning(14);
    expect(controller.inning, 14);
    expect(controller.inningLabel, '14th');
    expect(controller.timingCaptionClause, 'during the 14th inning');

    controller.setInning(27);
    expect(controller.inning, 27);
    expect(controller.inningLabel, '27th');

    controller.setInning(28);
    expect(controller.inning, 27);

    controller.setSearchOpen(true);
    controller.setSearchQuery('i19');
    expect(controller.inning, 19);
  });

  _oldFirebarTest('Firebar asks for verb sub-options before continuing', () {
    final controller = CaptionV2Controller()
      ..setSearchOpen(true)
      ..setSearchQuery('hr');
    final homeRun = controller.firebarVerbResults.singleWhere(
      (result) => result.verbKey == 'Home Run',
    );

    controller.commitFirebarResult(homeRun);
    expect(controller.selectedVerb, 'Home Run');
    expect(
      controller.firebarOptions.map((option) => option.label),
      ['1R', '2R', '3R', 'GS'],
    );
    expect(controller.firebarOptionPrompt, 'Home run type?');

    controller.setSearchQuery('2r');
    controller.commitSelectedFirebarResult();
    expect(controller.rbi, 2);
    expect(controller.searchQuery, isEmpty);
  });

  _oldFirebarTest('Esc closes Firebar and clears follow-up option chips', () {
    final controller = CaptionV2Controller()
      ..setSearchOpen(true)
      ..setSearchQuery('hr');
    addTearDown(controller.dispose);
    final homeRun = controller.firebarVerbResults.singleWhere(
      (result) => result.verbKey == 'Home Run',
    );

    controller.commitFirebarResult(homeRun);
    expect(controller.firebarOptions, isNotEmpty);

    controller.setSearchOpen(false);
    expect(controller.searchOpen, isFalse);
    expect(controller.firebarOptions, isEmpty);
    expect(controller.selectedVerb, 'Home Run');
  });

  _oldFirebarTest(
      'Firebar finds verbs by phrase, keywords, and modifier labels', () {
    final controller = CaptionV2Controller()..setSearchOpen(true);
    addTearDown(controller.dispose);

    controller.setSearchQuery('hits a');
    expect(
      controller.firebarVerbResults.map((result) => result.verbKey),
      contains('Home Run'),
    );

    // Unique modifier match auto-commits Home Run and asks for run type.
    controller.setSearchQuery('solo');
    expect(controller.selectedVerb, 'Home Run');
    expect(
      controller.firebarOptions.map((option) => option.label),
      ['1R', '2R', '3R', 'GS'],
    );
  });

  _oldFirebarTest('Firebar finds user verbs by keyword and phrase', () {
    final controller = CaptionV2Controller()..setSearchOpen(true);
    addTearDown(controller.dispose);
    controller.showVerbBundle({
      'customVerbs': [
        {
          'label': 'Tunnel Walk',
          'category': 'Non Game-Action',
          'verbPhrase': 'walks the hallway tunnel',
          'keywords': ['hallway', 'tw'],
          'isCustom': true,
        },
      ],
    });

    expect(controller.verbDefinition('Tunnel Walk')?.isCustom, isTrue);

    // Menu scoring (without auto-commit) matches keywords and phrases.
    controller.searchQuery = 'hallway';
    expect(
      controller.firebarMenuResults.map((result) => result.verbKey),
      contains('Tunnel Walk'),
    );
    controller.searchQuery = 'tw';
    expect(
      controller.firebarMenuResults.map((result) => result.verbKey),
      contains('Tunnel Walk'),
    );
    controller.searchQuery = 'walks the hallway';
    expect(
      controller.firebarMenuResults.map((result) => result.verbKey),
      contains('Tunnel Walk'),
    );

    // Unique keyword auto-commits the user verb as a catalog selection.
    controller.setSearchQuery('hallway');
    expect(controller.selectedVerb, 'Tunnel Walk');
    expect(controller.customVerbPhrase, isEmpty);
  });

  test('running verbs accept a base and rewrite the caption action', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'Houston Astros'
      ..homeRoster = [player('George Springer', '4')]
      ..selectPlayer(player('George Springer', '4'), isHome: true)
      ..selectVerb('Steals');
    addTearDown(controller.dispose);

    expect(controller.verbNeedsBase('Steals'), isTrue);
    expect(controller.buildCaptionBody(), contains('steals a base'));

    controller.setSelectedBase('2B');
    expect(controller.selectedBase, '2B');
    expect(controller.buildCaptionBody(), contains('steals second base'));

    controller.setSelectedBase('Home');
    expect(controller.buildCaptionBody(), contains('steals home'));

    controller.selectVerb('Slides');
    controller.setSelectedBase('Home');
    expect(controller.buildCaptionBody(), contains('slides into home plate'));
  });

  test('spoken picks become Firebar chips while the bar is open', () {
    final controller = CaptionV2Controller()
      ..homeTeam = 'Toronto Blue Jays'
      ..awayTeam = 'New York Yankees'
      ..homeRoster = [player('Bo Bichette', '11'), player('Home Player', '27')]
      ..awayRoster = [player('Visiting Player', '27')]
      ..setSearchOpen(true);

    final result = controller.applyVoicePick('Bichette');
    expect(result.hasPicks, isTrue);
    expect(
      controller.firebarCommitted.map((chip) => chip.player?.fullName),
      ['Bo Bichette'],
    );

    // ⌘Z takes the spoken pick back out, like a typed one.
    expect(controller.undoFirebar(), isTrue);
    expect(controller.firebarCommitted, isEmpty);
    expect(controller.selectedPlayers, isEmpty);

    // A number on both teams is asked in the Firebar's own H / V prompt.
    final both = controller.applyVoicePick('number 27');
    expect(both.ambiguousNumbers, [27]);
    expect(controller.askFirebarJerseySide(27), isTrue);
    expect(controller.firebarJerseySideChoiceOpen, isTrue);
    controller.chooseFirebarJerseySide(isHome: false);
    expect(
      controller.firebarCommitted.map((chip) => chip.player?.fullName),
      ['Visiting Player'],
    );
  });
  test('a spoken pre-game-only verb sets pre-game instead of being dropped',
      () {
    final controller = CaptionV2Controller()
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..homeRoster = [player('Darren Raddysh', '43')]
      ..setSearchOpen(true);
    controller.activateInning();
    final anthem = controller.verbDefinition('National Anthem');
    expect(anthem, isNotNull, reason: 'catalog has National Anthem');
    expect(controller.verbFitsTiming('National Anthem'), isFalse);

    controller.applyVoicePick('Raddysh');
    final result = controller.applyVoicePick('national anthem');
    expect(result.verbKey, 'National Anthem');
    expect(controller.preGame, isTrue);
    expect(controller.selectedVerb, 'National Anthem');
    expect(
      controller.firebarCommitted.map((chip) => chip.kind),
      [FirebarResultKind.player, FirebarResultKind.verb],
    );
  });
}
