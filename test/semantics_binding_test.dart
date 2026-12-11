import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ensureSemantics enables labels while the returned handle is held',
    (tester) async {
      // Tests only: main() must not hold a handle like this. The macOS
      // engine turns semantics on when VoiceOver asks (see main.dart).
      final handle = SemanticsBinding.instance.ensureSemantics();
      expect(SemanticsBinding.instance.semanticsEnabled, isTrue);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Semantics(
            label: 'Save & Next',
            button: true,
            child: const SizedBox(width: 40, height: 20),
          ),
        ),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Save & Next'), findsOneWidget);

      handle.dispose();
    },
  );
}
