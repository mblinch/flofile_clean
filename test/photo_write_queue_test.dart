import 'dart:async';
import 'dart:io';

import 'package:quick_cap/metadata/jpeg/dart_jpeg_caption_writer.dart';
import 'package:quick_cap/metadata/jpeg/xmp_packet.dart';
import 'package:quick_cap/utils/exiftool_helper.dart';
import 'package:quick_cap/utils/photo_write_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('flo_queue'));
  tearDown(() => dir.delete(recursive: true));

  Future<String> photo(String name) async {
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(img.encodeJpg(img.Image(width: 64, height: 48)));
    return file.path;
  }

  test('writes to one photo run in order, other photos run alongside',
      () async {
    final log = <String>[];
    final gate = Completer<void>();
    final a = PhotoWriteQueue.run(['/x/1.jpg'], () async {
      log.add('a');
      await gate.future;
      log.add('a done');
    });
    final b = PhotoWriteQueue.run(['/x/../x/1.JPG'], () async => log.add('b'));
    await PhotoWriteQueue.run(['/x/2.jpg'], () async => log.add('other'));
    expect(log, ['a', 'other']);
    gate.complete();
    await Future.wait([a, b]);
    expect(log, ['a', 'other', 'a done', 'b']);
  });

  test('a failed write does not block the next one', () async {
    final bad = PhotoWriteQueue.run<void>(
      ['/x/1.jpg'],
      () async => throw StateError('no'),
    );
    final next = PhotoWriteQueue.run(['/x/1.jpg'], () async => 'ran');
    await expectLater(bad, throwsStateError);
    expect(await next, 'ran');
  });

  test('multi-photo writes that share photos both finish', () async {
    final a = PhotoWriteQueue.run(['/x/1.jpg', '/x/2.jpg'], () async => 1);
    final b = PhotoWriteQueue.run(['/x/2.jpg', '/x/1.jpg'], () async => 2);
    expect(
      await Future.wait([a, b]).timeout(const Duration(seconds: 5)),
      [1, 2],
    );
  });

  test('finds the photos an ExifTool command writes', () {
    expect(
      ExiftoolHelper.writeTargets([
        '-config', '/tmp/c.config', '-X=1', '-charset', 'iptc=UTF8', //
        '-overwrite_original', '-P', '/p/1.jpg', '/p/2.jpg',
      ]),
      ['/p/1.jpg', '/p/2.jpg'],
    );
    expect(
      ExiftoolHelper.writeTargets(
        ['-overwrite_original', '-TagsFromFile', '/p/1.jpg', '/tmp/t.jpg'],
      ),
      ['/tmp/t.jpg'],
    );
    expect(ExiftoolHelper.writeTargets(['-j', '/p/1.jpg']), isEmpty);
  });

  test('overlapping ExifTool writes all land and keep the photo', () async {
    final path = await photo('a.jpg');
    for (var i = 0; i < 8; i++) {
      final results = await Future.wait([
        ExiftoolHelper.run(
            ['-XMP-dc:Title=t$i', '-overwrite_original', '-P', path]),
        ExiftoolHelper.run(
            ['-XMP:Label=l$i', '-overwrite_original', '-P', path]),
        ExiftoolHelper.run(
            ['-IPTC:Caption-Abstract=c$i', '-overwrite_original', path]),
      ]);
      expect(results.every((r) => r.isSuccess), isTrue);
      expect(File(path).existsSync(), isTrue);
      final read = await ExiftoolHelper.run(
          ['-s3', '-Title', '-Label', '-Caption-Abstract', path]);
      expect(read.stdoutText.trim().split('\n'), ['t$i', 'l$i', 'c$i']);
    }
  },
      skip: File('/opt/homebrew/bin/exiftool').existsSync()
          ? false
          : 'needs ExifTool');

  test('overlapping Dart writes all land and keep the photo', () async {
    final path = await photo('b.jpg');
    const marks = [
      'CaptionSaved',
      'CaptionHash',
      'CaptionMode',
      'CaptionLead',
      'CaptionPeriod',
      'CaptionReview',
    ];
    await Future.wait([
      for (final name in marks)
        DartJpegCaptionWriter.updateXmpFile(
          path,
          (xmp) => xmp.setScalar(XmpPacket.flofileKey(name), 'v-$name'),
        ),
    ]);
    final text = String.fromCharCodes(await File(path).readAsBytes());
    for (final name in marks) {
      expect(text.contains('v-$name'), isTrue, reason: name);
    }
    expect(dir.listSync().length, 1);
  });
}
