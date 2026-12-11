import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/crash_reporting_service.dart';
import 'package:sentry/sentry.dart';

void main() {
  test('scrubText strips paths, emails, and image filenames', () {
    final withPath =
        'Write failed /Users/mark/Pictures/game/DSC_1234.JPG for alice@wire.example '
        r'also C:\Photos\home\IMG_99.CR3';
    final scrubbedPath = CrashReportingService.scrubText(withPath);
    expect(scrubbedPath, isNot(contains('/Users/mark')));
    expect(scrubbedPath, isNot(contains(r'C:\Photos')));
    expect(scrubbedPath, isNot(contains('alice@wire.example')));
    expect(scrubbedPath, isNot(contains('DSC_1234.JPG')));
    expect(scrubbedPath, contains('[path]'));
    expect(scrubbedPath, contains('[email]'));

    // Basename without a directory prefix is still scrubbed.
    final scrubbedFile =
        CrashReportingService.scrubText('open DSC_1234.JPG now');
    expect(scrubbedFile, isNot(contains('DSC_1234.JPG')));
    expect(scrubbedFile, contains('[file]'));
  });

  test('scrubEvent drops user and path-like extras', () {
    CrashReportingService.updateSessionContext(
      wire: 'ap',
      iptcMode: 'fill',
      league: 'hockey',
    );

    final event = SentryEvent(
      message: SentryMessage(
        'Failed on /Users/mark/Desktop/secret.jpg for bob@example.com',
      ),
      user: SentryUser(email: 'bob@example.com', id: 'uid-1'),
      extra: {
        'caption': 'should never send',
        'file_path': '/tmp/photo.jpg',
        'exit_code': 1,
      },
    );

    final scrubbed = CrashReportingService.scrubEvent(event);
    expect(scrubbed, isNotNull);
    expect(scrubbed!.user, isNull);
    expect(scrubbed.message?.formatted, isNot(contains('/Users/mark')));
    expect(scrubbed.message?.formatted, isNot(contains('bob@example.com')));
    expect(scrubbed.extra?.containsKey('caption'), isFalse);
    expect(scrubbed.extra?.containsKey('file_path'), isFalse);
    expect(scrubbed.extra?['exit_code'], 1);
    expect(scrubbed.tags?['wire'], 'ap');
    expect(scrubbed.tags?['iptc_mode'], 'fill');
    expect(scrubbed.tags?['league'], 'hockey');
  });

  test('session tags never include caption text', () {
    CrashReportingService.updateSessionContext(
      wire: 'reuters',
      iptcMode: 'apply',
      league: 'soccer',
      screen: 'caption_v2',
    );
    final tags = CrashReportingService.sessionTags;
    expect(tags.keys, isNot(contains('caption')));
    expect(tags['wire'], 'reuters');
    expect(tags['iptc_mode'], 'apply');
    expect(tags['league'], 'soccer');
    expect(tags['screen'], 'caption_v2');
  });

  test('diagnosticsDisclosure stays non-PII', () {
    CrashReportingService.updateSessionContext(
      wire: 'ap',
      iptcMode: 'fill',
      league: 'hockey',
      screen: 'preferences',
    );
    final lines = CrashReportingService.diagnosticsDisclosure.join('\n');
    expect(lines.toLowerCase(), isNot(contains('caption')));
    expect(lines, isNot(contains('@')));
    expect(lines, contains('Screen: preferences'));
    expect(lines, contains('Wire: ap'));
  });

  test('submitBugReport rejects empty message', () async {
    final result = await CrashReportingService.submitBugReport(message: '  ');
    expect(result, BugReportResult.empty);
  });

  group('dropAsDebugNoise', () {
    final error = SentryEvent(
      exceptions: [SentryException(type: 'StateError', value: 'boom')],
    );
    final info = SentryEvent(level: SentryLevel.info);

    test('drops debug-build errors', () {
      expect(CrashReportingService.dropAsDebugNoise(error, debug: true), isTrue);
    });

    test('keeps release errors and debug non-errors', () {
      expect(
          CrashReportingService.dropAsDebugNoise(error, debug: false), isFalse);
      expect(CrashReportingService.dropAsDebugNoise(info, debug: true), isFalse);
    });

    test('opt-in sends debug errors', () {
      expect(
        CrashReportingService.dropAsDebugNoise(error,
            debug: true, sendDebugEvents: true),
        isFalse,
      );
    });
  });
}
