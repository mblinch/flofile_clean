/// Built-in verb lists per sport (shared by caption UI and layout previews).
class SportVerbCategories {
  SportVerbCategories._();

  static const Map<String, List<String>> baseball = {
    'Offense': [
      'Single',
      'Double',
      'Triple',
      'Home Run',
      'Sacrifice Fly',
      'At Bat',
      'Swings',
      'Bunts',
      'Hit by Pitch',
    ],
    'Defense': [
      'Catches',
      'Throws',
      'Tags',
      'Groundball',
      'Fielding Position',
      'Double Play',
      'Triple Play',
      '',
      '',
    ],
    'Pitching': [
      'Pitches',
      'Pitching Change',
      'Mound Visit',
      '',
      '',
      '',
      '',
      '',
      '',
    ],
    'Running': ['Steals', 'Slides', 'Runs', 'Rounds', '', '', '', '', ''],
    'Reactions': [
      'Celebrates',
      'Dejection',
      'Post Game Win',
      'Post Game Loss',
      '',
      '',
      '',
      '',
      '',
    ],
    'Non Game-Action': [
      'Looks On',
      'Batting Practice',
      'Fielding Practice',
      'Takes the Field',
      'Comes Off the Field',
      'National Anthem',
      'Stretching',
      'Warm Ups',
      'Arrivals',
      'Player Introductions',
    ],
  };

  static const Map<String, List<String>> basketball = {
    'Offense': [
      'Drives',
      'Goes to the Basket',
      'Dribbles',
      'Shoots',
      'Scores',
      'Dunks',
      'Lays Up',
      'Three-Pointer',
      'Free Throw',
      'Passes',
    ],
    'Defense': [
      'Blocks',
      'Steals the Ball',
      'Defends',
      'Contests',
      'Rebounds',
      'Fouls',
      '',
      '',
      '',
    ],
    'Reactions': [
      'Celebrates',
      'Dejection',
      'Post Game Win',
      'Post Game Loss',
      '',
      '',
      '',
      '',
      '',
    ],
    'Non Game-Action': [
      'Looks On',
      'Warm Ups',
      'Takes the Court',
      'Comes Off the Court',
      'National Anthem',
      'Stretching',
      'Bench',
      'Arrivals',
      'Player Introductions',
    ],
  };

  static const Map<String, List<String>> soccer = {
    'Offense': [
      'Dribbles',
      'Shoots',
      'Kicks',
      'Controls',
      'Battles',
      'Scores a Goal',
      'Celebrates a Goal',
    ],
    'Defense': [
      'Tackles',
      'Blocks Shot',
      'Clears',
      'Intercepts',
      'Marks',
      'Headers Away',
      '',
      '',
    ],
    'Goalkeeper': [
      'Saves',
      'Punches',
      'Catches Cross',
      'Distribution',
      'Comes Off Line',
      'Smothers',
      '',
      '',
    ],
    'Set Pieces': [
      'Corner Kick',
      'Free Kick',
      'Penalty Kick',
      'Throw-In',
      'Wall Defense',
      '',
      '',
      '',
    ],
    'Non Game-Action': [
      'Looks On',
      'Warm Ups',
      'Walkout',
      'Arrivals',
      'Player Introductions',
      'National Anthem',
      'Stretching',
      'Bench',
      'Post Game Win',
      'Post Game Loss',
      'Dejection',
    ],
    'Reactions': [
      'Celebrates',
      'Celebrates a Goal',
      'Dejection',
      'Frustration',
      'Post Game Win',
      'Post Game Loss',
      '',
      '',
    ],
  };

  /// Hockey factory defaults.
  ///
  /// Each verb lives in exactly one category. Display order within a category
  /// is alphabetical unless the user chooses Custom arrange / Most used.
  static const Map<String, List<String>> hockey = {
    'Offense': [
      'Battles',
      'Faceoff',
      'Goes to the Net',
      'Hops the Boards',
      'Scores',
      'Shoots',
      'Skates',
    ],
    'Defense': [
      'Blocks',
      'Checks',
      'Clears',
      'Defends',
      'Fights',
    ],
    'Goalie': [
      'Guards the Net',
      'Handles the Puck',
      'Saves',
      'Stands in Net',
    ],
    'Non Game-Action': [
      'Arrivals',
      'Bench',
      'Celebrates a Goal',
      'Comes Off the Ice',
      'Dejection',
      'Looks On',
      'National Anthem',
      'Player Introductions',
      'Post Game Loss',
      'Post Game Win',
      'Stretching',
      'Takes the Ice',
      'Walks to the Ice',
      'Warm Ups',
    ],
  };

  /// Default preview verb per sport (stable sample captions).
  static const Map<String, String> defaultPreviewVerb = {
    'baseball': 'Single',
    'hockey': 'Skates',
    'basketball': 'Shoots',
    'wnba': 'Shoots',
    'soccer': 'Dribbles',
  };

  /// Basketball and WNBA share quarter-based timing and the same verb lists.
  static bool usesBasketballRules(String sport) {
    final s = sport.toLowerCase().trim();
    return s == 'basketball' || s == 'wnba';
  }

  static String displayLabel(String sport) {
    switch (sport.toLowerCase().trim()) {
      case 'wnba':
        return 'WNBA';
      default:
        final s = sport.trim();
        if (s.isEmpty) return s;
        return s[0].toUpperCase() + s.substring(1);
    }
  }

  static Map<String, List<String>> forSport(String sport) {
    switch (sport.toLowerCase().trim()) {
      case 'hockey':
        return hockey;
      case 'basketball':
      case 'wnba':
        return basketball;
      case 'soccer':
        return soccer;
      case 'baseball':
      default:
        return baseball;
    }
  }

  static Map<String, List<String>> copyForSport(String sport) {
    return forSport(sport).map((k, v) => MapEntry(k, List<String>.from(v)));
  }

  /// Factory category for [verbKey], or null if it is not a built-in verb.
  static String? categoryForVerb(String verbKey, {required String sport}) {
    final needle = verbKey.trim().toLowerCase();
    if (needle.isEmpty) return null;
    for (final entry in forSport(sport).entries) {
      for (final label in entry.value) {
        if (label.trim().toLowerCase() == needle) return entry.key;
      }
    }
    return null;
  }
}
