// FloFile connector for the Claude desktop app (MCP over stdio).
//
// Claude launches this program and talks MCP (JSON-RPC 2.0, one message per
// line) on stdin/stdout. Each tool call is forwarded to the running FloFile
// app's local bridge (lib/services/claude_connector_server.dart), found via
// ~/Library/Application Support/com.flofilecaptions.app*/claude-connector.json.
// No API key: Claude runs on the user's own Claude plan.
//
// Build:  dart compile exe tool/flofile_mcp.dart -o build/flofile-mcp
// Logs go to stderr only; stdout carries protocol messages only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _serverName = 'flofile';
const _serverVersion = '0.2.0';

const _instructions = '''
FloFile is a sports photo captioning app. These tools work on the photo the
photographer has open in FloFile. Typical flow: get_current_photo (see the
photo plus sport, teams and what is already picked), list_verbs and
get_roster, then set_players and set_verb, then get_state to read the
resulting caption. Use go_to_photo to move through a set.

Batch work: list_photos (only_unsaved: true) shows which photos still need
a caption. For each one: go_to_photo by number, get_current_photo, pick
players and verb, then save_caption if the photographer asked you to save.
Unsaved picks stay with each photo, so when saving is off or not asked for,
fill the photos in and the photographer reviews and saves them. Skip photos where you can't read a number or the action is
unclear, and list those at the end. Check the timing in get_state matches
the photo's capture time order before saving; say so if it looks carried
over.

Identify players only from what is visible: jersey numbers, names on
jerseys, and context. Never identify anyone from their face. If a number
is not readable, say so rather than guessing. Pick the verb exactly as
written in list_verbs. Only call save_caption when
the photographer asked you to save.''';

final _tools = <Map<String, Object?>>[
  {
    'name': 'get_current_photo',
    'description': 'The photo open in FloFile (as an image) with its game '
        'context: sport, home and away teams, timing (period/inning), the '
        'players and verb already picked, and the current caption.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'get_state',
    'description': 'Same game context and current caption as '
        'get_current_photo, without the image. Use after changes.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'list_verbs',
    'description': 'Verbs available for this sport, grouped by category. '
        'set_verb takes one of these labels exactly.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'get_roster',
    'description': 'Home and away rosters: name, jersey number, position.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'set_players',
    'description': 'Add players to the caption, matched to the roster by '
        'jersey number (preferred) or name. Players already picked stay. '
        'Order matters: the first is the caption subject.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'players': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'team': {
                'type': 'string',
                'description': '"home", "away", or the team name.',
              },
              'number': {'type': 'string', 'description': 'Jersey number.'},
              'name': {'type': 'string', 'description': 'Player name.'},
            },
          },
        },
      },
      'required': ['players'],
    },
  },
  {
    'name': 'clear_players',
    'description': 'Remove all picked players from the caption.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'set_verb',
    'description': 'Pick the caption verb, exactly as listed by list_verbs.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'verb': {'type': 'string'},
      },
      'required': ['verb'],
    },
  },
  {
    'name': 'list_photos',
    'description': 'Photos in the open set, in order: number, file name, '
        'capture time, whether it is saved and whether it has a caption. '
        'Use for batch captioning.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'only_unsaved': {
          'type': 'boolean',
          'description': 'Only photos not yet saved with a caption.',
        },
        'from': {
          'type': 'integer',
          'minimum': 1,
          'description': 'Start at this photo number.',
        },
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 500},
      },
    },
  },
  {
    'name': 'save_caption',
    'description': 'Save the current caption into the open photo file, as '
        'FloFile\'s Save does. Needs a player and a verb picked. Only works '
        'when the photographer has turned on "Let Claude save" in FloFile; '
        'otherwise the caption stays filled in for them to save.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'go_to_photo',
    'description': 'Move to the next or previous photo, or to photo '
        'number N (1-based) in the open set.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'direction': {
          'type': 'string',
          'enum': ['next', 'previous'],
        },
        'number': {'type': 'integer', 'minimum': 1},
      },
    },
  },
];

void _log(Object msg) => stderr.writeln('flofile-mcp: $msg');

void _send(Map<String, Object?> msg) => stdout.writeln(jsonEncode(msg));

void _result(Object? id, Map<String, Object?> result) =>
    _send({'jsonrpc': '2.0', 'id': id, 'result': result});

void _error(Object? id, int code, String message) => _send({
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    });

/// Newest claude-connector.json among FloFile installs (release, beta, test).
Future<Map<String, dynamic>?> _bridgeInfo() async {
  final override = Platform.environment['FLOFILE_CONNECTOR_INFO'];
  final candidates = <File>[];
  if (override != null && override.isNotEmpty) {
    candidates.add(File(override));
  } else {
    final home = Platform.environment['HOME'] ?? '';
    final support = Directory('$home/Library/Application Support');
    if (await support.exists()) {
      await for (final e in support.list(followLinks: false)) {
        final name = e.path.split('/').last;
        if (e is Directory && name.startsWith('com.flofilecaptions.app')) {
          candidates.add(File('${e.path}/claude-connector.json'));
        }
      }
    }
  }
  File? best;
  DateTime? bestTime;
  for (final f in candidates) {
    if (!await f.exists()) continue;
    final t = await f.lastModified();
    if (bestTime == null || t.isAfter(bestTime)) {
      best = f;
      bestTime = t;
    }
  }
  if (best == null) return null;
  try {
    return jsonDecode(await best.readAsString()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

const _notRunning = 'FloFile is not reachable. Open FloFile and turn on '
    'Preferences → Admin → Claude connector, then try again.';

Future<Map<String, Object?>> _callTool(
  String name,
  Map<String, dynamic> args,
) async {
  Map<String, Object?> textResult(String text, {bool isError = false}) => {
        'content': [
          {'type': 'text', 'text': text},
        ],
        'isError': isError,
      };

  final info = await _bridgeInfo();
  final port = (info?['port'] as num?)?.toInt();
  final token = info?['token']?.toString();
  if (port == null || token == null) return textResult(_notRunning, isError: true);

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client.post('127.0.0.1', port, '/tool');
    req.headers
      ..contentType = ContentType.json
      ..set('authorization', 'Bearer $token');
    req.write(jsonEncode({'tool': name, 'args': args}));
    final res = await req.close().timeout(const Duration(seconds: 60));
    final body = await utf8.decodeStream(res);
    if (res.statusCode != 200) {
      return textResult(
        res.statusCode == 401
            ? 'FloFile refused the connection (restart the connector).'
            : 'FloFile error ${res.statusCode}.',
        isError: true,
      );
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final content = <Map<String, Object?>>[];
    final image = json['image'] as String?;
    if (image != null) {
      content.add({'type': 'image', 'data': image, 'mimeType': 'image/jpeg'});
    }
    content.add({'type': 'text', 'text': json['text']?.toString() ?? ''});
    return {'content': content, 'isError': json['isError'] == true};
  } on SocketException {
    return textResult(_notRunning, isError: true);
  } on TimeoutException {
    return textResult('FloFile took too long to answer.', isError: true);
  } finally {
    client.close(force: true);
  }
}

Future<void> _handle(Map<String, dynamic> msg) async {
  final id = msg['id'];
  final method = msg['method']?.toString() ?? '';
  final params = (msg['params'] as Map?)?.cast<String, dynamic>() ?? {};
  final isRequest = msg.containsKey('id') && id != null;

  switch (method) {
    case 'initialize':
      _result(id, {
        'protocolVersion': params['protocolVersion'] ?? '2025-06-18',
        'capabilities': {
          'tools': {'listChanged': false},
        },
        'serverInfo': {'name': _serverName, 'version': _serverVersion},
        'instructions': _instructions,
      });
    case 'ping':
      if (isRequest) _result(id, {});
    case 'tools/list':
      _result(id, {'tools': _tools});
    case 'tools/call':
      final name = params['name']?.toString() ?? '';
      final args =
          (params['arguments'] as Map?)?.cast<String, dynamic>() ?? {};
      if (!_tools.any((t) => t['name'] == name)) {
        _error(id, -32602, 'Unknown tool: $name');
        return;
      }
      _result(id, await _callTool(name, args));
    default:
      // Notifications (no id) need no reply.
      if (isRequest) _error(id, -32601, 'Method not found: $method');
  }
}

Future<void> main() async {
  _log('started');
  await for (final line in stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      _error(null, -32700, 'Parse error');
      continue;
    }
    try {
      await _handle(msg);
    } catch (e) {
      _log('error: $e');
      if (msg['id'] != null) _error(msg['id'], -32603, 'Internal error: $e');
    }
  }
}
