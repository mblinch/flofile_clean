import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_formula_renderer.dart';
import 'package:quick_cap/caption_style/caption_frame.dart';
import 'package:quick_cap/caption_style/caption_template.dart';
import 'package:quick_cap/caption_style/game_info.dart';
import 'package:quick_cap/caption_style/structure_formula.dart';

void main() {
  final game = GameInfo(
    city: 'Toronto',
    region: 'Ontario',
    regionCode: 'ON',
    country: 'Canada',
    countryCode: 'CAN',
    venue: 'Scotiabank Arena',
    photographerName: 'Mark Blinch',
    agencyName: 'NHLI',
    gameDate: DateTime(2026, 12, 3),
  );
  const body = 'Auston Matthews #34 of the Toronto Maple Leafs skates '
      'during the first period';

  /// The live part of [text] according to the template's frame.
  String live(CaptionTemplate t, CreditSampleAgency agency) {
    final text = CaptionFormulaRenderer.render(
      template: t,
      game: game,
      sampleAgency: agency,
      captionOverride: body,
      sport: 'hockey',
      applyGettyNoteVariant: true,
    );
    final frame = CaptionFrame.of(
      template: t,
      game: game,
      sampleAgency: agency,
      sport: 'hockey',
    )!;
    final at = frame.locate(text);
    return text.substring(at.beforeEnd, at.afterStart).trim();
  }

  final presets = <String, (CaptionTemplate, CreditSampleAgency)>{
    'Getty': (CaptionTemplate.getty(), CreditSampleAgency.gettyImages),
    'Getty International':
        (CaptionTemplate.gettyInternational(), CreditSampleAgency.gettyImages),
    'Imagn': (CaptionTemplate.imagn(), CreditSampleAgency.imagn),
    'AP': (CaptionTemplate.ap(), CreditSampleAgency.ap),
    'CP': (CaptionTemplate.cp(), CreditSampleAgency.ap),
  };

  for (final e in presets.entries) {
    test('${e.key}: only the live sentence stays bright', () {
      expect(live(e.value.$1, e.value.$2), body);
    });
  }

  final customFormulas = <String, String>{
    'slot first': '{caption} in {city}, {country} on {month} {day}, {year}. '
        '{byline}',
    'slot last': '{city}, {country} — {month} {day}: {caption}',
    'slot alone': '{caption}',
    'credit first': '{byline} {city}: {caption} at {location}.',
    'dateline and venue': '{month} {day}, {year}; {city}; {caption} at '
        '{location}. {byline}',
  };
  for (final e in customFormulas.entries) {
    test('custom "${e.key}" template: only the live sentence stays bright',
        () {
      final t = StructureFormula.applyToTemplate(
        CaptionTemplate.custom(),
        e.value,
      );
      expect(live(t, CreditSampleAgency.gettyImages), body);
    });
  }

  group('locate leaves non-template captions alone', () {
    final frame = CaptionFrame.of(
      template: CaptionTemplate.gettyInternational(),
      game: game,
      sampleAgency: CreditSampleAgency.gettyImages,
      sport: 'hockey',
    )!;

    test('hand-edited dateline is not dimmed', () {
      const text = 'Toronto — Auston Matthews skates. (Photo by Someone)';
      final at = frame.locate(text);
      expect(at.beforeEnd, 0);
    });

    test('freeform text with no template parts is not dimmed', () {
      const text = 'Fans arrive early before puck drop.';
      final at = frame.locate(text);
      expect(at.beforeEnd, 0);
      expect(at.afterStart, text.length);
    });

    test('template text with an empty slot is not dimmed at all', () {
      final text = '${frame.before}${frame.after}';
      final at = frame.locate(text);
      expect(at.beforeEnd, 0);
      expect(at.afterStart, text.length);
    });
  });
}
