import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/caption_style/caption_template.dart';

void main() {
  test('Getty position is off unless the user turned it on', () {
    // Off by default.
    expect(CaptionTemplate.getty().effectiveIncludePlayerPosition, isFalse);

    // An older saved Getty style never stored "off": it stays off.
    final old = CaptionTemplate.getty().toJson()
      ..remove('includePlayerPosition');
    expect(
      CaptionTemplate.fromJson(old).effectiveIncludePlayerPosition,
      isFalse,
    );

    // Turned on by the user: on, and still on after save and load.
    final on = CaptionTemplate.getty().copyWith(includePlayerPosition: true);
    expect(on.effectiveIncludePlayerPosition, isTrue);
    expect(
      CaptionTemplate.fromJson(on.toJson()).effectiveIncludePlayerPosition,
      isTrue,
    );
  });
}
