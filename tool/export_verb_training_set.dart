// Sorts captioned photos into one folder per verb, ready for Create ML's
// Image Classifier.
//
//   dart run tool/export_verb_training_set.dart \
//       --sport hockey --source ~/Pictures/Archive --out ~/Desktop/Training
//
// The verb is read back from the caption text, using the same default
// wording FloFile writes ("makes a save", "celebrates a goal", ...). The
// earliest verb phrase in the caption wins, so "celebrates after scoring"
// is labelled Celebrates, not Scores. Captions with no verb phrase are
// skipped.
//
// Source photos are never modified. Each exported photo is a downscaled JPEG
// copy (sips), which keeps the training set small and training fast.
//
// Also writes labels.csv (what went where and why) and skipped.csv.
//
// Captions an AI wrote (AI captioning or the Claude connector) that the
// photographer has not checked yet are left out, so a wrong verb from the
// AI is never learned. Checked AI captions and the photographer's own are
// used. --include-unchecked-ai keeps the unchecked ones too.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:quick_cap/caption_style/verb_label_from_caption.dart';

const _usage = '''
Usage: dart run tool/export_verb_training_set.dart --sport <sport> --source <dir> --out <dir> [options]

  --sport <name>        baseball, hockey, basketball, wnba or soccer
  --source <dir>        folder of captioned JPEGs (searched recursively)
  --out <dir>           where the per-verb folders go (a <sport> folder is made inside)
  --max-per-verb <n>    cap per verb, picked at random across the archive (default 600)
  --min-per-verb <n>    verbs with fewer photos are left out (default 40)
  --max-px <n>          longest side of the exported copies (default 1024)
  --folders <a,b,...>   only scan subfolders with these names (any depth up to 3,
                        case ignored), e.g. Edits,ToLeafs,Secondedit
  --flo-only            only photos whose caption was saved by FloFile in verb mode
  --include-unchecked-ai
                        also use AI-written captions the photographer has not
                        checked yet (left out by default)
  --dry-run             report counts only; copy nothing
''';

Future<void> main(List<String> argv) async {
  final args = _parseArgs(argv);
  if (args == null) {
    stderr.write(_usage);
    exitCode = 64;
    return;
  }

  final labeler = VerbCaptionLabeler(args.sport);
  if (!labeler.hasVerbs) {
    stderr.writeln('No verbs known for sport "${args.sport}".');
    exitCode = 64;
    return;
  }

  stdout.writeln('Reading captions under ${args.source} ...');
  final roots = args.folders.isEmpty
      ? [args.source]
      : await _findFolders(args.source, args.folders);
  if (roots.isEmpty) {
    stderr.writeln('No folders named ${args.folders.join(', ')} found.');
    exitCode = 1;
    return;
  }
  if (args.folders.isNotEmpty) {
    stdout.writeln('Scanning ${roots.length} matching folders.');
  }
  final all = await _readCaptions(roots);
  // The same frame is often in several delivery folders (Edits, ToLeafs).
  // Keep one copy, or it would sit in both training and validation sets.
  final seenFrames = <String>{};
  final records = [
    for (final r in all)
      if (seenFrames.add(r.path.split(Platform.pathSeparator).last
          .toLowerCase()
          .replaceAll(RegExp(r'\.jpe?g$'), '')))
        r,
  ];
  stdout.writeln('Found ${all.length} JPEGs, ${records.length} unique frames.');

  final byVerb = <String, List<_Labelled>>{};
  final skipped = <List<String>>[];
  for (final r in records) {
    if (!args.includeUncheckedAi && r.review == 'ai') {
      skipped.add([r.path, 'AI caption not checked yet', r.caption]);
      continue;
    }
    if (args.floOnly && r.floMode != 'verb') {
      skipped.add([r.path, 'not a FloFile verb caption', r.caption]);
      continue;
    }
    final result = labeler.label(r.caption);
    final label = result.label;
    if (label == null) {
      var reason = result.skip!.reason;
      if (result.skip == VerbLabelSkip.sportUnclear) {
        // Archive drives mix sports; say which one it named.
        final named = VerbCaptionLabeler.sportOf(r.caption.toLowerCase());
        if (named != null) reason = 'another sport ($named)';
      }
      skipped.add([r.path, reason, r.caption]);
      continue;
    }
    byVerb.putIfAbsent(label.verb, () => []).add(
          _Labelled(r, label.verb, label.phrase),
        );
  }

  // Cap each verb with a seeded shuffle so a single big game doesn't dominate.
  final rng = Random(7);
  final kept = <String, List<_Labelled>>{};
  final dropped = <String, int>{};
  for (final entry in byVerb.entries) {
    if (entry.value.length < args.minPerVerb) {
      dropped[entry.key] = entry.value.length;
      continue;
    }
    final list = [...entry.value]..shuffle(rng);
    kept[entry.key] = list.take(args.maxPerVerb).toList();
  }

  _printSummary(args, records.length, skipped.length, byVerb, kept, dropped);

  if (args.dryRun) return;

  final root = Directory(_join(args.out, args.sport));
  await root.create(recursive: true);
  final jobs = <(String, String)>[];
  final labelRows = <List<String>>[
    ['source', 'verb', 'matched phrase', 'caption'],
  ];
  for (final entry in kept.entries) {
    final dir = Directory(_join(root.path, _safeName(entry.key)));
    await dir.create(recursive: true);
    final used = <String>{};
    for (final item in entry.value) {
      final name = _uniqueName(item.record.path, used);
      jobs.add((item.record.path, _join(dir.path, name)));
      labelRows.add(
        [item.record.path, item.verb, item.phrase, item.record.caption],
      );
    }
  }

  stdout.writeln('Exporting ${jobs.length} photos to ${root.path} ...');
  var done = 0;
  var failed = 0;
  await _pool(jobs, 8, (job) async {
    final ok = await _exportCopy(job.$1, job.$2, args.maxPx);
    if (!ok) failed++;
    done++;
    if (done % 200 == 0) stdout.writeln('  $done / ${jobs.length}');
  });

  await File(_join(root.path, 'labels.csv')).writeAsString(_csv(labelRows));
  await File(_join(root.path, 'skipped.csv')).writeAsString(
        _csv([
          ['source', 'reason', 'caption'],
          ...skipped,
        ]),
      );
  stdout.writeln('Done. ${jobs.length - failed} exported'
      '${failed > 0 ? ', $failed failed' : ''}.');
  stdout.writeln('In Create ML: new Image Classifier, Training Data = '
      '${root.path}');
}

// ---------------------------------------------------------------------------
// Reading captions

class _Record {
  _Record(this.path, this.caption, this.floMode, [this.review = '']);
  final String path;
  final String caption;

  /// XMP-flofile:CaptionReview: 'ai' (AI-written, not checked yet),
  /// 'verified' (checked by the photographer) or '' (no AI involved).
  final String review;
  final String? floMode;
}

class _Labelled {
  _Labelled(this.record, this.verb, this.phrase);
  final _Record record;
  final String verb;
  final String phrase;
}

const _floConfig = r'''
%Image::ExifTool::UserDefined = (
    'Image::ExifTool::XMP::Main' => {
        flofile => { SubDirectory => { TagTable => 'Image::ExifTool::UserDefined::flofile' } },
    },
);
%Image::ExifTool::UserDefined::flofile = (
    GROUPS => { 0 => 'XMP', 1 => 'XMP-flofile', 2 => 'Image' },
    NAMESPACE => { 'flofile' => 'http://ns.flofilecaptions.com/flofile/1.0/' },
    WRITABLE => 'string',
    CaptionSaved => { }, CaptionHash => { }, CaptionMode => { },
    CaptionLead => { }, CaptionPeriod => { }, CaptionReview => { },
);
1;
''';

/// Folders under [source] (up to 3 levels down) whose name is in [names].
Future<List<String>> _findFolders(String source, List<String> names) async {
  final wanted = names.map((n) => n.toLowerCase()).toSet();
  final out = <String>[];
  Future<void> walk(Directory dir, int depth) async {
    if (depth > 3) return;
    List<FileSystemEntity> children;
    try {
      children = await dir.list(followLinks: false).toList();
    } on FileSystemException {
      return;
    }
    for (final child in children) {
      if (child is! Directory) continue;
      final name = child.path.split(Platform.pathSeparator).last;
      if (name.startsWith('.')) continue;
      if (wanted.contains(name.toLowerCase())) {
        out.add(child.path);
      } else {
        await walk(child, depth + 1);
      }
    }
  }

  await walk(Directory(source), 1);
  out.sort();
  return out;
}

Future<List<_Record>> _readCaptions(List<String> sources) async {
  final config = File(_join(Directory.systemTemp.path, 'flofile_export.config'));
  await config.writeAsString(_floConfig);
  final result = await Process.run(
    'exiftool',
    [
      '-config', config.path,
      '-j', '-r', '-fast2', '-charset', 'iptc=UTF8',
      '-ext', 'jpg', '-ext', 'jpeg',
      '-XMP-dc:Description', '-IPTC:Caption-Abstract',
      '-XMP-flofile:CaptionMode', '-XMP-flofile:CaptionReview',
      ...sources,
    ],
    stdoutEncoding: utf8,
  );
  final text = (result.stdout as String).trim();
  if (text.isEmpty) {
    if (result.exitCode != 0) stderr.writeln(result.stderr);
    return const [];
  }
  final rows = jsonDecode(text) as List<dynamic>;
  return [
    for (final row in rows.cast<Map<String, dynamic>>())
      _Record(
        row['SourceFile'] as String,
        (row['Description'] ?? row['Caption-Abstract'] ?? '').toString(),
        row['CaptionMode']?.toString(),
        row['CaptionReview']?.toString().trim() ?? '',
      ),
  ];
}

// ---------------------------------------------------------------------------
// Export

Future<bool> _exportCopy(String src, String dest, int maxPx) async {
  final r = await Process.run('sips', [
    '-Z', '$maxPx',
    '-s', 'format', 'jpeg',
    '-s', 'formatOptions', '85',
    src,
    '--out', dest,
  ]);
  if (r.exitCode != 0) stderr.writeln('Failed: $src\n${r.stderr}');
  return r.exitCode == 0;
}

Future<void> _pool<T>(
  List<T> items,
  int width,
  Future<void> Function(T) run,
) async {
  var next = 0;
  Future<void> worker() async {
    while (next < items.length) {
      await run(items[next++]);
    }
  }

  await Future.wait([for (var i = 0; i < width; i++) worker()]);
}

String _uniqueName(String src, Set<String> used) {
  final base = src.split(Platform.pathSeparator).last;
  final dot = base.lastIndexOf('.');
  final stem = dot > 0 ? base.substring(0, dot) : base;
  var name = '$stem.jpg';
  var n = 2;
  while (!used.add(name)) {
    name = '${stem}_${n++}.jpg';
  }
  return name;
}

String _safeName(String verb) => verb.replaceAll(RegExp(r'[/:\\]'), '-');

String _join(String a, String b) =>
    a.endsWith(Platform.pathSeparator) ? '$a$b' : '$a${Platform.pathSeparator}$b';

String _csv(List<List<String>> rows) => rows
    .map((r) => r.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
    .join('\n');

// ---------------------------------------------------------------------------
// Report

void _printSummary(
  _Args args,
  int total,
  int skipped,
  Map<String, List<_Labelled>> byVerb,
  Map<String, List<_Labelled>> kept,
  Map<String, int> dropped,
) {
  final labelled = byVerb.values.fold<int>(0, (s, l) => s + l.length);
  stdout.writeln('');
  stdout.writeln('${args.sport}: $labelled of $total photos have a verb '
      '($skipped skipped).');
  stdout.writeln('');
  final rows = byVerb.entries.toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  for (final e in rows) {
    final found = e.value.length;
    final use = kept[e.key]?.length;
    final note = use == null
        ? 'left out (under ${args.minPerVerb})'
        : found < 150
            ? 'export $use, thin'
            : 'export $use';
    stdout.writeln('  ${e.key.padRight(28)} ${'$found'.padLeft(6)}   $note');
  }
  stdout.writeln('');
  if (dropped.isNotEmpty) {
    stdout.writeln('Left out: ${dropped.keys.join(', ')}');
  }
}

class _Args {
  _Args({
    required this.sport,
    required this.source,
    required this.out,
    required this.maxPerVerb,
    required this.minPerVerb,
    required this.maxPx,
    required this.folders,
    required this.floOnly,
    required this.includeUncheckedAi,
    required this.dryRun,
  });
  final String sport;
  final String source;
  final String out;
  final int maxPerVerb;
  final int minPerVerb;
  final int maxPx;
  final List<String> folders;
  final bool floOnly;
  final bool includeUncheckedAi;
  final bool dryRun;
}

_Args? _parseArgs(List<String> argv) {
  final values = <String, String>{};
  final flags = <String>{};
  for (var i = 0; i < argv.length; i++) {
    final a = argv[i];
    if (a == '--flo-only' ||
        a == '--dry-run' ||
        a == '--include-unchecked-ai') {
      flags.add(a);
    } else if (a.startsWith('--') && i + 1 < argv.length) {
      values[a] = argv[++i];
    } else {
      return null;
    }
  }
  String expand(String p) => p.startsWith('~/')
      ? '${Platform.environment['HOME']}${p.substring(1)}'
      : p;
  final sport = values['--sport']?.toLowerCase();
  final source = values['--source'];
  final dryRun = flags.contains('--dry-run');
  final out = values['--out'] ?? (dryRun ? '' : null);
  if (sport == null || source == null || out == null) return null;
  if (!Directory(expand(source)).existsSync()) {
    stderr.writeln('Source folder not found: $source');
    return null;
  }
  return _Args(
    sport: sport,
    source: expand(source),
    out: expand(out),
    maxPerVerb: int.tryParse(values['--max-per-verb'] ?? '') ?? 600,
    minPerVerb: int.tryParse(values['--min-per-verb'] ?? '') ?? 40,
    maxPx: int.tryParse(values['--max-px'] ?? '') ?? 1024,
    folders: [
      for (final f in (values['--folders'] ?? '').split(','))
        if (f.trim().isNotEmpty) f.trim(),
    ],
    floOnly: flags.contains('--flo-only'),
    includeUncheckedAi: flags.contains('--include-unchecked-ai'),
    dryRun: dryRun,
  );
}
