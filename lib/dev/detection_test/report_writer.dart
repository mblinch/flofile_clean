// Developer-only: jersey detection test harness. Debug builds only.
//
// Builds the report files as strings: summary.md, frames.csv,
// wrong-player.html, compare.md and summary.json.

import 'dart:convert';

import 'scoring.dart';

/// What a run covered, for the report header.
class DetectionRunInfo {
  const DetectionRunInfo({
    required this.timestamp,
    required this.rootPath,
    required this.settings,
    required this.appBuild,
    required this.machine,
    required this.detector,
    this.skippedFolders = const [],
    this.gameNotes = const {},
  });

  /// Report folder name, e.g. `2026-12-10_14-03-22`.
  final String timestamp;
  final String rootPath;
  final DetectionSettings settings;
  final String appBuild;
  final String machine;
  final String detector;

  /// Sub-folders left out, with the reason.
  final List<String> skippedFolders;

  /// Per-game line for the summary (sport, roster sizes).
  final Map<String, String> gameNotes;
}

String _mark(bool? pass) => pass == null ? 'n/a' : (pass ? 'PASS' : '**FAIL**');

Map<String, List<FrameResult>> _groupBy(
  List<FrameResult> frames,
  String Function(FrameResult) key,
) {
  final out = <String, List<FrameResult>>{};
  for (final f in frames) {
    (out[key(f)] ??= []).add(f);
  }
  return Map.fromEntries(
    out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

String _breakdownTable(String heading, Map<String, List<FrameResult>> groups) {
  final b = StringBuffer()
    ..writeln('| $heading | Scored | Excluded | Top-1 | Hit in chips | '
        'Wrong player | No suggestion | Top-1 (number read) | Avg ms | P95 ms |')
    ..writeln('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|');
  groups.forEach((name, frames) {
    final m = DetectionMetrics(frames);
    b.writeln('| $name | ${m.scored} | ${m.excluded} | ${pct(m.top1Rate)} | '
        '${pct(m.hitRate)} | ${pct(m.wrongRate)} | ${pct(m.noneRate)} | '
        '${m.numberDetected == 0 ? 'n/a' : pct(m.top1WhenNumberDetectedRate)} | '
        '${ms(m.avgDetectMs)} | ${ms(m.p95DetectMs)} |');
  });
  return b.toString();
}

String buildSummaryMarkdown(DetectionRunInfo info, List<FrameResult> frames) {
  final m = DetectionMetrics(frames);
  final s = info.settings;
  final b = StringBuffer()
    ..writeln('# Jersey detection test — ${info.timestamp}')
    ..writeln();

  if (m.scored > 0 && m.wrong > 0) {
    b
      ..writeln('> **WRONG PLAYER SUGGESTED on ${m.wrong} of ${m.scored} '
          'scored frames (${pct(m.wrongRate)}).** '
          'Target is at most ${pct(DetectionTargets.wrongPlayerMax)}. '
          'See `wrong-player.html`.')
      ..writeln();
  } else if (m.scored > 0) {
    b
      ..writeln('> No wrong player suggested on any scored frame.')
      ..writeln();
  }

  b
    ..writeln('## Run settings')
    ..writeln()
    ..writeln('- Test set: `${info.rootPath}`')
    ..writeln('- Detector: ${info.detector}')
    ..writeln('- Minimum confidence: ${s.minConfidence.toStringAsFixed(2)}'
        '${s.minConfidence == DetectionSettings.appMinConfidence ? ' (app value)' : ' (override)'}')
    ..writeln('- Max suggestions: ${s.maxChips}'
        '${s.maxChips == const DetectionSettings().maxChips ? ' (app value)' : ' (override)'}')
    ..writeln('- Image long edge: ${s.longEdge} px'
        '${s.longEdge == const DetectionSettings().longEdge ? ' (app value)' : ' (override)'}')
    ..writeln('- Reader: ${s.engine}'
        '${s.engine == DetectionSettings.appEngine ? ' (app value)' : ' (override)'}')
    ..writeln('- App build: ${info.appBuild}')
    ..writeln('- Machine: ${info.machine}')
    ..writeln()
    ..writeln('## Totals')
    ..writeln()
    ..writeln('- Files: ${m.total}')
    ..writeln('- Frames scored: ${m.scored}')
    ..writeln('- Excluded, empty Personality: ${m.emptyPersonality}')
    ..writeln('- Excluded, Personality names nobody on the roster: '
        '${m.noRosterPlayers}')
    ..writeln('- Excluded, image would not load: ${m.loadFailed}')
    ..writeln('- Unmatched answer-key names: ${m.unmatchedNames}')
    ..writeln()
    ..writeln('## Results')
    ..writeln()
    ..writeln('| Metric | Result | Frames |')
    ..writeln('|---|---:|---:|')
    ..writeln(
        '| Top-1 correct | ${pct(m.top1Rate)} | ${m.top1} / ${m.scored} |')
    ..writeln('| Hit in chips | ${pct(m.hitRate)} | ${m.hit} / ${m.scored} |')
    ..writeln('| **Wrong player suggested** | **${pct(m.wrongRate)}** | '
        '${m.wrong} / ${m.scored} |')
    ..writeln('| Top suggestion is a wrong player | '
        '${pct(m.top1WrongRate)} | ${m.top1Wrong} / ${m.scored} |')
    ..writeln(
        '| No suggestion | ${pct(m.noneRate)} | ${m.none} / ${m.scored} |')
    ..writeln('| Top-1 correct, expected number was read | '
        '${m.numberDetected == 0 ? 'n/a' : pct(m.top1WhenNumberDetectedRate)} | '
        '${m.top1WhenNumberDetected} / ${m.numberDetected} |')
    ..writeln('| Detection time, average | ${ms(m.avgDetectMs)} ms | |')
    ..writeln('| Detection time, 95th percentile | ${ms(m.p95DetectMs)} ms | |')
    ..writeln('| Image load time, average (not in detection time) | '
        '${ms(m.avgLoadMs)} ms | |')
    ..writeln()
    ..writeln('## Targets')
    ..writeln()
    ..writeln('| Target | Result | |')
    ..writeln('|---|---:|---|')
    ..writeln('| Top-1 ≥ ${pct(DetectionTargets.top1WhenNumberDetectedMin)} '
        'where an expected number was read | '
        '${m.numberDetected == 0 ? 'n/a' : pct(m.top1WhenNumberDetectedRate)} | '
        '${_mark(m.passTop1)} |')
    ..writeln('| Wrong player ≤ ${pct(DetectionTargets.wrongPlayerMax)} | '
        '${pct(m.wrongRate)} | ${_mark(m.passWrong)} |')
    ..writeln('| Average time ≤ ${ms(DetectionTargets.avgDetectMsMax)} ms | '
        '${ms(m.avgDetectMs)} ms | ${_mark(m.passTime)} |')
    ..writeln()
    ..writeln('## Per game')
    ..writeln()
    ..write(_breakdownTable('Game', _groupBy(frames, (f) => f.game)))
    ..writeln()
    ..writeln('## Per league')
    ..writeln()
    ..write(_breakdownTable(
      'League',
      _groupBy(frames, (f) => f.league.isEmpty ? '(unknown)' : f.league),
    ))
    ..writeln();

  if (info.gameNotes.isNotEmpty) {
    b
      ..writeln('## Games')
      ..writeln();
    final names = info.gameNotes.keys.toList()..sort();
    for (final name in names) {
      b.writeln('- `$name`: ${info.gameNotes[name]}');
    }
    b.writeln();
  }

  final unmatched = <String, List<String>>{};
  for (final f in frames) {
    for (final name in f.unmatchedNames) {
      (unmatched['${f.game}: $name'] ??= []).add(f.file);
    }
  }
  b
    ..writeln('## Unmatched answer-key names')
    ..writeln();
  if (unmatched.isEmpty) {
    b.writeln('None.');
  } else {
    b.writeln('Names in Personality that are on neither roster. '
        'Not counted as detector misses.');
    b.writeln();
    final keys = unmatched.keys.toList()..sort();
    for (final key in keys) {
      final files = unmatched[key]!;
      final shown = files.take(5).join(', ');
      b.writeln('- $key — ${files.length} '
          'frame${files.length == 1 ? '' : 's'} ($shown'
          '${files.length > 5 ? ', …' : ''})');
    }
  }
  b.writeln();

  final noise = <String, int>{};
  for (final f in frames) {
    for (final n in f.score?.unmatchedNumbers ?? const <String>[]) {
      noise.update(n, (v) => v + 1, ifAbsent: () => 1);
    }
  }
  b
    ..writeln('## Numbers read that are on neither roster')
    ..writeln();
  if (noise.isEmpty) {
    b.writeln('None.');
  } else {
    final keys = noise.keys.toList()
      ..sort((a, b) {
        final byCount = noise[b]!.compareTo(noise[a]!);
        return byCount != 0 ? byCount : int.parse(a).compareTo(int.parse(b));
      });
    b.writeln(keys.take(30).map((n) => '`$n` ×${noise[n]}').join(', '));
  }
  b.writeln();

  if (info.skippedFolders.isNotEmpty) {
    b
      ..writeln('## Folders skipped')
      ..writeln();
    for (final line in info.skippedFolders) {
      b.writeln('- $line');
    }
    b.writeln();
  }
  return b.toString();
}

// ---------------------------------------------------------------------------
// frames.csv
// ---------------------------------------------------------------------------

const List<String> framesCsvHeader = [
  'filename',
  'game',
  'expected_codes',
  'chips',
  'top1_correct',
  'hit',
  'wrong_player',
  'no_suggestion',
  'unmatched_numbers',
  'ms',
  'status',
  'league',
  'wrong_codes',
  'expected_number_detected',
  'unmatched_names',
  'load_ms',
];

String _csvCell(String value) {
  if (!RegExp(r'[",\n\r]').hasMatch(value)) return value;
  return '"${value.replaceAll('"', '""')}"';
}

String buildFramesCsv(List<FrameResult> frames) {
  final b = StringBuffer()..writeln(framesCsvHeader.join(','));
  String flag(bool? v) => v == null ? '' : (v ? '1' : '0');
  for (final f in frames) {
    final s = f.score;
    b.writeln([
      f.file,
      f.game,
      f.expectedCodes.join(' '),
      f.chips.map((c) => c.label).join(' '),
      flag(s?.top1Correct),
      flag(s?.hit),
      flag(s?.wrongPlayer),
      flag(s?.noSuggestion),
      (s?.unmatchedNumbers ?? const <String>[]).join(' '),
      s == null ? '' : f.detectMs.toStringAsFixed(0),
      f.status.name,
      f.league,
      (s?.wrongCodes ?? const <String>[]).join(' '),
      flag(s?.expectedNumberDetected),
      f.unmatchedNames.join('; '),
      s == null ? '' : f.loadMs.toStringAsFixed(0),
    ].map(_csvCell).join(','));
  }
  return b.toString();
}

/// Rows of a CSV file as header → value maps. Handles quoted cells.
List<Map<String, String>> parseCsv(String source) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < source.length; i++) {
    final ch = source[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < source.length && source[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n') {
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else if (ch != '\r') {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  if (rows.isEmpty) return const [];
  final header = rows.first;
  return [
    for (final r in rows.skip(1))
      if (r.any((c) => c.isNotEmpty))
        {
          for (var i = 0; i < header.length; i++)
            header[i]: i < r.length ? r[i] : '',
        },
  ];
}

// ---------------------------------------------------------------------------
// summary.json (machine-readable, read back by compare.md)
// ---------------------------------------------------------------------------

String buildSummaryJson(DetectionRunInfo info, List<FrameResult> frames) =>
    '${const JsonEncoder.withIndent('  ').convert({
          'timestamp': info.timestamp,
          'rootPath': info.rootPath,
          'detector': info.detector,
          'appBuild': info.appBuild,
          'machine': info.machine,
          'settings': info.settings.toJson(),
          'metrics': DetectionMetrics(frames).toJson(),
        })}\n';

// ---------------------------------------------------------------------------
// compare.md
// ---------------------------------------------------------------------------

String buildCompareMarkdown({
  required DetectionRunInfo info,
  required List<FrameResult> frames,
  required String previousTimestamp,
  required Map<String, dynamic> previousSummary,
  required List<Map<String, String>> previousFrames,
}) {
  final now = DetectionMetrics(frames).toJson();
  final before =
      (previousSummary['metrics'] as Map?)?.cast<String, dynamic>() ?? const {};
  double num0(Map<String, dynamic> m, String k) =>
      (m[k] as num?)?.toDouble() ?? 0;

  final b = StringBuffer()
    ..writeln('# Change since $previousTimestamp')
    ..writeln()
    ..writeln('This run: `${info.timestamp}`. Previous run: '
        '`$previousTimestamp`.')
    ..writeln();

  final prevSettings =
      (previousSummary['settings'] as Map?)?.cast<String, dynamic>() ?? {};
  final nowSettings = info.settings.toJson();
  final changed = <String>[
    for (final key in nowSettings.keys)
      if ('${prevSettings[key]}' != '${nowSettings[key]}')
        '$key ${prevSettings[key] ?? '?'} → ${nowSettings[key]}',
    if ('${previousSummary['appBuild']}' != info.appBuild)
      'app build ${previousSummary['appBuild'] ?? '?'} → ${info.appBuild}',
  ];
  b.writeln(changed.isEmpty
      ? 'Settings and app build are the same as the previous run.'
      : 'Changed between runs: ${changed.join('; ')}.');
  b.writeln();

  String pp(double delta) {
    final v = delta * 100;
    if (v.abs() < 0.05) return '0.0 pts';
    return '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} pts';
  }

  String msDelta(double delta) {
    if (delta.abs() < 0.5) return '0 ms';
    return '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(0)} ms';
  }

  b
    ..writeln('| Metric | Previous | This run | Change |')
    ..writeln('|---|---:|---:|---:|');
  void rateRow(String label, String key) {
    final a = num0(before, key), c = num0(now, key);
    b.writeln('| $label | ${pct(a)} | ${pct(c)} | ${pp(c - a)} |');
  }

  void msRow(String label, String key) {
    final a = num0(before, key), c = num0(now, key);
    b.writeln('| $label | ${ms(a)} ms | ${ms(c)} ms | ${msDelta(c - a)} |');
  }

  b.writeln('| Frames scored | ${num0(before, 'scored').toInt()} | '
      '${num0(now, 'scored').toInt()} | '
      '${(num0(now, 'scored') - num0(before, 'scored')).toInt()} |');
  rateRow('Top-1 correct', 'top1Rate');
  rateRow('Hit in chips', 'hitRate');
  rateRow('Wrong player suggested', 'wrongRate');
  rateRow('Top suggestion is a wrong player', 'top1WrongRate');
  rateRow('No suggestion', 'noneRate');
  rateRow(
      'Top-1 correct, expected number was read', 'top1WhenNumberDetectedRate');
  msRow('Detection time, average', 'avgDetectMs');
  msRow('Detection time, 95th percentile', 'p95DetectMs');
  b.writeln();

  final prevByKey = <String, Map<String, String>>{
    for (final row in previousFrames)
      '${row['game'] ?? ''}/${row['filename'] ?? ''}': row,
  };
  final better = <String>[];
  final worse = <String>[];
  final mixed = <String>[];
  var added = 0;
  final seen = <String>{};
  for (final f in frames) {
    seen.add(f.key);
    final prev = prevByKey[f.key];
    if (prev == null) {
      added++;
      continue;
    }
    final s = f.score;
    if (s == null || (prev['status'] ?? 'scored') != 'scored') continue;
    bool was(String col) => prev[col] == '1';
    final gains = <String>[];
    final losses = <String>[];
    void flag(String label, bool before, bool after, {bool goodWhen = true}) {
      if (before == after) return;
      (after == goodWhen ? gains : losses).add(label);
    }

    flag('top-1 now correct', was('top1_correct'), s.top1Correct);
    flag('now a hit', was('hit'), s.hit);
    flag('wrong player gone', was('wrong_player'), s.wrongPlayer,
        goodWhen: false);
    final lossText = [
      for (final l in losses)
        switch (l) {
          'top-1 now correct' => 'top-1 no longer correct',
          'now a hit' => 'no longer a hit',
          _ => 'wrong player now suggested',
        },
    ];
    final chips = f.chips.map((c) => c.label).join(' ');
    final detail = '(was `${prev['chips'] ?? ''}`, now `$chips`, '
        'expected `${f.expectedCodes.join(' ')}`)';
    if (gains.isNotEmpty && losses.isEmpty) {
      better.add('- `${f.key}` — ${gains.join(', ')} $detail');
    } else if (losses.isNotEmpty && gains.isEmpty) {
      worse.add('- `${f.key}` — ${lossText.join(', ')} $detail');
    } else if (gains.isNotEmpty) {
      mixed.add('- `${f.key}` — ${[...gains, ...lossText].join(', ')} $detail');
    }
  }
  final removed = prevByKey.keys.where((k) => !seen.contains(k)).length;

  void section(String title, List<String> lines) {
    b
      ..writeln('## $title (${lines.length})')
      ..writeln();
    if (lines.isEmpty) {
      b.writeln('None.');
    } else {
      lines.forEach(b.writeln);
    }
    b.writeln();
  }

  section('Frames that got worse', worse);
  section('Frames that got better', better);
  section('Frames that changed both ways', mixed);
  if (added > 0 || removed > 0) {
    b.writeln('Files new in this run: $added. '
        'Files in the previous run but not this one: $removed.');
  }
  return b.toString();
}

// ---------------------------------------------------------------------------
// wrong-player.html
// ---------------------------------------------------------------------------

String _esc(String v) => const HtmlEscape().convert(v);

/// [thumbs] maps [FrameResult.key] to an image path relative to the report.
String buildWrongPlayerHtml({
  required DetectionRunInfo info,
  required List<FrameResult> frames,
  required Map<String, String> thumbs,
}) {
  final wrong = [
    for (final f in frames)
      if (f.score?.wrongPlayer ?? false) f,
  ];
  final m = DetectionMetrics(frames);
  final b = StringBuffer()
    ..writeln('<!doctype html>')
    ..writeln('<html lang="en"><head><meta charset="utf-8">')
    ..writeln('<title>Wrong player suggested — ${_esc(info.timestamp)}</title>')
    ..writeln('<style>')
    ..writeln('''
:root{--bg:#0B0E10;--el:#161C25;--sf:#1A232D;--hv:#26313D;--tx:#E8EEF4;
--t2:#959AA0;--t3:#6A6E73;--ac:#4A7A96;--teal:#7EC8D8;--gold:#E8C547;
--bad:#F07167;--ok:#5FCF8F;--line:rgba(148,179,218,.14)}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--tx);
font:14px/1.45 -apple-system,BlinkMacSystemFont,"Inter","Segoe UI",sans-serif}
header{padding:24px 28px 16px;border-bottom:1px solid var(--line)}
h1{margin:0 0 4px;font-size:20px;font-weight:650}
.sub{color:var(--t2)}
.stat{display:inline-block;margin:12px 18px 0 0;color:var(--t2)}
.stat b{color:var(--bad);font-size:18px;margin-right:6px}
main{padding:20px 28px 60px;display:grid;gap:18px;
grid-template-columns:repeat(auto-fill,minmax(520px,1fr))}
.card{background:var(--el);border:1px solid var(--line);border-radius:10px;
overflow:hidden}
.shot{position:relative;background:#0B0D0F;line-height:0}
.shot img{width:100%;height:auto;display:block}
.noimg{padding:60px 16px;text-align:center;color:var(--t3);line-height:1.4}
.box{position:absolute;border:1px solid rgba(232,238,244,.35);
pointer-events:none}
.box.ok{border:2px solid var(--ok)}
.box.bad{border:2px solid var(--bad)}
.box span{position:absolute;left:-2px;bottom:100%;white-space:nowrap;
font:600 11px/1.5 ui-monospace,Menlo,monospace;padding:0 5px;
border-radius:3px 3px 0 0;line-height:1.5}
.box.ok span{background:var(--ok);color:#06210F}
.box.bad span{background:var(--bad);color:#2A0704}
.meta{padding:12px 14px 14px}
.file{font:600 12px ui-monospace,Menlo,monospace;color:var(--teal);
word-break:break-all}
.game{color:var(--t3);font-size:12px;margin-bottom:10px}
.row{display:flex;gap:10px;margin-top:6px;align-items:baseline}
.row>label{flex:0 0 78px;color:var(--t2);font-size:12px}
.chip{display:inline-block;margin:0 6px 4px 0;padding:2px 8px;
border-radius:999px;background:var(--sf);border:1px solid var(--line);
font:600 12px ui-monospace,Menlo,monospace}
.chip.ok{border-color:var(--ok);color:var(--ok)}
.chip.bad{border-color:var(--bad);color:var(--bad);background:rgba(240,113,103,.10)}
.chip.exp{border-color:var(--ac);color:var(--tx)}
.chip small{font-weight:500;color:var(--t2);margin-left:5px}
.empty{padding:60px 28px;color:var(--t2)}
''')
    ..writeln('</style></head><body>')
    ..writeln('<header><h1>Wrong player suggested</h1>')
    ..writeln('<div class="sub">${_esc(info.timestamp)} · '
        '${_esc(info.detector)} · min confidence '
        '${info.settings.minConfidence.toStringAsFixed(2)} · max '
        '${info.settings.maxChips} chips · ${info.settings.longEdge} px</div>')
    ..writeln('<div class="stat"><b>${wrong.length}</b>'
        '${wrong.length == 1 ? 'frame' : 'frames'} with a wrong '
        'player, of ${m.scored} scored (${pct(m.wrongRate)})</div>')
    ..writeln('<div class="stat">Green = expected player · Red = wrong player '
        '· Thin grey = other text read</div>')
    ..writeln('</header>');

  if (wrong.isEmpty) {
    b.writeln(
        '<div class="empty">No frame had a wrong player suggested.</div>');
  } else {
    b.writeln('<main>');
    String boxStyle(double x, double y, double w, double h) {
      String p(double v) => (v * 100).clamp(0, 100).toStringAsFixed(2);
      // Vision boxes start bottom-left; CSS starts top-left.
      return 'left:${p(x)}%;top:${p(1 - y - h)}%;width:${p(w)}%;height:${p(h)}%';
    }

    for (final f in wrong) {
      final expected = f.expectedCodes.toSet();
      final thumb = thumbs[f.key];
      b.writeln('<section class="card"><div class="shot">');
      if (thumb == null) {
        b.writeln('<div class="noimg">No preview for this file</div>');
      } else {
        b.writeln('<img loading="lazy" src="${_esc(Uri.encodeFull(thumb))}" '
            'alt="${_esc(f.file)}">');
        for (final box in f.boxes) {
          if (box.width <= 0 || box.height <= 0) continue;
          b.writeln('<div class="box" title="${_esc(box.text)} '
              '${box.confidence.toStringAsFixed(2)}" '
              'style="${boxStyle(box.x, box.y, box.width, box.height)}"></div>');
        }
        // Chips read from the same spot (one number, both benches) share a box.
        final byBox = <String, List<DetectionChip>>{};
        for (final c in f.chips) {
          if (c.width <= 0 || c.height <= 0) continue;
          (byBox[boxStyle(c.x, c.y, c.width, c.height)] ??= []).add(c);
        }
        byBox.forEach((style, chips) {
          final anyWrong = chips.any((c) => !expected.contains(c.code));
          final label = chips.map((c) => c.code).join(' / ');
          b.writeln('<div class="box ${anyWrong ? 'bad' : 'ok'}" '
              'style="$style"><span>${_esc(label)} '
              '“${_esc(chips.first.matchedText)}”</span></div>');
        });
      }
      b
        ..writeln('</div><div class="meta">')
        ..writeln('<div class="file">${_esc(f.file)}</div>')
        ..writeln('<div class="game">${_esc(f.game)}</div>')
        ..writeln('<div class="row"><label>Expected</label><div>');
      for (var i = 0; i < f.expectedCodes.length; i++) {
        final name = i < f.expectedNames.length ? f.expectedNames[i] : '';
        b.writeln('<span class="chip exp">${_esc(f.expectedCodes[i])}'
            '<small>${_esc(name)}</small></span>');
      }
      b.writeln('</div></div><div class="row"><label>Chips</label><div>');
      for (final c in f.chips) {
        final cls = expected.contains(c.code) ? 'ok' : 'bad';
        b.writeln('<span class="chip $cls">${_esc(c.code)}'
            '<small>${_esc(c.name)} · ${c.confidence.toStringAsFixed(2)} · '
            '${_esc(c.kind)} “${_esc(c.matchedText)}”</small></span>');
      }
      b.writeln('</div></div>');
      final noise = f.score?.unmatchedNumbers ?? const <String>[];
      if (noise.isNotEmpty) {
        b.writeln('<div class="row"><label>Off-roster</label><div>'
            '${_esc(noise.join(', '))}</div></div>');
      }
      if (f.unmatchedNames.isNotEmpty) {
        b.writeln('<div class="row"><label>Not on roster</label><div>'
            '${_esc(f.unmatchedNames.join('; '))}</div></div>');
      }
      b.writeln('</div></section>');
    }
    b.writeln('</main>');
  }
  b.writeln('</body></html>');
  return b.toString();
}
