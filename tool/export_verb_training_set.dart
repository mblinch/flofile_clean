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

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:quick_cap/caption_style/sport_verb_categories.dart';
import 'package:quick_cap/caption_style/verb_caption_wording.dart';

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
  --dry-run             report counts only; copy nothing
''';

Future<void> main(List<String> argv) async {
  final args = _parseArgs(argv);
  if (args == null) {
    stderr.write(_usage);
    exitCode = 64;
    return;
  }

  final verbs = _verbPhrases(args.sport);
  final sportVerbs = {
    for (final list in SportVerbCategories.forSport(args.sport).values)
      ...list.where((v) => v.trim().isNotEmpty),
  };
  if (verbs.isEmpty) {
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
    if (args.floOnly && r.floMode != 'verb') {
      skipped.add([r.path, 'not a FloFile verb caption', r.caption]);
      continue;
    }
    final body = _captionBody(r.caption);
    if (body.isEmpty) {
      skipped.add([r.path, 'no caption', r.caption]);
      continue;
    }
    // Archive drives mix sports; the caption has to name this one.
    final captionSport = _sportOf(r.caption.toLowerCase());
    if (captionSport != _sportGroup(args.sport)) {
      skipped.add([
        r.path,
        captionSport == null ? 'sport unclear' : 'another sport ($captionSport)',
        r.caption,
      ]);
      continue;
    }
    final match = _matchVerb(body, verbs);
    if (match == null) {
      skipped.add([r.path, 'no verb phrase found', r.caption]);
      continue;
    }
    var verb = match.verb;
    if (match.phrase.startsWith('celebrat')) {
      final resolved = _resolveCelebration(body, sportVerbs);
      if (resolved == null) {
        skipped.add([r.path, 'celebration of unclear kind', r.caption]);
        continue;
      }
      verb = resolved;
    }
    byVerb.putIfAbsent(verb, () => []).add(
          _Labelled(r, verb, match.phrase),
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
// Verb phrases

class _Phrase {
  _Phrase(this.verb, this.text, this.pattern);
  final String verb;
  final String text;
  final RegExp pattern;
}

/// Every default phrase (singular, plural, -ing) for each verb of [sport].
List<_Phrase> _verbPhrases(String sport) {
  final out = <_Phrase>[];
  final seen = <String>{};
  for (final list in SportVerbCategories.forSport(sport).values) {
    for (final verb in list) {
      if (verb.trim().isEmpty || !seen.add(verb)) continue;
      final singular = VerbCaptionWording.defaultWording(verb, sport: sport);
      final phrases = {
        singular,
        VerbCaptionWording.defaultPluralWording(verb, singular, sport: sport),
        VerbCaptionWording.defaultIngWording(verb, singular, sport: sport),
      };
      for (final p in phrases) {
        final text = p.trim().toLowerCase();
        if (text.isEmpty) continue;
        final escaped = RegExp.escape(text).replaceAll(r'\ ', r'\s+');
        out.add(_Phrase(verb, text, RegExp('(?<![a-z])$escaped(?![a-z])')));
      }
    }
  }
  for (final (pattern, verb) in _aliases[sport] ?? const <(String, String)>[]) {
    if (!seen.contains(verb)) continue;
    out.add(_Phrase(verb, pattern, RegExp('(?<![a-z])$pattern(?![a-z])')));
  }
  return out;
}

/// Real-world phrasings that differ from FloFile's default wording.
final Map<String, List<(String, String)>> _aliases = {
  'hockey': [
    (r'plays the puck', 'Handles the Puck'),
    (r'makes an? (pad |glove |blocker |stick |kick )?save', 'Saves'),
    (r'warms?[- ]?ups?', 'Warm Ups'),
    (r'(home opener |pre-?game )?introductions', 'Player Introductions'),
    (r'clears (his|her|the) (net|zone)', 'Clears'),
  ],
};

/// Words that name each sport in a caption (teams, leagues, venues, timing).
final Map<String, RegExp> _sportMarkers = {
  'hockey': RegExp(
    r'\b(period|nhl|ahl|pwhl|maple leafs|marlies|puck|goaltender|hockey)\b',
  ),
  'baseball': RegExp(
    r'\b(inning|innings|mlb|blue jays|baseball|rogers centre)\b',
  ),
  'basketball': RegExp(
    r'\b(nba|wnba|raptors|tempo|basketball|coca-cola coliseum)\b',
  ),
  'soccer': RegExp(
    r'\b(mls|toronto fc|cf montreal|soccer|fifa|world cup|bmo field)\b',
  ),
};

String _sportGroup(String sport) => sport == 'wnba' ? 'basketball' : sport;

/// The one sport [caption] names, or null when it names none or several.
String? _sportOf(String caption) {
  String? found;
  for (final entry in _sportMarkers.entries) {
    if (!entry.value.hasMatch(caption)) continue;
    if (found != null) return null;
    found = entry.key;
  }
  return found;
}

/// Caption text between the dateline and the photo credit.
String _captionBody(String caption) {
  var text = caption.trim();
  final colon = text.indexOf(': ');
  if (colon >= 0 && colon < 80) text = text.substring(colon + 2);
  final credit = text.toLowerCase().indexOf('(photo by');
  if (credit >= 0) text = text.substring(0, credit);
  return text.trim().toLowerCase();
}

/// Earliest phrase in [body]; at the same position the longest phrase wins
/// ("looks on during the national anthem" over "looks on").
({String verb, String phrase})? _matchVerb(String body, List<_Phrase> phrases) {
  _Phrase? best;
  var bestStart = 1 << 30;
  var bestLen = 0;
  for (final p in phrases) {
    final m = p.pattern.firstMatch(body);
    if (m == null) continue;
    final len = m.end - m.start;
    if (m.start < bestStart || (m.start == bestStart && len > bestLen)) {
      best = p;
      bestStart = m.start;
      bestLen = len;
    }
  }
  return best == null ? null : (verb: best.verb, phrase: best.text);
}

/// "celebrates" is the default wording of both Celebrates and Post Game Win,
/// and hockey has only Celebrates a Goal. Decide from the rest of the caption.
String? _resolveCelebration(String body, Set<String> sportVerbs) {
  final postGame = RegExp(
    r'\b(after the game|after the win|win(s|ning)? (over|against)|'
    r'victory|defeat(ing|ed)?|following the game|end of the game|postgame|'
    r'post-game)\b',
  ).hasMatch(body);
  final goal = RegExp(r'\b(goal|scor(es|ed|ing))\b').hasMatch(body);
  if (postGame && sportVerbs.contains('Post Game Win')) return 'Post Game Win';
  if (goal && sportVerbs.contains('Celebrates a Goal')) {
    return 'Celebrates a Goal';
  }
  if (sportVerbs.contains('Celebrates')) return 'Celebrates';
  return null;
}

// ---------------------------------------------------------------------------
// Reading captions

class _Record {
  _Record(this.path, this.caption, this.floMode);
  final String path;
  final String caption;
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
    CaptionLead => { }, CaptionPeriod => { },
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
      '-XMP-flofile:CaptionMode',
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
  final bool dryRun;
}

_Args? _parseArgs(List<String> argv) {
  final values = <String, String>{};
  final flags = <String>{};
  for (var i = 0; i < argv.length; i++) {
    final a = argv[i];
    if (a == '--flo-only' || a == '--dry-run') {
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
    dryRun: dryRun,
  );
}
