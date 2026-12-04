import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/card_ingest_service.dart';
import 'package:quick_cap/utils/native_file_picker.dart';

void main() {
  test('locked card ingest copies once, even after a rename', () async {
    final root = await Directory.systemTemp.createTemp('card_ingest');
    addTearDown(() => root.delete(recursive: true));
    final src = Directory('${root.path}/src')..createSync();
    final dest = Directory('${root.path}/dest')..createSync();
    final locked = File('${src.path}/A.JPG');
    final open = File('${src.path}/B.JPG');
    await locked.writeAsBytes([1, 2, 3, 4]);
    await open.writeAsBytes([5, 6, 7, 8]);

    final first = await CardIngestService.ingestJpegPaths(
      sourcePaths: [locked.path, open.path],
      destFolder: dest.path,
      lockedOnly: true,
      lockedByPath: {locked.path: true, open.path: false},
      sizeByPath: {locked.path: 4, open.path: 4},
    );

    expect(first.copied, 1);
    expect(first.matched, 1);
    expect(first.skippedExisting, 0);
    expect(File('${dest.path}/A.JPG').existsSync(), isTrue);
    expect(File('${dest.path}/B.JPG').existsSync(), isFalse);

    await File('${dest.path}/A.JPG').rename('${dest.path}/A-renamed.JPG');

    final second = await CardIngestService.ingestJpegPaths(
      sourcePaths: [locked.path, open.path],
      destFolder: dest.path,
      lockedOnly: true,
      lockedByPath: {locked.path: true, open.path: false},
      sizeByPath: {locked.path: 4, open.path: 4},
    );

    expect(second.copied, 0);
    expect(second.skippedExisting, 1);
    expect(File('${dest.path}/A.JPG').existsSync(), isFalse);
    expect(File('${dest.path}/A-renamed.JPG').existsSync(), isTrue);
  });

  test('failed card import shows the native error on the row', () async {
    final root = await Directory.systemTemp.createTemp('card_ingest_fail');
    addTearDown(() => root.delete(recursive: true));
    final dest = Directory('${root.path}/dest')..createSync();
    const source = '/card/DCIM/100MSDCF/C.JPG';
    final items = <CardIngestItem>[];

    final result = await CardIngestService.ingestJpegPaths(
      sourcePaths: [source],
      destFolder: dest.path,
      lockedOnly: true,
      lockedByPath: {source: true},
      sizeByPath: {source: 10},
      onItem: items.add,
      importFiles: (jobs, onOutcome) async {
        final outcome = CardCopyOutcome(
          source: jobs.single.source,
          ok: false,
          error: 'Read: NSCocoaErrorDomain 257 no permission',
        );
        onOutcome(outcome);
        return [outcome];
      },
    );

    expect(result.copied, 0);
    expect(items.last.phase, CardIngestItemPhase.failed);
    expect(items.last.error, 'Read: NSCocoaErrorDomain 257 no permission');
    expect(
      await CardIngestLedger.load(dest.path),
      isEmpty,
    );
  });
}
