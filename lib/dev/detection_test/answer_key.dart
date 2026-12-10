// Developer-only: jersey detection test harness. Debug builds only.
//
// The answer key for a test frame is its IPTC Personality field (Getty: one
// semicolon-joined entry), matched to the game's roster.json.

import 'dart:convert';

import '../../caption_style/caption_text_normalize.dart';
import '../../services/mlb_api_service.dart' show Player;

/// One roster player with the short code used in reports (`h34`, `v12`).
class TestRosterEntry {
  TestRosterEntry({
    required this.player,
    required this.isHome,
    required this.code,
  });

  final Player player;
  final bool isHome;

  /// `h` / `v` + jersey number. Unique within a game.
  final String code;

  String get number => (player.jerseyNumber ?? '').trim();
}

/// Home + visitor rosters for one test game, as read from `roster.json`.
class TestGameRoster {
  TestGameRoster({
    required List<Player> home,
    required List<Player> visitor,
    this.homeTeam = '',
    this.visitorTeam = '',
    this.homeAbbr = '',
    this.visitorAbbr = '',
    this.sport = '',
    this.league = '',
  })  : home = List.unmodifiable(home),
        visitor = List.unmodifiable(visitor) {
    final seen = <String, int>{};
    String base(Player p, bool isHome) {
      final n = normalizeJerseyNumber(p.jerseyNumber);
      return '${isHome ? 'h' : 'v'}${n ?? '?'}';
    }

    for (final p in home) {
      seen.update(base(p, true), (v) => v + 1, ifAbsent: () => 1);
    }
    for (final p in visitor) {
      seen.update(base(p, false), (v) => v + 1, ifAbsent: () => 1);
    }
    void add(Player p, bool isHome) {
      var code = base(p, isHome);
      // Two players sharing a number (or with none) stay tellable apart.
      if ((seen[code] ?? 0) > 1) {
        code = '$code:${normalizePersonName(p.fullName).replaceAll(' ', '-')}';
      }
      final entry = TestRosterEntry(player: p, isHome: isHome, code: code);
      entries.add(entry);
      _byPlayer[p] = entry;
      (_byName[normalizePersonName(p.fullName)] ??= []).add(entry);
    }

    for (final p in home) {
      add(p, true);
    }
    for (final p in visitor) {
      add(p, false);
    }
  }

  static const String formatId = 'flofile-test-roster/1';

  final List<Player> home;
  final List<Player> visitor;
  final String homeTeam;
  final String visitorTeam;
  final String homeAbbr;
  final String visitorAbbr;

  /// App sport key (`hockey`, `baseball`, `basketball`, …). May be empty.
  final String sport;
  final String league;

  final List<TestRosterEntry> entries = [];
  final Map<Player, TestRosterEntry> _byPlayer = Map.identity();
  final Map<String, List<TestRosterEntry>> _byName = {};

  /// Entry for a [Player] object taken from [home] / [visitor].
  TestRosterEntry? entryFor(Player player) => _byPlayer[player];

  List<TestRosterEntry> entriesNamed(String name) =>
      _byName[normalizePersonName(name)] ?? const [];

  /// Every jersey number on either roster, normalized (`"07"` → `"7"`).
  Set<String> get allNumbers => {
        for (final e in entries)
          if (normalizeJerseyNumber(e.player.jerseyNumber) != null)
            normalizeJerseyNumber(e.player.jerseyNumber)!,
      };

  Map<String, dynamic> toJson() {
    Map<String, dynamic> side(String team, String abbr, List<Player> players) =>
        {
          'team': team,
          'abbr': abbr,
          'players': [
            for (final p in players)
              {
                'name': p.fullName,
                'number': (p.jerseyNumber ?? '').trim(),
                if ((p.playerId ?? '').trim().isNotEmpty) 'id': p.playerId,
                if ((p.position ?? '').trim().isNotEmpty)
                  'position': p.position,
              },
          ],
        };
    return {
      'format': formatId,
      'sport': sport,
      'league': league,
      'home': side(homeTeam, homeAbbr, home),
      'visitor': side(visitorTeam, visitorAbbr, visitor),
    };
  }

  String toPrettyJson() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';

  /// Parses `roster.json`. Throws [FormatException] when it is not usable.
  factory TestGameRoster.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('roster.json must be a JSON object');
    }
    final map = decoded.cast<String, dynamic>();
    Map<String, dynamic> sideMap(List<String> keys) {
      for (final key in keys) {
        final value = map[key];
        if (value is Map) return value.cast<String, dynamic>();
        if (value is List) return {'players': value};
      }
      return const {};
    }

    List<Player> players(Map<String, dynamic> side) {
      final raw = side['players'];
      if (raw is! List) return const [];
      final out = <Player>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] ?? item['fullName'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final number =
            (item['number'] ?? item['jersey'] ?? item['jerseyNumber'] ?? '')
                .toString()
                .trim();
        final id = (item['id'] ?? item['playerId'])?.toString().trim();
        final position = item['position']?.toString().trim();
        out.add(Player(
          fullName: name,
          firstName: name.split(RegExp(r'\s+')).first,
          jerseyNumber: number.isEmpty ? null : number,
          displayName: number.isEmpty ? name : '$name #$number',
          playerId: (id == null || id.isEmpty) ? null : id,
          position: (position == null || position.isEmpty) ? null : position,
        ));
      }
      return out;
    }

    final home = sideMap(const ['home']);
    final visitor = sideMap(const ['visitor', 'away']);
    final roster = TestGameRoster(
      home: players(home),
      visitor: players(visitor),
      homeTeam: (home['team'] ?? '').toString(),
      visitorTeam: (visitor['team'] ?? '').toString(),
      homeAbbr: (home['abbr'] ?? '').toString(),
      visitorAbbr: (visitor['abbr'] ?? '').toString(),
      sport: (map['sport'] ?? '').toString().trim().toLowerCase(),
      league: (map['league'] ?? '').toString().trim(),
    );
    if (roster.entries.isEmpty) {
      throw const FormatException('roster.json has no players');
    }
    return roster;
  }
}

/// `"#07"` → `"7"`. Null when there is no 0–99 number.
String? normalizeJerseyNumber(String? raw) {
  final text = (raw ?? '').replaceAll('#', '').trim();
  if (!RegExp(r'^\d{1,2}$').hasMatch(text)) return null;
  return int.parse(text).toString();
}

const Set<String> _nameSuffixes = {'jr', 'sr', 'ii', 'iii', 'iv', 'v'};

/// Folds case, accents, punctuation, extra spaces and Jr./Sr./II suffixes.
String normalizePersonName(String raw) {
  var text = CaptionTextNormalize.stripDiacritics(raw).toLowerCase();
  // "O'Neill" and "O’Neill" are one name; "Smith-Pelly" keeps its two parts.
  text = text.replaceAll(RegExp("['’`.]"), '');
  text = text.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  final parts = text.split(' ').where((p) => p.isNotEmpty).toList();
  while (parts.length > 1 && _nameSuffixes.contains(parts.last)) {
    parts.removeLast();
  }
  return parts.join(' ');
}

/// Names in a Personality value, in order, without blanks or repeats.
List<String> parsePersonality(String? raw) {
  final out = <String>[];
  final seen = <String>{};
  for (final part in (raw ?? '').split(';')) {
    final name = part.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty) continue;
    final key = normalizePersonName(name);
    if (key.isEmpty || !seen.add(key)) continue;
    out.add(name);
  }
  return out;
}

/// The expected players for one frame.
class AnswerKey {
  const AnswerKey({
    required this.names,
    required this.expected,
    required this.unmatchedNames,
  });

  /// Names as written in the Personality field.
  final List<String> names;

  /// Roster players named in the field.
  final List<TestRosterEntry> expected;

  /// Names not on either roster (coaches, fans, staff, typos).
  final List<String> unmatchedNames;

  bool get isEmpty => names.isEmpty;
  Set<String> get expectedCodes => {for (final e in expected) e.code};
}

AnswerKey buildAnswerKey(String? personality, TestGameRoster roster) {
  final names = parsePersonality(personality);
  final expected = <TestRosterEntry>[];
  final unmatched = <String>[];
  for (final name in names) {
    final hits = roster.entriesNamed(name);
    if (hits.isEmpty) {
      unmatched.add(name);
    } else {
      // The same name on both benches: either one is a correct answer.
      for (final e in hits) {
        if (!expected.contains(e)) expected.add(e);
      }
    }
  }
  return AnswerKey(names: names, expected: expected, unmatchedNames: unmatched);
}
