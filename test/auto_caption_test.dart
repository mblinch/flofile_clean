import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/verb_game_timing.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_file_class.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/effective_verb_catalog.dart';
import 'package:quick_cap/screens/caption_v2/data/iptc_caption_writer.dart';
import 'package:quick_cap/screens/caption_v2/widgets/auto_caption_notice.dart';
import 'package:quick_cap/services/mlb_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeWriter extends IptcCaptionWriter {
  final written = <String>[];

  @override
  Future<List<String>> writeCaptionToPaths({
    required List<String> paths,
    required Map<String, String> values,
  }) async {
    written.addAll(paths);
    return paths;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final matthews = Player(
    fullName: 'Auston Matthews',
    firstName: 'Auston',
    jerseyNumber: '34',
    displayName: 'Auston Matthews #34',
  );
  late EffectiveVerb verb;

  Future<CaptionV2Controller> loaded({
    double confidence = 0.9,
    bool withVerb = true,
    IptcCaptionWriter? writer,
  }) async {
    final c = CaptionV2Controller(writer: writer);
    await c.bootstrap();
    c
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..homeRoster = [matthews]
      ..photographerName = 'Test Photographer'
      ..imagePaths = ['/p1.jpg', '/p2.jpg']
      ..currentIndex = 0;
    await c.reloadVerbCatalog();
    c.captionClassByPath['/p1.jpg'] = CaptionFileClass.blank;
    verb = c.verbCatalog.byKey.values.firstWhere(
      (v) => GamePhase.values
          .every((p) => v.fitsPhase(p) == (p == GamePhase.live)),
    );
    if (withVerb) c.burstMemoryVerb = verb.key;
    c.jerseySuggestions = [
      JerseyOcrSuggestion(
        player: matthews,
        isHome: true,
        confidence: confidence,
        matchedText: '34',
        matchKind: JerseyOcrMatchKind.jersey,
      ),
    ];
    return c;
  }

  test('writes the caption, moves Pre-game to Game and asks for a check',
      () async {
    final c = await loaded();
    c.setPre(true);
    expect(c.debugWriteAutoCaption(), isTrue);
    expect(c.displayedCaption, contains('Auston Matthews'));
    expect(c.selectedVerb, verb.key);
    expect(c.gamePhase, GamePhase.live);
    expect(c.autoCaptionNeedsCheck, isTrue);
    expect(c.autoCaptionEvidence, contains('#34'));
    // Only a guess so far: nothing learned from it.
    expect(c.playerPickCount(matthews, isHome: true), 0);

    c.verifyAutoCaption();
    expect(c.autoCaptionNeedsCheck, isFalse);
    expect(c.displayedCaption, contains('Auston Matthews'));
    expect(c.playerPickCount(matthews, isHome: true), 1);
  });

  test('Undo empties the box and puts the game time back', () async {
    final c = await loaded();
    c.setPre(true);
    c.debugWriteAutoCaption();
    c.undoAutoCaption();
    expect(c.selectedPlayers, isEmpty);
    expect(c.selectedVerb, isNull);
    expect(c.preGame, isTrue);
    expect(c.autoCaptionNeedsCheck, isFalse);
  });

  test('needs a readable player and a likely verb', () async {
    expect((await loaded(confidence: 0.3)).debugWriteAutoCaption(), isFalse);
    expect((await loaded(withVerb: false)).debugWriteAutoCaption(), isFalse);
  });

  test('never replaces a file caption or the user\'s own picks', () async {
    final file = await loaded();
    file.captionClassByPath['/p1.jpg'] = CaptionFileClass.external;
    file.fileCaptionByPath['/p1.jpg'] = 'A caption already in the file.';
    expect(file.debugWriteAutoCaption(), isFalse);

    final picked = await loaded();
    picked.selectPlayer(matthews, isHome: true);
    expect(picked.debugWriteAutoCaption(), isFalse);

    final unread = await loaded();
    unread.captionClassByPath.clear();
    expect(unread.debugWriteAutoCaption(), isFalse);
  });

  test('a save as the caption appears is held, then saving verifies it',
      () async {
    final w = _FakeWriter();
    final c = await loaded(writer: w);
    c.debugWriteAutoCaption();
    final first = await c.savePaths(['/p1.jpg']);
    expect(first.succeededPaths, isEmpty);
    expect(c.statusMessage, CaptionV2Controller.autoCaptionUnseenWarning);
    expect(w.written, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 850));
    await c.savePaths(['/p1.jpg']);
    expect(w.written, ['/p1.jpg']);
    expect(c.autoCaptionNeedsCheck, isFalse);
  });

  test('leaving unverified drops the picks and the game time', () async {
    final c = await loaded();
    c.setPre(true);
    c.debugWriteAutoCaption();
    c.goToIndex(1);
    expect(c.selectedPlayers, isEmpty);
    expect(c.preGame, isTrue);
    expect(c.autoCaptionNeedsCheck, isFalse);
    c.goToIndex(0);
    expect(c.selectedPlayers, isEmpty);
  });

  test('typing a line of your own replaces it', () async {
    final c = await loaded();
    c.setSearchOpen(true);
    c.debugWriteAutoCaption();
    c.setSearchQuery('m');
    expect(c.autoCaptionNeedsCheck, isFalse);
  });

  testWidgets('the notice fits a narrow header', (tester) async {
    var verified = 0, undone = 0;
    for (final width in [330.0, 700.0]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: 36,
              child: AutoCaptionNotice(
                check: AutoCaptionCheck(
                  evidence: 'x',
                  onVerified: () => verified++,
                  onUndo: () => undone++,
                ),
              ),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('please verify'), findsOneWidget);
      await tester.tap(find.text('Verified'));
      await tester.tap(find.text('Undo'));
    }
    expect((verified, undone), (2, 2));
  });
}
