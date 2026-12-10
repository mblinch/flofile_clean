import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/voice_print.dart';

void main() {
  final rnd = math.Random(7);
  List<double> around(List<double> centre, double noise) =>
      [for (final v in centre) v + (rnd.nextDouble() * 2 - 1) * noise];

  final me = List<double>.generate(38, (i) => math.sin(i * 0.7) * 6);
  final other = List<double>.generate(38, (i) => math.cos(i * 0.4) * 6);

  VoicePrintProfile enroll([VoiceIdStrictness s = VoiceIdStrictness.normal]) =>
      VoicePrintProfile(
        samples: [for (var i = 0; i < 6; i++) around(me, 0.5)],
        sampleFrames: List.filled(6, 300),
        strictness: s,
      );

  test('my voice matches, another voice does not', () {
    final p = enroll();
    for (var i = 0; i < 20; i++) {
      expect(p.match(around(me, 0.5), 300).isYou, isTrue);
      expect(p.match(around(other, 0.5), 300).isYou, isFalse);
    }
  });

  test('too little speech is left to the caller', () {
    final m = enroll().match(around(other, 0.5), 5);
    expect(m.tooShort, isTrue);
  });

  test('short phrases get more room', () {
    final p = enroll(VoiceIdStrictness.strict);
    final long = p.match(around(me, 0.5), 300);
    final short = p.match(around(me, 0.5), 40);
    expect(short.limit, greaterThan(long.limit));
  });

  test('round-trips through JSON', () {
    final p = enroll(VoiceIdStrictness.loose).copyWith(enabled: false);
    final back = VoicePrintProfile.fromJson(p.toJson())!;
    expect(back.enabled, isFalse);
    expect(back.strictness, VoiceIdStrictness.loose);
    expect(back.samples.length, 6);
  });
}
