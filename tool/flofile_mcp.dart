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
const _serverVersion = '0.6.0';

const _instructions = '''
FloFile is a sports photo captioning app. These tools work on the photo
the photographer has open in FloFile. If FloFile is closed, the first call
opens it; the photographer then opens a folder of photos in it.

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

Captioning WITH the photographer (they ask you to caption with them,
follow them, or let them check each one): one photo at a time, and they
press Save. Start only this way when they ask for it.
1. get_roster and list_verbs once, then wait_for_photographer with no
   photo: it returns the photo they have open.
2. caption_photo with photo (its file name), advance false and save
   false. Never save or change photos for them in this mode.
3. wait_for_photographer with that photo. It answers when they have saved
   or moved to a photo with no caption, and returns that photo: caption
   it, and so on. If it says waiting, call it again without writing
   anything.
4. If you cannot caption a photo (no readable number, player not on the
   roster), do not move on and do not guess: call wait_for_photographer
   with that photo and note, a few words on why. FloFile shows the note
   to them. They caption it or move on.
Keep going until it says done, or they stop you. Write little: they are
looking at FloFile, not at this chat.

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

const _photoArg = {
  'type': 'string',
  'description': 'File name of the photo this caption is for. Nothing '
      'changes if the photographer has moved to another one.',
};

const _saveArg = {
  'type': 'boolean',
  'description': 'false: fill the caption in and leave saving to the '
      'photographer, even when "Let Claude save" is on.',
};

/// How long one wait_for_photographer call is held. Clients give up on a
/// slow tool (60 s is common), so the wait is cut up; Claude Code allows
/// longer, which costs fewer calls.
var _waitSeconds = 50;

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
        'photo': _photoArg,
        'save': _saveArg,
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
    'name': 'wait_for_photographer',
    'description': 'For captioning with the photographer, who saves each '
        'caption. Waits until they open a photo with no caption (Save moves '
        'them to the next one), then returns it with its preview (open) and '
        'whether the last one was saved (previous). Returns waiting if '
        'nothing happened for a while: call it again. Never changes photos.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'photo': {
          'type': 'string',
          'description': 'File name of the photo you just captioned or could '
              'not caption. Leave out to start with the open photo.',
        },
        'note': {
          'type': 'string',
          'description': 'Only when you could not caption that photo: why, '
              'in a few words ("no readable number"). Shown in FloFile.',
        },
      },
    },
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
        'photo': _photoArg,
        'save': _saveArg,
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

/// [name] in each FloFile install's support folder (release, beta, test),
/// newest first.
Future<List<Map<String, dynamic>>> _readInstalls(String name) async {
  final override = Platform.environment['FLOFILE_CONNECTOR_INFO'];
  final candidates = <File>[];
  if (override != null && override.isNotEmpty) {
    candidates.add(File('${File(override).parent.path}/$name'));
  } else {
    final home = Platform.environment['HOME'] ?? '';
    final support = Directory('$home/Library/Application Support');
    if (await support.exists()) {
      await for (final e in support.list(followLinks: false)) {
        final folder = e.path.split('/').last;
        if (e is Directory && folder.startsWith('com.flofilecaptions.app')) {
          candidates.add(File('${e.path}/$name'));
        }
      }
    }
  }
  final found = <(DateTime, Map<String, dynamic>)>[];
  for (final f in candidates) {
    try {
      found.add((
        await f.lastModified(),
        jsonDecode(await f.readAsString()) as Map<String, dynamic>,
      ));
    } catch (_) {
      // Missing, or caught half-written.
    }
  }
  found.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final f in found) f.$2];
}

/// Port and token of the FloFile that is running now. The file outlives a
/// FloFile that quit, so its process is checked too.
Future<(int, String)?> _bridge() async {
  for (final info in await _readInstalls('claude-connector.json')) {
    final port = (info['port'] as num?)?.toInt();
    final token = info['token']?.toString();
    final pid = (info['pid'] as num?)?.toInt();
    if (port == null || token == null || pid == null) continue;
    final alive = await Process.run('/bin/kill', ['-0', '$pid']);
    if (alive.exitCode != 0) continue;
    try {
      final s = await Socket.connect('127.0.0.1', port,
          timeout: const Duration(seconds: 2));
      s.destroy();
      return (port, token);
    } catch (_) {
      // Closing or not up yet.
    }
  }
  return null;
}

Future<bool> _floFileRunning() async {
  final r = await Process.run(
    '/usr/bin/pgrep',
    ['-f', r'^/.*/FloFile[^/]*\.app/Contents/MacOS/FloFile[^/]*$'],
  );
  return r.exitCode == 0;
}

/// Opens FloFile in the background: the copy that last ran the connector,
/// else whichever one macOS knows.
Future<bool> _openFloFile(String? app) async {
  final known = app != null && await Directory(app).exists();
  final r = await Process.run('/usr/bin/open', [
    '-g',
    if (known) ...['-a', app] else ...['-b', 'com.flofilecaptions.app'],
  ]);
  if (r.exitCode != 0) _log('could not open FloFile: ${r.stderr}');
  return r.exitCode == 0;
}

Future<(int, String)?> _waitForBridge(Duration limit) async {
  final clock = Stopwatch()..start();
  while (true) {
    final bridge = await _bridge();
    if (bridge != null || clock.elapsed >= limit) return bridge;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

/// Claude can send several calls at once: they share one opening.
Future<(int, String)?>? _opening;

const _switchedOff = 'The Claude connector is off in FloFile. Turn on '
    'Preferences → Claude → Claude connector, then try again.';

const _notAnswering = 'FloFile is open but its Claude connector is not '
    'answering. Check that Preferences → Claude → Claude connector is on, '
    'then try again.';

const _couldNotOpen = 'FloFile was closed and could not be opened. Open '
    'FloFile, then try again.';

const _justOpened = 'FloFile was closed, so it has just been opened and '
    'this call was not carried out. Ask '
    'the photographer to open their folder of photos in FloFile, then carry '
    'on.';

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

  var bridge = await _bridge();
  if (bridge == null) {
    final record =
        (await _readInstalls('claude-connector-app.json')).firstOrNull;
    if (record?['enabled'] == false) {
      return textResult(_switchedOff, isError: true);
    }
    if (_opening == null && await _floFileRunning()) {
      // Starting up, or signed out.
      bridge = await _waitForBridge(const Duration(seconds: 10));
      if (bridge == null) return textResult(_notAnswering, isError: true);
    } else {
      final opened = await (_opening ??= () async {
        if (!await _openFloFile(record?['app']?.toString())) return null;
        return _waitForBridge(const Duration(seconds: 40));
      }()
          .whenComplete(() => _opening = null));
      // Nothing is open in it yet, so the call itself has nothing to act on.
      return textResult(opened == null ? _couldNotOpen : _justOpened,
          isError: opened == null);
    }
  }
  final (port, token) = bridge;

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client.post('127.0.0.1', port, '/tool');
    req.headers
      ..contentType = ContentType.json
      ..set('authorization', 'Bearer $token');
    final waiting = name == 'wait_for_photographer';
    req.write(jsonEncode({
      'tool': name,
      'args': {...args, if (waiting) 'seconds': _waitSeconds},
    }));
    final res = await req.close().timeout(
          // A range can rewrite many files.
          Duration(
            seconds: waiting
                ? _waitSeconds + 30
                : name == 'set_timing_range'
                    ? 300
                    : 60,
          ),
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
    return textResult(_notAnswering, isError: true);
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
      final client = (params['clientInfo'] as Map?)?['name']?.toString();
      _log('client: $client');
      if (client == 'claude-code') _waitSeconds = 100;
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
      final args = (params['arguments'] as Map?)?.cast<String, dynamic>() ?? {};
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
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      _error(null, -32700, 'Parse error');
      continue;
    }
    Future<void> run() async {
      try {
        await _handle(msg);
      } catch (e) {
        _log('error: $e');
        if (msg['id'] != null) _error(msg['id'], -32603, 'Internal error: $e');
      }
    }

    // A wait can last a minute: answer pings and other calls meanwhile.
    final params = msg['params'];
    if (params is Map && params['name'] == 'wait_for_photographer') {
      unawaited(run());
    } else {
      await run();
    }
  }
}
