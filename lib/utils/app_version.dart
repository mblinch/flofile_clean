import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The running app's version, as shown in Preferences → About.
class AppVersion {
  const AppVersion({required this.version, required this.build});

  final String version;
  final String build;

  /// e.g. "3.1.8 (290)".
  String get label => build.isEmpty ? version : '$version ($build)';

  static Future<AppVersion>? _cached;

  static Future<AppVersion> load() => _cached ??= () async {
        try {
          final info = await PackageInfo.fromPlatform();
          return AppVersion(
            version: info.version.trim(),
            build: info.buildNumber.trim(),
          );
        } catch (_) {
          return const AppVersion(version: 'Unknown', build: '');
        }
      }();

  /// Human name of the platform this build runs on.
  static String get platformLabel {
    if (kIsWeb) return 'Web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.windows:
        return 'Windows';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.linux:
        return 'Linux';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
    }
  }
}
