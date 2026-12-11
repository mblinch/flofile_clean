import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('opening a folder finishes only once every photo is scanned', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('flo_scan_load_');
    addTearDown(() => dir.delete(recursive: true));
    const count = 12;
    for (var i = 0; i < count; i++) {
      final file = File(p.join(dir.path, 'A-${100 + i}.jpg'));
      await file.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
      // Fresh files are held back until they finish copying.
      await file.setLastModified(DateTime(2026));
    }

    final c = CaptionV2Controller()
      ..sessionReady = true
      ..jerseyOcrEnabled = true;
    addTearDown(c.dispose);

    final scanned = <String>{};
    final progress = <double>[];
    const channel = MethodChannel('caption_writer/jersey_ocr');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'recognize') return null;
      if (c.sessionLoading) progress.add(c.sessionLoadProgress);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      scanned.add((call.arguments as Map)['path'] as String);
      return <dynamic>[];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await c.loadFolder(dir.path);

    expect(c.imagePaths, hasLength(count));
    expect(scanned, hasLength(count));
    expect(c.sessionLoading, isFalse);
    // The bar moves with the scan instead of waiting at the end.
    expect(progress, hasLength(count));
    expect(progress.first, lessThan(0.6));
    expect(progress.last, inInclusiveRange(0.75, 0.99));
  });
}
