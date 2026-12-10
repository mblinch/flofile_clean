/// Two-letter badge for the signed-in account: from the display name when
/// there is one ("Mark B." → "MB"), otherwise from the email's first part.
/// One function so every avatar in the app agrees.
String accountInitials({
  String? displayName,
  String? email,
  String fallback = '?',
}) {
  final name = displayName?.trim() ?? '';
  if (name.isNotEmpty) {
    final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    final letters = parts.map((p) => p[0]).take(2).join();
    if (letters.isNotEmpty) return letters.toUpperCase();
  }
  final local = (email ?? '').split('@').first.trim();
  if (local.length >= 2) return local.substring(0, 2).toUpperCase();
  if (local.isNotEmpty) return local.toUpperCase();
  return fallback;
}
