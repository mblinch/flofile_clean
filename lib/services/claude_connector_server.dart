import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// What a connector tool hands back: text, and optionally one JPEG image.
class ConnectorToolResult {
  const ConnectorToolResult(this.text, {this.jpeg, this.isError = false});
  final String text;
  final List<int>? jpeg;
  final bool isError;

  Map<String, Object?> toJson() => {
        'text': text,
        if (jpeg != null) 'image': base64Encode(jpeg!),
        'isError': isError,
      };
}

typedef ConnectorToolHandler = Future<ConnectorToolResult> Function(
  String tool,
  Map<String, dynamic> args,
);

/// Local bridge for the FloFile connector in the Claude desktop app.
///
/// Claude launches `flofile-mcp` (tool/flofile_mcp.dart), which speaks MCP
/// over stdio and forwards each tool call here. This server listens on
/// 127.0.0.1 only, on a random port, and every request must carry the
/// random token written with the port to `claude-connector.json` in the
/// app support folder (readable by this user only). No API key is involved:
/// Claude runs on the user's own Claude plan.
class ClaudeConnectorServer {
  ClaudeConnectorServer._();
  static final ClaudeConnectorServer instance = ClaudeConnectorServer._();

  /// Preferences toggle; the controller follows it live.
  static final ValueNotifier<bool> enabled = ValueNotifier(false);

  HttpServer? _server;
  String? _token;
  ConnectorToolHandler? _handler;

  bool get running => _server != null;
  int? get port => _server?.port;

  static Future<File> infoFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/claude-connector.json');
  }

  Future<void> start(ConnectorToolHandler handler) async {
    _handler = handler;
    if (_server != null) return;
    final rnd = Random.secure();
    _token = List.generate(32, (_) => rnd.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    final info = await infoFile();
    await info.parent.create(recursive: true);
    await info.writeAsString(jsonEncode({
      'port': server.port,
      'token': _token,
      'pid': pid,
    }));
    await Process.run('chmod', ['600', info.path]);
    debugPrint('ClaudeConnector: listening on 127.0.0.1:${server.port}');
    unawaited(_serve(server));
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _token = null;
    await server?.close(force: true);
    try {
      final info = await infoFile();
      if (await info.exists()) await info.delete();
    } catch (_) {}
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      unawaited(_handle(req));
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final auth = req.headers.value('authorization');
      if (_token == null || auth != 'Bearer $_token') {
        res.statusCode = HttpStatus.unauthorized;
        await res.close();
        return;
      }
      if (req.method != 'POST' || req.uri.path != '/tool') {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final body = jsonDecode(await utf8.decodeStream(req)) as Map;
      final tool = body['tool']?.toString() ?? '';
      final args = (body['args'] as Map?)?.cast<String, dynamic>() ??
          <String, dynamic>{};
      final handler = _handler;
      final result = handler == null
          ? const ConnectorToolResult('FloFile is not ready.', isError: true)
          : await handler(tool, args);
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(result.toJson()));
    } catch (e) {
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(
        ConnectorToolResult('FloFile error: $e', isError: true).toJson(),
      ));
    }
    await res.close();
  }

  /// Photo shrunk for Claude: JPEG, longest edge 1024 px.
  static Future<List<int>> jpegFor(String path, {int maxPx = 1024}) async {
    final dir = await Directory.systemTemp.createTemp('flo_connector_');
    try {
      final out = '${dir.path}/photo.jpg';
      final r = await Process.run('sips', [
        '-s', 'format', 'jpeg',
        '-s', 'formatOptions', '80',
        '-Z', '$maxPx',
        path,
        '--out', out,
      ]);
      if (r.exitCode != 0) throw Exception('could not resize the photo');
      return await File(out).readAsBytes();
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
