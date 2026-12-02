import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_formula_renderer.dart';
import 'package:quick_cap/caption_style/caption_style_catalog.dart';
import 'package:quick_cap/caption_style/caption_template.dart';
import 'package:quick_cap/caption_style/game_info.dart';
import 'package:quick_cap/caption_style/team_home_place.dart';

void main() {
  test('resolveGettyForGame switches to International outside the US', () {
    final place = teamHomePlace('Toronto Maple Leafs');
    expect(place, isNotNull);
    final game = GameInfo(
      city: place!.city,
      region: place.region,
      regionCode: place.regionCode,
      country: place.country,
      countryCode: place.countryCode,
    );
    expect(CaptionFormulaRenderer.isUnitedStatesGame(game), isFalse);

    final catalog = CaptionStyleCatalog.forTerritoryTest(
      gettyWireDefault: CaptionTemplate.getty().copyWith(
        segmentOrder: const [
          CaptionSegment.city,
          CaptionSegment.punctuation,
          CaptionSegment.state,
          CaptionSegment.punctuation,
          CaptionSegment.caption,
        ],
        punctuationSnippets: const [', ', ' - '],
      ),
      gettyIntlWireDefault: CaptionTemplate.gettyInternational().copyWith(
        segmentOrder: const [
          CaptionSegment.city,
          CaptionSegment.punctuation,
          CaptionSegment.country,
          CaptionSegment.punctuation,
          CaptionSegment.caption,
        ],
        punctuationSnippets: const [', ', ' - '],
      ),
    );

    final resolved = catalog.resolveGettyForGame(
      active: CaptionTemplate.getty(),
      game: game,
      activeToken: CaptionStyleCatalog.tokGetty,
    );
    expect(resolved.wireStyle, WireStyle.gettyInternational);

    final caption = CaptionFormulaRenderer.render(
      template: resolved,
      game: game,
      captionOverride: 'skates',
      sampleAgency: CreditSampleAgency.gettyImages,
    );
    expect(caption.toUpperCase(), contains('TORONTO'));
    expect(caption.toUpperCase(), contains('CANADA'));
    expect(caption.toUpperCase(), isNot(contains('ONTARIO')));

    final usaLocked = CaptionFormulaRenderer.render(
      template: CaptionTemplate.getty(),
      game: game,
      captionOverride: 'skates',
      sampleAgency: CreditSampleAgency.gettyImages,
    );
    expect(usaLocked.toUpperCase(), contains('ONTARIO'));
    expect(usaLocked.toUpperCase(), isNot(contains('CANADA')));
  });
}
