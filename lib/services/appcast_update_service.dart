import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:xml/xml.dart';

import '../config/update_feed_config.dart';

/// One channel item from a Sparkle-style appcast.
class AppcastRelease {
  const AppcastRelease({
    required this.buildNumber,
    required this.shortVersion,
    required this.downloadUrl,
    this.title,
    this.lengthBytes,
    this.notes,
    this.publishedAt,
  });

  final int buildNumber;
  final String shortVersion;
  final String downloadUrl;
  final String? title;
  final int? lengthBytes;

  /// Plain-text release notes from the item's `<description>`, if any.
  final String? notes;

  /// From `<pubDate>`, if it parses.
  final DateTime? publishedAt;

  String get label => shortVersion.isEmpty
      ? 'build $buildNumber'
      : '$shortVersion ($buildNumber)';
}

/// Fetches / parses Sparkle RSS appcasts (Windows uses this; macOS uses native Sparkle).
class AppcastUpdateService {
  AppcastUpdateService._();
  static final AppcastUpdateService instance = AppcastUpdateService._();

  /// Dart checker drives the in-app nag on desktop. On macOS, Sparkle still
  /// does the download + install when the user hits "Update now".
  static bool get shouldUseDartChecker =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS);

  /// [bypassCache] adds a throwaway query param + no-cache headers. Local /
  /// proxy caches honour this; the GitHub Pages CDN itself may still serve a
  /// copy up to 10 min old (max-age=600) right after a publish.
  Future<AppcastRelease?> fetchLatest({
    String? feedUrl,
    bool bypassCache = false,
  }) async {
    final url = feedUrl ?? appcastUrlForPlatform(isWindows: Platform.isWindows);
    try {
      var uri = Uri.parse(url);
      if (bypassCache) {
        uri = uri.replace(queryParameters: {
          ...uri.queryParameters,
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        });
      }
      final response = await http
          .get(
            uri,
            headers: bypassCache
                ? const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'}
                : null,
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        debugPrint(
          '[Appcast] feed HTTP ${response.statusCode} for $url',
        );
        return null;
      }
      return newestFromAppcastXml(response.body);
    } catch (e) {
      debugPrint('[Appcast] fetch failed: $e');
      return null;
    }
  }

  /// Returns a newer release than the running build, or null.
  Future<AppcastRelease?> checkForUpdate({String? feedUrl}) async {
    final latest = await fetchLatest(feedUrl: feedUrl);
    if (latest == null) return null;
    final info = await PackageInfo.fromPlatform();
    final current = int.tryParse(info.buildNumber.trim()) ?? 0;
    if (latest.buildNumber <= current) return null;
    return latest;
  }

  /// Pure parser — used by tests.
  static AppcastRelease? newestFromAppcastXml(String xmlText) {
    if (xmlText.trim().isEmpty) return null;
    final doc = XmlDocument.parse(xmlText);
    AppcastRelease? best;
    for (final item in doc.findAllElements('item')) {
      final release = _parseItem(item);
      if (release == null) continue;
      if (best == null || release.buildNumber > best.buildNumber) {
        best = release;
      }
    }
    return best;
  }

  static AppcastRelease? _parseItem(XmlElement item) {
    final versionEl = _sparkleChild(item, 'version');
    final shortEl = _sparkleChild(item, 'shortVersionString');
    final title = item.getElement('title')?.innerText.trim();
    final build = int.tryParse((versionEl?.innerText ?? '').trim()) ?? 0;
    if (build <= 0) return null;

    final enclosure = item.getElement('enclosure');
    final url = enclosure?.getAttribute('url')?.trim() ?? '';
    if (url.isEmpty) return null;

    final lengthRaw = enclosure?.getAttribute('length');
    final length = int.tryParse(lengthRaw ?? '');

    final rawNotes = item.getElement('description')?.innerText ?? '';
    final notes = _plainText(rawNotes);

    return AppcastRelease(
      buildNumber: build,
      shortVersion: (shortEl?.innerText ?? '').trim(),
      downloadUrl: url,
      title: title,
      lengthBytes: length,
      notes: notes.isEmpty ? null : notes,
      publishedAt: _parseRfc822(item.getElement('pubDate')?.innerText),
    );
  }

  static XmlElement? _sparkleChild(XmlElement parent, String localName) {
    for (final child in parent.childElements) {
      if (child.name.local == localName) return child;
    }
    return null;
  }

  /// Strips simple HTML from Sparkle release notes.
  static String _plainText(String html) {
    var t = html
        .replaceAll(RegExp(r'<\s*br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</\s*(p|li|h\d)\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<\s*li[^>]*>', caseSensitive: false), '• ')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ');
    t = t
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join('\n');
    return t.trim();
  }

  static const _months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  /// "Mon, 07 Dec 2026 05:07:54 +0000" → UTC DateTime.
  static DateTime? _parseRfc822(String? raw) {
    if (raw == null) return null;
    final m = RegExp(
      r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s*([+-]\d{4})?',
    ).firstMatch(raw);
    if (m == null) return null;
    final month = _months[m.group(2)!.toLowerCase()];
    if (month == null) return null;
    var dt = DateTime.utc(
      int.parse(m.group(3)!),
      month,
      int.parse(m.group(1)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
    final tz = m.group(7);
    if (tz != null) {
      final sign = tz.startsWith('-') ? -1 : 1;
      final mins =
          int.parse(tz.substring(1, 3)) * 60 + int.parse(tz.substring(3, 5));
      dt = dt.subtract(Duration(minutes: sign * mins));
    }
    return dt;
  }
}
