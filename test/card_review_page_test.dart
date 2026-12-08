import 'package:quick_cap/screens/caption_v2/mobile/mobile_camera_usb_guide.dart';
import 'package:quick_cap/screens/caption_v2/mobile/mobile_card_review_page.dart';
import 'package:quick_cap/services/card_ingest_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [320.0, 393.0, 440.0]) {
    testWidgets('review bar fits at $width', (tester) async {
      tester.view.physicalSize = Size(width * 3, 852 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final photos = [
        for (var i = 0; i < 24; i++)
          CardReviewPhoto(sourcePath: '/x/DSC0$i.JPG', name: 'DSC0$i.JPG'),
      ];
      await tester.pumpWidget(MaterialApp(
        home: MobileCardReviewPage(
          request: CardReviewRequest(
            fresh: photos,
            declined: photos.take(3).toList(),
            thumbnail: (_) async => null,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Import all (24)'), findsOneWidget);
      await tester.tap(find.text('Select none'));
      await tester.pump();
      expect(find.text('Skip all'), findsOneWidget);
      await tester.tap(find.text('DSC01.JPG'));
      await tester.pump();
      expect(find.text('Import 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Tag to FTP review says Send', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 700 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final photos = [
      for (var i = 0; i < 5; i++)
        CardReviewPhoto(sourcePath: '/x/DSC0$i.JPG', name: 'DSC0$i.JPG'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: MobileCardReviewPage(
        verb: 'Send',
        request: CardReviewRequest(
          fresh: photos,
          declined: const [],
          thumbnail: (_) async => null,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Send all (5)'), findsOneWidget);
    await tester.tap(find.text('DSC01.JPG'));
    await tester.pump();
    expect(find.text('Send 4'), findsOneWidget);
    expect(find.textContaining('Import'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera USB guide opens every brand without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 700 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: MobileCameraUsbGuide()),
      ),
    ));
    for (final brand in [
      'Sony',
      'Canon',
      'Nikon',
      'Fujifilm',
      'Panasonic Lumix',
      'Card reader',
    ]) {
      await tester.ensureVisible(find.text(brand));
      await tester.tap(find.text(brand));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('Choose MTP. Flo File then finds the camera on its own and offers to import.'), findsNothing);
  });
}
