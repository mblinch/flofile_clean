import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/claude_connector_server.dart';
import 'package:quick_cap/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final server = ClaudeConnectorServer.instance;
  File info() => File('${dir.path}/claude-connector.json');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flo_bridge_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });
  tearDown(() async {
    await server.stop();
    await dir.delete(recursive: true);
  });

  Future<ConnectorToolResult> echo(String tool, Map<String, dynamic> _) async =>
      ConnectorToolResult('ran $tool');

  test('on by default, even after the AI picker switched the old one off',
      () async {
    SharedPreferences.setMockInitialValues({'claude_connector': false});
    final prefs = await PreferencesService.getInstance();
    expect(await prefs.getClaudeConnector(), isTrue);
  });

  test('two quick starts leave one server, matching the info file', () async {
    await Future.wait([server.start(echo), server.start(echo)]);
    final j = jsonDecode(await info().readAsString()) as Map;
    expect(j['port'], server.port);
    expect((await info().stat()).modeString(), 'rw-------');
  });

  test('takes the info file back when it goes missing', () async {
    await server.start(echo);
    await info().delete();
    await Future<void>.delayed(const Duration(seconds: 6));
    expect((jsonDecode(await info().readAsString()) as Map)['port'],
        server.port);
  });

  test('stopping leaves another running FloFile\'s info file alone', () async {
    await server.start(echo);
    final other = await Process.start('sleep', ['30']);
    addTearDown(other.kill);
    await info().writeAsString(
        jsonEncode({'port': 1, 'token': 'x', 'pid': other.pid}));
    await server.stop();
    expect(await info().exists(), isTrue);
  });

  test('the connector program is installed, and replaced when it changed',
      () async {
    final target = File('${dir.path}/flofile-mcp');
    final shipped = File('${dir.path}/shipped')..writeAsStringSync('one');
    await ClaudeConnectorServer.installProgram(from: shipped);
    expect(target.readAsStringSync(), 'one');
    expect(target.statSync().modeString(), 'rwxr-xr-x');
    shipped.writeAsStringSync('two');
    await ClaudeConnectorServer.installProgram(from: shipped);
    expect(target.readAsStringSync(), 'two');
    expect(File('${target.path}.new').existsSync(), isFalse);
  });

  test('flofile-mcp reaches the app; says so when switched off', () async {
    Future<Map> ask() async {
      final p = await Process.start(
        'dart',
        ['run', 'tool/flofile_mcp.dart'],
        environment: {'FLOFILE_CONNECTOR_INFO': info().path},
      );
      p.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {'name': 'get_state', 'arguments': {}},
      }));
      await p.stdin.close();
      final out = await utf8.decodeStream(p.stdout);
      return (jsonDecode(out) as Map)['result'] as Map;
    }

    await server.start(echo);
    final ok = await ask();
    expect(ok['isError'], isFalse);
    expect(ok['content'][0]['text'], 'ran get_state');

    await server.stop();
    await File('${dir.path}/claude-connector-app.json')
        .writeAsString(jsonEncode({'app': '/none.app', 'enabled': false}));
    final off = await ask();
    expect(off['isError'], isTrue);
    expect(off['content'][0]['text'], contains('connector is off'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
