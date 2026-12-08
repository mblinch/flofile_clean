import 'dart:io';

import 'package:quick_cap/services/ftpclient_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo host simulates a successful upload without network', () async {
    final dir = await Directory.systemTemp.createTemp('demo_ftp');
    final file = File('${dir.path}/a.jpg')..writeAsBytesSync([1, 2, 3]);
    final progress = <double>[];
    final result = await FtpClientService.uploadFile(
      host: ' Demo.FloFile ',
      username: 'reviewer',
      password: 'demo',
      localFilePath: file.path,
      remoteFilePath: '/photos/DP_0001.jpg',
      onProgress: (_, value, __) => progress.add(value),
    );
    expect(result.success, isTrue);
    expect(result.remoteFileName, 'DP_0001.jpg');
    expect(progress.last, 1.0);
    await dir.delete(recursive: true);
  });

  test('demo host honours cancel', () async {
    final dir = await Directory.systemTemp.createTemp('demo_ftp');
    final file = File('${dir.path}/a.jpg')..writeAsBytesSync([1]);
    final token = FtpCancelToken()..cancel();
    final result = await FtpClientService.uploadFile(
      host: kDemoFtpHost,
      username: 'u',
      password: 'p',
      localFilePath: file.path,
      remoteFilePath: '/a.jpg',
      cancelToken: token,
    );
    expect(result.success, isFalse);
    expect(result.error, 'Cancelled');
    await dir.delete(recursive: true);
  });

  test('demo test connection succeeds', () async {
    final result = await FtpClientService.testConnection(
      host: kDemoFtpHost,
      username: 'u',
      password: 'p',
    );
    expect(result.success, isTrue);
  });
}
