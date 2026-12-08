import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/appcast_update_service.dart';

void main() {
  test('newestFromAppcastXml picks highest sparkle:version', () {
    const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <language>en</language>
    <item>
      <title>Version 2.0.65</title>
      <sparkle:version>265</sparkle:version>
      <sparkle:shortVersionString>2.0.65</sparkle:shortVersionString>
      <enclosure url="https://example.com/old.zip" length="10" />
    </item>
    <item>
      <title>Version 2.0.66</title>
      <sparkle:version>266</sparkle:version>
      <sparkle:shortVersionString>2.0.66</sparkle:shortVersionString>
      <enclosure url="https://example.com/new.zip" length="20" />
    </item>
  </channel>
</rss>
''';
    final latest = AppcastUpdateService.newestFromAppcastXml(xml);
    expect(latest, isNotNull);
    expect(latest!.buildNumber, 266);
    expect(latest.shortVersion, '2.0.66');
    expect(latest.downloadUrl, 'https://example.com/new.zip');
    expect(latest.lengthBytes, 20);
  });

  test('newestFromAppcastXml returns null for empty channel', () {
    const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <language>en</language>
  </channel>
</rss>
''';
    expect(AppcastUpdateService.newestFromAppcastXml(xml), isNull);
  });

  test('parses release notes and pubDate', () {
    const xml = '''
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <item>
      <title>Version 3.0.1</title>
      <pubDate>Mon, 07 Dec 2026 05:07:54 +0000</pubDate>
      <description><![CDATA[<ul><li>Faster FTP</li><li>Roster &amp; search fixes</li></ul>]]></description>
      <sparkle:version>280</sparkle:version>
      <sparkle:shortVersionString>3.0.1</sparkle:shortVersionString>
      <enclosure url="https://example.com/new.zip" length="10" />
    </item>
  </channel>
</rss>''';
    final r = AppcastUpdateService.newestFromAppcastXml(xml)!;
    expect(r.notes, '• Faster FTP\n• Roster & search fixes');
    expect(r.publishedAt, DateTime.utc(2026, 12, 7, 5, 7, 54));
  });
}
