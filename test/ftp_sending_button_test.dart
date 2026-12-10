import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'package:quick_cap/screens/caption_v2/widgets/transmit_dock.dart';
import 'package:quick_cap/theme/ff_tokens.dart';

Future<void> _loadFont(String family, String path) async {
  final file = File(path);
  if (!file.existsSync()) return;
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  await loader.load();
}

Widget _row({
  required double width,
  bool active = true,
  bool stopping = false,
  double progress = 0.42,
  int index = 2,
  int total = 5,
  VoidCallback? onStop,
  VoidCallback? onOpen,
  GlobalKey? boundary,
  FtpInfoSummary? info,
  String? thumb,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(extensions: [FfTokens.dark]),
    home: Scaffold(
      backgroundColor: FfTokens.nocturneBg,
      body: Center(
        child: RepaintBoundary(
          key: boundary,
          child: Container(
            color: FfTokens.nocturneBg,
            padding: const EdgeInsets.all(8),
            width: width,
            child: CaptionV2ActionRow(
              onSavePrevious: () {},
              onCopy: () {},
              onPaste: () {},
              onPastePrevious: () {},
              onSaveNext: () {},
              onTransmit: () {},
              transmitLabel: 'FTP: Photoshelter',
              ftpActive: active,
              ftpProgress: progress,
              ftpBatchIndex: index,
              ftpBatchTotal: total,
              ftpStopping: stopping,
              onFtpCancel: onStop,
              onFtpProgress: onOpen,
              ftpInfo: info,
              ftpThumbPath: thumb,
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _snap(WidgetTester tester, GlobalKey key, String name) async {
  final dir = Platform.environment['FTP_SNAP_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  _overflowProbe();
  _toolLabelsProbe();
  setUpAll(() async {
    await _loadFont('Inter', 'fonts/Inter-Variable.ttf');
    final home = Platform.environment['HOME'];
    const pkg = '.pub-cache/hosted/pub.dev/phosphor_icons-3.0.1/lib/fonts';
    await _loadFont(
        'packages/phosphor_icons/PhosphorRegular', '$home/$pkg/Phosphor.ttf');
    await _loadFont(
        'packages/phosphor_icons/PhosphorBold', '$home/$pkg/Phosphor-Bold.ttf');
  });

  testWidgets('sending: shows progress label and stop works', (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var stopped = 0;
    var opened = 0;
    final key = GlobalKey();
    await tester.pumpWidget(_row(
      width: 1100,
      boundary: key,
      onStop: () => stopped++,
      onOpen: () => opened++,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Sending 2 of 5 · 42%'), findsOneWidget);
    await _snap(tester, key, 'sending');

    await tester.tap(find.bySemanticsLabel('Stop upload'));
    expect(stopped, 1);
    await tester.tap(find.text('Sending 2 of 5 · 42%'));
    expect(opened, 1);
  });

  testWidgets('sending shows the uploading photo thumbnail', (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final thumb = Platform.environment['FTP_THUMB'] ??
        File('assets/images/loading_rocket.png').absolute.path;
    await tester.pumpWidget(
        _row(width: 1100, boundary: key, onStop: () {}, thumb: thumb));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ClipRRect), findsWidgets);
    expect(find.text('Sending 2 of 5 · 42%'), findsOneWidget);
    await _snap(tester, key, 'sending_thumb');
    await tester.pumpWidget(_row(
        width: 870,
        boundary: key,
        onStop: () {},
        thumb: thumb,
        info: const FtpInfoSummary(
            profile: 'Photoshelter', sent: 6, toSend: 67, failed: 0)));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _snap(tester, key, 'bar870_sending_thumb');
  });

  testWidgets('single photo shows just the percent', (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _row(width: 1100, progress: 0.7, index: 1, total: 1, onStop: () {}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sending · 70%'), findsOneWidget);
  });

  testWidgets('stopping: label changes and stop is inert', (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var stopped = 0;
    final key = GlobalKey();
    await tester.pumpWidget(_row(
      width: 1100,
      stopping: true,
      boundary: key,
      onStop: () => stopped++,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Stopping…'), findsWidgets);
    await _snap(tester, key, 'stopping');
    await tester.tap(find.bySemanticsLabel('Stop upload'), warnIfMissed: false);
    expect(stopped, 0);
  });

  testWidgets('narrow bar uses the short label', (tester) async {
    tester.view.physicalSize = const Size(1400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(_row(width: 640, boundary: key, onStop: () {}));
    await tester.pumpAndSettle();
    expect(find.text('2/5 · 42%'), findsOneWidget);
    await _snap(tester, key, 'narrow');
  });

  testWidgets('idle: regular FTP button, no stop', (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(_row(width: 1100, active: false, boundary: key));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Stop upload'), findsNothing);
    expect(find.text('FTP'), findsOneWidget);
    await _snap(tester, key, 'idle');
  });

  testWidgets('info box: profile, counts, and FTP button without profile',
      (tester) async {
    tester.view.physicalSize = const Size(2400, 400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var opened = 0;
    const info = FtpInfoSummary(
      profile: 'Photoshelter',
      sent: 12,
      toSend: 3,
      failed: 1,
    );
    final key = GlobalKey();
    await tester.pumpWidget(_row(
      width: 1100,
      active: false,
      boundary: key,
      info: FtpInfoSummary(
        profile: info.profile,
        sent: info.sent,
        toSend: info.toSend,
        failed: info.failed,
        onTap: () => opened++,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('FTP: Photoshelter', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('12 sent', findRichText: true), findsOneWidget);
    expect(find.textContaining('1 failed', findRichText: true), findsOneWidget);
    expect(find.text('FTP'), findsOneWidget);
    await _snap(tester, key, 'info_idle');
    await tester
        .tap(find.textContaining('FTP: Photoshelter', findRichText: true));
    expect(opened, 1);
    // The info box's history chip is an icon now (the word "History" is the
    // caption-history tool); tapping it opens FTP history too.
    expect(find.text('History'), findsOneWidget);
    await tester
        .tap(find.byIcon(PhosphorIconsRegular.clockCounterClockwise).last);
    expect(opened, 2);

    await tester.pumpWidget(_row(
        width: 1100,
        boundary: key,
        onStop: () {},
        info: const FtpInfoSummary(
            profile: 'Photoshelter', sent: 12, toSend: 3, failed: 0)));
    await tester.pumpAndSettle();
    // The failed count is always shown now, as a quiet "0 failed".
    expect(find.textContaining('0 failed', findRichText: true), findsOneWidget);
    await _snap(tester, key, 'info_sending');
  });
}

void _toolLabelsProbe() {
  // 880 = 1280×800 "looks like" display; 1400 = wider window.
  for (final w in [880.0, 1100.0, 1400.0]) {
    testWidgets('full tool labels fit at $w with FTP info', (tester) async {
      tester.view.physicalSize = const Size(3000, 400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(_row(
        width: w,
        active: false,
        boundary: key,
        info: FtpInfoSummary(
            profile: 'Photoshelter',
            sent: 14,
            toSend: 59,
            failed: 0,
            onTap: () {}),
      ));
      await tester.pumpAndSettle();
      // At 880 the tools drop to their short labels so the info box fits.
      expect(find.text(w < 1000 ? 'Last' : 'Paste last'), findsOneWidget);
      expect(find.textContaining('FTP: Photoshelter', findRichText: true),
          findsOneWidget);
      await _snap(tester, key, 'tools_${w.toInt()}');
    });
  }
}

void _overflowProbe() {
  for (final w in [700.0, 760.0, 820.0, 870.0, 940.0, 1000.0]) {
    testWidgets('no overflow at $w while sending with info', (tester) async {
      tester.view.physicalSize = const Size(2400, 400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(_row(
        width: w,
        boundary: key,
        onStop: () {},
        thumb: '/nonexistent/x.jpg',
        info: FtpInfoSummary(
            profile: 'Photoshelter',
            sent: 6,
            toSend: 67,
            failed: 1,
            onTap: () {}),
      ));
      // Thumb never loads (missing file), so its spinner keeps animating.
      await tester.pump(const Duration(seconds: 1));
      // Below ~860 the info box gives way to the sending button.
      if (w >= 870)
        expect(find.textContaining('FTP: Photoshelter', findRichText: true),
            findsOneWidget);
      if (w == 870) {
        await _snap(tester, key, 'bar870_sending');
        await tester.pumpWidget(_row(
          width: w,
          active: false,
          boundary: key,
          info: FtpInfoSummary(
              profile: 'Photoshelter',
              sent: 6,
              toSend: 67,
              failed: 0,
              onTap: () {}),
        ));
        await tester.pumpAndSettle();
        await _snap(tester, key, 'bar870_idle');
      }
    });
  }
}
