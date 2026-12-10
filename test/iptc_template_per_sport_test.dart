import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_template.dart';
import 'package:quick_cap/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const basketball = {
    'Headline': 'Dallas Wings v Toronto Tempo',
    'Stadium': 'Coca-Cola Coliseum',
    'City': 'Toronto',
    'Special Instructions': 'NBAE basketball restrictions',
    'Creator': 'Mark Blinch',
    'Credit': 'Getty Images',
    'Source': 'Getty Images North America',
  };

  test('each sport keeps its own Getty IPTC template', () async {
    SharedPreferences.setMockInitialValues({
      'iptc_wire_preset_getty': jsonEncode(basketball),
    });
    final prefs = await PreferencesService.getInstance();

    // The old one-per-wire template is basketball's: basketball keeps it all.
    final bb = await prefs.getIptcWirePreset(
      WireStyle.getty,
      sport: 'basketball',
    );
    expect(bb['Headline'], 'Dallas Wings v Toronto Tempo');
    expect(bb['Stadium'], 'Coca-Cola Coliseum');

    // Baseball starts with who made the photo, not basketball's event.
    final mlb = await prefs.getIptcWirePreset(
      WireStyle.getty,
      sport: 'baseball',
    );
    expect(mlb['Creator'], 'Mark Blinch');
    expect(mlb['Credit'], 'Getty Images');
    expect(mlb.containsKey('Headline'), isFalse);
    expect(mlb.containsKey('Stadium'), isFalse);
    expect(mlb.containsKey('City'), isFalse);
    expect(mlb.containsKey('Special Instructions'), isFalse);

    // Saving baseball leaves basketball alone, and the other way round.
    await prefs.saveIptcWirePreset(
      WireStyle.getty,
      preset: {...mlb, 'Headline': 'Chicago White Sox v Toronto Blue Jays'},
      sport: 'baseball',
    );
    expect(
      (await prefs.getIptcWirePreset(WireStyle.getty, sport: 'baseball'))[
          'Headline'],
      'Chicago White Sox v Toronto Blue Jays',
    );
    expect(
      (await prefs.getIptcWirePreset(WireStyle.getty, sport: 'basketball'))[
          'Headline'],
      'Dallas Wings v Toronto Tempo',
    );

    // The active template follows the sport.
    await prefs.syncActiveMetadataPresetFromWire(
      WireStyle.getty,
      sport: 'baseball',
    );
    final sp = await SharedPreferences.getInstance();
    final active =
        jsonDecode(sp.getString('selected_metadata_preset')!) as Map;
    expect(active['Headline'], 'Chicago White Sox v Toronto Blue Jays');

    // An emptied template stays empty.
    await prefs.saveIptcWirePreset(
      WireStyle.getty,
      preset: const {},
      sport: 'hockey',
    );
    expect(
      await prefs.getIptcWirePreset(WireStyle.getty, sport: 'hockey'),
      isEmpty,
    );
  });
}
