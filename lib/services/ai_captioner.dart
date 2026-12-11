import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'claude_connector_server.dart';

/// Which AI helps with captions. One at a time.
enum AiMode {
  off('Off'),

  /// On-device verb model (Suggest mode).
  flofile('FloFile model'),

  /// The Claude desktop app drives FloFile through the connector.
  connector('Claude Connector'),

  /// FloFile calls a model itself with the user's API key.
  api('API model');

  const AiMode(this.label);
  final String label;
}

/// AI captioning inside FloFile, on the user's own API key.
///
/// The Claude connector lets the Claude desktop app drive FloFile. This does
/// the same work without it: FloFile sends each uncaptioned photo to a vision
/// model, gets one JSON answer (players, verb, timing), and applies it
/// through the same tool handler the connector uses, so matching, saving and
/// the "written by AI" marks behave the same.
///
/// One request per photo (two or three when the model asks to zoom in on a
/// jersey number), with no growing conversation, so the cost per photo is
/// flat. Dart has no official Anthropic SDK: these are raw HTTP calls.
enum AiProvider {
  /// FloFile's own key, held by the `aiCaption` Cloud Function: the user
  /// adds nothing. The server picks the model.
  flofile(
    label: 'FloFile (no key needed)',
    baseUrl: '',
    defaultModel: 'claude-haiku-5-5',
    keyName: '',
    keyHint: '',
    models: [],
  ),
  anthropic(
    label: 'Claude (Anthropic)',
    baseUrl: 'https://api.anthropic.com/v1',
    defaultModel: 'claude-haiku-5-5',
    keyName: 'anthropic_api_key',
    keyHint: 'sk-ant-…',
    models: ['claude-haiku-5-5', 'claude-sonnet-5-5', 'claude-opus-5-5'],
  ),
  openai(
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-5.4-mini',
    keyName: 'ai_key_openai',
    keyHint: 'sk-…',
    models: ['gpt-5.4-nano', 'gpt-5.4-mini', 'gpt-5.4'],
  ),
  gemini(
    label: 'Gemini (Google)',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    defaultModel: 'gemini-3.5-flash-lite',
    keyName: 'ai_key_gemini',
    keyHint: 'AIza…',
    models: ['gemini-3.5-flash-lite', 'gemini-3.8-flash'],
  ),
  openrouter(
    label: 'OpenRouter (any model)',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'google/gemini-3.5-flash-lite',
    keyName: 'ai_key_openrouter',
    keyHint: 'sk-or-…',
    models: [],
  );

  const AiProvider({
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    required this.keyName,
    required this.keyHint,
    required this.models,
  });

  final String label;
  final String baseUrl;
  final String defaultModel;

  /// Keychain entry. Claude shares the key of the Ask Claude verb test.
  final String keyName;
  final String keyHint;

  /// Suggestions only: the model field takes any id the provider serves.
  final List<String> models;

  /// False for [flofile]: the key lives on FloFile's server.
  bool get needsKey => keyName.isNotEmpty;
}

/// List price in US dollars per million tokens, where known.
class AiPrice {
  const AiPrice(this.input, this.output, {this.confirmed = true});
  final double input;
  final double output;

  /// False for prices read from a web search rather than the provider's
  /// own table: shown with "about".
  final bool confirmed;

  static const _byModel = <String, AiPrice>{
    'claude-haiku-5-5': AiPrice(0.10, 0.50),
    'claude-sonnet-5-5': AiPrice(2, 10),
    'claude-opus-5-5': AiPrice(4, 20),
    'claude-fable-5-2': AiPrice(8, 40),
    'gpt-5.4-nano': AiPrice(0.20, 1.25, confirmed: false),
    'gpt-5.4-mini': AiPrice(0.75, 4.50, confirmed: false),
    'gpt-5.4': AiPrice(2.50, 15, confirmed: false),
    'gemini-3.5-flash-lite': AiPrice(0.30, 2.50, confirmed: false),
    'gemini-3.8-flash': AiPrice(0.75, 3.75, confirmed: false),
  };

  static AiPrice? forModel(String model) =>
      _byModel[model] ?? _byModel[model.split('/').last];

  double cost(int inputTokens, int outputTokens) =>
      inputTokens * input / 1e6 + outputTokens * output / 1e6;
}

class AiCaptionerSettings {
  const AiCaptionerSettings({required this.provider, required this.model});
  final AiProvider provider;
  final String model;

  static const _keyProvider = 'ai_captioner_provider';
  static String _keyModel(AiProvider p) => 'ai_captioner_model_${p.name}';

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.first_unlock,
      usesDataProtectionKeychain: false,
    ),
  );

  static Future<AiCaptionerSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_keyProvider);
    final provider = AiProvider.values.firstWhere(
      (p) => p.name == name,
      orElse: () => AiProvider.flofile,
    );
    return AiCaptionerSettings(
      provider: provider,
      model: await modelFor(provider),
    );
  }

  static Future<String> modelFor(AiProvider provider) async {
    if (!provider.needsKey) return provider.defaultModel;
    final prefs = await SharedPreferences.getInstance();
    final m = prefs.getString(_keyModel(provider))?.trim() ?? '';
    return m.isEmpty ? provider.defaultModel : m;
  }

  static Future<void> saveProvider(AiProvider provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProvider, provider.name);
  }

  static Future<void> saveModel(AiProvider provider, String model) async {
    final prefs = await SharedPreferences.getInstance();
    final m = model.trim();
    if (m.isEmpty) {
      await prefs.remove(_keyModel(provider));
    } else {
      await prefs.setString(_keyModel(provider), m);
    }
  }

  static Future<String?> readKey(AiProvider provider) async {
    if (!provider.needsKey) return null;
    try {
      final v = (await _storage.read(key: provider.keyName))?.trim();
      return (v == null || v.isEmpty) ? null : v;
    } catch (e) {
      debugPrint('AiCaptioner: keychain read failed: $e');
      return null;
    }
  }

  /// Empty or null removes the key.
  static Future<void> saveKey(AiProvider provider, String? key) async {
    if (!provider.needsKey) return;
    final v = key?.trim() ?? '';
    if (v.isEmpty) {
      await _storage.delete(key: provider.keyName);
    } else {
      await _storage.write(key: provider.keyName, value: v);
    }
  }
}

class AiCaptionerError implements Exception {
  AiCaptionerError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The model's reply to one request.
class AiReply {
  const AiReply({
    required this.text,
    required this.inputTokens,
    required this.outputTokens,
    this.refused = false,
    this.model,
  });

  /// The model that answered, when the server chose it.
  final String? model;
  final String text;
  final int inputTokens;
  final int outputTokens;
  final bool refused;
}

/// One photo's exchange with the model. Keeps the provider's own message
/// list, so a follow-up (a zoomed crop, a correction) carries the first
/// answer along exactly as the provider returned it.
class AiChat {
  AiChat({
    required this.provider,
    required this.model,
    required this.apiKey,
    required this.system,
    http.Client? client,
    this.callable,
  }) : _client = client ?? http.Client();

  /// Stands in for the `aiCaption` Cloud Function in tests.
  final Future<Map<String, dynamic>> Function(Map<String, Object?> data)?
      callable;

  final AiProvider provider;
  final String model;
  final String apiKey;
  final String system;
  final http.Client _client;
  final List<Map<String, Object?>> _messages = [];

  static const _timeout = Duration(seconds: 120);

  /// The answer every provider is asked for.
  static const answerSchema = <String, Object?>{
    'type': 'object',
    'properties': {
      'action': {
        'type': 'string',
        'enum': ['caption', 'custom', 'skip', 'zoom'],
      },
      'players': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'number': {'type': 'string'},
            'team': {
              'type': 'string',
              'enum': ['home', 'away'],
            },
          },
          'required': ['number', 'team'],
          'additionalProperties': false,
        },
      },
      'verb': {
        'anyOf': [
          {'type': 'string'},
          {'type': 'null'},
        ],
      },
      'verb_applies_to': {
        'type': 'string',
        'enum': ['all', 'first'],
      },
      'timing': {
        'anyOf': [
          {'type': 'string'},
          {'type': 'null'},
        ],
      },
      'text': {
        'anyOf': [
          {'type': 'string'},
          {'type': 'null'},
        ],
      },
      'crop': {
        'anyOf': [
          {
            'type': 'object',
            'properties': {
              'x': {'type': 'number'},
              'y': {'type': 'number'},
              'w': {'type': 'number'},
              'h': {'type': 'number'},
            },
            'required': ['x', 'y', 'w', 'h'],
            'additionalProperties': false,
          },
          {'type': 'null'},
        ],
      },
      'reason': {'type': 'string'},
    },
    'required': [
      'action',
      'players',
      'verb',
      'verb_applies_to',
      'timing',
      'text',
      'crop',
      'reason',
    ],
    'additionalProperties': false,
  };

  /// FloFile's server speaks the Messages API shape too.
  bool get _anthropic =>
      provider == AiProvider.anthropic || provider == AiProvider.flofile;

  void addUser(String text, {List<int>? jpeg}) {
    if (_anthropic) {
      _messages.add({
        'role': 'user',
        'content': [
          if (jpeg != null)
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': base64Encode(jpeg),
              },
            },
          {'type': 'text', 'text': text},
        ],
      });
    } else {
      _messages.add({
        'role': 'user',
        'content': [
          {'type': 'text', 'text': text},
          if (jpeg != null)
            {
              'type': 'image_url',
              'image_url': {
                'url': 'data:image/jpeg;base64,${base64Encode(jpeg)}',
              },
            },
        ],
      });
    }
  }

  Future<AiReply> send() => switch (provider) {
        AiProvider.flofile => _sendFloFile(),
        AiProvider.anthropic => _sendAnthropic(),
        _ => _sendOpenAiStyle(),
      };

  /// Through the `aiCaption` Cloud Function, which holds the key, picks the
  /// model and counts the user's monthly use.
  Future<AiReply> _sendFloFile() async {
    final data = <String, Object?>{'system': system, 'messages': _messages};
    final Map<String, dynamic> json;
    try {
      if (callable != null) {
        json = await callable!(data);
      } else {
        final result = await FirebaseFunctions.instance
            .httpsCallable(
              'aiCaption',
              options: HttpsCallableOptions(timeout: _timeout),
            )
            .call<Object?>(data);
        json = (jsonDecode(jsonEncode(result.data)) as Map)
            .cast<String, dynamic>();
      }
    } on FirebaseFunctionsException catch (e) {
      throw AiCaptionerError(switch (e.code) {
        'unauthenticated' => 'Sign in to FloFile to use AI captioning.',
        'not-found' => 'FloFile\'s AI service is not set up yet (the '
            'aiCaption function is not deployed).',
        'deadline-exceeded' => 'FloFile\'s AI service took too long.',
        _ => e.message ?? 'FloFile\'s AI service failed (${e.code}).',
      });
    }
    final content = (json['content'] as List?) ?? const [];
    _messages.add({'role': 'assistant', 'content': content});
    final text = content
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text']?.toString() ?? '')
        .join();
    if (json['stop_reason'] == 'max_tokens' && text.trim().isEmpty) {
      throw AiCaptionerError('The model ran out of tokens before answering.');
    }
    return AiReply(
      text: text,
      inputTokens: (json['input_tokens'] as num?)?.toInt() ?? 0,
      outputTokens: (json['output_tokens'] as num?)?.toInt() ?? 0,
      refused: json['stop_reason'] == 'refusal',
      model: json['model']?.toString(),
    );
  }

  Future<Map<String, dynamic>> _post(
    String url,
    Map<String, String> headers,
    Map<String, Object?> body,
  ) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse(url),
            headers: {'content-type': 'application/json', ...headers},
            body: jsonEncode(body),
          )
          .timeout(_timeout);
    } on SocketException {
      throw AiCaptionerError('No connection to ${provider.label}.');
    } on TimeoutException {
      throw AiCaptionerError('${provider.label} took too long to answer.');
    }
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      // Gemini's OpenAI-style endpoint wraps errors in a list.
      final first =
          decoded is List && decoded.isNotEmpty ? decoded.first : decoded;
      if (first is Map<String, dynamic>) json = first;
    } catch (_) {}
    if (res.statusCode != 200) {
      final err = json?['error'];
      final detail = err is Map ? err['message']?.toString() : err?.toString();
      throw AiCaptionerError(switch (res.statusCode) {
        401 || 403 => '${provider.label} rejected the API key.',
        404 => '${provider.label} has no model "$model".'
            '${detail == null ? '' : ' $detail'}',
        429 => '${provider.label} rate limit or no credit left.'
            '${detail == null ? '' : ' $detail'}',
        _ => '${provider.label} error ${res.statusCode}'
            '${detail == null ? '' : ': $detail'}',
      });
    }
    if (json == null) {
      throw AiCaptionerError('${provider.label} gave an unreadable reply.');
    }
    return json;
  }

  Future<AiReply> _sendAnthropic() async {
    // Models with a server-side fallback for a declined request.
    final fallback = model.startsWith('claude-opus-5') ||
        model.startsWith('claude-sonnet-5-5') ||
        model.startsWith('claude-fable-5');
    final json = await _post('${provider.baseUrl}/messages', {
      'x-api-key': apiKey,
      'anthropic-version': '2026-10-21',
      if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
    }, {
      'model': model,
      'max_tokens': 4000,
      // Roster, verbs and rules are the same for every photo of a game:
      // cached, they bill at a fraction of the input price.
      'system': [
        {
          'type': 'text',
          'text': system,
          'cache_control': {'type': 'ephemeral'},
        },
      ],
      // Reading a number and picking a verb is light work: low effort
      // keeps thinking (and the bill) small.
      'output_config': {
        'effort': 'low',
        'format': {'type': 'json_schema', 'schema': answerSchema},
      },
      if (fallback) 'fallbacks': 'default',
      'messages': _messages,
    });
    final usage = (json['usage'] as Map?) ?? const {};
    int n(String k) => (usage[k] as num?)?.toInt() ?? 0;
    final content = (json['content'] as List?) ?? const [];
    // Thinking blocks go back unchanged with any follow-up.
    _messages.add({'role': 'assistant', 'content': content});
    final text = content
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text']?.toString() ?? '')
        .join();
    if (json['stop_reason'] == 'max_tokens' && text.trim().isEmpty) {
      throw AiCaptionerError('The model ran out of tokens before answering.');
    }
    return AiReply(
      text: text,
      inputTokens: n('input_tokens') +
          n('cache_creation_input_tokens') +
          n('cache_read_input_tokens'),
      outputTokens: n('output_tokens'),
      refused: json['stop_reason'] == 'refusal',
    );
  }

  Future<AiReply> _sendOpenAiStyle() async {
    final json = await _post('${provider.baseUrl}/chat/completions', {
      'authorization': 'Bearer $apiKey',
    }, {
      'model': model,
      'messages': [
        {'role': 'system', 'content': system},
        ..._messages,
      ],
      'response_format': {'type': 'json_object'},
    });
    final usage = (json['usage'] as Map?) ?? const {};
    final choice =
        ((json['choices'] as List?) ?? const []).whereType<Map>().firstOrNull;
    final message = (choice?['message'] as Map?) ?? const {};
    final text = message['content']?.toString() ?? '';
    _messages.add({'role': 'assistant', 'content': text});
    return AiReply(
      text: text,
      inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
      outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
      refused: (message['refusal']?.toString() ?? '').isNotEmpty ||
          choice?['finish_reason'] == 'content_filter',
    );
  }

  void close() => _client.close();
}

/// Captions the open set photo by photo. One per controller; the UI listens.
class AiCaptionRunner extends ChangeNotifier {
  AiCaptionRunner({http.Client Function()? clientFactory, this.callable})
      : _clientFactory = clientFactory ?? http.Client.new;

  /// Stands in for the `aiCaption` Cloud Function in tests.
  final Future<Map<String, dynamic>> Function(Map<String, Object?> data)?
      callable;

  final http.Client Function() _clientFactory;

  bool running = false;
  bool _stop = false;
  int captioned = 0;
  int skipped = 0;
  int inputTokens = 0;
  int outputTokens = 0;
  int requests = 0;
  String model = '';
  String? error;

  /// What happened to each photo, newest last ("IMG_1.jpg: skipped: …").
  final List<String> log = [];

  int get photos => captioned + skipped;

  /// This run captions only the open photo and stays on it.
  bool _onlyOpen = false;

  /// Null when the model's price is not known.
  double? get costUsd =>
      AiPrice.forModel(model)?.cost(inputTokens, outputTokens);

  bool get costIsApproximate => AiPrice.forModel(model)?.confirmed == false;

  String get summary {
    final cost = costUsd;
    return [
      '$captioned captioned',
      if (skipped > 0) '$skipped skipped',
      '${inputTokens + outputTokens} tokens',
      if (cost != null)
        '${costIsApproximate ? 'about ' : ''}\$${cost.toStringAsFixed(cost < 0.1 ? 4 : 2)}',
    ].join(' · ');
  }

  /// Stops after the photo in hand.
  void stop() {
    if (!running) return;
    _stop = true;
    notifyListeners();
  }

  bool get stopping => running && _stop;

  static const _maxZooms = 2;

  static String systemPrompt({
    required String roster,
    required String verbs,
    String? instructions,
  }) =>
      '''
You caption sports photos for a photo agency inside FloFile. For each photo
you get the image and FloFile's state for it (teams, capture time, timing).
Answer with one JSON object and nothing else:

{"action": "caption" | "custom" | "skip" | "zoom",
 "players": [{"number": "34", "team": "home" | "away"}],
 "verb": "<a verb from the list, exactly as written>" or null,
 "verb_applies_to": "all" | "first",
 "timing": null or a timing value,
 "text": null or a sentence (action "custom" only),
 "crop": null or {"x": 0-1, "y": 0-1, "w": 0-1, "h": 0-1} (action "zoom" only),
 "reason": "<a few words on what you saw>"}

- caption: the usual case. List the players in the photo that matter,
  subject first, by jersey number and team, and pick the verb for what the
  subject is doing. With several players from one team the verb is shared
  ("A and B guard the net"); set verb_applies_to to "first" when only the
  first player does it and teammates are with them ("Matthews celebrates a
  goal with Raddysh and Marchenko"). Otherwise use "all".
- zoom: you need a closer look to read a number. Give the area as fractions
  of the photo (x, y from the top left; w, h its size). You get that area at
  higher resolution and answer again. At most $_maxZooms per photo.
- custom: the photo has no roster player to name (anthem singer, a detail
  of equipment, fans). Put one sentence in text, e.g. "A detail view of a
  Toronto Maple Leafs helmet". FloFile adds the dateline, venue and byline.
- skip: no number is readable or the action is unclear. Say why in reason.

Identify players only from what is visible: jersey numbers, names on
jerseys, team colours and context. Never identify anyone from their face.
If a number is not readable, zoom or skip rather than guess: a wrong name
in a published caption is worse than a skipped photo.

Timing: leave it null to keep the timing FloFile already has for the photo
(selected_timing), or, when it has none, the period the photos shot before
and after it agree on (likely_timing), which FloFile fills in itself. Set
it only when the photo clearly shows otherwise ("pre-game" for warm-ups or
anthems, "post-game" for handshakes and celebrations after the final
whistle).

Rosters:
$roster

Verbs:
$verbs${instructions == null || instructions.trim().isEmpty ? '' : '\n\nFrom the photographer:\n${instructions.trim()}'}''';

  /// The first JSON object in [text] (models sometimes wrap it in prose or
  /// a code fence), or null.
  @visibleForTesting
  static Map<String, dynamic>? parseAnswer(String text) {
    final a = text.indexOf('{');
    final b = text.lastIndexOf('}');
    if (a < 0 || b <= a) return null;
    try {
      final v = jsonDecode(text.substring(a, b + 1));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _stateOf(String text, String key) {
    final json = parseAnswer(text);
    final v = json?[key];
    return v is Map<String, dynamic> ? v : null;
  }

  /// Captions uncaptioned photos from the open one on, through [handler]
  /// (the controller's connector tool handler), until none are left,
  /// [maxPhotos] is reached, [stop] is called or a request fails.
  Future<void> run(
    ConnectorToolHandler handler, {
    int? maxPhotos,
    String? instructions,
    AiCaptionerSettings? settings,
    String? apiKey,
    bool onlyOpenPhoto = false,
  }) async {
    if (running) return;
    _onlyOpen = onlyOpenPhoto;
    running = true;
    _stop = false;
    captioned = skipped = inputTokens = outputTokens = requests = 0;
    error = null;
    log.clear();
    notifyListeners();
    try {
      final s = settings ?? await AiCaptionerSettings.load();
      model = s.model;
      final key = apiKey ??
          (s.provider.needsKey
              ? await AiCaptionerSettings.readKey(s.provider)
              : '');
      if (key == null) {
        throw AiCaptionerError(
          'No ${s.provider.label} API key. Add one in Preferences → Admin.',
        );
      }
      final roster = await handler('get_roster', const {});
      final verbs = await handler('list_verbs', const {});
      final system = systemPrompt(
        roster: roster.text,
        verbs: verbs.text,
        instructions: instructions,
      );
      // "This photo" captions the open one even when it has a caption;
      // otherwise start from the first photo without one.
      var next = await handler(
        _onlyOpen ? 'get_current_photo' : 'next_uncaptioned',
        const {},
      );
      var first = true;
      while (!_stop) {
        if (next.isError) throw AiCaptionerError(next.text);
        if (_onlyOpen && !first) break;
        // Every reply that moves on carries the next photo as "next".
        final photoState = first && _onlyOpen
            ? parseAnswer(next.text)
            : _stateOf(next.text, 'next');
        if (photoState == null || photoState['photo'] == null) {
          if (first) {
            throw AiCaptionerError(_onlyOpen
                ? 'No photo is open.'
                : 'No uncaptioned photos from here on: nothing to caption.');
          }
          break;
        }
        first = false;
        if (maxPhotos != null && photos >= maxPhotos) break;
        next = await _captionOne(
          handler,
          s,
          key,
          system,
          photoState,
          next.jpeg,
        );
        notifyListeners();
      }
    } on AiCaptionerError catch (e) {
      error = e.message;
    } catch (e) {
      error = 'AI captioning stopped: $e';
    } finally {
      running = false;
      _stop = false;
      notifyListeners();
    }
  }

  /// Captions or skips the open photo; returns the handler's reply, which
  /// carries the next photo.
  Future<ConnectorToolResult> _captionOne(
    ConnectorToolHandler handler,
    AiCaptionerSettings s,
    String key,
    String system,
    Map<String, dynamic> state,
    List<int>? preview,
  ) async {
    final name = state['photo'].toString();
    var jpeg = preview;
    if (jpeg == null) {
      final r = await handler('get_current_photo', const {});
      if (r.isError) throw AiCaptionerError(r.text);
      jpeg = r.jpeg;
    }
    final chat = AiChat(
      provider: s.provider,
      model: s.model,
      apiKey: key,
      system: system,
      client: _clientFactory(),
      callable: callable,
    );
    Future<ConnectorToolResult> skip(String reason) async {
      skipped++;
      log.add('$name: skipped: $reason');
      return handler('skip_photo', {'reason': reason});
    }

    try {
      chat.addUser(
        'Photo ${state['index']} of ${state['count']}.\n'
        '${const JsonEncoder.withIndent('  ').convert(state)}',
        jpeg: jpeg,
      );
      var zooms = 0;
      var corrections = 0;
      while (true) {
        final reply = await chat.send();
        requests++;
        inputTokens += reply.inputTokens;
        outputTokens += reply.outputTokens;
        if (reply.model != null) model = reply.model!;
        notifyListeners();
        if (reply.refused) return await skip('the model declined this photo');
        final a = parseAnswer(reply.text);
        if (a == null) {
          if (corrections++ >= 1) return await skip('no readable answer');
          chat.addUser('Answer with the JSON object only.');
          continue;
        }
        final reason = (a['reason'] ?? '').toString().trim();
        switch (a['action']) {
          case 'zoom':
            final crop = a['crop'];
            if (crop is! Map || zooms >= _maxZooms) {
              chat.addUser('No more zooms for this photo. Caption it from '
                  'what you can read, or skip it.');
              if (corrections++ >= 1)
                return await skip('could not read the photo');
              continue;
            }
            zooms++;
            final r = await handler('get_current_photo', {'crop': crop});
            if (r.isError || r.jpeg == null) {
              chat.addUser('${r.text} Give x, y, w, h as fractions from 0 '
                  'to 1 that stay inside the photo, or answer without '
                  'zooming.');
              continue;
            }
            chat.addUser('The area you asked for.', jpeg: r.jpeg);
            continue;
          case 'skip':
            return await skip(reason.isEmpty ? 'unclear' : reason);
          case 'custom':
          case 'caption':
            final custom = a['action'] == 'custom';
            final timing = (a['timing'] ?? '').toString().trim();
            final r = custom
                ? await handler('set_custom_caption', {
                    'text': (a['text'] ?? '').toString(),
                    if (timing.isNotEmpty) 'timing': timing,
                  })
                : await handler('caption_photo', {
                    'players': a['players'] ?? const [],
                    'verb': (a['verb'] ?? '').toString(),
                    'verb_applies_to':
                        a['verb_applies_to'] == 'first' ? 'first' : 'all',
                    if (timing.isNotEmpty) 'timing': timing,
                    if (_onlyOpen) 'advance': false,
                  });
            if (r.isError && _stateOf(r.text, 'captioned') != null) {
              // Filled in but not written (no city or venue, a file that
              // can't be saved): the next photo would fail the same way.
              final notes = _stateOf(r.text, 'captioned')!['notes'];
              throw AiCaptionerError(
                '$name: ${notes is List ? notes.join(' ') : 'not saved.'}',
              );
            }
            if (r.isError) {
              // FloFile changed nothing (unknown number, verb or timing):
              // let the model fix it once.
              if (corrections++ >= 1) {
                return await skip('FloFile could not use the answer: '
                    '${r.text.split('\n').first}');
              }
              chat.addUser('FloFile could not use that: ${r.text}\n'
                  'Answer again, or skip the photo.');
              continue;
            }
            captioned++;
            log.add('$name: ${custom ? a['text'] : '${a['verb']}'}'
                '${reason.isEmpty ? '' : ' ($reason)'}');
            // set_custom_caption stays on the photo: move on from it.
            if (custom && !_onlyOpen) {
              return await handler('next_uncaptioned', const {});
            }
            return r;
          default:
            if (corrections++ >= 1) return await skip('no usable answer');
            chat.addUser('action must be "caption", "custom", "skip" or '
                '"zoom".');
        }
      }
    } finally {
      chat.close();
    }
  }
}
