// Developer-only: jersey detection test harness. Debug builds only.
//
// Entry points: the headless run (`--dart-define=DETECTION_TEST=<folder>` or
// the FLOFILE_DETECTION_TEST environment variable), the Admin "Run detection
// test…" dialog, and the Admin "Export roster for testing" action.
//
// Every entry point returns at once unless [kDebugMode], so none of this is
// reachable in a release build.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../screens/caption_v2/data/caption_v2_controller.dart';
import '../../services/admin_service.dart';
import '../../services/jersey_ocr_channel.dart';
import '../../theme/ff_tokens.dart';
import 'answer_key.dart';
import 'detection_test_runner.dart';
import 'scoring.dart';

const String _defineFolder = String.fromEnvironment('DETECTION_TEST');
const String _defineMinConfidence =
    String.fromEnvironment('DETECTION_MIN_CONFIDENCE');
const String _defineMaxChips = String.fromEnvironment('DETECTION_MAX_CHIPS');
const String _defineLongEdge = String.fromEnvironment('DETECTION_LONG_EDGE');
const String _defineEngine = String.fromEnvironment('DETECTION_ENGINE');

const String _prefFolder = 'dev_detection_test_folder';

/// The Admin menu items show only in debug builds, on macOS, for an admin.
bool get detectionTestAvailable =>
    kDebugMode &&
    JerseyOcrChannel.supported &&
    AdminService.isActuallyAdminSync();

String _option(String define, String envName) =>
    define.isNotEmpty ? define : (Platform.environment[envName] ?? '').trim();

Future<String> _appBuildLabel() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return '${info.version}+${info.buildNumber} (debug)';
  } catch (_) {
    return 'unknown (debug)';
  }
}

/// Runs the test and quits when a test folder was given at launch.
/// Returns normally (doing nothing) otherwise.
Future<void> maybeRunHeadlessDetectionTest() async {
  if (!kDebugMode) return;
  final folder = _option(_defineFolder, 'FLOFILE_DETECTION_TEST');
  if (folder.isEmpty) return;

  // Something calm in the window while the run goes.
  runApp(const ColoredBox(
    color: Color(0xFF0B0E10),
    child: Center(
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          'Running jersey detection test…',
          style: TextStyle(color: Color(0xFF959AA0), fontSize: 14),
        ),
      ),
    ),
  ));

  var code = 0;
  try {
    if (!JerseyOcrChannel.supported) {
      throw StateError('The detection test needs macOS (Vision).');
    }
    const defaults = DetectionSettings();
    final minConf =
        _option(_defineMinConfidence, 'FLOFILE_DETECTION_MIN_CONFIDENCE');
    final maxChips = _option(_defineMaxChips, 'FLOFILE_DETECTION_MAX_CHIPS');
    final longEdge = _option(_defineLongEdge, 'FLOFILE_DETECTION_LONG_EDGE');
    final engine = _option(_defineEngine, 'FLOFILE_DETECTION_ENGINE');
    final settings = DetectionSettings(
      minConfidence: double.tryParse(minConf) ?? defaults.minConfidence,
      maxChips: int.tryParse(maxChips) ?? defaults.maxChips,
      longEdge: int.tryParse(longEdge) ?? defaults.longEdge,
      engine: engine.isEmpty ? defaults.engine : engine,
    );
    stdout.writeln('[detection-test] folder: $folder');
    // Re-scores an earlier run's saved reads in seconds, without Vision.
    final replay = _option('', 'FLOFILE_DETECTION_REPLAY');
    final focusRatio = double.tryParse(
        Platform.environment['FLOFILE_DETECTION_FOCUS_RATIO'] ?? '');
    if (focusRatio != null) {
      CaptionV2Controller.jerseyFocusKeepRatio = focusRatio;
      stdout.writeln('[detection-test] focus ratio: $focusRatio');
    }
    var lastShown = -1;
    final result = await runDetectionTest(
      rootPath: folder,
      settings: settings,
      backend: replay.isEmpty
          ? const VisionDetectionBackend()
          : ReplayDetectionBackend(replay),
      appBuild: await _appBuildLabel(),
      onProgress: (done, total, label) {
        if (done == lastShown || (done % 25 != 0 && done != total)) return;
        lastShown = done;
        stdout.writeln('[detection-test] $done / $total  $label');
      },
    );
    stdout
      ..writeln()
      ..writeln(result.summaryMarkdown)
      ..writeln('[detection-test] report: ${result.reportDir}');
    if (result.comparedTo != null) {
      stdout.writeln('[detection-test] compared to: ${result.comparedTo}');
    }
  } catch (e, st) {
    stderr
      ..writeln('[detection-test] FAILED: $e')
      ..writeln(st);
    code = 1;
  }
  await stdout.flush();
  await stderr.flush();
  exit(code);
}

// ---------------------------------------------------------------------------
// Admin: Export roster for testing
// ---------------------------------------------------------------------------

const Map<String, String> _sportLeague = {
  'hockey': 'NHL',
  'baseball': 'MLB',
  'basketball': 'NBA',
  'wnba': 'WNBA',
  'football': 'NFL',
  'soccer': 'MLS',
};

/// Writes the session's loaded rosters to `roster.json` in a chosen folder.
Future<void> exportRosterForTesting(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  if (!kDebugMode) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));

  if (controller.homeRoster.isEmpty && controller.awayRoster.isEmpty) {
    say('No rosters are loaded in this session.');
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  final dir = await FilePicker.platform.getDirectoryPath(
    dialogTitle: 'Choose the game folder for roster.json',
    initialDirectory: prefs.getString(_prefFolder),
  );
  if (dir == null || dir.isEmpty) return;

  final sport = controller.sport.trim().toLowerCase();
  final roster = TestGameRoster(
    home: controller.homeRoster,
    visitor: controller.awayRoster,
    homeTeam: controller.homeTeam,
    visitorTeam: controller.awayTeam,
    homeAbbr: controller.homeAbbr,
    visitorAbbr: controller.awayAbbr,
    sport: sport,
    league: _sportLeague[sport] ?? '',
  );
  final file = File(p.join(dir, 'roster.json'));
  if (file.existsSync()) {
    if (!context.mounted) return;
    final replace = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Replace roster.json?'),
        content: Text('${file.path} already exists.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (replace != true) return;
  }
  try {
    file.writeAsStringSync(roster.toPrettyJson());
    say('Wrote ${roster.home.length} home and ${roster.visitor.length} '
        'visitor players to ${file.path}');
  } catch (e) {
    say('Could not write roster.json: $e');
  }
}

// ---------------------------------------------------------------------------
// Admin: Run detection test…
// ---------------------------------------------------------------------------

Future<void> showDetectionTestDialog(BuildContext context) async {
  if (!kDebugMode) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _DetectionTestDialog(),
  );
}

class _DetectionTestDialog extends StatefulWidget {
  const _DetectionTestDialog();

  @override
  State<_DetectionTestDialog> createState() => _DetectionTestDialogState();
}

class _DetectionTestDialogState extends State<_DetectionTestDialog> {
  static const _defaults = DetectionSettings();
  final _minConf = TextEditingController(
    text: _defaults.minConfidence.toStringAsFixed(2),
  );
  final _maxChips = TextEditingController(text: '${_defaults.maxChips}');
  final _longEdge = TextEditingController(text: '${_defaults.longEdge}');

  String? _folder;
  bool _running = false;
  int _done = 0;
  int _total = 0;
  String _label = '';
  String? _error;
  DetectionRunResult? _result;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() => _folder = prefs.getString(_prefFolder));
    });
  }

  @override
  void dispose() {
    _minConf.dispose();
    _maxChips.dispose();
    _longEdge.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose a game folder, or the folder that holds them',
      initialDirectory: _folder,
    );
    if (dir == null || dir.isEmpty || !mounted) return;
    setState(() => _folder = dir);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefFolder, dir);
  }

  Future<void> _run() async {
    final folder = _folder;
    if (folder == null || _running) return;
    setState(() {
      _running = true;
      _error = null;
      _result = null;
      _done = 0;
      _total = 0;
    });
    try {
      final result = await runDetectionTest(
        rootPath: folder,
        settings: DetectionSettings(
          minConfidence:
              double.tryParse(_minConf.text.trim()) ?? _defaults.minConfidence,
          maxChips: int.tryParse(_maxChips.text.trim()) ?? _defaults.maxChips,
          longEdge: int.tryParse(_longEdge.text.trim()) ?? _defaults.longEdge,
        ),
        appBuild: await _appBuildLabel(),
        onProgress: (done, total, label) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
            _label = label;
          });
        },
      );
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _open(String path) => Process.run('/usr/bin/open', [path]);

  @override
  Widget build(BuildContext context) {
    final tx = FfTokens.nocturneTx;
    final t2 = FfTokens.nocturneT2;
    TextStyle style(double size, Color color, [FontWeight? w]) => TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: size,
          color: color,
          fontWeight: w ?? FontWeight.w500,
        );

    Widget field(String label, TextEditingController c) => Expanded(
          child: TextField(
            controller: c,
            enabled: !_running,
            style: style(13, tx),
            decoration: InputDecoration(
              labelText: label,
              labelStyle: style(12, t2),
              isDense: true,
            ),
          ),
        );

    final result = _result;
    final m = result?.metrics;
    return AlertDialog(
      backgroundColor: FfTokens.nocturneEl,
      title: Text('Run detection test', style: style(16, tx, FontWeight.w600)),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _folder ?? 'No folder chosen',
                    style: style(12, _folder == null ? t2 : tx),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ),
                TextButton(
                  onPressed: _running ? null : _pickFolder,
                  child: const Text('Choose folder…'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                field('Minimum confidence', _minConf),
                const SizedBox(width: 12),
                field('Max suggestions', _maxChips),
                const SizedBox(width: 12),
                field('Image long edge (px)', _longEdge),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Starts at the values the app uses. Photos are only read.',
              style: style(11, t2),
            ),
            if (_running) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _total == 0 ? null : _done / _total,
              ),
              const SizedBox(height: 6),
              Text(
                '$_done / $_total  $_label',
                style: style(11, t2),
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, style: style(12, FfTokens.danger)),
            ],
            if (result != null && m != null) ...[
              const SizedBox(height: 16),
              Text(
                '${m.scored} scored, ${m.excluded} excluded',
                style: style(12, t2),
              ),
              const SizedBox(height: 4),
              Text(
                'Top-1 ${pct(m.top1Rate)}   Hit ${pct(m.hitRate)}   '
                'No suggestion ${pct(m.noneRate)}   '
                'Avg ${ms(m.avgDetectMs)} ms',
                style: style(13, tx),
              ),
              const SizedBox(height: 4),
              Text(
                'Wrong player suggested: ${pct(m.wrongRate)} '
                '(${m.wrong} of ${m.scored})',
                style: style(
                  13,
                  m.wrong > 0 ? FfTokens.danger : tx,
                  FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: () =>
                        _open(p.join(result.reportDir, 'wrong-player.html')),
                    child: const Text('Open wrong-player.html'),
                  ),
                  TextButton(
                    onPressed: () =>
                        _open(p.join(result.reportDir, 'summary.md')),
                    child: const Text('Open summary.md'),
                  ),
                  TextButton(
                    onPressed: () => _open(result.reportDir),
                    child: const Text('Show report folder'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _running ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: (_running || _folder == null) ? null : _run,
          child: Text(_result == null ? 'Run' : 'Run again'),
        ),
      ],
    );
  }
}
