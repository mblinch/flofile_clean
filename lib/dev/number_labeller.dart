// Developer-only: marks where the named player's jersey number is in
// captioned archive photos, for training FloFile's own number reader.
// Debug builds only.
//
// Launch the app with
//   FLOFILE_NUMBER_LABEL=<in.csv>  FLOFILE_NUMBER_LABEL_OUT=<out.csv>
// in.csv rows: path, number, caption (with a header row). Each photo goes to
// FloFile AI once; the answer's "zoom" box is the number's box, "skip" means
// no number shows. out.csv gets one row per photo and is appended to, so a
// stopped run picks up where it left off. The app quits when done.
//
// Or, free and on-device:
//   FLOFILE_NUMBER_OCR=<in.csv>  FLOFILE_NUMBER_OCR_OUT=<out.csv>
// runs Apple's reader (the same one the app uses) on each photo and writes
// whether it read the caption's number, with its box (top-left origin), and
// every digit read as JSON.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/ai_captioner.dart';
import '../services/claude_connector_server.dart';
import '../services/jersey_ocr_channel.dart';

const _system = '''
You help build a training set for reading jersey numbers in sports photos.
Each photo comes with the jersey number of one player who is in it. Find that
number on the player's jersey (back, chest, shoulder or sleeve) and answer
with action "zoom" and crop: the tightest box around the digits, as fractions
of the photo (x, y from the top left; w, h its size). Mark the number even
when it is partly hidden, folded, at an angle or cut by the frame, as long as
some of its digits show and they are in focus. A number that is blurred
(motion blur, or soft because the player is out of focus) counts as not
showing. If that player's number shows more than once, mark
the largest one. If none of its digits show, answer action "skip" and say
why in reason.

Look only at numbers on jerseys. Never identify anyone from their face.
Leave players, verb, timing and text empty (players [], the rest null,
verb_applies_to "all").''';

/// Starts the labelling run when the launch environment asks for it.
/// Returns at once otherwise.
Future<void> maybeRunNumberLabelling() async {
  if (!kDebugMode) return;
  final ocrIn = (Platform.environment['FLOFILE_NUMBER_OCR'] ?? '').trim();
  final ocrOut = (Platform.environment['FLOFILE_NUMBER_OCR_OUT'] ?? '').trim();
  if (ocrIn.isNotEmpty && ocrOut.isNotEmpty) {
    var code = 0;
    try {
      await runNumberOcr(ocrIn, ocrOut);
    } catch (e, st) {
      stderr.writeln('[number-ocr] FAILED: $e\n$st');
      code = 1;
    }
    await stdout.flush();
    exit(code);
  }
  final roiIn = (Platform.environment['FLOFILE_NUMBER_ROI'] ?? '').trim();
  if (roiIn.isNotEmpty) {
    var code = 0;
    try {
      await runRoiCheck(roiIn);
    } catch (e, st) {
      stderr.writeln('[number-roi] FAILED: $e\n$st');
      code = 1;
    }
    await stdout.flush();
    exit(code);
  }
  final input = (Platform.environment['FLOFILE_NUMBER_LABEL'] ?? '').trim();
  final output =
      (Platform.environment['FLOFILE_NUMBER_LABEL_OUT'] ?? '').trim();
  if (input.isEmpty || output.isEmpty) return;
  final readers = int.tryParse(
          Platform.environment['FLOFILE_NUMBER_LABEL_READERS'] ?? '') ??
      4;
  var code = 0;
  try {
    await runNumberLabelling(input, output, readers: readers);
  } catch (e, st) {
    stderr.writeln('[number-label] FAILED: $e\n$st');
    code = 1;
  }
  await stdout.flush();
  exit(code);
}

class _Job {
  _Job(this.path, this.number, this.caption);
  final String path;
  final String number;
  final String caption;
}

Future<void> runNumberLabelling(
  String inputPath,
  String outputPath, {
  int readers = 4,
}) async {
  final jobs = <_Job>[];
  final lines = await File(inputPath).readAsLines();
  for (final line in lines.skip(1)) {
    final row = _parseCsvLine(line);
    if (row.length >= 3) jobs.add(_Job(row[0], row[1], row[2]));
  }
  final out = File(outputPath);
  final done = <String>{};
  if (await out.exists()) {
    for (final line in (await out.readAsLines()).skip(1)) {
      final row = _parseCsvLine(line);
      if (row.isNotEmpty) done.add(row[0]);
    }
  } else {
    await out.writeAsString(
        'path,number,action,x,y,w,h,reason,input_tokens,output_tokens\n');
  }
  final todo = jobs.where((j) => !done.contains(j.path)).toList();
  stdout.writeln('[number-label] ${jobs.length} photos, ${done.length} done '
      'before, ${todo.length} to go');

  var next = 0;
  var finished = 0;
  var marked = 0;
  var skipped = 0;
  var failedInARow = 0;
  var tokensIn = 0;
  var tokensOut = 0;
  // FLOFILE_NUMBER_LABEL_MODEL picks a model on the developer's own
  // Anthropic key (the one saved in the app); without it, FloFile AI.
  final model =
      (Platform.environment['FLOFILE_NUMBER_LABEL_MODEL'] ?? '').trim();
  var provider = AiProvider.flofile;
  var apiKey = '';
  if (model.isNotEmpty) {
    final key = await AiCaptionerSettings.readKey(AiProvider.anthropic);
    if (key == null || key.trim().isEmpty) {
      throw StateError('no Anthropic key saved in the app for $model');
    }
    provider = AiProvider.anthropic;
    apiKey = key.trim();
  }
  stdout.writeln('[number-label] using ${provider.name} '
      '${model.isEmpty ? provider.defaultModel : model}');
  final sink = out.openWrite(mode: FileMode.append);
  final started = DateTime.now();

  Future<void> reader() async {
    while (next < todo.length) {
      if (failedInARow >= 8) return;
      final job = todo[next++];
      try {
        final jpeg = await ClaudeConnectorServer.jpegFor(
          job.path,
          maxPx: 1280,
          quality: 75,
        );
        final chat = AiChat(
          provider: provider,
          model: model.isEmpty ? provider.defaultModel : model,
          apiKey: apiKey,
          system: _system,
        );
        AiReply reply;
        try {
          chat.addUser(
            'The player wearing #${job.number}. Their caption, for '
            'context: ${job.caption}',
            jpeg: jpeg,
          );
          reply = await chat.send();
        } finally {
          chat.close();
        }
        failedInARow = 0;
        tokensIn += reply.inputTokens;
        tokensOut += reply.outputTokens;
        final a = _answer(reply.text);
        final crop = a['crop'];
        final action = a['action']?.toString() ?? '';
        final reason = (a['reason'] ?? '').toString();
        if (action == 'zoom' && crop is Map) {
          marked++;
          sink.writeln(_csv([
            job.path,
            job.number,
            'box',
            '${crop['x']}',
            '${crop['y']}',
            '${crop['w']}',
            '${crop['h']}',
            reason,
            '${reply.inputTokens}',
            '${reply.outputTokens}',
          ]));
        } else {
          skipped++;
          sink.writeln(_csv([
            job.path,
            job.number,
            'none',
            '',
            '',
            '',
            '',
            reason,
            '${reply.inputTokens}',
            '${reply.outputTokens}',
          ]));
        }
      } catch (e) {
        failedInARow++;
        stderr.writeln('[number-label] ${job.path}: $e');
        if (e is AiCaptionerError && !e.transient) failedInARow = 8;
      }
      finished++;
      if (finished % 50 == 0 || finished == todo.length) {
        await sink.flush();
        final secs = DateTime.now().difference(started).inSeconds;
        stdout.writeln('[number-label] $finished / ${todo.length} · '
            '$marked marked · $skipped no number · '
            '${tokensIn + tokensOut} tokens · ${secs}s');
      }
    }
  }

  await Future.wait([for (var i = 0; i < readers; i++) reader()]);
  await sink.flush();
  await sink.close();
  if (failedInARow >= 8) {
    throw StateError('stopped: the AI service kept failing');
  }
  stdout.writeln('[number-label] done: $marked marked, $skipped no number, '
      '$tokensIn in / $tokensOut out tokens');
}

Future<List<_Job>> _readJobs(String inputPath) async {
  final jobs = <_Job>[];
  for (final line in (await File(inputPath).readAsLines()).skip(1)) {
    final row = _parseCsvLine(line);
    if (row.length >= 3) jobs.add(_Job(row[0], row[1], row[2]));
  }
  return jobs;
}

Future<Set<String>> _donePaths(File out, String header) async {
  final done = <String>{};
  if (await out.exists()) {
    for (final line in (await out.readAsLines()).skip(1)) {
      final row = _parseCsvLine(line);
      if (row.isNotEmpty) done.add(row[0]);
    }
  } else {
    await out.writeAsString('$header\n');
  }
  return done;
}

/// Apple's reader over every photo: free, on this Mac.
Future<void> runNumberOcr(
  String inputPath,
  String outputPath, {
  int readers = 4,
}) async {
  final jobs = await _readJobs(inputPath);
  final out = File(outputPath);
  final done = await _donePaths(
      out, 'path,number,read,x,y,w,h,confidence,region,digits');
  final todo = jobs.where((j) => !done.contains(j.path)).toList();
  stdout.writeln('[number-ocr] ${jobs.length} photos, ${done.length} done '
      'before, ${todo.length} to go');
  var next = 0;
  var finished = 0;
  var read = 0;
  final sink = out.openWrite(mode: FileMode.append);
  final started = DateTime.now();

  Future<void> reader() async {
    while (next < todo.length) {
      final job = todo[next++];
      List<JerseyOcrHit> hits;
      try {
        hits = await JerseyOcrChannel.recognize(path: job.path, batch: true)
            .timeout(const Duration(seconds: 60));
      } catch (e) {
        stderr.writeln('[number-ocr] ${job.path}: $e');
        hits = const [];
      }
      final digits = [
        for (final h in hits)
          if (RegExp(r'^\d{1,2}$').hasMatch(h.text))
            {
              't': h.text,
              'c': double.parse(h.confidence.toStringAsFixed(2)),
              'x': double.parse(h.x.toStringAsFixed(4)),
              'y': double.parse((1 - h.y - h.height).toStringAsFixed(4)),
              'w': double.parse(h.width.toStringAsFixed(4)),
              'h': double.parse(h.height.toStringAsFixed(4)),
              if (h.region != null) 'r': h.region,
            },
      ];
      final match = digits
          .where((d) => d['t'] == job.number)
          .fold<Map<String, Object?>?>(
              null,
              (best, d) => best == null ||
                      (d['w'] as double) * (d['h'] as double) >
                          (best['w'] as double) * (best['h'] as double)
                  ? d
                  : best);
      if (match != null) read++;
      sink.writeln(_csv([
        job.path,
        job.number,
        match == null ? '0' : '1',
        '${match?['x'] ?? ''}',
        '${match?['y'] ?? ''}',
        '${match?['w'] ?? ''}',
        '${match?['h'] ?? ''}',
        '${match?['c'] ?? ''}',
        '${match?['r'] ?? ''}',
        jsonEncode(digits),
      ]));
      finished++;
      if (finished % 100 == 0 || finished == todo.length) {
        await sink.flush();
        final secs = DateTime.now().difference(started).inSeconds;
        stdout.writeln('[number-ocr] $finished / ${todo.length} · '
            '$read read the caption number · ${secs}s');
      }
    }
  }

  await Future.wait([for (var i = 0; i < readers; i++) reader()]);
  await sink.flush();
  await sink.close();
  stdout.writeln('[number-ocr] done: $read of ${todo.length} read');
}

/// Reads only inside each marked box (from a labelling run's out.csv) and
/// counts how often Apple's reader then gets the number: does knowing where
/// the number is fix the read?
Future<void> runRoiCheck(String marksPath) async {
  final lines = (await File(marksPath).readAsString())
      .replaceAll('\u0000', '')
      .split('\n');
  var boxes = 0;
  var got = 0;
  final pads = [0.3, 1.0];
  final gotByPad = {for (final p in pads) p: 0};
  for (final line in lines.skip(1)) {
    final row = _parseCsvLine(line);
    if (row.length < 7 || row[2] != 'box') continue;
    final x = double.tryParse(row[3]);
    final y = double.tryParse(row[4]);
    final w = double.tryParse(row[5]);
    final h = double.tryParse(row[6]);
    if (x == null || y == null || w == null || h == null) continue;
    boxes++;
    var any = false;
    final reads = <String>[];
    for (final pad in pads) {
      final px = w * pad, py = h * pad;
      final left = (x - px).clamp(0.0, 1.0);
      final top = (y - py).clamp(0.0, 1.0);
      final right = (x + w + px).clamp(0.0, 1.0);
      final bottom = (y + h + py).clamp(0.0, 1.0);
      final hits = await JerseyOcrChannel.recognize(
        path: row[0],
        batch: true,
        regionOfInterest: JerseyOcrRegion(
          x: left,
          y: 1 - bottom,
          width: right - left,
          height: bottom - top,
        ),
      ).timeout(const Duration(seconds: 60), onTimeout: () => const []);
      final texts = hits.map((h) => h.text).toList();
      reads.add(texts.take(4).join('/'));
      if (texts.contains(row[1])) {
        gotByPad[pad] = gotByPad[pad]! + 1;
        any = true;
      }
    }
    if (any) got++;
    stdout.writeln('[number-roi] #${row[1]} ${any ? 'READ' : 'miss'} '
        '${reads.join(' | ')}');
  }
  stdout.writeln('[number-roi] done: $got of $boxes read with the box '
      '(${gotByPad.entries.map((e) => 'pad ${e.key}: ${e.value}').join(', ')})');
}

Map<String, dynamic> _answer(String text) {
  final a = text.indexOf('{');
  final b = text.lastIndexOf('}');
  if (a < 0 || b <= a) return const {};
  try {
    final v = jsonDecode(text.substring(a, b + 1));
    return v is Map<String, dynamic> ? v : const {};
  } catch (_) {
    return const {};
  }
}

String _csv(List<String> cells) => cells
    .map((c) => '"${c.replaceAll('"', '""').replaceAll('\n', ' ')}"')
    .join(',');

List<String> _parseCsvLine(String line) {
  final out = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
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
      out.add(cell.toString());
      cell.clear();
    } else {
      cell.write(ch);
    }
  }
  out.add(cell.toString());
  return out;
}

@visibleForTesting
List<String> parseLabelCsvLine(String line) => _parseCsvLine(line);
