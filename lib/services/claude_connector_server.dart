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

  Timer? _keepInfo;

  /// Which app to open when Claude calls and FloFile is closed, and whether
  /// the connector is on. Stays after FloFile quits.
  static Future<void> _writeAppRecord({required bool enabled}) async {
    // …/FloFile.app/Contents/MacOS/FloFile
    final app = File(Platform.resolvedExecutable).parent.parent.parent.path;
    if (!app.endsWith('.app')) return;
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    await File('${dir.path}/claude-connector-app.json')
        .writeAsString(jsonEncode({'app': app, 'enabled': enabled}));
  }

  /// The connector program shipped in the app (sparkle_release.sh puts it
  /// there), or null in a development build.
  static File? get _bundledProgram {
    final contents = File(Platform.resolvedExecutable).parent.parent.path;
    final program = File('$contents/Helpers/flofile-mcp');
    return program.existsSync() ? program : null;
  }

  /// Puts the connector program where Claude's setup points (the support
  /// folder, so an app update or move never breaks it), and replaces it when
  /// the app ships a different one.
  @visibleForTesting
  static Future<void> installProgram({File? from}) async {
    final program = from ?? _bundledProgram;
    if (program == null) return;
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final target = File('${dir.path}/flofile-mcp');
    final bytes = await program.readAsBytes();
    if (await target.exists() &&
        listEquals(await target.readAsBytes(), bytes)) {
      return;
    }
    // Beside it, then renamed over: Claude may be running the old one.
    final staged = File('${target.path}.new');
    await staged.writeAsBytes(bytes, flush: true);
    await Process.run('chmod', ['755', staged.path]);
    await staged.rename(target.path);
  }

  static Future<File> infoFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/claude-connector.json');
  }

  /// Starts and stops run one after another, so two quick starts never
  /// leave two servers with different tokens.
  Future<void> _pending = Future.value();

  Future<void> _queued(Future<void> Function() step) {
    final run = _pending.then((_) => step());
    _pending = run.catchError((_) {});
    return run;
  }

  Future<void> start(ConnectorToolHandler handler) =>
      _queued(() => _start(handler));

  Future<void> stop() => _queued(_stop);

  Future<void> _start(ConnectorToolHandler handler) async {
    _handler = handler;
    if (_server != null) return;
    final rnd = Random.secure();
    _token = List.generate(32, (_) => rnd.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    await _writeInfo();
    await _writeAppRecord(enabled: true);
    // Another FloFile (a beta beside the release) shares the file: take it
    // back once that one has quit or removed it.
    _keepInfo?.cancel();
    _keepInfo = Timer.periodic(const Duration(seconds: 5), (_) async {
      try {
        if (running && !await _infoIsLive()) await _writeInfo();
      } catch (e) {
        debugPrint('ClaudeConnector: could not refresh the info file: $e');
      }
    });
    debugPrint('ClaudeConnector: listening on 127.0.0.1:${server.port}');
    unawaited(installProgram().catchError((Object e) {
      debugPrint('ClaudeConnector: could not install flofile-mcp: $e');
    }));
    unawaited(_serve(server));
  }

  Future<void> _writeInfo() async {
    final server = _server;
    if (server == null) return;
    final info = await infoFile();
    await info.parent.create(recursive: true);
    // Private before the token goes in.
    if (!await info.exists()) await info.create();
    await Process.run('chmod', ['600', info.path]);
    await info.writeAsString(jsonEncode({
      'port': server.port,
      'token': _token,
      'pid': pid,
    }));
  }

  /// The pid in the info file, when that FloFile is still running.
  static Future<int?> _infoPid() async {
    try {
      final info = jsonDecode(await (await infoFile()).readAsString()) as Map;
      final owner = (info['pid'] as num).toInt();
      if (owner == pid) return owner;
      final r = await Process.run('kill', ['-0', '$owner']);
      return r.exitCode == 0 ? owner : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _infoIsLive() async => await _infoPid() != null;

  Future<void> _stop() async {
    _keepInfo?.cancel();
    _keepInfo = null;
    final server = _server;
    _server = null;
    _token = null;
    await server?.close(force: true);
    try {
      // Leave the file alone when another running FloFile wrote it.
      final owner = await _infoPid();
      if (owner == null || owner == pid) {
        final info = await infoFile();
        if (await info.exists()) await info.delete();
        await _writeAppRecord(enabled: false);
      }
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
  /// Preview for Claude: about 800px on the long edge at quality 70, so a
  /// photo costs few tokens.
  static Future<List<int>> jpegFor(
    String path, {
    int maxPx = 800,
    int quality = 70,
  }) async {
    final dir = await Directory.systemTemp.createTemp('flo_connector_');
    try {
      final out = '${dir.path}/photo.jpg';
      final r = await Process.run('sips', [
        '-s',
        'format',
        'jpeg',
        '-s',
        'formatOptions',
        '$quality',
        '-Z',
        '$maxPx',
        path,
        '--out',
        out,
      ]);
      if (r.exitCode != 0) throw Exception('could not resize the photo');
      return await File(out).readAsBytes();
    } finally {
      await dir.delete(recursive: true);
    }
  }

  /// Area (x, y, w, h as fractions of the photo) from the full-size file,
  /// up to [maxPx] on the long edge: for reading a small jersey number.
  static Future<List<int>> jpegCrop(
    String path, {
    required double x,
    required double y,
    required double w,
    required double h,
    int maxPx = 1024,
  }) async {
    if (w <= 0 ||
        h <= 0 ||
        x < 0 ||
        y < 0 ||
        x + w > 1.0001 ||
        y + h > 1.0001) {
      throw ArgumentError('x, y, w, h must be fractions 0–1 inside the photo');
    }
    final info = await Process.run(
        'sips', ['-g', 'pixelWidth', '-g', 'pixelHeight', path]);
    final out0 = info.stdout.toString();
    final pw = int.tryParse(
        RegExp(r'pixelWidth: (\d+)').firstMatch(out0)?.group(1) ?? '');
    final ph = int.tryParse(
        RegExp(r'pixelHeight: (\d+)').firstMatch(out0)?.group(1) ?? '');
    if (pw == null || ph == null) throw Exception('could not read the size');
    final cw = (w * pw).round().clamp(1, pw);
    final ch = (h * ph).round().clamp(1, ph);
    final cx = (x * pw).round().clamp(0, pw - cw);
    final cy = (y * ph).round().clamp(0, ph - ch);
    final dir = await Directory.systemTemp.createTemp('flo_connector_');
    try {
      final cropped = '${dir.path}/crop.jpg';
      final r1 = await Process.run('sips', [
        '-s',
        'format',
        'jpeg',
        '-c',
        '$ch',
        '$cw',
        '--cropOffset',
        '$cy',
        '$cx',
        path,
        '--out',
        cropped,
      ]);
      if (r1.exitCode != 0) throw Exception('could not crop the photo');
      if (max(cw, ch) <= maxPx) return await File(cropped).readAsBytes();
      final out = '${dir.path}/crop_small.jpg';
      final r2 = await Process.run('sips', [
        '-s',
        'formatOptions',
        '80',
        '-Z',
        '$maxPx',
        cropped,
        '--out',
        out,
      ]);
      if (r2.exitCode != 0) throw Exception('could not resize the crop');
      return await File(out).readAsBytes();
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
