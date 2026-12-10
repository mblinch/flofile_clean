import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_formula_renderer.dart';
import 'package:quick_cap/caption_style/caption_template.dart';

void main() {
  test('preview subject never clashes with the borrowed action', () {
    const tor = 'Toronto Maple Leafs', fla = 'Florida Panthers';
    const players = [
      CaptionPreviewPlayer(tor, 'D', 'Jake McCabe', 22, fla),
      CaptionPreviewPlayer(tor, 'C', 'Nick Paul', 20, fla),
      CaptionPreviewPlayer(fla, 'C', 'Aleksander Barkov', 16, tor),
      CaptionPreviewPlayer(fla, 'D', 'Aaron Ekblad', 5, tor),
    ];
    for (var seed = 0; seed < 200; seed++) {
      final s = CaptionFormulaRenderer.randomSinglePlayerCaption(
        CaptionTemplate.getty(),
        seed: seed,
        previewPlayers: players,
        previewActions: const [
          'fights against Aleksander Barkov #16 of the Florida Panthers',
        ],
        sport: 'hockey',
      );
      expect('Aleksander Barkov'.allMatches(s).length, 1, reason: s);
      expect(s.startsWith('Aaron Ekblad'), isFalse, reason: s);
    }
  });
}
