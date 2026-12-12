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

Map<String, dynamic> _json(ConnectorToolResult r) =>
    jsonDecode(r.text.substring(r.text.indexOf('{'))) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<CaptionV2Controller> hockey(_FakeWriter writer,
      {int photos = 3}) async {
    final c = CaptionV2Controller(writer: writer);
    await c.bootstrap();
    c
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..venue = 'Scotiabank Arena'
      ..city = 'Toronto'
      ..country = 'Canada'
      ..debugConnectorSkipIptc = true
      ..debugConnectorSaveAllowed = true
      ..debugConnectorWaitTick = const Duration(milliseconds: 5)
      ..debugConnectorWaitSettle = const Duration(milliseconds: 30)
      ..homeRoster = [_player('Auston Matthews', '34')]
      ..awayRoster = [_player('Sam Reinhart', '13')]
      ..photographerName = 'Mark Blinch'
      ..imagePaths = [for (var i = 1; i <= photos; i++) '/p$i.jpg']
      ..currentIndex = 0;
    await c.reloadVerbCatalog();
    return c;
  }

  Future<ConnectorToolResult> caption(CaptionV2Controller c, String photo) =>
      c.handleConnectorTool('caption_photo', {
        'players': [
          {'team': 'home', 'number': '34'},
        ],
        'verb': 'Skates',
        'timing': '1st',
        'photo': photo,
        'advance': false,
        'save': false,
      });

  Future<ConnectorToolResult> wait(
    CaptionV2Controller c, {
    String? photo,
    String? note,
    int seconds = 3,
  }) =>
      c.handleConnectorTool('wait_for_photographer', {
        if (photo != null) 'photo': photo,
        if (note != null) 'note': note,
        'seconds': seconds,
      });

  test('start, caption, the photographer saves, the next photo comes back',
      () async {
    final w = _FakeWriter();
    final c = await hockey(w);
    expect((_json(await wait(c))['open'] as Map)['photo'], 'p1.jpg');

    final done = _json(await caption(c, 'p1.jpg'))['captioned'] as Map;
    expect(done['saved'], isFalse);
    expect(done['save_note'], contains('photographer saves it'));
    expect(w.written, isEmpty, reason: 'save: false even with saving on');
    expect(c.currentPath, '/p1.jpg');

    var answered = false;
    final waiting = wait(c, photo: 'p1.jpg')..then((_) => answered = true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(answered, isFalse, reason: 'nothing happened yet');
    expect(c.claudeConnectorWaiting, isTrue);

    expect(await c.saveCurrent(advance: true), isTrue);
    final r = _json(await waiting);
    expect(r['previous'], {'photo': 'p1.jpg', 'saved': true});
    expect((r['open'] as Map)['photo'], 'p2.jpg');
    expect(w.written.keys, ['/p1.jpg']);
    expect(c.claudeConnectorWaiting, isFalse);
  });

  test('saving before Claude starts waiting is not missed', () async {
    final c = await hockey(_FakeWriter());
    await caption(c, 'p1.jpg');
    await c.saveCurrent(advance: true);
    expect((_json(await wait(c, photo: 'p1.jpg'))['open'] as Map)['photo'],
        'p2.jpg');
  });

  test('moving on without saving is seen, flicked-past photos are not',
      () async {
    final c = await hockey(_FakeWriter());
    await caption(c, 'p1.jpg');
    final waiting = wait(c, photo: 'p1.jpg');
    c.goToIndex(1);
    await Future<void>.delayed(const Duration(milliseconds: 8));
    c.goToIndex(2);
    final r = _json(await waiting);
    expect(r['previous'], {'photo': 'p1.jpg', 'saved': false});
    expect((r['open'] as Map)['photo'], 'p3.jpg');
  });

  test('a caption never lands on the photo they moved to', () async {
    final c = await hockey(_FakeWriter());
    c.goToIndex(1);
    final r = await caption(c, 'p1.jpg');
    expect(r.isError, isTrue);
    expect(r.text, contains('moved to p2.jpg'));
    expect(c.selectedPlayers, isEmpty);
    final custom = await c.handleConnectorTool(
        'set_custom_caption', {'text': 'A detail', 'photo': 'p1.jpg'});
    expect(custom.isError, isTrue);
  });

  test('a photo the photographer is captioning is left to them', () async {
    final c = await hockey(_FakeWriter());
    c.goToIndex(1);
    c.selectPlayer(c.homeRoster.first, isHome: true);
    expect(_json(await wait(c, photo: 'p1.jpg', seconds: 1))['waiting'], true);
  });

  test('a photo Claude cannot caption: stays put and shows why', () async {
    final c = await hockey(_FakeWriter());
    final r =
        await wait(c, photo: 'p1.jpg', note: 'no readable number', seconds: 1);
    expect(_json(r)['waiting'], true);
    expect(c.currentPath, '/p1.jpg');
    expect(c.claudeNoteForCurrentPhoto, 'no readable number');
    c.goToIndex(1);
    expect(c.claudeNoteForCurrentPhoto, isNull);
  });

  test('says done once every photo is saved', () async {
    final c = await hockey(_FakeWriter(), photos: 1);
    await caption(c, 'p1.jpg');
    final waiting = wait(c, photo: 'p1.jpg');
    await c.saveCurrent(advance: true);
    // The photo reloads with its byline, which the app reads from the file.
    c.photographerName = 'Mark Blinch';
    expect(_json(await waiting)['done'], isNotNull);
  });

  test('pausing ends the wait; a newer wait ends an older one', () async {
    final c = await hockey(_FakeWriter());
    final older = wait(c, photo: 'p1.jpg');
    final newer = wait(c, photo: 'p1.jpg');
    expect((await older).text, contains('newer'));
    expect(c.claudeConnectorWaiting, isTrue);
    c.setClaudeConnectorPaused(true);
    expect((await newer).text, contains('paused'));
    expect(c.claudeConnectorWaiting, isFalse);
  });
}
