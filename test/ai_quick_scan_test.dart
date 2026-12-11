import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/caption_v2_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('quick scan splits the shoot at long gaps', () {
    SharedPreferences.setMockInitialValues({});
    final c = CaptionV2Controller();
    final start = DateTime(2026, 12, 3, 19, 0);
    // Warm-ups, then two periods with an 18 minute intermission.
    final times = <String, DateTime>{
      '/g/A-1.jpg': start,
      '/g/A-2.jpg': start.add(const Duration(minutes: 2)),
      '/g/A-3.jpg': start.add(const Duration(minutes: 40)),
      '/g/A-4.jpg': start.add(const Duration(minutes: 45)),
      '/g/A-5.jpg': start.add(const Duration(minutes: 70)),
    };
    c.imagePaths = times.keys.toList();
    c.captureByPath.addAll(times);

    final scan = c.aiQuickScan();

    expect(scan.summary, contains('5 photos'));
    expect(scan.summary, contains('3 shooting blocks'));
    expect(scan.timeline, contains('Block 1: 19:00–19:02, 2 photos'));
    expect(scan.timeline, contains('(38 minute gap)'));
    expect(scan.timeline, contains('Block 3: 20:10–20:10, 1 photo'));
  });

  test('quick scan with no capture times gives no timeline', () {
    SharedPreferences.setMockInitialValues({});
    final c = CaptionV2Controller();
    c.imagePaths = ['/g/A-1.jpg'];
    final scan = c.aiQuickScan();
    expect(scan.timeline, isNull);
    expect(scan.summary, contains('1 photo'));
  });
}
