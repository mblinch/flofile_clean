/// Reads the matchup out of a photo headline such as
/// "Florida Panthers v Toronto Maple Leafs" (Getty, away v home) or
/// "Panthers at Maple Leafs" (AP). Returns (away, home) as names from
/// [teams], or null when either side doesn't name exactly one team.
(String, String)? teamsFromHeadline(String headline, List<String> teams) {
  final match = RegExp(
    r'^\s*(.+?)\s+(?:v|vs\.?|at|@)\s+(.+?)\s*$',
    caseSensitive: false,
  ).firstMatch(headline);
  if (match == null) return null;
  final away = _matchTeam(match.group(1)!, teams);
  final home = _matchTeam(match.group(2)!, teams);
  if (away == null || home == null || away == home) return null;
  return (away, home);
}

/// Full name first ("Toronto Maple Leafs"), then a unique nickname
/// ("Maple Leafs" → the one team whose name ends with it).
String? _matchTeam(String raw, List<String> teams) {
  final want = raw.trim().toLowerCase();
  if (want.isEmpty) return null;
  for (final t in teams) {
    if (t.toLowerCase() == want) return t;
  }
  final endings =
      teams.where((t) => t.toLowerCase().endsWith(' $want')).toList();
  return endings.length == 1 ? endings.single : null;
}
