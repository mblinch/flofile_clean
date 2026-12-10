import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:quick_cap/screens/caption_v2/data/ftp_history.dart';
import 'package:quick_cap/screens/caption_v2/widgets/ftp_history_dialog.dart';
import 'package:quick_cap/theme/ff_tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, String path) async {
  final f = File(path);
  if (!f.existsSync()) return;
  await (FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
      .load();
}

Future<void> _open(WidgetTester tester, CaptionV2Controller c, String name) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(extensions: [FfTokens.dark]),
    home: Scaffold(
      backgroundColor: FfTokens.nocturneBg,
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showFtpHistoryDialog(context, c),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  // Thumbnails of files that don't exist keep loading, so don't wait to
  // settle: let the open animation finish instead.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage('assets/images/loading_rocket.png'),
      tester.element(find.byType(Dialog).evaluate().isEmpty
          ? find.text('FTP history')
          : find.byType(Dialog)),
    );
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final dir = Platform.environment['FTP_SNAP_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final ro = tester.renderObject(find.byType(MaterialApp)).owner!.rootNode!
        as RenderView;
    final layer = ro.debugLayer! as OffsetLayer;
    final img = await layer.toImage(Offset.zero & (ro.size * 2), pixelRatio: 1);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    await _font('Inter', 'fonts/Inter-Variable.ttf');
    final home = Platform.environment['HOME'];
    const pkg = '.pub-cache/hosted/pub.dev/phosphor_icons-3.0.1/lib/fonts';
    await _font('packages/phosphor_icons/PhosphorRegular', '$home/$pkg/Phosphor.ttf');
  });

  testWidgets('history header shows rocket and summary', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final c = CaptionV2Controller();
    c.ftpSessionId = 's1';
    final now = DateTime(2026, 12, 6, 19, 46);
    c.ftpHistory.addAll([
      for (var i = 0; i < 3; i++)
        FtpHistoryEntry(at: now.subtract(Duration(minutes: i)), fileName: 'MDB-20261203-77653608$i.jpg',
            path: '/shoot/$i.jpg', profile: 'Photoshelter', success: i != 1,
            error: i == 1 ? 'Connection to ftp.photoshelter.com dropped.' : null, sessionId: 's1'),
    ]);
    await _open(tester, c, 'history');
    // The summary is three parts: a sent pill, a failed pill, the profile.
    expect(find.text('2 sent'), findsOneWidget);
    expect(find.text('1 failed'), findsOneWidget);
    expect(find.text('to Photoshelter'), findsOneWidget);
  });

  testWidgets('empty history shows big rocket', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final c = CaptionV2Controller();
    await _open(tester, c, 'history_empty');
    expect(find.text('No uploads yet'), findsOneWidget);
  });
}
