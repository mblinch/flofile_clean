import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Admin test: ask Claude (Anthropic API) to pick the caption verb for a
/// photo, and report the tokens it cost.
///
/// Dart has no official Anthropic SDK, so this is the raw HTTP Messages API.
/// The API key is kept in the login keychain, typed in by the admin in
/// Preferences → Admin.
class ClaudeVerbPick {
  const ClaudeVerbPick({
    required this.verb,
    required this.confidence,
    required this.why,
    required this.model,
    required this.inputTokens,
    required this.outputTokens,
    required this.ms,
  });

  /// One of the verbs it was given (exact label), or null when it couldn't
  /// tell.
  final String? verb;
  final double confidence;
  final String why;
  final String model;
  final int inputTokens;
  final int outputTokens;
  final int ms;

  int get totalTokens => inputTokens + outputTokens;

  /// Claude Opus 5.5 list price: $4 / $20 per million input / output tokens.
  double get costUsd => inputTokens * 4 / 1e6 + outputTokens * 20 / 1e6;
}

class ClaudeVerbPickError implements Exception {
  ClaudeVerbPickError(this.message);
  final String message;
  @override
  String toString() => message;
}

class ClaudeVerbPicker {
  ClaudeVerbPicker._();

  static const model = 'claude-opus-5-5';
  static const _keyName = 'anthropic_api_key';

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.first_unlock,
      usesDataProtectionKeychain: false,
    ),
  );

  static Future<String?> readApiKey() async {
    try {
      final v = (await _storage.read(key: _keyName))?.trim();
      debugPrint('ClaudeVerbPicker: read key -> '
          '${v == null || v.isEmpty ? 'none' : 'found (${v.length} chars)'}');
      return (v == null || v.isEmpty) ? null : v;
    } catch (e) {
      debugPrint('ClaudeVerbPicker: read key failed: $e');
      return null;
    }
  }

  static Future<void> saveApiKey(String? key) async {
    final v = key?.trim() ?? '';
    try {
      if (v.isEmpty) {
        await _storage.delete(key: _keyName);
        debugPrint('ClaudeVerbPicker: key removed');
      } else {
        await _storage.write(key: _keyName, value: v);
        debugPrint('ClaudeVerbPicker: key written (${v.length} chars)');
      }
    } catch (e) {
      debugPrint('ClaudeVerbPicker: save key failed: $e');
      rethrow;
    }
  }

  /// Longest edge sent to Claude. Images are resized to about this anyway,
  /// and a smaller upload costs fewer input tokens.
  static const _maxPx = 1024;

  static Future<List<int>> _jpegFor(String path) async {
    final dir = await Directory.systemTemp.createTemp('flo_claude_verb_');
    try {
      final out = '${dir.path}/photo.jpg';
      final r = await Process.run('sips', [
        '-s', 'format', 'jpeg',
        '-s', 'formatOptions', '80',
        '-Z', '$_maxPx',
        path,
        '--out', out,
      ]);
      if (r.exitCode != 0) {
        throw ClaudeVerbPickError('Could not resize the photo (sips).');
      }
      return await File(out).readAsBytes();
    } finally {
      await dir.delete(recursive: true);
    }
  }

  static Future<ClaudeVerbPick> pick({
    required String photoPath,
    required String sport,
    required List<String> verbs,
    String? context,
  }) async {
    String? apiKey;
    try {
      final v = (await _storage.read(key: _keyName))?.trim();
      apiKey = (v == null || v.isEmpty) ? null : v;
    } catch (e) {
      throw ClaudeVerbPickError('Keychain read failed: $e');
    }
    if (apiKey == null) {
      throw ClaudeVerbPickError(
        'No Claude API key in the keychain (checked '
        '${DateTime.now().toIso8601String().substring(11, 19)}). '
        'Add one in Preferences → Admin.',
      );
    }
    if (verbs.isEmpty) throw ClaudeVerbPickError('No verbs for this sport.');
    final jpeg = await _jpegFor(photoPath);

    final prompt = StringBuffer()
      ..writeln('This is a $sport photo from a game. Pick the one verb from '
          'the list that best describes what the main player in the photo '
          'is doing, as a sports photo agency caption would.')
      ..writeln('Give confidence from 0 to 1. Answer with the verb exactly as '
          'written in the list. If the '
          'photo does not clearly show any of them, set verb to null.')
      ..writeln()
      ..writeln('Verbs:')
      ..writeln(verbs.map((v) => '- $v').join('\n'));
    if (context != null && context.trim().isNotEmpty) {
      prompt
        ..writeln()
        ..writeln('Context: ${context.trim()}');
    }

    final body = {
      'model': model,
      'max_tokens': 4000,
      // Simple classification: low effort keeps thinking (always on for this
      // model) and token spend small.
      'output_config': {
        'effort': 'low',
        'format': {
          'type': 'json_schema',
          'schema': {
            'type': 'object',
            'properties': {
              'verb': {
                'anyOf': [
                  {'type': 'string', 'enum': verbs},
                  {'type': 'null'},
                ],
              },
              'confidence': {'type': 'number'},
              'why': {'type': 'string'},
            },
            'required': ['verb', 'confidence', 'why'],
            'additionalProperties': false,
          },
        },
      },
      // If a safety classifier declines, re-run on Anthropic's recommended
      // fallback model inside the same call.
      'fallbacks': 'default',
      'messages': [
        {
          'role': 'user',
          'content': [
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': base64Encode(jpeg),
              },
            },
            {'type': 'text', 'text': prompt.toString()},
          ],
        },
      ],
    };

    final sw = Stopwatch()..start();
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('https://api.anthropic.com/v1/messages'),
            headers: {
              'content-type': 'application/json',
              'x-api-key': apiKey,
              'anthropic-version': '2026-10-21',
              'anthropic-beta': 'server-side-fallback-2026-07-01',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 90));
    } on SocketException {
      throw ClaudeVerbPickError('No connection to the Claude API.');
    }
    sw.stop();

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw ClaudeVerbPickError('Claude API error ${res.statusCode}.');
    }
    if (res.statusCode != 200) {
      final err = (json['error'] as Map?)?['message']?.toString();
      throw ClaudeVerbPickError(switch (res.statusCode) {
        401 => 'Claude API key was rejected.',
        429 => 'Claude API rate limit — try again shortly.',
        _ => 'Claude API error ${res.statusCode}${err == null ? '' : ': $err'}',
      });
    }

    final usage = (json['usage'] as Map?) ?? const {};
    final inTok = (usage['input_tokens'] as num?)?.toInt() ?? 0;
    final outTok = (usage['output_tokens'] as num?)?.toInt() ?? 0;
    final served = json['model']?.toString() ?? model;

    if (json['stop_reason'] == 'refusal') {
      return ClaudeVerbPick(
        verb: null,
        confidence: 0,
        why: 'Claude declined this photo.',
        model: served,
        inputTokens: inTok,
        outputTokens: outTok,
        ms: sw.elapsedMilliseconds,
      );
    }

    // Thinking blocks come first; the JSON answer is the text block.
    final content = (json['content'] as List?) ?? const [];
    final text = content
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text']?.toString() ?? '')
        .join();
    Map<String, dynamic> answer;
    try {
      answer = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      throw ClaudeVerbPickError(
        json['stop_reason'] == 'max_tokens'
            ? 'Claude ran out of tokens before answering.'
            : 'Claude gave no readable answer.',
      );
    }
    final verb = answer['verb']?.toString();
    return ClaudeVerbPick(
      verb: verbs.contains(verb) ? verb : null,
      confidence: ((answer['confidence'] as num?)?.toDouble() ?? 0)
          .clamp(0.0, 1.0),
      why: answer['why']?.toString() ?? '',
      model: served,
      inputTokens: inTok,
      outputTokens: outTok,
      ms: sw.elapsedMilliseconds,
    );
  }
}
