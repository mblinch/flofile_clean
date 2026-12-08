import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'ftp_rename_template.dart';

/// Host of the built-in demo server (see `DemoModeService`). Logins and
/// uploads to it are simulated on the phone; nothing goes over the network.
const String kDemoFtpHost = 'demo.flofile';

bool isDemoFtpHost(String host) => host.trim().toLowerCase() == kDemoFtpHost;

class FtpUploadResult {
  final bool success;
  final String? error;
  final String? details;

  /// Final remote basename used (may include `_1` if the preferred name existed).
  final String? remoteFileName;

  /// The login went over an encrypted (FTPS) connection.
  final bool encrypted;

  FtpUploadResult({
    required this.success,
    this.error,
    this.details,
    this.remoteFileName,
    this.encrypted = false,
  });
}

/// If [preferred] is taken, returns `name_1.ext`, `name_2.ext`, …
String uniqueFileName(
  String preferred,
  bool Function(String candidate) isTaken,
) {
  final base = preferred.trim();
  if (base.isEmpty) return base;
  if (!isTaken(base)) return base;
  final stem = p.basenameWithoutExtension(base);
  final ext = p.extension(base);
  var i = 1;
  while (true) {
    final candidate = '${stem}_$i$ext';
    if (!isTaken(candidate)) return candidate;
    i++;
  }
}

/// How a profile protects its connection (FTPS, explicit TLS).
///
/// Only the control channel is required to be encrypted, so the username and
/// password are never sent readable. Photos go over a plain data channel
/// unless the server insists on encrypting that too (`PROT P`).
enum FtpTls {
  /// Plain FTP. The password crosses the network readable.
  off,

  /// Ask for TLS; carry on unencrypted if the server can't do it.
  auto,

  /// Refuse to log in unless the connection is encrypted.
  require;

  /// Profile value → mode. Profiles saved before FTPS existed have none and
  /// stay [off] so a working setup doesn't change under the photographer.
  static FtpTls fromProfile(Object? value) => switch (value) {
        'auto' => FtpTls.auto,
        'require' => FtpTls.require,
        _ => FtpTls.off,
      };

  /// Value stored in the profile map under `tls`.
  String get storageValue => name;
}

typedef FtpProgressCallback = void Function(
    String status, double progress, String? error);

/// Aborts an in-flight FTP upload. Closing the sockets unblocks the send.
class FtpCancelToken {
  bool cancelled = false;
  final List<void Function()> _hooks = [];

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    for (final hook in List<void Function()>.of(_hooks)) {
      hook();
    }
  }

  void attach(void Function() hook) {
    _hooks.add(hook);
    if (cancelled) hook();
  }
}

/// Remote (and duplicate-copy) file name. An empty rename keeps the original.
///
/// When [context] is provided, `{date}` / `{teams}` / `{n}` / `{original}` /
/// `{photographer}` / `{iptc:…}` tokens are resolved. Without context, braces
/// are left as literal text (legacy behaviour for callers that already expand).
String ftpTransferFileName(
  String sourcePath,
  String renameAs, {
  FtpRenameContext? context,
}) {
  final original = p.basename(sourcePath);
  var custom = renameAs.trim();
  if (custom.isEmpty) return original;
  if (context != null || custom.contains('{')) {
    return FtpRenameTemplate.resolve(
      template: custom,
      context: context ?? FtpRenameContext(sourcePath: sourcePath),
    );
  }
  custom = p.basename(custom.replaceAll('\\', '/'));
  if (custom.isEmpty) return original;
  if (p.extension(custom).isEmpty && p.extension(original).isNotEmpty) {
    return '$custom${p.extension(original)}';
  }
  return custom;
}

/// Copies [sourcePath] into [folder] as [fileName].
///
/// If [fileName] already exists in [folder], uses `name_1.ext`, `name_2.ext`, …
/// Returns null when the folder is blank or the copy succeeds, otherwise the error.
Future<String?> copyFtpDuplicate({
  required String sourcePath,
  required String folder,
  required String fileName,
}) async {
  final dirPath = folder.trim();
  if (dirPath.isEmpty) return null;
  try {
    final destDir = Directory(dirPath);
    if (!await destDir.exists()) {
      await destDir.create(recursive: true);
    }
    final unique = uniqueFileName(
      fileName,
      (candidate) => File(p.join(destDir.path, candidate)).existsSync(),
    );
    final dest = p.join(destDir.path, unique);
    final src = File(sourcePath);
    if (p.normalize(src.absolute.path) ==
        p.normalize(File(dest).absolute.path)) {
      return null;
    }
    await src.copy(dest);
    print('FTP: Duplicate copy → $dest');
    return null;
  } catch (e) {
    print('FTP: Duplicate copy failed: $e');
    return e.toString();
  }
}

/// Why an FTP step failed. Drives retry decisions and the message shown.
enum FtpFailureKind {
  network,
  auth,
  folder,
  rejected,
  serverFull,
  verify,
  localFile,
  cancelled,
  other,
}

class FtpFailure implements Exception {
  FtpFailure(this.kind, this.message, {this.raw});

  final FtpFailureKind kind;

  /// Plain-language message for the UI.
  final String message;

  /// Server reply or exception text, for logs.
  final String? raw;

  /// Worth another attempt with a fresh connection.
  bool get retryable =>
      kind == FtpFailureKind.network || kind == FtpFailureKind.verify;

  @override
  String toString() => raw == null ? message : '$message ($raw)';
}

/// Turns socket errors and server replies into a short message a
/// photographer can act on.
FtpFailure ftpFailureFrom(Object error, {String? host, int? port}) {
  if (error is FtpFailure) return error;
  final raw = error.toString();
  final lower = raw.toLowerCase();
  final where = host == null ? 'the server' : host;
  if (lower.contains('cancelled')) {
    return FtpFailure(FtpFailureKind.cancelled, 'FTP cancelled', raw: raw);
  }
  if (lower.contains('failed host lookup') ||
      lower.contains('nodename nor servname') ||
      lower.contains('no address associated')) {
    return FtpFailure(
      FtpFailureKind.network,
      "Can't find $where. Check the address and your internet connection.",
      raw: raw,
    );
  }
  if (lower.contains('connection refused')) {
    return FtpFailure(
      FtpFailureKind.network,
      '$where refused the connection${port == null ? '' : ' on port $port'}.',
      raw: raw,
    );
  }
  if (error is TimeoutException ||
      lower.contains('timed out') ||
      lower.contains('timeout')) {
    return FtpFailure(
      FtpFailureKind.network,
      "$where didn't respond. Check your connection.",
      raw: raw,
    );
  }
  if (error is SocketException ||
      lower.contains('connection reset') ||
      lower.contains('broken pipe') ||
      lower.contains('connection closed') ||
      lower.contains('network is unreachable') ||
      lower.contains('data connection closed')) {
    return FtpFailure(
      FtpFailureKind.network,
      'Connection to $where dropped.',
      raw: raw,
    );
  }
  return FtpFailure(FtpFailureKind.other, raw, raw: raw);
}

String _replyCode(String reply) =>
    reply.length >= 3 ? reply.substring(0, 3) : reply;

/// Last line of a (possibly multi-line) reply, without the code.
String _replyText(String reply) {
  final last = reply.split('\n').last.trim();
  return last.length > 4 ? last.substring(4).trim() : last;
}

/// A logged-in control connection, kept open between files of a batch so each
/// photo skips connect + login.
class _FtpConnection {
  _FtpConnection(this.key, this.socket, this.session);

  final String key;
  Socket socket;
  _FtpControlSession session;

  /// Control channel runs over TLS (login was not sent readable).
  bool encrypted = false;

  /// Data channel must be wrapped in TLS too (server accepted `PROT P` only).
  bool dataTls = false;

  /// Folder this connection has changed into ('' = login folder).
  String cwd = '';
  bool dead = false;
  Timer? idleTimer;

  Future<String> command(String line) async {
    socket.write('$line\r\n');
    final reply = await session.nextReply();
    final shown = line.startsWith('PASS ') ? 'PASS ****' : line;
    print('FTP: $shown → ${reply.split('\n').last}');
    return reply;
  }

  /// `AUTH TLS` was accepted: switch the control socket to TLS.
  Future<void> upgradeToTls(String host) async {
    session.detach();
    final SecureSocket secure;
    try {
      secure = await SecureSocket.secure(
        socket,
        host: host,
        context: FtpClientService.tlsContextForTesting,
      ).timeout(const Duration(seconds: 15));
    } on TlsException catch (e) {
      throw _TlsHandshakeFailed(e.toString());
    }
    socket = secure;
    session = _FtpControlSession(secure);
    encrypted = true;
    print('FTP: Control connection encrypted (TLS)');
  }

  Future<void> close({bool polite = true}) async {
    idleTimer?.cancel();
    idleTimer = null;
    if (dead) return;
    dead = true;
    await session.close();
    try {
      if (polite) {
        socket.write('QUIT\r\n');
        await socket.flush().timeout(const Duration(seconds: 2));
      }
      await socket.close().timeout(const Duration(seconds: 2));
    } catch (_) {
      socket.destroy();
    }
  }
}

class FtpClientService {
  /// How long a logged-in connection waits for the next photo.
  static const Duration idleKeepAlive = Duration(seconds: 45);

  /// Logged-in connections waiting for the next photo, per login. More
  /// than one so parallel uploads each keep their own.
  static final Map<String, List<_FtpConnection>> _idle = {};

  /// Idle connections kept per login (matches the most uploads at once).
  static const int _maxIdlePerLogin = 2;

  /// A file whose data socket accepts nothing for this long is treated as a
  /// dropped connection (e.g. Wi-Fi → cellular) and retried.
  @visibleForTesting
  static Duration dataStallTimeout = const Duration(seconds: 20);

  /// Waits between attempts after a network failure. Long enough to ride
  /// out a Wi-Fi ↔ cellular handover.
  @visibleForTesting
  static List<Duration> retryBackoff = const [
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 6),
    Duration(seconds: 12),
  ];

  static String _poolKey(
    String host,
    int port,
    String user,
    String pass,
    FtpTls tls,
  ) =>
      '${host.trim().toLowerCase()}:$port:$user:${pass.hashCode}:${tls.name}';

  /// Trust store for tests against a self-signed server. Null = system roots.
  @visibleForTesting
  static SecurityContext? tlsContextForTesting;

  /// Close connections kept open between uploads.
  static Future<void> closeIdleConnections() async {
    final conns = [for (final list in _idle.values) ...list];
    _idle.clear();
    for (final conn in conns) {
      await conn.close();
    }
  }

  static Future<_FtpConnection> _connect({
    required String host,
    required int port,
    required String username,
    required String password,
    required FtpTls tls,
    FtpProgressCallback? onProgress,
  }) async {
    final key = _poolKey(host, port, username, password, tls);
    try {
      return await _connectOnce(
        key: key,
        host: host,
        port: port,
        username: username,
        password: password,
        tls: tls,
        onProgress: onProgress,
      );
    } on _TlsHandshakeFailed catch (e) {
      if (tls != FtpTls.auto) {
        throw FtpFailure(
          FtpFailureKind.other,
          "Couldn't set up an encrypted connection to $host (its security "
          'certificate was not accepted). Set Encryption to "If available" or '
          '"Off" for this profile.',
          raw: e.raw,
        );
      }
      print('FTP: TLS failed (${e.raw}) — reconnecting without encryption');
      return _connectOnce(
        key: key,
        host: host,
        port: port,
        username: username,
        password: password,
        tls: FtpTls.off,
        onProgress: onProgress,
      );
    }
  }

  static Future<_FtpConnection> _connectOnce({
    required String key,
    required String host,
    required int port,
    required String username,
    required String password,
    required FtpTls tls,
    FtpProgressCallback? onProgress,
  }) async {
    onProgress?.call('Connecting to FTP server...', 0.0, null);
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 15),
    );
    socket.setOption(SocketOption.tcpNoDelay, true);
    print('FTP: Connected to $host:$port');
    final conn = _FtpConnection(key, socket, _FtpControlSession(socket));
    try {
      final welcome = await conn.session.nextReply();
      if (welcome.startsWith('421')) {
        throw FtpFailure(
          FtpFailureKind.network,
          '$host is busy: ${_replyText(welcome)}',
          raw: welcome,
        );
      }
      if (!welcome.startsWith('220')) {
        throw FtpFailure(
          FtpFailureKind.other,
          'Unexpected greeting from $host: ${_replyText(welcome)}',
          raw: welcome,
        );
      }
      if (tls != FtpTls.off) {
        final auth = await conn.command('AUTH TLS');
        if (auth.startsWith('234')) {
          await conn.upgradeToTls(host);
        } else if (tls == FtpTls.require) {
          throw FtpFailure(
            FtpFailureKind.other,
            "$host doesn't support encrypted FTP (FTPS). Set Encryption to "
            '"If available" or "Off" for this profile.',
            raw: auth,
          );
        } else {
          print('FTP: $host has no FTPS — continuing unencrypted');
        }
      }
      onProgress?.call('Authenticating...', 0.0, null);
      var reply = await conn.command('USER $username');
      if (reply.startsWith('331') || reply.startsWith('332')) {
        reply = await conn.command('PASS $password');
      }
      if (!reply.startsWith('230')) {
        throw FtpFailure(
          FtpFailureKind.auth,
          'Login failed. Check the username and password for this FTP '
          'profile.',
          raw: reply,
        );
      }
      if (conn.encrypted) {
        await conn.command('PBSZ 0');
        // Clear data channel first: the login is what needs protecting, and
        // many servers refuse TLS data connections without session reuse,
        // which this client can't offer. Use PROT P only when required.
        reply = await conn.command('PROT C');
        if (!reply.startsWith('200')) {
          reply = await conn.command('PROT P');
          if (!reply.startsWith('200')) {
            throw FtpFailure(
              FtpFailureKind.other,
              'Server would not set up the encrypted data channel: '
              '${_replyText(reply)}',
              raw: reply,
            );
          }
          conn.dataTls = true;
        }
      }
      reply = await conn.command('TYPE I');
      if (!reply.startsWith('200')) {
        throw FtpFailure(
          FtpFailureKind.other,
          'Server would not switch to binary mode: ${_replyText(reply)}',
          raw: reply,
        );
      }
      return conn;
    } catch (_) {
      await conn.close(polite: false);
      rethrow;
    }
  }

  /// Reuses an idle connection for the same login when it still answers.
  static Future<_FtpConnection> _acquire({
    required String host,
    required int port,
    required String username,
    required String password,
    required FtpTls tls,
    FtpProgressCallback? onProgress,
  }) async {
    final key = _poolKey(host, port, username, password, tls);
    final list = _idle[key];
    while (list != null && list.isNotEmpty) {
      final pooled = list.removeLast();
      if (list.isEmpty) _idle.remove(key);
      pooled.idleTimer?.cancel();
      pooled.idleTimer = null;
      if (!pooled.dead && !pooled.session.isClosed) {
        try {
          final reply =
              await pooled.command('NOOP').timeout(const Duration(seconds: 5));
          if (reply.startsWith('200')) {
            print('FTP: Reusing open connection to $host');
            return pooled;
          }
        } catch (e) {
          print('FTP: Open connection went stale ($e) — reconnecting');
        }
      }
      await pooled.close(polite: false);
    }
    return _connect(
      host: host,
      port: port,
      username: username,
      password: password,
      tls: tls,
      onProgress: onProgress,
    );
  }

  static void _release(_FtpConnection conn) {
    if (conn.dead || conn.session.isClosed) return;
    final list = _idle.putIfAbsent(conn.key, () => <_FtpConnection>[]);
    if (list.any((c) => identical(c, conn))) return;
    if (list.length >= _maxIdlePerLogin) {
      unawaited(conn.close());
      return;
    }
    list.add(conn);
    conn.idleTimer?.cancel();
    conn.idleTimer = Timer(idleKeepAlive, () {
      final current = _idle[conn.key];
      if (current != null) {
        current.remove(conn);
        if (current.isEmpty) _idle.remove(conn.key);
      }
      unawaited(conn.close());
    });
  }

  /// Connect and authenticate only — no data transfer.
  static Future<FtpUploadResult> testConnection({
    required String host,
    required String username,
    required String password,
    int port = 21,
    String remotePath = '',
    bool passiveMode = true,
    FtpTls tls = FtpTls.off,
  }) async {
    if (isDemoFtpHost(host)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return FtpUploadResult(
        success: true,
        details: 'Connected to the FloFile demo server. Uploads are simulated '
            'on this phone; no photos leave the device.',
      );
    }
    _FtpConnection? conn;
    try {
      conn = await _connect(
        host: host,
        port: port,
        username: username,
        password: password,
        tls: tls,
      );
      final path = remotePath.trim();
      if (path.isNotEmpty && path != '/') {
        final reply = await conn.command('CWD $path');
        if (!reply.startsWith('250')) {
          throw FtpFailure(
            FtpFailureKind.folder,
            'Folder "$path" was not found on the server.',
            raw: reply,
          );
        }
      }
      if (passiveMode) {
        final reply = await conn.command('PASV');
        if (!reply.startsWith('227')) {
          throw FtpFailure(
            FtpFailureKind.other,
            'Server refused passive mode: ${_replyText(reply)}',
            raw: reply,
          );
        }
      }
      final security = conn.encrypted
          ? (conn.dataTls
              ? ' Encrypted (login and photos).'
              : ' Encrypted login.')
          : (tls == FtpTls.off ? '' : ' Not encrypted — server has no FTPS.');
      return FtpUploadResult(
        success: true,
        encrypted: conn.encrypted,
        details: (passiveMode
                ? 'Connected and authenticated (passive OK).'
                : 'Connected and authenticated.') +
            security,
      );
    } catch (e) {
      final failure = ftpFailureFrom(e, host: host, port: port);
      print('FTP: Test failed: $failure');
      return FtpUploadResult(
        success: false,
        error: 'Connection failed',
        details: failure.message,
      );
    } finally {
      await conn?.close();
    }
  }

  static Future<FtpUploadResult> uploadFile({
    required String host,
    required String username,
    required String password,
    required String localFilePath,
    required String remoteFilePath,
    int port = 21,
    bool passiveMode = true,
    FtpTls tls = FtpTls.off,
    FtpProgressCallback? onProgress,
    FtpCancelToken? cancelToken,
  }) async {
    FtpUploadResult cancelledResult() => FtpUploadResult(
          success: false,
          error: 'Cancelled',
          details: 'FTP cancelled',
        );
    if (isDemoFtpHost(host)) {
      return _simulateDemoUpload(
        localFilePath: localFilePath,
        remoteFilePath: remoteFilePath,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    }
    final backoff = retryBackoff;
    FtpFailure? lastFailure;
    for (var attempt = 0; attempt <= backoff.length; attempt++) {
      if (cancelToken?.cancelled == true) return cancelledResult();
      try {
        final name = await _uploadOnce(
          host: host,
          username: username,
          password: password,
          localFilePath: localFilePath,
          remoteFilePath: remoteFilePath,
          port: port,
          passiveMode: passiveMode,
          tls: tls,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        onProgress?.call('Upload completed successfully!', 1.0, null);
        return FtpUploadResult(
          success: true,
          details: 'File uploaded successfully: $name',
          remoteFileName: name,
        );
      } catch (e) {
        if (cancelToken?.cancelled == true) return cancelledResult();
        final failure = ftpFailureFrom(e, host: host, port: port);
        lastFailure = failure;
        print('FTP: Attempt ${attempt + 1} failed: $failure');
        if (failure.kind == FtpFailureKind.cancelled) return cancelledResult();
        if (!failure.retryable || attempt == backoff.length) break;
        // Idle connections may sit on the network that just went away
        // (Wi-Fi → cellular); start the next attempt on fresh ones.
        if (failure.kind == FtpFailureKind.network) {
          await closeIdleConnections();
        }
        onProgress?.call(
          'Connection dropped — retrying (${attempt + 1}/${backoff.length})…',
          0.0,
          null,
        );
        await _cancellableDelay(backoff[attempt], cancelToken);
      }
    }
    final message = lastFailure?.message ?? 'Upload failed';
    onProgress?.call('Upload failed', 0.0, message);
    return FtpUploadResult(
      success: false,
      error: 'Upload failed',
      details: message,
    );
  }

  /// Demo server: real progress callbacks and timing, no network.
  static Future<FtpUploadResult> _simulateDemoUpload({
    required String localFilePath,
    required String remoteFilePath,
    FtpProgressCallback? onProgress,
    FtpCancelToken? cancelToken,
  }) async {
    final file = File(localFilePath);
    if (!await file.exists()) {
      const message = 'Photo file not found';
      onProgress?.call('Upload failed', 0.0, message);
      return FtpUploadResult(
        success: false,
        error: 'Upload failed',
        details: message,
      );
    }
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      if (cancelToken?.cancelled == true) {
        return FtpUploadResult(
          success: false,
          error: 'Cancelled',
          details: 'FTP cancelled',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 90));
      onProgress?.call('Uploading to demo server…', i / steps, null);
    }
    final name = p.basename(remoteFilePath);
    onProgress?.call('Upload completed successfully!', 1.0, null);
    return FtpUploadResult(
      success: true,
      details: 'File uploaded successfully: $name (demo server)',
      remoteFileName: name,
    );
  }

  static Future<void> _cancellableDelay(
    Duration wait,
    FtpCancelToken? cancelToken,
  ) async {
    final end = DateTime.now().add(wait);
    while (DateTime.now().isBefore(end)) {
      if (cancelToken?.cancelled == true) return;
      final left = end.difference(DateTime.now());
      await Future<void>.delayed(
        left < const Duration(milliseconds: 250)
            ? left
            : const Duration(milliseconds: 250),
      );
    }
  }

  /// Sends one file. Returns the remote name used. Throws on failure.
  static Future<String> _uploadOnce({
    required String host,
    required String username,
    required String password,
    required String localFilePath,
    required String remoteFilePath,
    required int port,
    required bool passiveMode,
    required FtpTls tls,
    FtpProgressCallback? onProgress,
    FtpCancelToken? cancelToken,
  }) async {
    if (!passiveMode) {
      throw FtpFailure(
        FtpFailureKind.other,
        'Active FTP is not supported. Turn Passive mode on in FTP settings.',
      );
    }

    final localFile = File(localFilePath);
    if (!await localFile.exists()) {
      throw FtpFailure(
        FtpFailureKind.localFile,
        'Photo is missing on disk: ${p.basename(localFilePath)}',
        raw: localFilePath,
      );
    }

    final normalizedRemote = remoteFilePath.replaceAll('\\', '/');
    final slash = normalizedRemote.lastIndexOf('/');
    var remoteDir = slash > 0 ? normalizedRemote.substring(0, slash) : '';
    if (remoteDir == '.') remoteDir = '';
    final fileName =
        slash >= 0 ? normalizedRemote.substring(slash + 1) : normalizedRemote;
    if (fileName.isEmpty) {
      throw FtpFailure(
        FtpFailureKind.other,
        'Remote file name is empty.',
        raw: remoteFilePath,
      );
    }

    var conn = await _acquire(
      host: host,
      port: port,
      username: username,
      password: password,
      tls: tls,
      onProgress: onProgress,
    );
    // A relative CWD from another folder would nest; start clean instead.
    if (conn.cwd != remoteDir && conn.cwd.isNotEmpty) {
      await conn.close();
      conn = await _connect(
        host: host,
        port: port,
        username: username,
        password: password,
        tls: tls,
        onProgress: onProgress,
      );
    }

    RawSocket? dataSocket;
    final active = conn;
    cancelToken?.attach(() {
      active.dead = true;
      try {
        active.socket.destroy();
      } catch (_) {}
      try {
        dataSocket?.close();
      } catch (_) {}
    });

    var ok = false;
    try {
      if (remoteDir.isNotEmpty && conn.cwd != remoteDir) {
        final reply = await conn.command('CWD $remoteDir');
        if (!reply.startsWith('250')) {
          throw FtpFailure(
            FtpFailureKind.folder,
            'Folder "$remoteDir" was not found on the server.',
            raw: reply,
          );
        }
        conn.cwd = remoteDir;
      }

      // Avoid overwriting an existing remote file: name.jpg → name_1.jpg.
      final uniqueName = await _uniqueRemoteFileName(conn, fileName);
      if (uniqueName != fileName) {
        print('FTP: Remote name taken — using $uniqueName');
      }

      onProgress?.call('Setting up data connection...', 0.0, null);
      // Open the data port right before STOR so the server does not time it
      // out while other commands run.
      final pasv = await conn.command('PASV');
      if (!pasv.startsWith('227')) {
        throw FtpFailure(
          FtpFailureKind.other,
          'Server refused passive mode: ${_replyText(pasv)}',
          raw: pasv,
        );
      }
      final pasvMatch =
          RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(pasv);
      if (pasvMatch == null) {
        throw FtpFailure(
          FtpFailureKind.other,
          'Could not read the passive-mode reply.',
          raw: pasv,
        );
      }
      final pasvIp = '${pasvMatch.group(1)}.${pasvMatch.group(2)}.'
          '${pasvMatch.group(3)}.${pasvMatch.group(4)}';
      final dataPort =
          int.parse(pasvMatch.group(5)!) * 256 + int.parse(pasvMatch.group(6)!);
      // Servers behind NAT often advertise a private address the client
      // cannot reach. Use the host we already connected to in that case.
      final dataHost =
          _looksPrivate(pasvIp) && !_looksPrivate(host) ? host : pasvIp;
      dataSocket = await RawSocket.connect(
        dataHost,
        dataPort,
        timeout: const Duration(seconds: 15),
      );
      _limitSendBuffer(dataSocket);

      onProgress?.call('Preparing file upload...', 0.0, null);
      final fileBytes = await localFile.readAsBytes();
      print('FTP: Uploading ${p.basename(localFilePath)} as $uniqueName '
          '(${fileBytes.length} bytes)');

      final stor = await conn.command('STOR $uniqueName');
      if (!stor.startsWith('150') && !stor.startsWith('125')) {
        throw _storFailure(stor);
      }
      if (conn.dataTls) {
        try {
          dataSocket = await RawSecureSocket.secure(
            dataSocket,
            host: host,
            context: tlsContextForTesting,
          ).timeout(const Duration(seconds: 15));
        } on TlsException catch (e) {
          throw FtpFailure(
            FtpFailureKind.other,
            "Couldn't encrypt the photo transfer to $host.",
            raw: e.toString(),
          );
        }
      }

      onProgress?.call('Uploading file...', 0.0, null);
      final started = DateTime.now();
      await _writeFtpData(
        dataSocket,
        fileBytes,
        (progress) => onProgress?.call('Uploading file...', progress, null),
        cancelToken: cancelToken,
        stallTimeout: dataStallTimeout,
      );
      await dataSocket.close();
      dataSocket = null;

      onProgress?.call('Finalizing upload...', 1.0, null);
      final done = await conn.session.nextReply();
      print('FTP: Transfer reply: $done');
      if (!done.startsWith('226') && !done.startsWith('250')) {
        throw _storFailure(done);
      }

      // Confirm the server holds every byte. Servers without SIZE are trusted.
      final size = await conn.command('SIZE $uniqueName');
      if (size.startsWith('213')) {
        final remoteBytes = int.tryParse(_replyText(size).split(' ').last);
        if (remoteBytes != null && remoteBytes != fileBytes.length) {
          throw FtpFailure(
            FtpFailureKind.verify,
            'Upload incomplete: server has $remoteBytes of '
            '${fileBytes.length} bytes.',
            raw: size,
          );
        }
      }

      final ms = DateTime.now().difference(started).inMilliseconds;
      if (ms > 0) {
        final mbps = fileBytes.length / 1024 / 1024 / (ms / 1000);
        print('FTP: Sent $uniqueName in ${ms}ms '
            '(${mbps.toStringAsFixed(2)} MB/s)');
      }
      ok = true;
      return uniqueName;
    } finally {
      try {
        dataSocket?.close();
      } catch (_) {}
      if (ok && cancelToken?.cancelled != true) {
        _release(conn);
      } else {
        await conn.close(polite: !conn.dead);
      }
    }
  }

  static FtpFailure _storFailure(String reply) {
    final code = _replyCode(reply);
    final text = _replyText(reply);
    if (code == '452' || code == '552') {
      return FtpFailure(
        FtpFailureKind.serverFull,
        'Server is out of space or over quota: $text',
        raw: reply,
      );
    }
    if (code == '550' || code == '553' || code == '532') {
      return FtpFailure(
        FtpFailureKind.rejected,
        'Server would not accept the file (check folder permissions): $text',
        raw: reply,
      );
    }
    if (code == '425' || code == '426' || code == '421') {
      return FtpFailure(
        FtpFailureKind.network,
        'Transfer was interrupted: $text',
        raw: reply,
      );
    }
    return FtpFailure(
      FtpFailureKind.other,
      'Upload refused by server: $text',
      raw: reply,
    );
  }

  /// Uses SIZE to see if [preferred] exists; appends `_1`, `_2`, … until free.
  static Future<String> _uniqueRemoteFileName(
    _FtpConnection conn,
    String preferred,
  ) async {
    Future<bool> exists(String name) async {
      final reply = await conn.command('SIZE $name');
      // 213 = size known (file exists). Anything else → treat as missing.
      return reply.startsWith('213');
    }

    if (!await exists(preferred)) return preferred;
    final stem = p.basenameWithoutExtension(preferred);
    final ext = p.extension(preferred);
    var i = 1;
    while (true) {
      final candidate = '${stem}_$i$ext';
      if (!await exists(candidate)) return candidate;
      i++;
    }
  }
}

/// Keeps the data socket's send buffer small so progress follows what
/// actually leaves the phone. With the OS default (often several MB on
/// cellular) a whole JPEG is "sent" instantly and the bar jumps to 100%
/// while the photo is still uploading.
const int _ftpSendBufferBytes = 256 * 1024;

void _limitSendBuffer(RawSocket socket) {
  final int option;
  if (Platform.isLinux || Platform.isAndroid) {
    option = 7; // SO_SNDBUF
  } else if (Platform.isMacOS || Platform.isIOS || Platform.isWindows) {
    option = 0x1001; // SO_SNDBUF
  } else {
    return;
  }
  try {
    socket.setRawOption(RawSocketOption.fromInt(
      RawSocketOption.levelSocket,
      option,
      _ftpSendBufferBytes,
    ));
  } catch (_) {}
}

/// Writes [bytes] as the socket accepts them. Yields between steps so a fast
/// send still paints the progress bar instead of jumping from empty to done
/// in a single frame.
const int _ftpWriteChunk = 64 * 1024;

Future<void> _writeFtpData(
  RawSocket socket,
  List<int> bytes,
  void Function(double progress) onProgress, {
  FtpCancelToken? cancelToken,
  Duration? stallTimeout,
}) async {
  final total = bytes.length;
  if (cancelToken?.cancelled == true) {
    throw StateError('FTP cancelled');
  }
  if (total == 0) {
    onProgress(1);
    return;
  }
  var sent = 0;
  final events = StreamController<RawSocketEvent>();
  final sub = socket.listen(
    events.add,
    onError: events.addError,
    onDone: events.close,
  );
  // A socket on a network that vanished (Wi-Fi → cellular) often gets no
  // error at all, just no more write events. Fail it so it is retried.
  var lastProgressAt = DateTime.now();
  Timer? watchdog;
  if (stallTimeout != null) {
    watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      if (events.isClosed) return;
      if (DateTime.now().difference(lastProgressAt) >= stallTimeout) {
        watchdog?.cancel();
        events.addError(TimeoutException(
          'FTP data connection stalled',
          stallTimeout,
        ));
      }
    });
  }
  socket.writeEventsEnabled = true;
  try {
    await for (final event in events.stream) {
      if (cancelToken?.cancelled == true) {
        throw StateError('FTP cancelled');
      }
      if (event == RawSocketEvent.closed ||
          event == RawSocketEvent.readClosed) {
        throw StateError('FTP data connection closed');
      }
      if (event != RawSocketEvent.write) continue;
      var stepSent = 0;
      var blocked = false;
      const step = 256 * 1024;
      while (sent < total && stepSent < step) {
        // Hand over small pieces. Given the whole remainder, the socket takes
        // it in one call and progress freezes until the file is sent.
        final piece =
            total - sent < _ftpWriteChunk ? total - sent : _ftpWriteChunk;
        final wrote = socket.write(bytes, sent, piece);
        if (wrote == 0) {
          blocked = true;
          break;
        }
        sent += wrote;
        stepSent += wrote;
        lastProgressAt = DateTime.now();
      }
      onProgress(sent / total);
      if (sent >= total) {
        socket.writeEventsEnabled = false;
        break;
      }
      // Let the UI run between steps; the socket paces the upload itself.
      if (!blocked) {
        await Future<void>.delayed(Duration.zero);
      }
      socket.writeEventsEnabled = true;
    }
  } finally {
    watchdog?.cancel();
    await sub.cancel();
    if (!events.isClosed) await events.close();
  }
  if (sent < total) {
    throw StateError('FTP data connection closed');
  }
}

/// TLS handshake on the control channel failed (bad or self-signed
/// certificate, protocol mismatch). [FtpTls.auto] reconnects without TLS.
class _TlsHandshakeFailed implements Exception {
  _TlsHandshakeFailed(this.raw);
  final String raw;
  @override
  String toString() => raw;
}

bool _looksPrivate(String host) {
  final ip = host.trim().toLowerCase();
  if (ip == 'localhost' || ip.startsWith('127.')) return true;
  if (ip.startsWith('10.') || ip.startsWith('192.168.')) return true;
  final match = RegExp(r'^172\.(\d+)\.').firstMatch(ip);
  if (match != null) {
    final second = int.tryParse(match.group(1)!) ?? 0;
    if (second >= 16 && second <= 31) return true;
  }
  return false;
}

/// Reads complete FTP replies. Lines that arrive before anyone is waiting are
/// kept, and multi-line replies (220- … 220 ) are returned as one string.
class _FtpControlSession {
  _FtpControlSession(Socket socket) {
    _sub = socket.listen(
      (data) {
        if (_detached) return;
        _buffer += utf8.decode(data, allowMalformed: true);
        _drain();
      },
      onError: (Object error) {
        if (_detached) return;
        print('FTP: Socket error: $error');
        _fail(error);
      },
      onDone: () {
        if (_detached) return;
        print('FTP: Connection closed');
        _fail(StateError('FTP connection closed'));
      },
    );
  }

  final List<String> _lines = [];
  final List<Completer<String>> _waiters = [];
  String _buffer = '';
  Object? _error;
  StreamSubscription<List<int>>? _sub;

  /// Handed the socket to TLS; ignore anything the old stream still reports.
  bool _detached = false;

  void detach() {
    _detached = true;
    _sub?.pause();
  }

  void _drain() {
    while (_buffer.contains('\n')) {
      final index = _buffer.indexOf('\n');
      var line = _buffer.substring(0, index);
      _buffer = _buffer.substring(index + 1);
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      if (line.isEmpty) continue;
      print('FTP: Received: $line');
      if (_waiters.isNotEmpty) {
        final waiter = _waiters.removeAt(0);
        if (!waiter.isCompleted) waiter.complete(line);
      } else {
        _lines.add(line);
      }
    }
  }

  void _fail(Object error) {
    _error ??= error;
    for (final waiter in _waiters) {
      if (!waiter.isCompleted) waiter.completeError(error);
    }
    _waiters.clear();
  }

  Future<String> _nextLine() {
    if (_lines.isNotEmpty) return Future.value(_lines.removeAt(0));
    if (_error != null) return Future.error(_error!);
    final completer = Completer<String>();
    _waiters.add(completer);
    return completer.future.timeout(const Duration(seconds: 30), onTimeout: () {
      _waiters.remove(completer);
      throw TimeoutException('FTP response timeout');
    });
  }

  Future<String> nextReply() async {
    final first = await _nextLine();
    if (first.length < 4 || first[3] != '-') return first;
    final code = first.substring(0, 3);
    final buf = StringBuffer(first);
    while (true) {
      final line = await _nextLine();
      buf.write('\n');
      buf.write(line);
      if (line.startsWith('$code ')) return buf.toString();
    }
  }

  /// The server closed the line or it failed; no more replies will come.
  bool get isClosed => _error != null || _sub == null || _detached;

  Future<void> close() async {
    await _sub?.cancel();
    _sub = null;
  }
}
