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
  });

  final int buildNumber;
  final String shortVersion;
  final String downloadUrl;
  final String? title;
  final int? lengthBytes;

  String get label =>
      shortVersion.isEmpty ? 'build $buildNumber' : '$shortVersion ($buildNumber)';
}

/// Fetches / parses Sparkle RSS appcasts (Windows uses this; macOS uses native Sparkle).
class AppcastUpdateService {
  AppcastUpdateService._();
  static final AppcastUpdateService instance = AppcastUpdateService._();

  /// Prefer Dart checker on Windows. macOS already has Sparkle in AppDelegate.
  static bool get shouldUseDartChecker =>
      !kIsWeb && Platform.isWindows;

  Future<AppcastRelease?> fetchLatest({String? feedUrl}) async {
    final url = feedUrl ??
        appcastUrlForPlatform(isWindows: Platform.isWindows);
    try {
      final response = await http
          .get(Uri.parse(url))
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

    return AppcastRelease(
      buildNumber: build,
      shortVersion: (shortEl?.innerText ?? '').trim(),
      downloadUrl: url,
      title: title,
      lengthBytes: length,
    );
  }

  static XmlElement? _sparkleChild(XmlElement parent, String localName) {
    for (final child in parent.childElements) {
      if (child.name.local == localName) return child;
    }
    return null;
  }
}
