// Reads the verb back out of a finished caption, using the same default
// wording FloFile writes ("makes a save", "celebrates a goal", ...).
//
// Shared by the training export (tool/export_verb_training_set.dart) and the
// app's training-print sharing, so a photo gets the same label either way.

import 'sport_verb_categories.dart';
import 'verb_caption_wording.dart';

/// Why a caption got no label (or null when it got one).
enum VerbLabelSkip {
  noCaption('no caption'),
  sportUnclear('sport unclear'),
  noVerb('no verb phrase found'),
  unclearCelebration('celebration of unclear kind');

  const VerbLabelSkip(this.reason);
  final String reason;
}

/// The verb found in a caption and the phrase that matched it.
class VerbLabel {
  const VerbLabel(this.verb, this.phrase);
  final String verb;
  final String phrase;
}

class _Phrase {
  _Phrase(this.verb, this.text, this.pattern);
  final String verb;
  final String text;
  final RegExp pattern;
}

/// Labels captions of one sport with a verb from that sport's verb list.
class VerbCaptionLabeler {
  VerbCaptionLabeler(this.sport)
      : _phrases = _verbPhrases(sport),
        _sportVerbs = {
          for (final list in SportVerbCategories.forSport(sport).values)
            ...list.where((v) => v.trim().isNotEmpty),
        };

  final String sport;
  final List<_Phrase> _phrases;
  final Set<String> _sportVerbs;

  /// False when FloFile knows no verbs for [sport].
  bool get hasVerbs => _phrases.isNotEmpty;

  /// The verb in [caption], or the reason there is none.
  ///
  /// With [checkSport] the caption must also name this sport (teams,
  /// leagues, "period", "inning"...): archive drives mix sports. The app
  /// knows the sport of what it sends, so it passes false.
  ({VerbLabel? label, VerbLabelSkip? skip}) label(
    String caption, {
    bool checkSport = true,
  }) {
    final body = captionBody(caption);
    if (body.isEmpty) return (label: null, skip: VerbLabelSkip.noCaption);
    if (checkSport && sportOf(caption.toLowerCase()) != sportGroup(sport)) {
      return (label: null, skip: VerbLabelSkip.sportUnclear);
    }
    final match = _matchVerb(body);
    if (match == null) return (label: null, skip: VerbLabelSkip.noVerb);
    var verb = match.verb;
    if (match.text.startsWith('celebrat')) {
      final resolved = _resolveCelebration(body);
      if (resolved == null) {
        return (label: null, skip: VerbLabelSkip.unclearCelebration);
      }
      verb = resolved;
    }
    return (label: VerbLabel(verb, match.text), skip: null);
  }

  /// Basketball and WNBA share verbs and models.
  static String sportGroup(String sport) =>
      sport == 'wnba' ? 'basketball' : sport;

  /// The one sport [caption] (lower case) names, or null when it names none
  /// or several.
  static String? sportOf(String caption) {
    String? found;
    for (final entry in _sportMarkers.entries) {
      if (!entry.value.hasMatch(caption)) continue;
      if (found != null) return null;
      found = entry.key;
    }
    return found;
  }

  /// Caption text between the dateline and the photo credit, lower case.
  static String captionBody(String caption) {
    var text = caption.trim();
    final colon = text.indexOf(': ');
    if (colon >= 0 && colon < 80) text = text.substring(colon + 2);
    final credit = text.toLowerCase().indexOf('(photo by');
    if (credit >= 0) text = text.substring(0, credit);
    return text.trim().toLowerCase();
  }

  /// Earliest phrase in [body]; at the same position the longest phrase wins
  /// ("looks on during the national anthem" over "looks on").
  _Phrase? _matchVerb(String body) {
    _Phrase? best;
    var bestStart = 1 << 30;
    var bestLen = 0;
    for (final p in _phrases) {
      final m = p.pattern.firstMatch(body);
      if (m == null) continue;
      final len = m.end - m.start;
      if (m.start < bestStart || (m.start == bestStart && len > bestLen)) {
        best = p;
        bestStart = m.start;
        bestLen = len;
      }
    }
    return best;
  }

  /// "celebrates" is the default wording of both Celebrates and Post Game
  /// Win, and hockey has only Celebrates a Goal. Decide from the rest of the
  /// caption.
  String? _resolveCelebration(String body) {
    final postGame = RegExp(
      r'\b(after the game|after the win|win(s|ning)? (over|against)|'
      r'victory|defeat(ing|ed)?|following the game|end of the game|postgame|'
      r'post-game)\b',
    ).hasMatch(body);
    final goal = RegExp(r'\b(goal|scor(es|ed|ing))\b').hasMatch(body);
    if (postGame && _sportVerbs.contains('Post Game Win')) {
      return 'Post Game Win';
    }
    if (goal && _sportVerbs.contains('Celebrates a Goal')) {
      return 'Celebrates a Goal';
    }
    if (_sportVerbs.contains('Celebrates')) return 'Celebrates';
    return null;
  }

  /// Every default phrase (singular, plural, -ing) for each verb of [sport].
  static List<_Phrase> _verbPhrases(String sport) {
    final out = <_Phrase>[];
    final seen = <String>{};
    for (final list in SportVerbCategories.forSport(sport).values) {
      for (final verb in list) {
        if (verb.trim().isEmpty || !seen.add(verb)) continue;
        final singular = VerbCaptionWording.defaultWording(verb, sport: sport);
        final phrases = {
          singular,
          VerbCaptionWording.defaultPluralWording(verb, singular, sport: sport),
          VerbCaptionWording.defaultIngWording(verb, singular, sport: sport),
        };
        for (final p in phrases) {
          final text = p.trim().toLowerCase();
          if (text.isEmpty) continue;
          final escaped = RegExp.escape(text).replaceAll(r'\ ', r'\s+');
          out.add(
            _Phrase(verb, text, RegExp('(?<![a-z])$escaped(?![a-z])')),
          );
        }
      }
    }
    for (final (pattern, verb)
        in _aliases[sport] ?? const <(String, String)>[]) {
      if (!seen.contains(verb)) continue;
      out.add(_Phrase(verb, pattern, RegExp('(?<![a-z])$pattern(?![a-z])')));
    }
    return out;
  }

  /// Real-world phrasings that differ from FloFile's default wording.
  static final Map<String, List<(String, String)>> _aliases = {
    'hockey': [
      (r'plays the puck', 'Handles the Puck'),
      (r'makes an? (pad |glove |blocker |stick |kick )?save', 'Saves'),
      (r'warms?[- ]?ups?', 'Warm Ups'),
      (r'(home opener |pre-?game )?introductions', 'Player Introductions'),
      (r'clears (his|her|the) (net|zone)', 'Clears'),
    ],
  };

  /// Words that name each sport in a caption (teams, leagues, venues,
  /// timing).
  static final Map<String, RegExp> _sportMarkers = {
    'hockey': RegExp(
      r'\b(period|nhl|ahl|pwhl|maple leafs|marlies|puck|goaltender|hockey)\b',
    ),
    'baseball': RegExp(
      r'\b(inning|innings|mlb|blue jays|baseball|rogers centre)\b',
    ),
    'basketball': RegExp(
      r'\b(nba|wnba|raptors|tempo|basketball|coca-cola coliseum)\b',
    ),
    'soccer': RegExp(
      r'\b(mls|toronto fc|cf montreal|soccer|fifa|world cup|bmo field)\b',
    ),
  };
}
