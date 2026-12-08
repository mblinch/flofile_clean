import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/ftpclient_service.dart';

/// Minimal in-process FTP server: enough of RFC 959 for the client.
class _FakeFtpServer {
  _FakeFtpServer._(this._server);

  final ServerSocket _server;
  final Map<String, List<int>> files = {};
  final Set<String> folders = {'photos'};
  String password = 'secret';
  int logins = 0;
  int connections = 0;

  /// Bytes to drop from the end of each stored file (simulates a short write).
  int truncate = 0;

  /// Server certificate. Null = server answers AUTH TLS with 502.
  SecurityContext? tls;

  /// Refuse `PROT C` so the client must encrypt the data channel too.
  bool requireProtP = false;

  /// One entry per PASS received: whether it arrived over TLS.
  final List<bool> passEncrypted = [];

  /// One entry per stored file: whether the data channel was TLS.
  final List<bool> dataEncrypted = [];
  final List<Socket> _clients = [];

  int get port => _server.port;

  static Future<_FakeFtpServer> start() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeFtpServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  /// Server-side hang-up of every open control connection.
  Future<void> dropClients() async {
    for (final c in List<Socket>.of(_clients)) {
      c.destroy();
    }
    _clients.clear();
  }

  Future<void> close() async {
    await dropClients();
    await _server.close();
  }

  void _handle(Socket client) {
    connections++;
    _clients.add(client);
    Socket sock = client;
    var secure = false;
    var protP = false;
    String? user;
    var cwd = '';
    ServerSocket? pasv;
    Future<List<int>>? incoming;
    void reply(String line) => sock.write('$line\r\n');
    late void Function(Stream<List<int>>) attach;

    Future<void> onLine(String line) async {
      final space = line.indexOf(' ');
      final cmd = (space < 0 ? line : line.substring(0, space)).toUpperCase();
      final arg = space < 0 ? '' : line.substring(space + 1);
      String key(String name) => cwd.isEmpty ? name : '$cwd/$name';
      switch (cmd) {
        case 'AUTH':
          if (tls == null) {
            reply('502 no TLS here');
            return;
          }
          reply('234 go ahead');
          await sock.flush();
          try {
            sock = await SecureSocket.secureServer(sock, tls!);
          } on TlsException {
            // Client rejected the certificate and hung up.
            client.destroy();
            return;
          }
          secure = true;
          attach(sock);
        case 'PBSZ':
          reply('200 PBSZ=0');
        case 'PROT':
          if (arg == 'C' && requireProtP) {
            reply('521 data must be encrypted');
          } else {
            protP = arg == 'P';
            reply('200 ok');
          }
        case 'USER':
          user = arg;
          reply('331 password please');
        case 'PASS':
          passEncrypted.add(secure);
          if (user != null && arg == password) {
            logins++;
            reply('230 ok');
          } else {
            reply('530 Login incorrect');
          }
        case 'TYPE':
          reply('200 binary');
        case 'NOOP':
          reply('200 still here');
        case 'CWD':
          if (folders.contains(arg)) {
            cwd = arg;
            reply('250 ok');
          } else {
            reply('550 no such folder');
          }
        case 'SIZE':
          final f = files[key(arg)];
          reply(f == null ? '550 not found' : '213 ${f.length}');
        case 'PASV':
          pasv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          final p = pasv!.port;
          final done = Completer<List<int>>();
          incoming = done.future;
          final wrapData = protP;
          pasv!.first.then((Socket data) async {
            final Stream<List<int>> stream =
                wrapData ? await SecureSocket.secureServer(data, tls!) : data;
            final bytes = <int>[];
            await for (final chunk in stream) {
              bytes.addAll(chunk);
            }
            dataEncrypted.add(wrapData);
            done.complete(bytes);
          });
          reply('227 Entering Passive Mode (127,0,0,1,${p ~/ 256},${p % 256})');
        case 'STOR':
          reply('150 send it');
          final bytes = await incoming!;
          await pasv?.close();
          files[key(arg)] = bytes.sublist(0, bytes.length - truncate);
          reply('226 done');
        case 'QUIT':
          reply('221 bye');
          await sock.close();
        default:
          reply('502 not implemented');
      }
    }

    // Commands run one at a time, like a real server.
    var queue = Future<void>.value();
    attach = (stream) {
      final current = sock;
      late StreamSubscription<String> sub;
      sub = stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
              (line) {
                queue = queue.then((_) async {
                  if (!identical(current, sock)) return;
                  await onLine(line);
                });
              },
              onError: (_) {},
              onDone: () {
                if (identical(current, sock)) _clients.remove(client);
                sub.cancel();
              });
    };
    reply('220 fake ready');
    attach(client);
  }
}

/// Test CA plus a server certificate for 127.0.0.1, made with the openssl
/// CLI. The client trusts only the test CA.
Future<({SecurityContext server, SecurityContext client})?> _makeTls() async {
  final dir = await Directory.systemTemp.createTemp('ftp_tls');
  String f(String name) => '${dir.path}/$name';
  File(f('ext.cnf')).writeAsStringSync(
    'basicConstraints=CA:FALSE\n'
    'keyUsage=digitalSignature,keyEncipherment\n'
    'extendedKeyUsage=serverAuth\n'
    'subjectAltName=IP:127.0.0.1\n',
  );
  final steps = [
    [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '2',
      '-keyout',
      f('ca.key'),
      '-out',
      f('ca.pem'),
      '-subj',
      '/CN=Test CA'
    ],
    [
      'req',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      f('key.pem'),
      '-out',
      f('req.csr'),
      '-subj',
      '/CN=127.0.0.1'
    ],
    [
      'x509',
      '-req',
      '-in',
      f('req.csr'),
      '-CA',
      f('ca.pem'),
      '-CAkey',
      f('ca.key'),
      '-CAcreateserial',
      '-days',
      '2',
      '-extfile',
      f('ext.cnf'),
      '-out',
      f('cert.pem')
    ],
  ];
  try {
    for (final args in steps) {
      final r = await Process.run('openssl', args);
      if (r.exitCode != 0) return null;
    }
  } on ProcessException {
    return null;
  }
  final server = SecurityContext()
    ..useCertificateChain(f('cert.pem'))
    ..usePrivateKey(f('key.pem'));
  final client = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificates(f('ca.pem'));
  return (server: server, client: client);
}

void main() {
  late _FakeFtpServer server;
  late Directory tmp;
  late File photo;

  setUp(() async {
    FtpClientService.retryBackoff = const [
      Duration(milliseconds: 20),
      Duration(milliseconds: 20),
    ];
    server = await _FakeFtpServer.start();
    tmp = await Directory.systemTemp.createTemp('ftp_test');
    photo = File('${tmp.path}/a.jpg')
      ..writeAsBytesSync(List<int>.generate(300000, (i) => i % 251));
  });

  tearDown(() async {
    await FtpClientService.closeIdleConnections();
    await server.close();
    await tmp.delete(recursive: true);
  });

  Future<FtpUploadResult> send(
    String remote, {
    String pass = 'secret',
    FtpTls tls = FtpTls.off,
  }) =>
      FtpClientService.uploadFile(
        host: '127.0.0.1',
        port: server.port,
        username: 'mb',
        password: pass,
        localFilePath: photo.path,
        remoteFilePath: remote,
        tls: tls,
      );

  test('a batch logs in once and reuses the connection', () async {
    for (var i = 0; i < 3; i++) {
      final r = await send('photos/shot$i.jpg');
      expect(r.success, isTrue, reason: r.details);
    }
    expect(server.logins, 1);
    expect(server.connections, 1);
    expect(server.files['photos/shot2.jpg']!.length, 300000);
  });

  test('existing remote name gets a _1 suffix', () async {
    await send('photos/x.jpg');
    final r = await send('photos/x.jpg');
    expect(r.remoteFileName, 'x_1.jpg');
  });

  test('wrong password fails once with a plain message', () async {
    final r = await send('photos/x.jpg', pass: 'nope');
    expect(r.success, isFalse);
    expect(r.details, contains('Login failed'));
    expect(server.connections, 1, reason: 'no retry on bad password');
  });

  test('missing folder names the folder', () async {
    final r = await send('missing/x.jpg');
    expect(r.success, isFalse);
    expect(r.details, contains('Folder "missing" was not found'));
  });

  test('short write on server is caught and retried', () async {
    server.truncate = 10;
    final r = await send('photos/x.jpg');
    expect(r.success, isFalse);
    expect(r.details, contains('Upload incomplete'));
    expect(server.connections, 3);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('server hang-up between photos reconnects quietly', () async {
    expect((await send('photos/a.jpg')).success, isTrue);
    await server.dropClients();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final r = await send('photos/b.jpg');
    expect(r.success, isTrue, reason: r.details);
    expect(server.logins, 2);
  });

  test('unreachable server says so', () async {
    final port = server.port;
    await server.close();
    final r = await FtpClientService.uploadFile(
      host: '127.0.0.1',
      port: port,
      username: 'mb',
      password: 'secret',
      localFilePath: photo.path,
      remoteFilePath: 'photos/x.jpg',
    );
    expect(r.success, isFalse);
    expect(r.details, contains('refused the connection'));
    server = await _FakeFtpServer.start();
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('cancel stops the upload', () async {
    final token = FtpCancelToken()..cancel();
    final r = await FtpClientService.uploadFile(
      host: '127.0.0.1',
      port: server.port,
      username: 'mb',
      password: 'secret',
      localFilePath: photo.path,
      remoteFilePath: 'photos/x.jpg',
      cancelToken: token,
    );
    expect(r.error, 'Cancelled');
  });

  group('FTPS', () {
    ({SecurityContext server, SecurityContext client})? certs;

    setUpAll(() async {
      certs = await _makeTls();
    });

    setUp(() {
      if (certs == null) markTestSkipped('openssl not available');
      server.tls = certs?.server;
      FtpClientService.tlsContextForTesting = certs?.client;
    });

    tearDown(() => FtpClientService.tlsContextForTesting = null);

    test('require: login is encrypted, photos go over a clear data channel',
        () async {
      if (certs == null) return;
      for (var i = 0; i < 2; i++) {
        final r = await send('photos/s$i.jpg', tls: FtpTls.require);
        expect(r.success, isTrue, reason: r.details);
      }
      expect(server.passEncrypted, [true]);
      expect(server.connections, 1, reason: 'encrypted connection reused');
      expect(server.dataEncrypted, [false, false]);
      expect(server.files['photos/s1.jpg']!.length, 300000);
    });

    test('server that refuses PROT C gets an encrypted data channel', () async {
      if (certs == null) return;
      server.requireProtP = true;
      final r = await send('photos/p.jpg', tls: FtpTls.require);
      expect(r.success, isTrue, reason: r.details);
      expect(server.dataEncrypted, [true]);
      expect(server.files['photos/p.jpg']!.length, 300000);
    });

    test('require fails plainly when the server has no FTPS', () async {
      if (certs == null) return;
      server.tls = null;
      final r = await send('photos/x.jpg', tls: FtpTls.require);
      expect(r.success, isFalse);
      expect(r.details, contains("doesn't support encrypted FTP"));
      expect(server.passEncrypted, isEmpty, reason: 'password never sent');
    });

    test('auto falls back to plain FTP when the server has no FTPS', () async {
      if (certs == null) return;
      server.tls = null;
      final r = await send('photos/x.jpg', tls: FtpTls.auto);
      expect(r.success, isTrue, reason: r.details);
      expect(server.passEncrypted, [false]);
    });

    test('untrusted certificate: require refuses, auto falls back', () async {
      if (certs == null) return;
      FtpClientService.tlsContextForTesting =
          SecurityContext(withTrustedRoots: false);
      final strict = await send('photos/x.jpg', tls: FtpTls.require);
      expect(strict.success, isFalse);
      expect(strict.details, contains('certificate was not accepted'));
      expect(server.passEncrypted, isEmpty);

      final loose = await send('photos/y.jpg', tls: FtpTls.auto);
      expect(loose.success, isTrue, reason: loose.details);
      expect(server.passEncrypted, [false]);
    });

    test('test connection reports encryption', () async {
      if (certs == null) return;
      final r = await FtpClientService.testConnection(
        host: '127.0.0.1',
        port: server.port,
        username: 'mb',
        password: 'secret',
        remotePath: 'photos',
        tls: FtpTls.auto,
      );
      expect(r.success, isTrue, reason: r.details);
      expect(r.encrypted, isTrue);
      expect(r.details, contains('Encrypted login'));
    });
  });
}
