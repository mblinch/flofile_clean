import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/verb_game_timing.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/effective_verb_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<CaptionV2Controller> loaded() async {
    final c = CaptionV2Controller();
    await c.bootstrap();
    c
      ..sport = 'hockey'
      ..homeTeam = 'Toronto Maple Leafs'
      ..awayTeam = 'Florida Panthers'
      ..imagePaths = ['/p1.jpg']
      ..currentIndex = 0;
    await c.reloadVerbCatalog();
    return c;
  }

  EffectiveVerb only(CaptionV2Controller c, GamePhase phase) =>
      c.verbCatalog.byKey.values.firstWhere(
        (v) => GamePhase.values.every((p) => v.fitsPhase(p) == (p == phase)),
      );

  test('a suggested game verb moves Pre-game to Game', () async {
    final c = await loaded();
    final verb = only(c, GamePhase.live);
    c.setPre(true);
    c.selectVerb(verb.key);
    expect(c.selectedVerb, isNull, reason: 'a list pick stays blocked');

    final before = c.timingState;
    c.selectSuggestedVerb(verb);
    expect(c.selectedVerb, verb.key);
    expect(c.gamePhase, GamePhase.live);

    c.restoreTimingState(before);
    expect(c.gamePhase, GamePhase.pre);
  });

  test('a suggested game verb keeps the period already picked', () async {
    final c = await loaded();
    final verb = only(c, GamePhase.live);
    c.setInning(3);
    c.selectSuggestedVerb(verb);
    expect(c.inning, 3);
    expect(c.timingPicked, isTrue);
  });

  test('a suggested pre-game verb moves Game to Pre-game', () async {
    final c = await loaded();
    final verb = only(c, GamePhase.pre);
    c.setInning(1);
    c.selectSuggestedVerb(verb);
    expect(c.selectedVerb, verb.key);
    expect(c.gamePhase, GamePhase.pre);
  });
}
