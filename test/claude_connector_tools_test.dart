import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/iptc_caption_writer.dart';
import 'package:quick_cap/services/claude_connector_server.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Player _player(String name, String number) => Player(
      fullName: name,
      firstName: name.split(' ').first,
      jerseyNumber: number,
      displayName: '$name #$number',
    );

class _FakeWriter extends IptcCaptionWriter {
  final written = <String, String>{};

  @override
  Future<List<String>> writeCaptionToPaths({
    required List<String> paths,
    required Map<String, String> values,
  }) async {
    for (final p in paths) {
      written[p] = values['IPTC:Caption-Abstract'] ?? '';
    }
    return paths;
  }
}

Map<String, dynamic> _json(String text) =>
    jsonDecode(text.substring(text.indexOf('{'))) as Map<String, dynamic>;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<CaptionV2Controller> loaded(_FakeWriter w, {int photos = 4}) async {
    final c = CaptionV2Controller(writer: w);

    await c.bootstrap();
    c
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..venue = 'Scotiabank Arena'
      ..city = 'Toronto'
      ..country = 'Canada'
      ..homeRoster = [
        _player('Auston Matthews', '34'),
        _player('Darren Raddysh', '43'),
        _player('Kirill Marchenko', '86'),
      ]
      ..awayRoster = [_player('Sam Reinhart', '13')]
      ..photographerName = 'Mark Blinch'
      ..imagePaths = [for (var i = 1; i <= photos; i++) '/p$i.jpg']
      ..currentIndex = 0
      ..debugConnectorSkipIptc = true
      ..debugConnectorSaveAllowed = true;
    await c.reloadVerbCatalog();
    return c;
  }

  Future<ConnectorToolResult> call(
    CaptionV2Controller c,
    String tool, [
    Map<String, dynamic> args = const {},
  ]) =>
      c.handleConnectorTool(tool, args);

  test('caption_photo replaces players, saves, and moves to the next photo',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    // Something already picked: caption_photo replaces it.
    await call(c, 'set_players', {
      'players': [
        {'team': 'away', 'number': '13'},
      ],
    });
    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
      'timing': '1st',
    });
    expect(r.isError, isFalse, reason: r.text);
    final out = _json(r.text);
    final done = out['captioned'] as Map<String, dynamic>;
    expect(done['saved'], isTrue);
    expect(done['caption'], isNot(contains('Reinhart')));
    expect(
      w.written['/p1.jpg'],
      contains('Auston Matthews #34 of the Toronto Maple Leafs skates against '
          'the Florida Panthers during the first period at Scotiabank Arena'),
    );
    expect((out['next'] as Map)['index'], 2);
    expect(c.currentIndex, 1);
  });

  test('a bad number changes nothing', () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '92'},
      ],
      'verb': 'Skates',
    });
    expect(r.isError, isTrue);
    expect(r.text, contains('add_roster_player'));
    expect(c.selectedPlayers, isEmpty);
    expect(w.written, isEmpty);
    expect(c.currentIndex, 0);
  });

  test('add_roster_player adds a call-up that can then be captioned',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    var r = await call(c, 'add_roster_player', {
      'team': 'home',
      'number': '92',
      'name': 'Test Callup',
      'position': 'C',
    });
    expect(r.isError, isFalse, reason: r.text);
    r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '92'},
      ],
      'verb': 'Skates',
      'advance': false,
    });
    expect(r.isError, isFalse, reason: r.text);
    expect(w.written['/p1.jpg'], contains('Test Callup #92'));
    // Same number twice is refused.
    r = await call(c, 'add_roster_player', {
      'team': 'home',
      'number': '34',
      'name': 'Someone Else',
    });
    expect(r.isError, isTrue);
  });

  test('verb_applies_to first: the verb is the first player\'s, others "with"',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
        {'team': 'home', 'number': '43'},
        {'team': 'home', 'number': '86'},
      ],
      'verb': 'Skates',
      'timing': '2nd',
      'verb_applies_to': 'first',
      'advance': false,
    });
    expect(r.isError, isFalse, reason: r.text);
    final caption = w.written['/p1.jpg']!;
    expect(caption, contains('Auston Matthews #34 of the Toronto Maple Leafs '
        'skates with Darren Raddysh'));
    expect(caption, contains('Kirill Marchenko'));
    expect(caption, isNot(contains(' skate ')));

    // Without it the players share the verb.
    final r2 = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
        {'team': 'home', 'number': '43'},
      ],
      'verb': 'Skates',
      'advance': false,
    });
    expect(r2.isError, isFalse, reason: r2.text);
    expect(w.written['/p1.jpg'], contains(' skate '));
  });

  test('a pre-game-only verb sets pre-game when no timing is given', () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Warm Ups',
      'advance': false,
    });
    expect(r.isError, isFalse, reason: r.text);
    expect(c.preGame, isTrue);
    expect(w.written['/p1.jpg'],
        contains('before playing against the Florida Panthers at Scotiabank'));
  });

  test('pre-game, period and post-game wording', () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    Future<String> cap(String timing) async {
      final r = await call(c, 'caption_photo', {
        'players': [
          {'team': 'home', 'number': '34'},
        ],
        'verb': 'Looks On',
        'timing': timing,
        'advance': false,
      });
      expect(r.isError, isFalse, reason: r.text);
      return w.written['/p1.jpg']!;
    }

    expect(await cap('pre-game'),
        contains('looks on before playing against the Florida Panthers at'));
    expect(await cap('3rd'),
        contains('against the Florida Panthers during the third period at'));
    expect(await cap('OT'),
        contains('against the Florida Panthers during overtime at'));
    expect(await cap('post-game'),
        contains('looks on after playing against the Florida Panthers at'));
  });

  test('set_custom_caption keeps the dateline and byline', () async {
    final w = _FakeWriter();
    final c = await loaded(w);
    final r = await call(c, 'set_custom_caption', {
      'text': 'A detail view of a Toronto Maple Leafs helmet.',
    });
    expect(r.isError, isFalse, reason: r.text);
    final caption = w.written['/p1.jpg']!;
    expect(caption, startsWith('TORONTO, CANADA - '));
    expect(caption, contains(': A detail view of a Toronto Maple Leafs helmet'));
    expect(caption, contains('Scotiabank Arena'));
    expect(caption, contains('(Photo by Mark Blinch'));
    // Picking players again replaces the custom caption.
    final r2 = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
      'advance': false,
    });
    expect(r2.isError, isFalse, reason: r2.text);
    expect(w.written['/p1.jpg'], isNot(contains('helmet')));
  });

  test('never saves a caption with placeholder fields', () async {
    final w = _FakeWriter();
    final c = (await loaded(w))
      ..city = ''
      ..country = '';
    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
    });
    expect(r.isError, isTrue);
    expect(r.text, contains('Not saved'));
    expect(w.written, isEmpty);
    expect(c.currentIndex, 0, reason: 'does not move on after a failed save');
  });

  test('skip_photo and next_uncaptioned pass done and skipped photos',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w, photos: 4);
    // Photo 1 captioned, moves to 2.
    await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
    });
    expect(c.currentIndex, 1);
    // Skip 2 → 3.
    var r = await call(c, 'skip_photo', {'reason': 'no number visible'});
    expect(r.isError, isFalse, reason: r.text);
    expect(c.currentIndex, 2);
    expect((_json(r.text)['skipped'] as Map)['reason'], 'no number visible');
    // Back to 1: next_uncaptioned passes 1 (done) and 2 (skipped).
    await call(c, 'go_to_photo', {'number': 1});
    r = await call(c, 'next_uncaptioned');
    expect(r.isError, isFalse, reason: r.text);
    expect(c.currentIndex, 2);
  });

  test('captions Claude writes need checking; Verify or a save clears it',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w, photos: 3);
    final caption = {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
    };
    await call(c, 'caption_photo', caption);
    await call(c, 'caption_photo', caption);
    expect(c.captionNeedsReview('/p1.jpg'), isTrue);
    expect(c.captionNeedsReview('/p2.jpg'), isTrue);
    expect(c.aiCaptionsToReview, 2);

    // Verify on photo 1.
    await c.verifyAiCaption('/p1.jpg');
    expect(c.captionNeedsReview('/p1.jpg'), isFalse);

    // The photographer saving photo 2 counts as checked.
    c.goToIndex(1);
    // Opening re-reads the (fake) file's byline in the background.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    c.photographerName = 'Mark Blinch';
    await c.saveCurrent();
    await Future<void>.delayed(Duration.zero);
    expect(c.captionNeedsReview('/p2.jpg'), isFalse);
    expect(c.aiCaptionsToReview, 0);
  });

  test('pausing refuses Claude\'s calls until resumed', () async {
    final c = await loaded(_FakeWriter());
    c.setClaudeConnectorPaused(true);
    var r = await call(c, 'get_state');
    expect(r.isError, isTrue);
    expect(r.text, contains('paused'));
    c.setClaudeConnectorPaused(false);
    r = await call(c, 'get_state');
    expect(r.isError, isFalse);
    expect(c.claudeConnectorActive, isTrue);
  });

  test('with no timing given, caption_photo uses the period around it',
      () async {
    final w = _FakeWriter();
    final c = await loaded(w, photos: 4);
    final t0 = DateTime(2026, 12, 3, 20, 0);
    for (var i = 0; i < 4; i++) {
      c.captureByPath['/p${i + 1}.jpg'] = t0.add(Duration(minutes: i));
    }
    const second = 'Auston Matthews #34 of the Toronto Maple Leafs skates '
        'against the Florida Panthers during the second period.';
    c.fileCaptionByPath['/p1.jpg'] = second;
    c.fileCaptionByPath['/p3.jpg'] = second;
    expect(c.inferredTimingTag('/p2.jpg'), '2ND');
    // Photo 4 is after the last timed photo: not sure, so none.
    expect(c.inferredTimingTag('/p4.jpg'), isNull);

    c.goToIndex(1);
    // Opening re-reads the (fake) file's byline in the background.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    c.photographerName = 'Mark Blinch';
    final state = _json((await call(c, 'get_state')).text);
    expect(state['likely_timing'], '2nd');

    final r = await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '43'},
      ],
      'verb': 'Skates',
      'advance': false,
    });
    expect(r.isError, isFalse, reason: r.text);
    expect(c.connectorTimingValue, '2nd');
    expect(w.written['/p2.jpg'], contains('during the second period'));
  });

  test('uncaptionedCount counts the whole folder or from a photo on',
      () async {
    final c = await loaded(_FakeWriter(), photos: 4);
    c.fileCaptionByPath['/p3.jpg'] = 'Already captioned.';
    expect(c.uncaptionedCount(), 3);
    await call(c, 'caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'Skates',
    });
    expect(c.uncaptionedCount(), 2);
    expect(c.uncaptionedCount(from: 3), 1);
  });

  test('connectorCaptionProblem spots placeholders', () {
    expect(
      CaptionV2Controller.connectorCaptionProblem(
          ' - DECEMBER 3: A skates at Location December 3, 2026 in . '
          '(Photo by Photographer/Getty Images)'),
      allOf(contains('dateline'), contains('Location'),
          contains('Photographer'), contains('city')),
    );
    expect(
      CaptionV2Controller.connectorCaptionProblem(
          'TORONTO, CANADA - DECEMBER 3: A skates at Scotiabank Arena on '
          'December 3, 2026 in Toronto, Canada. (Photo by Mark Blinch/NHLI '
          'via Getty Images)'),
      isNull,
    );
  });
}
