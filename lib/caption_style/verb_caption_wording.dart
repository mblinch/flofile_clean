import 'verb_sub_options.dart';

/// Default action phrase for a verb label (no "against the team" suffix).
class VerbCaptionWording {
  VerbCaptionWording._();

  /// Baseball factory verbs that talk about bases. The same labels on other
  /// sports (a custom "Runs") stay plain verbs.
  static bool _plainRunningVerb(String verb, String? sport) {
    if (sport == null || sport.trim().isEmpty) return false;
    if (VerbSubOptions.isBaseballSport(sport)) return false;
    return const {'Steals', 'Slides', 'Runs', 'Rounds'}.contains(verb);
  }

  static String defaultWording(String verb, {String? sport}) {
    if (_plainRunningVerb(verb, sport)) return verb.toLowerCase();
    switch (verb) {
      case 'Home Run':
        return 'home run';
      case 'Single':
        return 'single';
      case 'Double':
        return 'double';
      case 'Triple':
        return 'triple';
      case 'Sacrifice Fly':
        return 'sacrifice fly';
      case 'Grand Slam':
        return 'grand slam';
      case 'At Bat':
        return 'takes an at bat in his batting stance';
      case 'Pitches':
      case 'Pitching':
        return 'delivers a pitch';
      case 'Mound Visit':
        return 'mound visit';
      case 'Swings':
        return 'swings';
      case 'Bunts':
        return 'bunts';
      case 'Hit by Pitch':
        return 'is hit by a pitch';
      case 'Walks':
        return 'takes a walk';
      case 'Fielding Position':
        return 'takes fielding position';
      case 'Looks On':
        return 'looks on';
      case 'Walks Off Field':
        return 'walks off the field';
      case 'Runs Off Field':
        return 'runs off the field';
      case 'Takes the Field':
        return 'takes the field';
      case 'Comes Off the Field':
        return 'comes off the field';
      case 'National Anthem':
        return 'looks on during the national anthem prior to play';
      case 'Stretching':
        return 'stretches prior to play';
      case 'Warm Ups':
        return 'takes part in warm ups prior to play';
      case 'Pitching Change':
        return 'pitcher taken out of the game';
      case 'Catches':
        return 'catches a ball';
      case 'Throws':
        return 'throws a ball';
      case 'Tags':
        return 'tags a runner out';
      case 'Groundball':
        return 'fields a groundball';
      case 'Double Play':
        return 'turns a double play';
      case 'Triple Play':
        return 'turns a triple play';
      case 'Steals':
        return 'steals a base';
      case 'Slides':
        return 'slides into a base';
      case 'Runs':
        return 'runs to a base';
      case 'Rounds':
        return 'rounds a base';
      case 'Celebrates':
      case 'Celebration':
        return 'celebrates';
      case 'Celebrates a Goal':
        return 'celebrates a goal';
      case 'Goes to the Net':
        return 'goes to the net';
      case 'Hops the Boards':
        return 'hops the boards';
      case 'Goes to the Basket':
        return 'goes to the basket';
      case 'Guards the Net':
        return 'guards the net';
      case 'Walks to the Ice':
        return 'walks to the ice';
      case 'Skates':
        return 'skates';
      case 'Shoots':
        return 'shoots';
      case 'Battles':
        return 'battles';
      case 'Scores':
        return 'scores';
      case 'Faceoff':
        return 'takes a faceoff';
      case 'Blocks':
        return 'blocks';
      case 'Clears':
        return 'clears the puck';
      case 'Checks':
        return 'checks';
      case 'Fights':
        return 'fights';
      case 'Defends':
        return 'defends';
      case 'Saves':
        return 'makes a save';
      case 'Handles the Puck':
        return 'handles the puck';
      case 'Stands in Net':
        return 'stands in net';
      case 'Takes the Ice':
        return 'takes the ice';
      case 'Comes Off the Ice':
        return 'comes off the ice';
      case 'Drives':
        return 'drives';
      case 'Dribbles':
        return 'dribbles';
      case 'Dunks':
        return 'dunks';
      case 'Lays Up':
        return 'lays up';
      case 'Three-Pointer':
        return 'shoots a three-pointer';
      case 'Free Throw':
        return 'shoots a free throw';
      case 'Steals the Ball':
        return 'steals the ball';
      case 'Contests':
        return 'contests a shot';
      case 'Rebounds':
        return 'rebounds';
      case 'Takes the Court':
        return 'takes the court';
      case 'Comes Off the Court':
        return 'comes off the court';
      case 'Kicks':
        return 'kicks';
      case 'Controls':
        return 'controls the ball';
      case 'Scores a Goal':
        return 'scores a goal';
      case 'Tackles':
        return 'tackles';
      case 'Blocks Shot':
        return 'blocks a shot';
      case 'Intercepts':
        return 'intercepts';
      case 'Marks':
        return 'marks an opponent';
      case 'Headers Away':
        return 'heads the ball away';
      case 'Punches':
        return 'punches the ball';
      case 'Catches Cross':
        return 'catches a cross';
      case 'Distribution':
        return 'distributes the ball';
      case 'Comes Off Line':
        return 'comes off his line';
      case 'Smothers':
        return 'smothers the ball';
      case 'Corner Kick':
        return 'takes a corner kick';
      case 'Free Kick':
        return 'takes a free kick';
      case 'Penalty Kick':
        return 'takes a penalty kick';
      case 'Throw-In':
        return 'takes a throw-in';
      case 'Wall Defense':
        return 'defends on a wall';
      case 'Walkout':
        return 'walks out';
      case 'Arrivals':
        return 'arrives';
      case 'Player Introductions':
        return 'takes part in player introductions';
      case 'Dejection':
        return 'reacts with dejection';
      case 'Post Game Win':
        return 'celebrates';
      case 'Post Game Loss':
        return 'reacts';
      default:
        return verb.toLowerCase();
    }
  }

  /// Default plural caption phrase for [verb] when none is saved.
  /// Uses [singularPhrase] for heuristics when there is no explicit map entry.
  static String defaultPluralWording(
    String verb,
    String singularPhrase, {
    String? sport,
  }) {
    if (_plainRunningVerb(verb, sport)) {
      switch (verb) {
        case 'Runs':
          return 'run';
        case 'Steals':
          return 'steal';
        case 'Slides':
          return 'slide';
        case 'Rounds':
          return 'round';
      }
    }
    const byVerb = <String, String>{
      'Single': 'hit a single',
      'Double': 'hit a double',
      'Triple': 'hit a triple',
      'Home Run': 'hit a home run',
      'Grand Slam': 'hit a grand slam',
      'Sacrifice Fly': 'hits a sacrifice fly',
      'At Bat': 'take an at bat in their batting stance',
      'Pitches': 'deliver a pitch',
      'Pitching': 'deliver a pitch',
      'Swings': 'swing',
      'Bunts': 'bunt',
      'Walks': 'take a walk',
      'Catches': 'catch a ball',
      'Throws': 'throw a ball',
      'Steals': 'steal a base',
      'Slides': 'slide into a base',
      'Runs': 'run to a base',
      'Rounds': 'round a base',
      'Looks On': 'look on',
      'Walks Off Field': 'walk off the field',
      'Runs Off Field': 'run off the field',
      'Takes the Field': 'take the field',
      'Comes Off the Field': 'come off the field',
      'Takes the Ice': 'take the ice',
      'Comes Off the Ice': 'come off the ice',
      'Takes the Court': 'take the court',
      'Comes Off the Court': 'come off the court',
      'Skates': 'skate',
      'Shoots': 'shoot',
      'Battles': 'battle',
      'Scores': 'score',
      'Blocks': 'block a shot',
      'Checks': 'check',
      'Fights': 'fight',
      'Defends': 'defend',
      'Saves': 'make a save',
      'Celebrates': 'celebrate',
      'Celebrates a Goal': 'celebrate a goal',
      'Post Game Win': 'celebrate',
      'Post Game Loss': 'react',
      'Goes to the Net': 'go to the net',
      'Hops the Boards': 'hop the boards',
      'Goes to the Basket': 'go to the basket',
      'Drives': 'drive',
      'Dribbles': 'dribble',
      'Dunks': 'dunk',
      'Kicks': 'kick',
      'Arrivals': 'arrive',
      'Walkout': 'walk out',
      'Player Introductions': 'take part in player introductions',
    };
    final explicit = byVerb[verb];
    if (explicit != null) return explicit;
    return inferPluralFromSingular(singularPhrase);
  }

  /// Default -ing / gerund phrase used in reaction captions
  /// (e.g. "celebrates after [hitting a single]").
  static String defaultIngWording(
    String verb,
    String singularPhrase, {
    String? sport,
  }) {
    if (_plainRunningVerb(verb, sport)) {
      switch (verb) {
        case 'Runs':
          return 'running';
        case 'Steals':
          return 'stealing';
        case 'Slides':
          return 'sliding';
        case 'Rounds':
          return 'rounding';
      }
    }
    const byVerb = <String, String>{
      'Single': 'hitting a single',
      'Double': 'hitting a double',
      'Triple': 'hitting a triple',
      'Home Run': 'hitting a home run',
      'Grand Slam': 'hitting a grand slam',
      'Sacrifice Fly': 'hitting a sacrifice fly',
      'Bunts': 'hitting a bunt',
      'Walks': 'drawing a walk',
      'Hit by Pitch': 'being hit by a pitch',
      'Steals': 'stealing a base',
      'Slides': 'sliding into a base',
      'Runs': 'running to a base',
      'Rounds': 'rounding a base',
      'At Bat': 'taking an at bat in his batting stance',
      'Pitches': 'delivering a pitch',
      'Pitching': 'delivering a pitch',
      'Swings': 'swinging',
      'Catches': 'catching a ball',
      'Throws': 'throwing a ball',
      'Looks On': 'looking on',
      'Skates': 'skating',
      'Shoots': 'shooting',
      'Battles': 'battling',
      'Scores': 'scoring',
      'Blocks': 'blocking a shot',
      'Checks': 'checking',
      'Fights': 'fighting',
      'Defends': 'defending',
      'Saves': 'making a save',
      'Celebrates': 'celebrating',
      'Celebrates a Goal': 'celebrating a goal',
      'Post Game Win': 'celebrating',
      'Post Game Loss': 'reacting',
      'Goes to the Net': 'going to the net',
      'Hops the Boards': 'hopping the boards',
      'Goes to the Basket': 'going to the basket',
      'Drives': 'driving',
      'Dribbles': 'dribbling',
      'Dunks': 'dunking',
      'Kicks': 'kicking',
      'Arrivals': 'arriving',
      'Walkout': 'walking out',
      'Player Introductions': 'taking part in player introductions',
    };
    final explicit = byVerb[verb];
    if (explicit != null) return explicit;
    return VerbSubOptions.gerundPhraseFromSingular(singularPhrase);
  }

  /// Rough third-person singular → base form for multi-player captions.
  ///
  /// Only strip `es` for sibilants (`watches` → `watch`) and a few irregulars
  /// (`goes` / `does`). Silent-e verbs like `celebrates` / `scores` drop the
  /// trailing `s` only (`celebrate` / `score`), never the stem `e`.
  static String inferPluralFromSingular(String singularPhrase) {
    final s = singularPhrase.trim();
    if (s.isEmpty) return s;
    final words = s.split(RegExp(r'\s+'));
    if (words.isEmpty) return s;
    var first = words.first;
    final lower = first.toLowerCase();
    if (lower.endsWith('ies') && first.length > 3) {
      first = '${first.substring(0, first.length - 3)}y';
    } else if (lower.endsWith('ches') ||
        lower.endsWith('shes') ||
        lower.endsWith('xes') ||
        lower.endsWith('zes') ||
        lower.endsWith('sses')) {
      first = first.substring(0, first.length - 2);
    } else if (lower == 'goes' || lower == 'does') {
      first = first.substring(0, first.length - 2);
    } else if (lower.endsWith('s') &&
        !lower.endsWith('ss') &&
        first.length > 1) {
      first = first.substring(0, first.length - 1);
    }
    words[0] = first;
    return words.join(' ');
  }
}
