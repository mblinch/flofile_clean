/// When in a game a verb can be used: before it, during play, or after it.
///
/// Stored on a verb record as `gameTiming: ['pre', 'live', 'post']`. A verb
/// whose timing doesn't include the current game timing is shown dimmed and
/// can't be picked until the timing changes.
enum GamePhase { pre, live, post }

extension GamePhaseLabel on GamePhase {
  String get id => switch (this) {
        GamePhase.pre => 'pre',
        GamePhase.live => 'live',
        GamePhase.post => 'post',
      };

  /// Short label for chips and the verb editor.
  String get label => switch (this) {
        GamePhase.pre => 'Pre',
        GamePhase.live => 'During',
        GamePhase.post => 'Post',
      };
}

abstract final class VerbGameTiming {
  static const Set<GamePhase> all = {
    GamePhase.pre,
    GamePhase.live,
    GamePhase.post,
  };

  static const String recordKey = 'gameTiming';

  /// Shipped verbs that aren't game action, by name (all sports).
  static const Map<String, Set<GamePhase>> _byVerb = {
    // Before the game.
    'Arrivals': {GamePhase.pre},
    'Warm Ups': {GamePhase.pre},
    'Batting Practice': {GamePhase.pre},
    'Fielding Practice': {GamePhase.pre},
    'National Anthem': {GamePhase.pre},
    'Player Introductions': {GamePhase.pre},
    'Player Intros': {GamePhase.pre},
    'Walkout': {GamePhase.pre},
    'Stretching': {GamePhase.pre},
    // Before the game and between periods / innings.
    'Takes the Ice': {GamePhase.pre, GamePhase.live},
    'Takes the Field': {GamePhase.pre, GamePhase.live},
    'Takes the Court': {GamePhase.pre, GamePhase.live},
    'Walks to the Ice': {GamePhase.pre, GamePhase.live},
    // During play and at the end of it.
    'Comes Off the Ice': {GamePhase.live, GamePhase.post},
    'Comes Off the Field': {GamePhase.live, GamePhase.post},
    'Comes Off the Court': {GamePhase.live, GamePhase.post},
    'Celebrates': {GamePhase.live, GamePhase.post},
    'Dejection': {GamePhase.live, GamePhase.post},
    'Frustration': {GamePhase.live, GamePhase.post},
    // After the game.
    'Post Game Win': {GamePhase.post},
    'Post Game Loss': {GamePhase.post},
    'Three Stars': {GamePhase.post},
    'Walks Off Field': {GamePhase.post},
    'Runs Off Field': {GamePhase.post},
    // Any time.
    'Looks On': all,
    'Bench': {GamePhase.live},
    'Hallway': all,
    'Locker Room': {GamePhase.pre, GamePhase.post},
    'Speaks': all,
  };

  /// Categories that hold game action (play only).
  static bool _isGameActionCategory(String category) {
    final c = category.trim().toLowerCase();
    if (c.isEmpty) return false;
    return c != 'non game-action' &&
        c != 'reactions' &&
        c != 'favorites' &&
        c != 'all' &&
        c != 'other';
  }

  /// Default timing for a verb with no stored [recordKey]. Custom verbs can
  /// be used any time until their creator narrows them.
  static Set<GamePhase> defaults(
    String key, {
    String category = '',
    bool isCustom = false,
  }) {
    if (isCustom) return all;
    final known = _byVerb[key.trim()];
    if (known != null) return known;
    return _isGameActionCategory(category) ? const {GamePhase.live} : all;
  }

  /// Stored timing, else [defaults]. An empty or unreadable list means all.
  static Set<GamePhase> fromRecord(
    Map raw, {
    required String key,
    String category = '',
    bool isCustom = false,
  }) {
    final stored = raw[recordKey];
    if (stored is List) {
      final out = <GamePhase>{
        for (final v in stored)
          for (final p in GamePhase.values)
            if (p.id == v.toString().trim().toLowerCase()) p,
      };
      return out.isEmpty ? all : out;
    }
    return defaults(key, category: category, isCustom: isCustom);
  }

  static List<String> toJson(Set<GamePhase> timing) => [
        for (final p in GamePhase.values)
          if (timing.contains(p)) p.id,
      ];

  /// "Pre only", "During and Post", … for hints.
  static String describe(Set<GamePhase> timing) {
    if (timing.length == GamePhase.values.length) return 'Any time';
    final names = [
      for (final p in GamePhase.values)
        if (timing.contains(p)) p.label,
    ];
    if (names.length == 1) return '${names.first} only';
    return names.join(' and ');
  }
}
