/// Update feed URLs (Sparkle on macOS; Dart appcast checker on Windows).
library;

/// macOS Sparkle feed (also used as fallback metadata).
const String kMacAppcastUrl = String.fromEnvironment(
  'MAC_APPCAST_URL',
  defaultValue: 'https://mblinch.github.io/flofile_clean/appcast.xml',
);

/// Windows feed — separate so Sparkle never tries to install a Win zip.
/// Until a Windows release exists, the feed may be empty / 404; the checker
/// treats that as “no update”.
const String kWindowsAppcastUrl = String.fromEnvironment(
  'WINDOWS_APPCAST_URL',
  defaultValue: 'https://mblinch.github.io/flofile_clean/windows_appcast.xml',
);

String appcastUrlForPlatform({required bool isWindows}) =>
    isWindows ? kWindowsAppcastUrl : kMacAppcastUrl;
