import '../../../caption_style/verb_caption_wording.dart';
import '../../../caption_style/verb_sub_options.dart';

/// Caption-domain grammar shared by the V2 controller and its tests.
///
/// Player/team formatting stays in the controller because it depends on the
/// active caption template. This helper owns verb agreement and the semantic
/// role an explicitly selected opponent has in the action.
class CaptionV2CaptionDomain {
  CaptionV2CaptionDomain._();

  static const runningVerbs = {'Steals', 'Slides', 'Runs', 'Rounds'};

  static String actionCore({
    required String verb,
    required String sport,
    required bool plural,
    required int rbi,
    String? base,
    String? singularPhrase,
    String? pluralPhrase,
    VerbSubOptions? subOptions,
  }) {
    final options =
        subOptions ?? VerbSubOptions.defaultsFor(verb, sport: sport);
    final hitNoun = _hitNoun(verb);
    final savedSingular = singularPhrase?.trim();
    final hasCustomHitWording = hitNoun != null &&
        savedSingular != null &&
        savedSingular.isNotEmpty &&
        savedSingular != VerbCaptionWording.defaultWording(verb);
    if (hasCustomHitWording && rbi == 0) {
      if (plural && pluralPhrase?.trim().isNotEmpty == true) {
        return pluralPhrase!.trim();
      }
      return savedSingular;
    }
    if (hitNoun != null) {
      final leadIn = plural ? 'hit a' : 'hits a';
      if (verb == 'Home Run' && rbi > 0) {
        return options.hitClauseWithHomeRun(
          leadIn: leadIn,
          hitNoun: hitNoun,
          count: rbi,
        );
      }
      if (rbi > 0 &&
          const {'Single', 'Double', 'Triple', 'Sacrifice Fly'}
              .contains(verb)) {
        return options.hitClauseWithRbi(
          leadIn: leadIn,
          hitNoun: hitNoun,
          count: rbi,
        );
      }
      if (verb == 'Grand Slam') {
        return options.hitClauseWithGrandSlam(
          leadIn: leadIn,
          hitNoun: 'home run',
        );
      }
      return '$leadIn $hitNoun';
    }

    if (VerbSubOptions.isBaseballSport(sport) && runningVerbs.contains(verb)) {
      return runningAction(verb: verb, plural: plural, base: base);
    }

    var singular = singularPhrase?.trim().isNotEmpty == true
        ? singularPhrase!.trim()
        : _v1DefaultWording(verb, sport);
    var pluralText = pluralPhrase?.trim() ?? '';
    if (!VerbSubOptions.isBaseballSport(sport)) {
      final baseballSingular = VerbCaptionWording.defaultWording(verb);
      if (singular == baseballSingular) {
        singular = VerbCaptionWording.defaultWording(verb, sport: sport);
      }
      final baseballPlural = VerbCaptionWording.defaultPluralWording(
        verb,
        baseballSingular,
      );
      if (pluralText == baseballPlural) pluralText = '';
    }
    if (plural && pluralText.isNotEmpty) {
      return pluralText;
    }
    if (plural &&
        const {
          'Mound Visit',
          'Drives',
          'Three-Pointer',
          'Kicks',
          'Battles',
          'Hit by Pitch',
          'Tags',
          'Contests',
        }.contains(verb)) {
      switch (verb) {
        case 'Hit by Pitch':
          return 'are hit by a pitch';
        case 'Tags':
          return 'tag';
        case 'Drives':
          return 'drive to the basket';
        case 'Three-Pointer':
          return 'make a three-pointer';
        case 'Battles':
          return sport.toLowerCase() == 'soccer'
              ? 'battle for the ball'
              : 'battle';
        default:
          return VerbCaptionWording.inferPluralFromSingular(singular);
      }
    }
    return plural
        ? VerbCaptionWording.defaultPluralWording(verb, singular, sport: sport)
        : singular;
  }

  /// Noun for a selected base key (`1B` / `2B` / `3B` / `Home`).
  static String? baseNoun(String? base, {required String verb}) {
    switch (base?.trim()) {
      case '1B':
        return 'first base';
      case '2B':
        return 'second base';
      case '3B':
        return 'third base';
      case 'Home':
        return (verb == 'Steals' || verb == 'Runs') ? 'home' : 'home plate';
      default:
        return null;
    }
  }

  static String runningAction({
    required String verb,
    required bool plural,
    String? base,
  }) {
    final noun = baseNoun(base, verb: verb);
    switch (verb) {
      case 'Steals':
        if (noun == 'home') {
          return plural ? 'steal home' : 'steals home';
        }
        return plural
            ? 'steal ${noun ?? 'a base'}'
            : 'steals ${noun ?? 'a base'}';
      case 'Slides':
        return plural
            ? 'slide into ${noun ?? 'a base'}'
            : 'slides into ${noun ?? 'a base'}';
      case 'Runs':
        if (noun == 'home') {
          return plural ? 'run home' : 'runs home';
        }
        return plural
            ? 'run to ${noun ?? 'a base'}'
            : 'runs to ${noun ?? 'a base'}';
      case 'Rounds':
        return plural
            ? 'round ${noun ?? 'a base'}'
            : 'rounds ${noun ?? 'a base'}';
      default:
        final singular = VerbCaptionWording.defaultWording(verb);
        return plural
            ? VerbCaptionWording.defaultPluralWording(verb, singular)
            : singular;
    }
  }

  /// Replaces a written "their team" with [teamTarget].
  ///
  /// Only used when a verb wants an opponent and treats that wording as a
  /// stand-in (for example "celebrate after their team"). Authored phrases
  /// that keep "their team" as English (Post Game Win/Loss) skip this.
  static String fillTheirTeam(String action, String teamTarget) {
    final target = teamTarget.trim();
    if (target.isEmpty || !action.toLowerCase().contains('their team')) {
      return action;
    }
    if (keepsAuthoredTheirTeam(action)) return action;
    return action.replaceAll(
      RegExp(r'\btheir team\b', caseSensitive: false),
      target,
    );
  }

  /// True when "their team" is real English about the subjects' club outcome
  /// (e.g. "leave the ice after their team won"), not an opposing-club blank.
  static bool keepsAuthoredTheirTeam(String action) {
    return RegExp(
      r'\btheir team\s+'
      r'(won|lost|defeated|beat|beaten|tied|ties|wins|loses)\b',
      caseSensitive: false,
    ).hasMatch(action);
  }

  /// True when the action already carries its own game timing / outcome clause,
  /// so Pre/Post should not append a second "before/after the game".
  static bool ownsGameTiming(String action) {
    final lower = action.toLowerCase();
    if (lower.contains('before the game') ||
        lower.contains('after the game') ||
        lower.contains('before playing') ||
        lower.contains('after playing')) {
      return true;
    }
    if (keepsAuthoredTheirTeam(action)) return true;
    return RegExp(
      r'\b(before|after)\s+their team\b',
      caseSensitive: false,
    ).hasMatch(action);
  }

  /// Pre + opposing team (no named opposing player) folds timing into this
  /// connector so captions do not stack a second "before the game".
  static const preGameOpponentJoiner = 'before playing against';

  /// Post + opposing team (no named opposing player) folds timing into this
  /// connector so captions do not stack a second "after the game".
  static const postGameOpponentJoiner = 'after playing against';

  /// When every entry in [captions] is the same non-empty string and there are
  /// at least two photos, that string is folder-wide template boilerplate
  /// (Photo Mechanic / Getty template stamped on every frame).
  static String? sharedFolderCaptionBoilerplate(Iterable<String> captions) {
    final list = [
      for (final c in captions) c.trim(),
    ];
    if (list.length < 2) return null;
    final first = list.first;
    if (first.isEmpty) return null;
    for (var i = 1; i < list.length; i++) {
      if (list[i] != first) return null;
    }
    return first;
  }

  /// Subjectless freeform caption: [timingPhrase] naming both clubs.
  ///
  /// Examples (visitor listed first):
  /// - Pre → `before the game between the Florida Panthers and the Toronto Maple Leafs`
  /// - P1 → `during the first period of the game between the Florida Panthers and the Toronto Maple Leafs`
  /// - Post → `after the game between the Florida Panthers and the Toronto Maple Leafs`
  ///
  /// When either club name is missing, returns [timingPhrase] alone.
  /// When [timingPhrase] is empty (Time of Game off), still names the matchup
  /// as `during the game between …`.
  static String betweenTeamsTimingClause({
    required String timingPhrase,
    required String awayTeam,
    required String homeTeam,
  }) {
    final away = awayTeam.trim();
    final home = homeTeam.trim();
    final timing = timingPhrase.trim();
    if (away.isEmpty || home.isEmpty) return timing;
    final between = 'between the $away and the $home';
    if (timing.isEmpty) return 'during the game $between';
    final lower = timing.toLowerCase();
    if (lower == 'before the game' || lower == 'after the game') {
      return '$timing $between';
    }
    return '$timing of the game $between';
  }

  /// Whether Pre should use [preGameOpponentJoiner] for a team-only matchup.
  ///
  /// When named opposing players are already in the caption, skip the against
  /// joiner — those names imply the matchup; timing is plain "before the game".
  static bool usePreGameOpponentJoiner({
    required bool preGame,
    required bool hasNamedOpposingPlayers,
  }) =>
      preGame && !hasNamedOpposingPlayers;

  /// Whether Post should use [postGameOpponentJoiner] for a team-only matchup.
  ///
  /// When named opposing players are already in the caption, skip the against
  /// joiner — those names imply the matchup; timing is plain "after the game".
  static bool usePostGameOpponentJoiner({
    required bool postGame,
    required bool hasNamedOpposingPlayers,
  }) =>
      postGame && !hasNamedOpposingPlayers;

  /// Joins an action to a selected opponent or the opposing team.
  ///
  /// V1 gives a few verbs a more precise participant role than "against".
  /// For the default case, [opponentJoiner] is used exactly (trimmed);
  /// empty means no joiner word. Defaults to `against`.
  ///
  /// When [preGame] / [postGame] is true and there are no named opposing
  /// players, the default path forces the matching timing joiner. Callers
  /// should skip this entirely when Pre/Post + named opposing players
  /// (both teams selected).
  static String withOpponent({
    required String verb,
    required String action,
    required String opponentTeam,
    String? opposingPlayers,
    bool omitAgainst = false,
    String opponentJoiner = 'against',
    bool preGame = false,
    bool postGame = false,
  }) {
    final named = opposingPlayers?.trim();
    final target = named != null && named.isNotEmpty
        ? named
        : 'the ${opponentTeam.trim()}';

    switch (verb) {
      case 'Hit by Pitch':
        return '$action by $target';
      case 'Tags':
        // Default wording is "tags a runner out". A named runner replaces
        // "a runner"; with only the club, name it after the phrase.
        final generic = RegExp(r'\s+a runner out$', caseSensitive: false);
        if (generic.hasMatch(action)) {
          return named != null && named.isNotEmpty
              ? '${action.replaceFirst(generic, '')} $named out'
              : '$action against $target';
        }
        return '$action $target out';
      case 'Steals the Ball':
        return '$action from $target';
      case 'Contests':
        return '$action by $target';
      default:
        final joiner = preGame
            ? preGameOpponentJoiner
            : postGame
                ? postGameOpponentJoiner
                : (opponentJoiner.trim().isEmpty && omitAgainst
                    ? ''
                    : opponentJoiner);
        return '$action${opponentConnector(opponentJoiner: joiner)} $target';
    }
  }

  /// Leading connector before the opponent target — strictly [opponentJoiner].
  /// Empty / whitespace-only → no connector word.
  static String opponentConnector({
    String opponentJoiner = 'against',
  }) {
    final joiner = opponentJoiner.trim();
    if (joiner.isEmpty) return '';
    return ' $joiner';
  }

  static String _v1DefaultWording(String verb, String sport) {
    switch (verb) {
      case 'Mound Visit':
        return 'participates in a mound visit';
      case 'Bunts':
        return 'bunts';
      case 'Tags':
        return 'tags';
      case 'Drives':
        return 'drives to the basket';
      case 'Goes to the Basket':
        return 'goes to the basket';
      case 'Three-Pointer':
        return 'makes a three-pointer';
      case 'Steals the Ball':
        return 'steals the ball';
      case 'Contests':
        return 'contests a shot';
      case 'Kicks':
        return 'kicks the ball';
      case 'Battles':
        return sport.toLowerCase() == 'soccer'
            ? 'battles for the ball'
            : 'battles';
      default:
        return VerbCaptionWording.defaultWording(verb, sport: sport);
    }
  }

  static String? _hitNoun(String verb) {
    switch (verb) {
      case 'Single':
        return 'single';
      case 'Double':
        return 'double';
      case 'Triple':
        return 'triple';
      case 'Home Run':
        return 'home run';
      case 'Sacrifice Fly':
        return 'sacrifice fly';
      case 'Grand Slam':
        return 'grand slam';
      default:
        return null;
    }
  }
}
