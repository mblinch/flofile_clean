import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quick_cap/services/ai_captioner.dart';
import 'package:quick_cap/services/claude_connector_server.dart';

/// Stands in for the controller: three photos, records the tool calls.
class _FakeFloFile {
  final calls = <(String, Map<String, dynamic>)>[];
  final photos = ['a.jpg', 'b.jpg', 'c.jpg'];
  final done = <String>{};
  int index = 0;

  /// Capture times, one per photo, for burst tests.
  List<int>? capturedMs;

  ConnectorToolResult _next(Map<String, Object?> head) {
    while (index < photos.length && done.contains(photos[index])) {
      index++;
    }
    if (index >= photos.length) {
      return ConnectorToolResult(jsonEncode({...head, 'next': null}));
    }
    return ConnectorToolResult(
      jsonEncode({
        ...head,
        'next': {
          'photo': photos[index],
          'index': index + 1,
          'count': photos.length,
        },
      }),
      jpeg: const [1, 2, 3],
    );
  }

  Future<ConnectorToolResult> handle(
    String tool,
    Map<String, dynamic> args,
  ) async {
    calls.add((tool, args));
    switch (tool) {
      case 'get_roster':
        return const ConnectorToolResult('{"home": [{"number": "34"}]}');
      case 'list_verbs':
        return const ConnectorToolResult('{"All": ["Shoots", "Skates"]}');
      case 'next_uncaptioned':
        return _next(const {});
      case 'uncaptioned_photos':
        return ConnectorToolResult(jsonEncode({
          'photos': [
            for (var i = 0; i < photos.length; i++)
              if (!done.contains(photos[i]))
                {
                  'number': i + 1,
                  'photo': photos[i],
                  if (capturedMs != null) 'captured_ms': capturedMs![i],
                },
          ],
        }));
      case 'peek_photo':
        final n = args['number'] as int;
        if (args['crop'] != null) {
          return const ConnectorToolResult('Crop.', jpeg: [9, 9]);
        }
        return ConnectorToolResult(
          jsonEncode({'photo': photos[n - 1], 'index': n}),
          jpeg: const [1, 2, 3],
        );
      case 'go_to_photo':
        index = (args['number'] as int) - 1;
        return const ConnectorToolResult('{}');
      case 'get_current_photo':
        if (args['crop'] == null) {
          return ConnectorToolResult(
            jsonEncode({'photo': photos[index], 'index': index + 1}),
            jpeg: const [4, 5, 6],
          );
        }
        return const ConnectorToolResult('Crop.', jpeg: [9, 9]);
      case 'caption_photo':
        if (args['verb'] == 'Unfinished') {
          return ConnectorToolResult(
            jsonEncode({
              'captioned': {
                'photo': photos[index],
                'notes': ['Verb does not fit this timing.'],
              },
              'next': null,
            }),
            isError: true,
          );
        }
        if (args['verb'] == 'Flies') {
          return const ConnectorToolResult(
            'No verb "Flies" for hockey (use list_verbs). Nothing changed.',
            isError: true,
          );
        }
        done.add(photos[index]);
        if (args['advance'] == false) {
          return ConnectorToolResult(jsonEncode({
            'captioned': {'photo': photos[index]},
          }));
        }
        return _next({
          'captioned': {'photo': photos[index]},
        });
      case 'skip_photo':
        done.add(photos[index]);
        if (args['advance'] == false) {
          return ConnectorToolResult(jsonEncode({
            'skipped': {'photo': photos[index]},
          }));
        }
        return _next({
          'skipped': {'photo': photos[index]},
        });
    }
    return ConnectorToolResult('Unknown tool: $tool', isError: true);
  }
}

Map<String, Object?> _answer({
  String action = 'caption',
  String? verb = 'Shoots',
  Map<String, num>? crop,
  String reason = '',
}) =>
    {
      'action': action,
      'players': action == 'caption'
          ? [
              {'number': '34', 'team': 'home'},
            ]
          : const [],
      'verb': verb,
      'verb_applies_to': 'all',
      'timing': null,
      'text': null,
      'crop': crop,
      'reason': reason,
    };

void main() {
  // Answers are handed out in order: one photo at a time, unless a test
  // says otherwise.
  setUp(() => AiCaptionRunner.parallel = 1);
  const claude = AiCaptionerSettings(
    provider: AiProvider.anthropic,
    model: 'claude-haiku-5-5',
  );

  /// Replies with [answers] in order, in the provider's own shape.
  (AiCaptionRunner, List<Map<String, dynamic>>) runner(
    List<Map<String, Object?>> answers, {
    bool openAiStyle = false,
  }) {
    final bodies = <Map<String, dynamic>>[];
    var i = 0;
    final r = AiCaptionRunner(
      clientFactory: () => MockClient((http.Request req) async {
        bodies.add({
          ...jsonDecode(req.body) as Map<String, dynamic>,
          '_url': req.url.toString(),
          '_headers': req.headers,
        });
        final text = jsonEncode(answers[i++]);
        return http.Response(
          jsonEncode(openAiStyle
              ? {
                  'choices': [
                    {
                      'message': {'content': '```json\n$text\n```'},
                    },
                  ],
                  'usage': {'prompt_tokens': 1000, 'completion_tokens': 50},
                }
              : {
                  'stop_reason': 'end_turn',
                  'content': [
                    {'type': 'thinking', 'thinking': '', 'signature': 's'},
                    {'type': 'text', 'text': text},
                  ],
                  'usage': {
                    'input_tokens': 400,
                    'cache_read_input_tokens': 600,
                    'output_tokens': 50,
                  },
                }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    return (r, bodies);
  }

  test('captions each photo in one request and adds up the cost', () async {
    final app = _FakeFloFile();
    final (r, bodies) = runner([_answer(), _answer(), _answer()]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.error, isNull);
    expect(r.captioned, 3);
    expect(r.requests, 3);
    expect(r.inputTokens, 3000);
    expect(r.outputTokens, 150);
    // Haiku 5.5: $0.10 in, $0.50 out per million tokens.
    expect(r.costUsd, closeTo(3000 * 0.10 / 1e6 + 150 * 0.50 / 1e6, 1e-12));
    final captions = app.calls.where((c) => c.$1 == 'caption_photo').toList();
    expect(captions, hasLength(3));
    expect(captions.first.$2['verb'], 'Shoots');
    expect(captions.first.$2.containsKey('timing'), isFalse);

    final body = bodies.first;
    expect(body['_url'], 'https://api.anthropic.com/v1/messages');
    expect((body['_headers'] as Map)['x-api-key'], 'k');
    expect(body['model'], 'claude-haiku-5-5');
    expect(body.containsKey('fallbacks'), isFalse);
    expect(body['output_config']['effort'], 'low');
    final system = (body['system'] as List).first as Map;
    expect(system['text'], contains('"number": "34"'));
    expect(system['text'], contains('Shoots'));
    expect(system['cache_control'], {'type': 'ephemeral'});
    // One photo per request: no history carried between photos.
    expect(bodies.last['messages'], hasLength(1));
  });

  test('zoom sends the crop and keeps the first answer in the exchange',
      () async {
    final app = _FakeFloFile()..photos.removeRange(1, 3);
    final (r, bodies) = runner([
      _answer(action: 'zoom', crop: {'x': 0.2, 'y': 0.1, 'w': 0.3, 'h': 0.3}),
      _answer(),
    ]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.captioned, 1);
    final crop = app.calls
        .firstWhere((c) => c.$1 == 'peek_photo' && c.$2['crop'] != null);
    expect(crop.$2['crop'], {'x': 0.2, 'y': 0.1, 'w': 0.3, 'h': 0.3});
    final messages = bodies.last['messages'] as List;
    expect(messages, hasLength(3));
    // The assistant turn goes back as returned, thinking block included.
    expect((messages[1]['content'] as List).first['type'], 'thinking');
    expect((messages[2]['content'] as List).first['type'], 'image');
  });

  test('a verb FloFile rejects gets one correction, then a skip', () async {
    final app = _FakeFloFile()..photos.removeRange(1, 3);
    final (r, _) = runner([_answer(verb: 'Flies'), _answer(verb: 'Flies')]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.captioned, 0);
    expect(r.skipped, 1);
    expect(app.calls.last.$1, 'skip_photo');
    expect(r.log.single, contains('skipped'));
  });

  test('skip passes the reason on; maxPhotos stops the run', () async {
    final app = _FakeFloFile();
    final (r, _) = runner([
      _answer(action: 'skip', verb: null, reason: 'no number visible'),
      _answer(),
    ]);
    await r.run(app.handle, settings: claude, apiKey: 'k', maxPhotos: 2);

    expect(r.skipped, 1);
    expect(r.captioned, 1);
    expect(r.requests, 2);
    final skip = app.calls.firstWhere((c) => c.$1 == 'skip_photo');
    expect(skip.$2['reason'], 'no number visible');
  });

  test('OpenAI-style providers: bearer key, image as data URL, fenced JSON',
      () async {
    final app = _FakeFloFile()..photos.removeRange(1, 3);
    final (r, bodies) = runner([_answer()], openAiStyle: true);
    await r.run(
      app.handle,
      settings: const AiCaptionerSettings(
        provider: AiProvider.gemini,
        model: 'some-flash',
      ),
      apiKey: 'g',
    );

    expect(r.error, isNull);
    expect(r.captioned, 1);
    expect(r.inputTokens, 1000);
    expect(r.costUsd, isNull);
    final body = bodies.single;
    expect(
      body['_url'],
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    );
    expect((body['_headers'] as Map)['authorization'], 'Bearer g');
    final messages = body['messages'] as List;
    expect(messages.first['role'], 'system');
    final image = (messages[1]['content'] as List).last as Map;
    expect(image['image_url']['url'], startsWith('data:image/jpeg;base64,'));
  });

  test('FloFile provider: no key, goes through the aiCaption function',
      () async {
    final app = _FakeFloFile()..photos.removeRange(1, 3);
    final sent = <Map<String, Object?>>[];
    final r = AiCaptionRunner(
      callable: (data) async {
        sent.add(data);
        return {
          'content': [
            {'type': 'text', 'text': jsonEncode(_answer())},
          ],
          'stop_reason': 'end_turn',
          'model': 'claude-haiku-5-5',
          'input_tokens': 2000,
          'output_tokens': 100,
        };
      },
    );
    await r.run(
      app.handle,
      settings: const AiCaptionerSettings(
        provider: AiProvider.flofile,
        model: 'whatever',
      ),
    );

    expect(r.error, isNull);
    expect(r.captioned, 1);
    expect(r.model, 'claude-haiku-5-5');
    expect(r.costUsd, closeTo(2000 * 0.10 / 1e6 + 100 * 0.50 / 1e6, 1e-12));
    expect(sent.single['system'], contains('Shoots'));
    final first = (sent.single['messages'] as List).first as Map;
    expect((first['content'] as List).first['type'], 'image');
  });

  test('"This photo" captions the open photo, captioned or not, and stays',
      () async {
    final app = _FakeFloFile()
      ..done.addAll(['a.jpg', 'b.jpg', 'c.jpg'])
      ..index = 1;
    final (r, bodies) = runner([_answer()]);
    await r.run(
      app.handle,
      settings: claude,
      apiKey: 'k',
      maxPhotos: 1,
      onlyOpenPhoto: true,
    );

    expect(r.error, isNull);
    expect(r.captioned, 1);
    expect(bodies, hasLength(1));
    final caption = app.calls.singleWhere((c) => c.$1 == 'caption_photo');
    expect(caption.$2['advance'], isFalse);
    expect(app.calls.any((c) => c.$1 == 'next_uncaptioned'), isFalse);
    expect(app.index, 1);
  });

  test('with nothing uncaptioned the run says so and sends no request',
      () async {
    final app = _FakeFloFile()..done.addAll(['a.jpg', 'b.jpg', 'c.jpg']);
    final (r, bodies) = runner(const []);
    await r.run(app.handle, settings: claude, apiKey: 'k', maxPhotos: 5);

    expect(r.error, contains('No uncaptioned photos'));
    expect(bodies, isEmpty);
    expect(r.captioned, 0);
  });

  test('a rejected key stops the run with a plain message', () async {
    final app = _FakeFloFile();
    final r = AiCaptionRunner(
      clientFactory: () => MockClient(
        (_) async => http.Response('{"error": {"message": "bad"}}', 401),
      ),
    );
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.error, 'Claude (Anthropic) rejected the API key.');
    expect(r.running, isFalse);
    expect(app.calls.any((c) => c.$1 == 'caption_photo'), isFalse);
  });

  test('a photo the AI service keeps failing on is passed, the run goes on',
      () async {
    AiCaptionRunner.retryDelay = (_) => Duration.zero;
    addTearDown(
      () => AiCaptionRunner.retryDelay =
          (attempt) => Duration(seconds: 2 + attempt * 4),
    );
    final app = _FakeFloFile();
    var calls = 0;
    final r = AiCaptionRunner(
      callable: (data) async {
        calls++;
        // Photo b: the first try and both retries fail.
        if (calls >= 2 && calls <= 4) {
          throw AiCaptionerError('busy', transient: true);
        }
        return {
          'content': [
            {'type': 'text', 'text': jsonEncode(_answer())},
          ],
          'stop_reason': 'end_turn',
          'input_tokens': 10,
          'output_tokens': 1,
        };
      },
    );
    await r.run(
      app.handle,
      settings: const AiCaptionerSettings(
        provider: AiProvider.flofile,
        model: 'x',
      ),
    );

    expect(r.error, isNull);
    expect(r.captioned, 2);
    expect(r.skipped, 1);
    expect(calls, 5);
  });

  test('a caption FloFile could not finish passes that photo only', () async {
    final app = _FakeFloFile();
    final (r, _) = runner([
      _answer(),
      _answer(verb: 'Unfinished'),
      _answer(),
    ]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.error, isNull);
    expect(r.captioned, 2);
    expect(r.skipped, 1);
    expect(r.log.join('\n'), contains('Verb does not fit this timing.'));
  });

  test('a photo that keeps coming back is captioned once per run', () async {
    // FloFile keeps offering a.jpg as uncaptioned after it is captioned.
    final app = _FakeFloFile()..photos.removeRange(1, 3);
    Future<ConnectorToolResult> stuck(String tool, Map<String, dynamic> a) {
      if (tool == 'caption_photo') {
        return Future.value(ConnectorToolResult(jsonEncode({
          'captioned': {'photo': 'a.jpg'},
          'next': {'photo': 'a.jpg', 'index': 1, 'count': 1},
        })));
      }
      return app.handle(tool, a);
    }

    final (r, _) = runner([_answer(), _answer(), _answer()]);
    await r.run(stuck, settings: claude, apiKey: 'k');

    expect(r.error, isNull);
    expect(r.captioned, 1);
  });

  test('several photos with the AI at once, each captioned once', () async {
    AiCaptionRunner.parallel = 3;
    final app = _FakeFloFile()..photos.addAll(['d.jpg', 'e.jpg', 'f.jpg']);
    final (r, bodies) = runner([for (var i = 0; i < 6; i++) _answer()]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.error, isNull);
    expect(r.captioned, 6);
    expect(r.total, 6);
    expect(bodies, hasLength(6));
    expect(app.done, containsAll(app.photos));
    // One caption per photo, each written to the photo it was for.
    expect(app.calls.where((c) => c.$1 == 'caption_photo'), hasLength(6));
  });

  test('a burst is sent to the AI once and the rest get its caption', () async {
    final app = _FakeFloFile()
      ..photos.add('d.jpg')
      // a, b, c within a second: one burst. d five seconds later.
      ..capturedMs = [0, 200, 400, 5000];
    final (r, bodies) = runner([_answer(), _answer()]);
    await r.run(app.handle, settings: claude, apiKey: 'k');

    expect(r.error, isNull);
    expect(bodies, hasLength(2));
    expect(r.captioned, 4);
    expect(r.log.where((l) => l.contains('same as the burst')), hasLength(2));
  });

  test('bursts: only neighbours shot under a second apart', () {
    final groups = AiCaptionRunner.burstsOf([
      {'number': 1, 'captured_ms': 0},
      {'number': 2, 'captured_ms': 300},
      {'number': 4, 'captured_ms': 400}, // not next to 2: own group
      {'number': 5, 'captured_ms': 2000},
      {'number': 6},
    ]);
    expect(groups.map((g) => g.map((p) => p['number']).toList()).toList(), [
      [1, 2],
      [4],
      [5],
      [6],
    ]);
  });
}
