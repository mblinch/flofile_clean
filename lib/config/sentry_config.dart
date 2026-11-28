/// Sentry DSN for FloFile beta crash / bug reporting.
///
/// Built into the app so beta users can send reports without a custom launch
/// flag. Override at build/run time if needed:
/// `--dart-define=SENTRY_DSN=https://…` or `--dart-define=SENTRY_DSN=` to disable.
///
/// Users can still opt out in Settings → Application → Send crash reports.
const String kSentryDsn = String.fromEnvironment(
  'SENTRY_DSN',
  defaultValue:
      'https://d713218aa4756f439d7e0566ac69eeb4@o4512511142264832.ingest.us.sentry.io/4512511151964160',
);

String? get sentryDsn {
  final trimmed = kSentryDsn.trim();
  return trimmed.isEmpty ? null : trimmed;
}
