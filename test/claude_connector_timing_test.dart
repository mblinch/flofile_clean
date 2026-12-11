import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/iptc_caption_writer.dart';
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

Map<String, dynamic> _state(String text) =>
    jsonDecode(text.substring(text.indexOf('{'))) as Map<String, dynamic>;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  CaptionV2Controller hockey(_FakeWriter writer, {int photos = 4}) =>
      CaptionV2Controller(writer: writer)
        ..sport = 'hockey'
        ..homeTeam = 'Toronto Maple Leafs'
        ..awayTeam = 'Florida Panthers'
        ..venue = 'Scotiabank Arena'
        ..city = 'Toronto'
        ..country = 'Canada'
        ..debugConnectorSkipIptc = true
        ..homeRoster = [_player('Auston Matthews', '34')]
        ..awayRoster = [_player('Sam Reinhart', '13')]
        ..photographerName = 'Mark Blinch'
        ..imagePaths = [for (var i = 1; i <= photos; i++) '/p$i.jpg']
        ..currentIndex = 0;

  Future<Map<String, dynamic>> call(
    CaptionV2Controller c,
    String tool, [
    Map<String, dynamic> args = const {},
  ]) async {
    final r = await c.handleConnectorTool(tool, args);
    expect(r.isError, isFalse, reason: r.text);
    return _state(r.text);
  }

  test('set_timing presses the period buttons and the caption follows',
      () async {
    final c = hockey(_FakeWriter());
    await call(c, 'set_players', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
    });
    c.selectVerb('Skates');

    var s = await call(c, 'set_timing', {'timing': '1st'});
    expect(s['selected_timing'], '1st');
    expect(c.inning, 1);
    expect(c.timingPicked, isTrue);
    expect(
      s['caption'],
      contains('against the Florida Panthers during the first period at '
          'Scotiabank Arena'),
    );

    s = await call(c, 'set_timing', {'timing': 'OT'});
    expect(s['selected_timing'], 'OT');
    expect(s['caption'], contains('Florida Panthers during overtime at'));

    s = await call(c, 'set_timing', {'timing': 'shootout'});
    expect(s['selected_timing'], 'shootout');
    expect(s['caption'], contains('Florida Panthers during the shootout at'));
    expect(c.liveTimingTag, 'SO');

    c.selectVerb('Walks to the Ice');
    s = await call(c, 'set_timing', {'timing': 'pre-game'});
    expect(s['selected_timing'], 'pre-game');
    expect(c.preGame, isTrue);
    expect(
      s['caption'],
      contains('walks to the ice before playing against the Florida '
          'Panthers at Scotiabank Arena'),
    );

    s = await call(c, 'set_timing', {'timing': 'post-game'});
    expect(s['selected_timing'], 'post-game');
    expect(c.postGame, isTrue);
    expect(
      s['caption'],
      contains('after playing against the Florida Panthers at Scotiabank '
          'Arena'),
    );

    s = await call(c, 'set_timing', {'timing': 'none'});
    expect(s['selected_timing'], isNull);
    expect(s['caption'], isNot(contains('period')));

    final bad = await c.handleConnectorTool('set_timing', {'timing': '7th'});
    expect(bad.isError, isTrue);
  });

  test('baseball takes inning numbers and extras', () async {
    final c = hockey(_FakeWriter())..sport = 'baseball';
    var s = await call(c, 'set_timing', {'timing': '5'});
    expect(s['selected_timing'], '5');
    expect(c.inning, 5);
    s = await call(c, 'set_timing', {'timing': '11th'});
    expect(c.inning, 11);
    final bad =
        await c.handleConnectorTool('set_timing', {'timing': 'shootout'});
    expect(bad.isError, isTrue);
  });

  test('timing rides along on set_players', () async {
    final c = hockey(_FakeWriter())..selectVerb('Skates');
    final s = await call(c, 'set_players', {
      'players': [
        {'number': '34'},
      ],
      'timing': '3rd',
    });
    expect(s['selected_timing'], '3rd');
    expect(s['caption'], contains('during the third period'));
  });

  test('saved is false until written; changes write when saving is on',
      () async {
    final writer = _FakeWriter();
    final c = hockey(writer);
    final picks = {
      'players': [
        {'number': '34'},
      ],
    };

    // Saving off: nothing is written and saved says so.
    await call(c, 'set_players', picks);
    c.selectVerb('Skates');
    var s = await call(c, 'get_state');
    expect(s['saved'], isFalse);
    expect(s['save_note'], contains('Let Claude save'));
    expect(writer.written, isEmpty);

    // Saving on: the next change writes the caption.
    c.debugConnectorSaveAllowed = true;
    s = await call(c, 'set_timing', {'timing': '2nd'});
    expect(s['saved'], isTrue);
    expect(writer.written['/p1.jpg'], s['caption']);
    expect(writer.written['/p1.jpg'], contains('during the second period'));

    // A later change is not "saved" on the strength of the earlier write.
    c.debugConnectorSaveAllowed = false;
    s = await call(c, 'set_timing', {'timing': '3rd'});
    expect(s['saved'], isFalse);
    expect(writer.written['/p1.jpg'], contains('second period'));

    c.debugConnectorSaveAllowed = true;
    s = await call(c, 'set_players', {...picks, 'timing': '3rd'});
    expect(s['saved'], isTrue);
    expect(writer.written['/p1.jpg'], contains('third period'));
  });

  test('set_timing_range gives a block of photos the same timing', () async {
    // Saving is off here: opening a photo re-reads its byline from the file,
    // and these paths are not real files.
    final writer = _FakeWriter();
    final c = hockey(writer);

    // Photo 2 has picks in the 1st.
    await call(c, 'go_to_photo', {'number': 2});
    // A verb the default (unloaded) test catalog knows, so it comes back
    // when the photo is reopened.
    c.selectVerb('Looks On');
    var s = await call(c, 'set_players', {
      'players': [
        {'number': '34'},
      ],
      'timing': '1st',
    });
    expect(s['caption'], contains('first period'));
    await call(c, 'go_to_photo', {'number': 4});

    final r = await c.handleConnectorTool(
      'set_timing_range',
      {'from': 1, 'to': 3, 'timing': 'OT'},
    );
    expect(r.isError, isFalse, reason: r.text);
    // Back on the photo that was open, which is outside the range.
    expect(c.currentIndex, 3);
    expect(r.text, contains('Timing OT on photos 1–3.'));
    expect(r.text, contains('changed but not saved: 2'));
    expect(writer.written, isEmpty);

    // The photo with picks has its caption rebuilt.
    s = await call(c, 'go_to_photo', {'number': 2});
    expect(s['selected_timing'], 'OT');
    expect(s['caption'], contains('during overtime'));
    expect(s['saved'], isFalse);

    // Blank photos pick the timing up when opened.
    s = await call(c, 'go_to_photo', {'number': 1});
    expect(s['selected_timing'], 'OT');
    s = await call(c, 'go_to_photo', {'number': 3});
    expect(s['selected_timing'], 'OT');

    // The photographer's own pick on a photo wins from then on.
    c.setInning(2);
    await call(c, 'go_to_photo', {'number': 4});
    s = await call(c, 'go_to_photo', {'number': 3});
    expect(s['selected_timing'], '2nd');

    final bad = await c.handleConnectorTool(
      'set_timing_range',
      {'from': 3, 'to': 9, 'timing': 'OT'},
    );
    expect(bad.isError, isTrue);
  });

  test('a pre-game-only verb wins over a period the AI gave', () async {
    final c = hockey(_FakeWriter());
    final r = await c.handleConnectorTool('caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'National Anthem',
      'timing': '1st',
      'advance': false,
    });
    expect(r.isError, isFalse, reason: r.text);
    expect(c.selectedVerb, 'National Anthem');
    expect(c.connectorTimingValue, 'pre-game');
  });

  test('an in-game verb on a photo left at pre-game asks for the timing',
      () async {
    final c = hockey(_FakeWriter());
    final players = [
      {'team': 'home', 'number': '34'},
    ];
    await c.handleConnectorTool('caption_photo', {
      'players': players,
      'verb': 'National Anthem',
      'advance': false,
    });
    expect(c.connectorTimingValue, 'pre-game');

    final refused = await c.handleConnectorTool('caption_photo', {
      'players': players,
      'verb': 'Pitches',
      'advance': false,
    });
    expect(refused.isError, isTrue);
    expect(refused.text, contains('Send the caption again with the timing'));
    expect(refused.text, isNot(contains('"captioned"')));

    final fixed = await c.handleConnectorTool('caption_photo', {
      'players': players,
      'verb': 'Pitches',
      'timing': '2nd',
      'advance': false,
    });
    expect(fixed.isError, isFalse, reason: fixed.text);
    expect(c.connectorTimingValue, '2nd');
  });

  test('a whole written caption counts as captioned for the next search',
      () async {
    final c = hockey(_FakeWriter(), photos: 2);
    final r = await c.handleConnectorTool('set_custom_caption', {
      'text': 'A detail view of a goalie mask.',
    });
    expect(r.isError, isFalse, reason: r.text);
    final next = await c.handleConnectorTool('next_uncaptioned', const {});
    expect(_state(next.text)['next']?['photo'], 'p2.jpg');
    // Done with p2 too: nothing is left, p1 doesn't come round again.
    final after = await c.handleConnectorTool('skip_photo', {'reason': 'x'});
    expect(_state(after.text)['next'], isNull);
  });

  test('peek_photo reads a photo given pre-game earlier, unopened', () async {
    final c = hockey(_FakeWriter());
    await c.handleConnectorTool('caption_photo', {
      'players': [
        {'team': 'home', 'number': '34'},
      ],
      'verb': 'National Anthem',
      'advance': false,
    });
    await c.handleConnectorTool('go_to_photo', {'number': 2});
    final r = await c.handleConnectorTool('peek_photo', {'number': 1});
    // No real file to preview here; the state must still come back.
    expect(r.text, isNot(contains('FormatException')));
  });
}
