import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/verb_label_from_caption.dart';

const _dateline = 'TORONTO, ON - DECEMBER 1: ';
const _credit = ' (Photo by Mark Blinch/NHLI via Getty Images)';

String _caption(String body) => '$_dateline$body$_credit';

void main() {
  final hockey = VerbCaptionLabeler('hockey');

  test('reads the verb from the default wording', () {
    final r = hockey.label(_caption(
      'Auston Matthews #34 of the Toronto Maple Leafs skates against the '
      'Florida Panthers during the first period of an NHL game',
    ));
    expect(r.label?.verb, 'Skates');
    expect(r.skip, isNull);
  });

  test('real-world wording through aliases', () {
    final r = hockey.label(_caption(
      'Joseph Woll #60 of the Toronto Maple Leafs makes a glove save against '
      'the Boston Bruins during the second period of an NHL game',
    ));
    expect(r.label?.verb, 'Saves');
  });

  test('celebration resolved from the rest of the caption', () {
    final r = hockey.label(_caption(
      'William Nylander #88 of the Toronto Maple Leafs celebrates his goal '
      'against the Ottawa Senators during the third period of an NHL game',
    ));
    expect(r.label?.verb, 'Celebrates a Goal');
  });

  test('sport check is skipped when the app knows the sport', () {
    const body = 'A player skates against the visitors during the game';
    expect(hockey.label(_caption(body)).skip, VerbLabelSkip.sportUnclear);
    expect(
      hockey.label(_caption(body), checkSport: false).label?.verb,
      'Skates',
    );
  });

  test('no caption and no verb are reported', () {
    expect(hockey.label('').skip, VerbLabelSkip.noCaption);
    expect(
      hockey.label(_caption('Fans in the stands during an NHL game')).skip,
      VerbLabelSkip.noVerb,
    );
  });
}
