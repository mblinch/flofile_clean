// Re-scores a saved detection run without Vision. Skipped unless both
// variables are set:
//
//   DETECTION_REPLAY_ROOT=<game folder or test-set folder>
//   DETECTION_REPLAY_HITS=<earlier report>/hits.json
//   flutter test test/detection_replay_test.dart
//
// Use it to try a ranking or matching change in seconds.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/dev/detection_test/detection_test_runner.dart';
import 'package:quick_cap/dev/detection_test/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final root = Platform.environment['DETECTION_REPLAY_ROOT'] ?? '';
  final hits = Platform.environment['DETECTION_REPLAY_HITS'] ?? '';
  final maxChips =
      int.tryParse(Platform.environment['DETECTION_REPLAY_MAX_CHIPS'] ?? '');

  test('replay a saved detection run', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final result = await runDetectionTest(
      rootPath: root,
      backend: ReplayDetectionBackend(hits),
      settings: DetectionSettings(
        maxChips: maxChips ?? const DetectionSettings().maxChips,
      ),
      appBuild: 'replay',
      // Replays never land beside the real runs, so compare.md stays honest.
      reportsRootOverride: Platform.environment['DETECTION_REPLAY_OUT'] ??
          '${Directory.systemTemp.path}/flofile_detection_replay',
    );
    // ignore: avoid_print
    print(result.summaryMarkdown.split('## Per game').first);
    // ignore: avoid_print
    print('report: ${result.reportDir}');
  },
      skip: root.isEmpty || hits.isEmpty,
      timeout: const Timeout(Duration(minutes: 10)));
}
