import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/services/jersey_ocr_channel.dart';

JerseyOcrHit hit(String text, double? focus) =>
    JerseyOcrHit(text: text, confidence: 1, focus: focus);

void main() {
  tearDown(() => CaptionV2Controller.jerseyFocusKeepRatio = 0.7);

  test('a blurry number behind a sharp one is dropped', () {
    final kept = CaptionV2Controller.dropOutOfFocusHits([
      hit('34', 0.5),
      hit('91', 0.15),
      hit('MATTHEWS', null),
    ]);
    expect(kept.map((h) => h.text), ['34', 'MATTHEWS']);
  });

  test('a photo soft all over keeps its reads', () {
    final kept = CaptionV2Controller.dropOutOfFocusHits([
      hit('34', 0.2),
      hit('91', 0.08),
    ]);
    expect(kept, hasLength(2));
  });

  test('reads with no focus measured are kept', () {
    final kept = CaptionV2Controller.dropOutOfFocusHits([
      hit('34', null),
      hit('91', null),
    ]);
    expect(kept, hasLength(2));
  });

  test('ratio 0 turns the filter off', () {
    CaptionV2Controller.jerseyFocusKeepRatio = 0;
    final kept = CaptionV2Controller.dropOutOfFocusHits([
      hit('34', 0.5),
      hit('91', 0.1),
    ]);
    expect(kept, hasLength(2));
  });

  test('a sharp number nobody wears does not hide a player', () {
    const hits = [
      JerseyOcrHit(
          text: '25',
          confidence: 1,
          x: 0.6,
          y: 0.4,
          width: 0.03,
          height: 0.04,
          focus: 0.30),
      JerseyOcrHit(
          text: '78',
          confidence: 1,
          x: 0.1,
          y: 0.7,
          width: 0.02,
          height: 0.02,
          focus: 0.50),
    ];
    final kept = CaptionV2Controller.dropOutOfFocusHits(
      hits,
      rosterNumbers: {'25', '22'},
    );
    expect(kept.map((h) => h.text), contains('25'));
  });
}
