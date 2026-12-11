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
const _serverVersion = '0.4.0';

const _instructions = '''
FloFile is a sports photo captioning app. These tools work on the photo
the photographer has open in FloFile.

Captioning a game (fast path, one call per photo):
1. get_roster and list_verbs once.
2. list_photos to see the set: capture times, which have captions and
   their timing. If whole blocks are clearly one timing (photos 1-35 are
   warm-ups), set_timing_range once for each block.
3. next_uncaptioned opens the first photo without a caption and returns
   its details and a small preview.
4. For each photo: caption_photo(players, verb, timing) writes the
   caption and returns the next uncaptioned photo with its preview, so a
   photo is one call. skip_photo(reason) moves on without changing
   anything: use it when no number is readable or the action is unclear,
   and list the skipped photos at the end.
5. To read a small number, get_current_photo with crop (fractions of the
   photo) returns that area at higher resolution.

Players: list them subject first. With several players from one team the
verb is shared ("A and B guard the net") unless verb_applies_to is
"first" ("Matthews celebrates a goal with Raddysh and Marchenko"). If a
player is missing from the roster (a call-up), add_roster_player, then
caption. For photos the template can't describe (anthem singer, detail
shot of equipment), set_custom_caption writes the sentence and FloFile
adds the dateline, venue and byline.

Timing: the caption says it after the opponent ("against the Florida
Panthers during the first period at Scotiabank Arena"; pre-game "before
playing against"; post-game "after playing against"). Pre-game-only verbs
(Warm Ups, National Anthem, Player Intros) set pre-game themselves when
no timing is given. With no timing given, caption_photo uses likely_timing: the period
the photos shot before and after it agree on. Check the timing fits the
photo's capture time.

Saving: with "Let Claude save" on in FloFile every complete caption is
written into the file, and saved is true only when the file holds it.
With it off, saved is false and save_note says so: the caption stays
filled in for the photographer to save. FloFile never saves a caption
with an empty city, venue or photographer: that comes back as an error,
and the photo is not moved past.

Identify players only from what is visible: jersey numbers, names on
jerseys, and context. Never identify anyone from their face. If a number
is not readable, say so rather than guessing. Pick the verb exactly as
written in list_verbs.''';

const _timingArg = {
  'type': 'string',
  'description': 'When in the game the photo was taken. Hockey: '
      '"pre-game", "1st", "2nd", "3rd", "OT", "shootout", "post-game". '
      'Baseball: "pre-game", an inning number "1" to "9" ("10" and up for '
      'extra innings), "post-game". Basketball: "Q1"-"Q4" or "1H"/"2H", '
      '"OT". Soccer: "1H", "2H", "ET". "none" takes the timing out of '
      'the caption.',
};

final _tools = <Map<String, Object?>>[
  {
    'name': 'get_current_photo',
    'description': 'The photo open in FloFile (as an image) with its game '
        'context: sport, home and away teams, the players, verb and timing '
        'already picked (selected_players, selected_verb, selected_timing), '
        'whether the caption is saved in the file, and the current caption. '
        'The image is a small preview (about 800px); pass crop to see part '
        'of the photo at higher resolution, e.g. to read a jersey number.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'crop': {
          'type': 'object',
          'description': 'Area to return, as fractions of the photo: x, y '
              'from the top left, w, h its size (0-1). Returns only the '
              'image.',
          'properties': {
            'x': {'type': 'number', 'minimum': 0, 'maximum': 1},
            'y': {'type': 'number', 'minimum': 0, 'maximum': 1},
            'w': {'type': 'number', 'minimum': 0, 'maximum': 1},
            'h': {'type': 'number', 'minimum': 0, 'maximum': 1},
          },
          'required': ['x', 'y', 'w', 'h'],
        },
      },
    },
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
        'timing': _timingArg,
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
        'timing': _timingArg,
      },
      'required': ['verb'],
    },
  },
  {
    'name': 'set_timing',
    'description': 'Set when in the game the open photo was taken, as the '
        'period buttons in FloFile do. The caption says it after the '
        'opponent ("against the Florida Panthers during the first period '
        'at Scotiabank Arena"). A verb that cannot be used at the new '
        'timing is taken off; the reply says so.',
    'inputSchema': {
      'type': 'object',
      'properties': {'timing': _timingArg},
      'required': ['timing'],
    },
  },
  {
    'name': 'set_timing_range',
    'description': 'Give photos from..to (photo numbers, inclusive) the '
        'same timing. Photos that already have picks get their caption '
        'rebuilt (and rewritten in the file when saving is on); photos '
        'with nothing picked yet get the timing when they are captioned. '
        'FloFile returns to the photo that was open.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'integer', 'minimum': 1},
        'to': {'type': 'integer', 'minimum': 1},
        'timing': _timingArg,
      },
      'required': ['from', 'to', 'timing'],
    },
  },
  {
    'name': 'list_photos',
    'description': 'Photos in the open set, in order: number, file name, '
        'capture time, timing when known, whether it is saved and whether '
        'it has a caption. '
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
        'FloFile\'s Save does. Changes are saved on their own when saving '
        'is on, so this is only needed to retry. Needs a player and a verb '
        'picked. Only works '
        'when the photographer has turned on "Let Claude save" in FloFile; '
        'otherwise the caption stays filled in for them to save.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'caption_photo',
    'description': 'Caption the open photo in one call: replaces any '
        'players already picked, sets the verb and timing, writes the '
        'caption into the file (when "Let Claude save" is on), then opens '
        'the next photo with no caption. Returns the caption written '
        '(captioned) and the next photo\'s details with its preview '
        '(next). Nothing changes if a player or the verb is not found.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'players': {
          'type': 'array',
          'description': 'Subject first.',
          'items': {
            'type': 'object',
            'properties': {
              'number': {'type': 'string', 'description': 'Jersey number.'},
              'name': {'type': 'string'},
              'team': {
                'type': 'string',
                'description': '"home", "away", or the team name.',
              },
            },
          },
        },
        'verb': {
          'type': 'string',
          'description': 'Exactly as listed by list_verbs.',
        },
        'timing': _timingArg,
        'verb_applies_to': {
          'type': 'string',
          'enum': ['all', 'first'],
          'description': '"first": only the first player does the action; '
              'teammates are added as "with …". Default "all".',
        },
        'advance': {
          'type': 'boolean',
          'description': 'Open the next uncaptioned photo after. Default '
              'true.',
        },
      },
      'required': ['players', 'verb'],
    },
  },
  {
    'name': 'skip_photo',
    'description': 'Leave the open photo as it is and open the next photo '
        'with no caption (returned with its preview). Skipped photos are '
        'passed over by next_uncaptioned.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'reason': {'type': 'string', 'description': 'Why, for the list.'},
      },
    },
  },
  {
    'name': 'next_uncaptioned',
    'description': 'Open the first photo from the open one on that has no '
        'caption and was not skipped. Returns its details and preview.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'add_roster_player',
    'description': 'Add a player missing from a roster (a call-up) for '
        'this session, so caption_photo can find them by number.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'team': {
          'type': 'string',
          'description': '"home", "away", or the team name.',
        },
        'number': {'type': 'string'},
        'name': {'type': 'string', 'description': 'Full name.'},
        'position': {'type': 'string'},
      },
      'required': ['team', 'number', 'name'],
    },
  },
  {
    'name': 'set_custom_caption',
    'description': 'Write the open photo\'s caption sentence yourself, '
        'for photos the template can\'t handle (anthem singer, equipment '
        'detail). FloFile adds the dateline before it and the venue, date '
        'and byline after it, then saves like caption_photo. Give only the '
        'sentence, e.g. "A detail view of a Toronto Maple Leafs helmet".',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'text': {'type': 'string'},
        'timing': _timingArg,
      },
      'required': ['text'],
    },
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
    final res = await req.close().timeout(
      // A range can rewrite many files.
      Duration(seconds: name == 'set_timing_range' ? 300 : 60),
    );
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
