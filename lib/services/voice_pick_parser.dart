import 'mlb_api_service.dart' show Player;

/// One verb the parser can pick, with the phrases a photographer might say
/// for it ("Scores", "score", "scoring").
class VoiceVerbOption {
  const VoiceVerbOption({required this.key, required this.phrases});

  final String key;
  final List<String> phrases;
}

/// A roster player found in the transcript.
class VoicePlayerPick {
  const VoicePlayerPick({
    required this.player,
    required this.isHome,
    required this.heard,
    required this.position,
  });

  final Player player;
  final bool isHome;

  /// What was said for this pick, e.g. `#34` or `“matthews”`.
  final String heard;

  /// Token index in the transcript, so picks keep spoken order.
  final int position;
}

/// Game timing heard in a line ("second period", "pregame", "top of the 7th").
enum VoiceTimingKind { pre, game, post, period, half, overtime }

class VoiceTiming {
  const VoiceTiming(this.kind, {this.number, this.unit, required this.heard});

  final VoiceTimingKind kind;

  /// Period / inning / quarter / half number (1-based) for [period] and
  /// [half].
  final int? number;

  /// Unit word said, if any: period, inning, quarter, half, frame.
  final String? unit;

  /// The words that were heard, e.g. "second period".
  final String heard;
}

class VoicePickResult {
  const VoicePickResult({
    required this.transcript,
    required this.players,
    this.verbKey,
    this.verbHeard,
    this.timing,
    this.notes = const [],
    this.unusedWords = const {},
    this.ambiguousNumbers = const [],
  });

  /// Jersey numbers worn on both teams, with no side said: ask which.
  final List<int> ambiguousNumbers;

  /// Words heard that didn't go into the caption (lowercase, as tokenized),
  /// e.g. a number nobody wears or a name not on either roster.
  final Set<String> unusedWords;

  /// Pre / post game or a period / inning, if one was said.
  final VoiceTiming? timing;

  /// A player or verb was picked (what makes a caption worth saving).
  bool get hasPicks => players.isNotEmpty || verbKey != null;

  final String transcript;
  final List<VoicePlayerPick> players;
  final String? verbKey;
  final String? verbHeard;

  /// Things heard but not picked ("No player wearing #12").
  final List<String> notes;

  bool get isEmpty => !hasPicks && timing == null;
}

/// Spoken commands for the always-live Voice layout.
enum VoiceCommand { save, send, clear, skip, last, dismiss, copy, paste }

/// What a spoken line asks for: a command, picks, or both ("Matthews scores
/// save it" → picks from [rest], then [command]).
class VoiceCommandMatch {
  const VoiceCommandMatch(this.command, this.rest);

  final VoiceCommand command;

  /// Words before the command (still to be read as picks). Empty when the
  /// whole line was the command.
  final String rest;
}

/// Turns a spoken line like "home 34 Matthews scores" into roster and verb
/// picks. Pure Dart so it can be tested without a microphone.
///
/// Order: verbs (whole phrase must be heard), home / away hints, names
/// (exact, then close spellings), then jersey numbers in what is left.
class VoicePickParser {
  VoicePickParser._();

  /// A small joining word ("the", "and"…) that is never a pick.
  static bool isFiller(String word) => _stopwords.contains(word);

  static const _stopwords = {
    'a', 'an', 'the', 'of', 'to', 'for', 'his', 'her', 'their', 'its', //
    'and', 'with', 'at', 'in', 'into',
  };

  static const _homeWords = {'home'};
  static const _awayWords = {'away', 'visitor', 'visitors', 'visiting', 'road'};

  /// Team-name words too generic to tell the sides apart.
  static const _teamNoise = {'the', 'city', 'fc', 'sc', 'club', 'team'};

  static const _units = {
    'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, //
    'six': 6, 'seven': 7, 'eight': 8, 'nine': 9,
  };
  static const _teens = {
    'ten': 10,
    'eleven': 11,
    'twelve': 12,
    'thirteen': 13,
    'fourteen': 14,
    'fifteen': 15,
    'sixteen': 16,
    'seventeen': 17,
    'eighteen': 18,
    'nineteen': 19,
  };
  static const _tens = {
    'twenty': 20,
    'thirty': 30,
    'forty': 40,
    'fourty': 40,
    'fifty': 50,
    'sixty': 60,
    'seventy': 70,
    'eighty': 80,
    'ninety': 90,
  };

  /// Homophones speech recognition writes for a number said right after
  /// "number" ("number two" → "number to").
  static const _afterNumberWord = {
    'to': 2,
    'too': 2,
    'for': 4,
    'won': 1,
    'ate': 8,
    'oh': 0,
  };

  static VoicePickResult parse(
    String transcript, {
    required List<Player> homeRoster,
    required List<Player> awayRoster,
    required List<VoiceVerbOption> verbs,
    String homeTeam = '',
    String awayTeam = '',
    String sport = '',
  }) {
    final tokens = tokenize(transcript);
    final used = List<bool>.filled(tokens.length, false);
    // Numbers heard that matched no one (or more than one).
    final missed = <int>{};
    final ambiguous = <int>[];
    final notes = <String>[];

    // 1. Verb: the most specific phrase whose every word was heard.
    String? verbKey;
    String? verbHeard;
    {
      final stems = [for (final t in tokens) stem(t)];
      var bestScore = 0;
      List<int>? bestIdx;
      for (final verb in verbs) {
        for (final phrase in verb.phrases) {
          final want = [
            for (final w in tokenize(phrase))
              if (!_stopwords.contains(w)) stem(w),
          ];
          if (want.isEmpty || want.length <= bestScore) continue;
          final idx = <int>[];
          for (final w in want) {
            final at = _findFree(stems, used, w, idx);
            if (at < 0) break;
            idx.add(at);
          }
          if (idx.length != want.length) continue;
          bestScore = want.length;
          bestIdx = idx;
          verbKey = verb.key;
        }
      }
      if (bestIdx != null) {
        bestIdx.sort();
        verbHeard = [for (final i in bestIdx) tokens[i]].join(' ');
        for (final i in bestIdx) {
          used[i] = true;
        }
      }
    }

    // 1b. Game timing: pre / post game, period, inning, quarter, half, OT.
    final timing = _parseTiming(tokens, used, sport);

    // 2. Home / away hints (also team-name words).
    final sideAt = List<bool?>.filled(tokens.length, null);
    final homeTeamWords = _teamWords(homeTeam);
    final awayTeamWords = _teamWords(awayTeam);
    final shared = homeTeamWords.intersection(awayTeamWords);
    homeTeamWords.removeAll(shared);
    awayTeamWords.removeAll(shared);
    final hasAway = awayRoster.isNotEmpty;
    for (var i = 0; i < tokens.length; i++) {
      if (used[i]) continue;
      final t = tokens[i];
      if (_homeWords.contains(t) || homeTeamWords.contains(t)) {
        sideAt[i] = true;
        used[i] = true;
      } else if (hasAway &&
          (_awayWords.contains(t) || awayTeamWords.contains(t))) {
        sideAt[i] = false;
        used[i] = true;
      }
    }
    bool? sideFor(int position) {
      for (var i = position - 1; i >= 0; i--) {
        if (sideAt[i] != null) return sideAt[i];
      }
      final said = sideAt.whereType<bool>().toSet();
      return said.length == 1 ? said.first : null;
    }

    // "number" is a cue, not a name.
    for (var i = 0; i < tokens.length; i++) {
      if (!used[i] && (tokens[i] == 'number' || tokens[i] == 'no')) {
        // Only treat "no" as "No." when a number follows.
        if (tokens[i] == 'no' &&
            (i + 1 >= tokens.length || _numberAt(tokens, i + 1) == null)) {
          continue;
        }
        used[i] = true;
      }
    }

    final spokenNumbers = <int>{};
    for (var i = 0; i < tokens.length; i++) {
      if (used[i]) continue;
      final n = _numberAt(tokens, i);
      if (n != null) spokenNumbers.add(n.$1);
    }

    final picks = <VoicePlayerPick>[];
    bool alreadyPicked(Player p, bool isHome) => picks.any(
          (x) => x.isHome == isHome && _samePlayer(x.player, p),
        );

    // 3. Names.
    final verbStems = {
      for (final v in verbs)
        for (final phrase in v.phrases)
          for (final w in tokenize(phrase)) stem(w),
    };
    final candidates = <_NameMatch>[];
    void scan(List<Player> roster, bool isHome) {
      for (final player in roster) {
        final full = tokenize(player.fullName);
        if (full.isEmpty) continue;
        final first = tokenize(player.firstName);
        var last = full;
        if (first.isNotEmpty &&
            full.length > first.length &&
            _startsWith(full, first)) {
          last = full.sublist(first.length);
        } else if (full.length > 1) {
          last = [full.last];
        }
        for (final (seq, strength) in [(full, 2), (last, 1)]) {
          if (strength == 1 && identical(seq, full)) continue;
          // "Mc David" / "De Haan" heard as two words for one name word.
          if (seq.length == 1) {
            for (var i = 0; i + 1 < tokens.length; i++) {
              if (used[i] || used[i + 1]) continue;
              if (tokens[i] + tokens[i + 1] != seq[0]) continue;
              candidates.add(_NameMatch(
                player: player,
                isHome: isHome,
                start: i,
                length: 2,
                strength: strength,
                exact: 2,
              ));
            }
          }
          for (var i = 0; i + seq.length <= tokens.length; i++) {
            var exact = 0;
            var ok = true;
            for (var k = 0; k < seq.length; k++) {
              final heard = tokens[i + k];
              if (used[i + k]) {
                ok = false;
                break;
              }
              if (heard == seq[k]) {
                exact++;
              } else if (!_closeEnough(heard, seq[k]) ||
                  verbStems.contains(stem(heard)) ||
                  _numberAt(tokens, i + k) != null) {
                ok = false;
                break;
              }
            }
            if (!ok) continue;
            candidates.add(_NameMatch(
              player: player,
              isHome: isHome,
              start: i,
              length: seq.length,
              strength: strength,
              exact: exact,
            ));
          }
        }
      }
    }

    scan(homeRoster, true);
    scan(awayRoster, false);
    candidates.sort((a, b) {
      final fullA = a.exact == a.length ? 1 : 0;
      final fullB = b.exact == b.length ? 1 : 0;
      if (fullA != fullB) return fullB - fullA;
      if (a.length != b.length) return b.length - a.length;
      if (a.strength != b.strength) return b.strength - a.strength;
      return a.start - b.start;
    });
    final handledSpans = <(int, int)>{};
    for (final best in candidates) {
      final span = (best.start, best.length);
      if (handledSpans.contains(span)) continue;
      if (_anyUsed(used, best.start, best.length)) continue;
      handledSpans.add(span);
      var rivals = [
        for (final c in candidates)
          if (c.start == best.start &&
              c.length == best.length &&
              c.exact == best.exact &&
              c.strength == best.strength)
            c,
      ];
      rivals = _uniquePlayers(rivals);
      if (rivals.length > 1) {
        final side = sideFor(best.start);
        if (side != null) {
          final bySide = [
            for (final r in rivals)
              if (r.isHome == side) r
          ];
          if (bySide.isNotEmpty) rivals = bySide;
        }
      }
      if (rivals.length > 1) {
        final byNumber = [
          for (final r in rivals)
            if (spokenNumbers.contains(_jerseyValue(r.player))) r,
        ];
        if (byNumber.isNotEmpty) rivals = byNumber;
      }
      final heard =
          tokens.sublist(best.start, best.start + best.length).join(' ');
      if (rivals.length > 1) {
        notes.add('“$heard” matches ${rivals.length} players');
        continue;
      }
      final pick = rivals.single;
      for (var k = 0; k < best.length; k++) {
        used[best.start + k] = true;
      }
      if (!alreadyPicked(pick.player, pick.isHome)) {
        picks.add(VoicePlayerPick(
          player: pick.player,
          isHome: pick.isHome,
          heard: '“$heard”',
          position: best.start,
        ));
      }
    }

    // 4. Jersey numbers.
    for (var i = 0; i < tokens.length; i++) {
      if (used[i]) continue;
      var parsed = _numberAt(tokens, i);
      if (parsed == null &&
          i > 0 &&
          (tokens[i - 1] == 'number' || tokens[i - 1] == 'no')) {
        final homophone = _afterNumberWord[tokens[i]];
        if (homophone != null) parsed = (homophone, 1);
      }
      if (parsed == null) continue;
      final (n, width) = parsed;
      for (var k = 0; k < width; k++) {
        used[i + k] = true;
      }
      final side = sideFor(i);
      final home = side == false ? <Player>[] : _byJersey(homeRoster, n);
      final away = side == true ? <Player>[] : _byJersey(awayRoster, n);
      final hits = [
        for (final p in home) (p, true),
        for (final p in away) (p, false),
      ];
      // Already named ("34 Matthews") — nothing more to do.
      if (hits.any((h) => alreadyPicked(h.$1, h.$2))) {
        i += width - 1;
        continue;
      }
      // A number nobody wears wasn't used. One worn on both teams is
      // waiting on "home or away?", not thrown out.
      if (hits.isEmpty) {
        for (var k = 0; k < width; k++) {
          missed.add(i + k);
        }
      }
      if (hits.isEmpty) {
        final where = side == null ? '' : (side ? ' (home)' : ' (away)');
        notes.add('No player wearing #$n$where');
      } else if (hits.length > 1) {
        ambiguous.add(n);
        notes.add('#$n is on both teams — say home or away');
      } else {
        picks.add(VoicePlayerPick(
          player: hits.single.$1,
          isHome: hits.single.$2,
          heard: '#$n',
          position: i,
        ));
      }
      i += width - 1;
    }

    // 5. Part of a verb: "puck" for Handles the Puck, "comes off" for Comes
    // Off the Ice. Only when no whole verb was heard, from words nothing
    // else used, and only when they point at one verb.
    if (verbKey == null) {
      final stems = [for (final t in tokens) stem(t)];
      var best = 0;
      final bestKeys = <String>{};
      List<int> bestIdx = const [];
      for (final verb in verbs) {
        var score = 0;
        List<int> at = const [];
        for (final phrase in verb.phrases) {
          final want = {
            for (final w in tokenize(phrase))
              if (!_stopwords.contains(w)) stem(w),
          };
          final idx = [
            for (var i = 0; i < tokens.length; i++)
              if (!used[i] &&
                  !_stopwords.contains(tokens[i]) &&
                  want.contains(stems[i]))
                i,
          ];
          if (idx.length > score) {
            score = idx.length;
            at = idx;
          }
        }
        if (score == 0 || score < best) continue;
        if (score > best) {
          best = score;
          bestKeys.clear();
          bestIdx = at;
        }
        bestKeys.add(verb.key);
      }
      if (bestKeys.length == 1) {
        verbKey = bestKeys.single;
        verbHeard = [for (final i in bestIdx) tokens[i]].join(' ');
        for (final i in bestIdx) {
          used[i] = true;
        }
      } else if (bestKeys.length > 1 && bestKeys.length <= 4) {
        final said = [for (final i in bestIdx) tokens[i]].join(' ');
        notes.add('“$said” could be ${bestKeys.join(', ')} — say a bit more');
        for (final i in bestIdx) {
          used[i] = true;
        }
      }
    }

    // 6. A word that is close to a verb's word ("skits" for Skates, "pacis"
    // for Passes): the recognizer misheard it. Taken when it points at one
    // verb, and the bar says what it was taken as.
    if (verbKey == null) {
      final hits = <String, int>{}; // verb key -> token index
      for (var i = 0; i < tokens.length; i++) {
        final t = tokens[i];
        if (used[i] || t.length < 4 || _stopwords.contains(t)) continue;
        if (_numberAt(tokens, i) != null) continue;
        for (final verb in verbs) {
          for (final phrase in verb.phrases) {
            final close = tokenize(phrase).any((w) =>
                w.length >= 4 &&
                !_stopwords.contains(w) &&
                (_closeEnough(t, w) || _closeEnough(stem(t), stem(w))));
            if (close) hits.putIfAbsent(verb.key, () => i);
          }
        }
      }
      if (hits.length == 1) {
        final i = hits.values.single;
        verbKey = hits.keys.single;
        verbHeard = tokens[i];
        used[i] = true;
        notes.add('Took “${tokens[i]}” as $verbKey');
      } else if (hits.length > 1 && hits.length <= 3) {
        final i = hits.values.first;
        used[i] = true;
        notes.add('“${tokens[i]}” is close to ${hits.keys.join(', ')}'
            ' — say it again');
      }
    }

    picks.sort((a, b) => a.position - b.position);
    return VoicePickResult(
      transcript: transcript,
      players: picks,
      verbKey: verbKey,
      verbHeard: verbHeard,
      timing: timing,
      notes: notes,
      ambiguousNumbers: ambiguous,
      unusedWords: {
        for (var i = 0; i < tokens.length; i++)
          if ((!used[i] && !_stopwords.contains(tokens[i])) ||
              missed.contains(i))
            tokens[i],
      },
    );
  }

  static const _ordinalWords = {
    'first': 1, 'second': 2, 'third': 3, 'fourth': 4, 'fifth': 5, //
    'sixth': 6, 'seventh': 7, 'eighth': 8, 'ninth': 9, 'tenth': 10,
    'eleventh': 11, 'twelfth': 12, 'thirteenth': 13, 'fourteenth': 14,
    'fifteenth': 15, 'sixteenth': 16, 'seventeenth': 17, 'eighteenth': 18,
    'nineteenth': 19, 'twentieth': 20,
  };
  static const _ordinalSuffix = {'st', 'nd', 'rd', 'th'};

  /// Words that name a stretch of the game.
  static const _timingUnits = {
    'period': 'period',
    'periods': 'period',
    'inning': 'inning',
    'innings': 'inning',
    'ending': 'inning',
    'frame': 'inning',
    'quarter': 'quarter',
    'quarters': 'quarter',
    'half': 'half',
    'halves': 'half',
  };

  /// Phrases for pre / in / post game and overtime (longest first wins).
  static const _timingPhrases = <(List<String>, VoiceTimingKind)>[
    (['before', 'the', 'game'], VoiceTimingKind.pre),
    (['before', 'the', 'match'], VoiceTimingKind.pre),
    (['before', 'puck', 'drop'], VoiceTimingKind.pre),
    (['before', 'the', 'puck', 'drop'], VoiceTimingKind.pre),
    (['before', 'kickoff'], VoiceTimingKind.pre),
    (['before', 'kick', 'off'], VoiceTimingKind.pre),
    (['before', 'tip', 'off'], VoiceTimingKind.pre),
    (['before', 'first', 'pitch'], VoiceTimingKind.pre),
    (['before', 'the', 'first', 'pitch'], VoiceTimingKind.pre),
    (['before', 'game'], VoiceTimingKind.pre),
    (['pre', 'game'], VoiceTimingKind.pre),
    (['pregame'], VoiceTimingKind.pre),
    (['pre', 'match'], VoiceTimingKind.pre),
    (['prematch'], VoiceTimingKind.pre),
    (['pre'], VoiceTimingKind.pre),
    // Common mishearings.
    (['pregaming'], VoiceTimingKind.pre),
    (['pre', 'gaming'], VoiceTimingKind.pre),
    (['pre', 'gain'], VoiceTimingKind.pre),
    (['pre', 'games'], VoiceTimingKind.pre),
    (['pregames'], VoiceTimingKind.pre),
    (['free', 'game'], VoiceTimingKind.pre),
    (['post', 'gain'], VoiceTimingKind.post),
    (['post', 'games'], VoiceTimingKind.post),
    (['postgames'], VoiceTimingKind.post),
    (['postgaming'], VoiceTimingKind.post),
    (['after', 'the', 'game'], VoiceTimingKind.post),
    (['after', 'the', 'match'], VoiceTimingKind.post),
    (['after', 'game'], VoiceTimingKind.post),
    (['after', 'the', 'final', 'buzzer'], VoiceTimingKind.post),
    (['after', 'the', 'final', 'whistle'], VoiceTimingKind.post),
    (['after', 'the', 'final', 'out'], VoiceTimingKind.post),
    (['post', 'game'], VoiceTimingKind.post),
    (['postgame'], VoiceTimingKind.post),
    (['post', 'match'], VoiceTimingKind.post),
    (['postmatch'], VoiceTimingKind.post),
    (['post'], VoiceTimingKind.post),
    (['during', 'the', 'game'], VoiceTimingKind.game),
    (['during', 'game'], VoiceTimingKind.game),
    (['in', 'game'], VoiceTimingKind.game),
    (['in', 'play'], VoiceTimingKind.game),
    (['game', 'action'], VoiceTimingKind.game),
    (['double', 'overtime'], VoiceTimingKind.overtime),
    (['triple', 'overtime'], VoiceTimingKind.overtime),
    (['double', 'ot'], VoiceTimingKind.overtime),
    (['triple', 'ot'], VoiceTimingKind.overtime),
    (['over', 'time'], VoiceTimingKind.overtime),
    (['overtime'], VoiceTimingKind.overtime),
    (['ot'], VoiceTimingKind.overtime),
    (['extra', 'time'], VoiceTimingKind.overtime),
    (['extra', 'innings'], VoiceTimingKind.overtime),
    (['extra', 'inning'], VoiceTimingKind.overtime),
    (['extras'], VoiceTimingKind.overtime),
    (['shootout'], VoiceTimingKind.overtime),
    (['shoot', 'out'], VoiceTimingKind.overtime),
    (['sudden', 'death'], VoiceTimingKind.overtime),
  ];

  /// "first goal", "second base": the ordinal is about something else.
  static const _notTimingAfter = {
    'goal',
    'goals',
    'career',
    'nhl',
    'nba',
    'mlb',
    'nfl',
    'wnba',
    'mls',
    'game',
    'games',
    'start',
    'assist',
    'assists',
    'point',
    'points',
    'place',
    'round',
    'pick',
    'base',
    'baseman',
    'star',
    'stars',
    'line',
    'team',
    'year',
    'season',
    'time',
    'times',
    'try',
    'shot',
    'shots',
    'pitch',
    'hit',
    'hits',
    'home',
    'run',
    'runs',
    'down',
    'touchdown',
    'basket',
    'win',
    'loss',
    'save',
    'saves',
    'string',
    'unit',
    'pair',
    'player',
    'overall',
    'row',
    'seed',
    'quarterback',
  };

  /// "slides into second", "steals third": a base, not an inning.
  static const _baseBefore = {
    'into',
    'to',
    'at',
    'on',
    'steals',
    'steal',
    'stealing',
    'stole',
    'rounds',
    'rounding',
    'from',
    'reaches',
    'takes',
    'safe',
    'out',
  };

  static int? _ordinalAt(List<String> tokens, int i) {
    final w = _ordinalWords[tokens[i]];
    if (w != null) return w;
    if (RegExp(r'^\d{1,2}$').hasMatch(tokens[i]) &&
        i + 1 < tokens.length &&
        _ordinalSuffix.contains(tokens[i + 1])) {
      return int.parse(tokens[i]);
    }
    return null;
  }

  static int _ordinalWidth(List<String> tokens, int i) =>
      _ordinalWords.containsKey(tokens[i]) ? 1 : 2;

  /// Cardinal after a unit word ("period two", "inning 7", "Q3").
  static (int, int)? _cardinalAt(List<String> tokens, int i) {
    if (i >= tokens.length) return null;
    if (tokens[i] == 'one') return (1, 1);
    final ord = _ordinalAt(tokens, i);
    if (ord != null) return (ord, _ordinalWidth(tokens, i));
    return _numberAt(tokens, i);
  }

  /// Finds game timing, marks its words [used] and returns the last one
  /// said (so "pregame … no, first period" ends on the period).
  static VoiceTiming? _parseTiming(
    List<String> tokens,
    List<bool> used,
    String sport,
  ) {
    final baseball = sport.toLowerCase() == 'baseball';
    VoiceTiming? found;
    bool free(int from, int width) {
      if (from < 0 || from + width > tokens.length) return false;
      for (var k = from; k < from + width; k++) {
        if (used[k]) return false;
      }
      return true;
    }

    void take(int from, int width) {
      for (var k = from; k < from + width; k++) {
        used[k] = true;
      }
    }

    String said(int from, int width) =>
        tokens.sublist(from, from + width).join(' ');

    for (var i = 0; i < tokens.length; i++) {
      if (used[i]) continue;

      // "top / bottom / middle / end of the 7th (inning)".
      if (const {'top', 'bottom', 'middle', 'end', 'start', 'beginning'}
          .contains(tokens[i])) {
        var j = i + 1;
        if (j < tokens.length && tokens[j] == 'of') j++;
        if (j < tokens.length && tokens[j] == 'the') j++;
        if (j < tokens.length && free(i, j - i + 1)) {
          final n = _cardinalAt(tokens, j);
          if (n != null && j > i + 1) {
            var end = j + n.$2;
            String? unit;
            if (end < tokens.length && _timingUnits.containsKey(tokens[end])) {
              unit = _timingUnits[tokens[end]];
              end++;
            }
            take(i, end - i);
            found = VoiceTiming(
              unit == 'half' ? VoiceTimingKind.half : VoiceTimingKind.period,
              number: n.$1,
              unit: unit ?? (baseball ? 'inning' : null),
              heard: said(i, end - i),
            );
            i = end - 1;
            continue;
          }
        }
      }

      // Phrases: pregame, post game, overtime, extra innings…
      var phraseHit = false;
      for (final (words, kind) in _timingPhrases) {
        if (!free(i, words.length)) continue;
        var ok = true;
        for (var k = 0; k < words.length; k++) {
          if (tokens[i + k] != words[k]) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
        // Bare "pre" / "post" only on their own or before "game"-ish words
        // already covered; skip them inside longer phrases like "post up".
        if (words.length == 1 &&
            (words.first == 'pre' || words.first == 'post') &&
            tokens.length > 1) {
          continue;
        }
        take(i, words.length);
        found = VoiceTiming(kind, heard: words.join(' '));
        i += words.length - 1;
        phraseHit = true;
        break;
      }
      if (phraseHit) continue;

      // Ordinal + unit ("second period", "7th inning", "first half") or a
      // bare ordinal ("in the third").
      final ord = _ordinalAt(tokens, i);
      if (ord != null) {
        final w = _ordinalWidth(tokens, i);
        if (!free(i, w)) continue;
        final next = i + w;
        final unitWord = next < tokens.length ? tokens[next] : null;
        final unit = unitWord == null ? null : _timingUnits[unitWord];
        if (unit != null && free(next, 1)) {
          take(i, w + 1);
          found = VoiceTiming(
            unit == 'half' ? VoiceTimingKind.half : VoiceTimingKind.period,
            number: ord,
            unit: unit,
            heard: said(i, w + 1),
          );
          i = next;
          continue;
        }
        // Bare ordinal: skip when it describes something else.
        if (unitWord != null && _notTimingAfter.contains(unitWord)) continue;
        if (baseball && i > 0 && _baseBefore.contains(tokens[i - 1])) {
          continue;
        }
        take(i, w);
        found = VoiceTiming(
          VoiceTimingKind.period,
          number: ord,
          heard: said(i, w),
        );
        i = next - 1;
        continue;
      }

      // Unit + number ("period 2", "inning seven", "quarter three", "Q3").
      final unit =
          _timingUnits[tokens[i]] ?? (tokens[i] == 'q' ? 'quarter' : null);
      if (unit != null) {
        final n = _cardinalAt(tokens, i + 1);
        if (n != null && free(i, 1 + n.$2)) {
          take(i, 1 + n.$2);
          found = VoiceTiming(
            unit == 'half' ? VoiceTimingKind.half : VoiceTimingKind.period,
            number: n.$1,
            unit: unit,
            heard: said(i, 1 + n.$2),
          );
          i += n.$2;
          continue;
        }
        // "halftime" / "half time": between halves — leave it alone.
      }
    }
    return found;
  }

  static const _saveWhole = {
    'save',
    'saved',
    'save it',
    'save that',
    'save this',
    'save and next',
    'save next',
    'save photo',
    'save the photo',
    'save and go',
    'save caption',
  };
  static const _saveTail = {
    'save it',
    'save that',
    'save this',
    'save and next',
    'save next',
  };
  static const _yes = {
    'yes',
    'yeah',
    'yep',
    'yup',
    'ok',
    'okay',
    'sure',
    'do it',
    'yes save',
    'yes please',
    'go',
    'go ahead',
  };
  static const _send = {
    'send',
    'send it',
    'send that',
    'send this',
    'ftp',
    'ftp it',
    'save and send',
    'transmit',
    'send and next',
  };
  static const _sendTail = {'send it', 'send that', 'save and send', 'ftp it'};
  static const _clear = {
    'clear',
    'clear the caption',
    'clear this',
    'clear everything',
    'start again',
    'restart',
    'erase',
    'erase caption',
    'erase that',
    'reset caption',
    'wipe caption',
    'clear it',
    'clear that',
    'start over',
    'scratch that',
    'reset',
    'undo that',
    'clear caption',
    'clear all',
  };
  static const _skip = {
    'skip',
    'skip it',
    'skip this',
    'skip that',
    'next',
    'next photo',
    'next one',
    'next picture',
    'skip photo',
  };

  /// Paste the previous photo's caption (the Last button).
  static const _copy = {
    'copy',
    'copy caption',
    'copy the caption',
    'copy that',
    'copy this',
    'copy it',
  };
  static const _paste = {
    'paste',
    'paste caption',
    'paste the caption',
    'paste that',
    'paste it',
    'paste here',
  };
  static const _last = {
    'last',
    'last caption',
    'use last',
    'use last caption',
    'use the last',
    'use the last caption',
    'same as last',
    'same caption',
    'same again',
    'previous caption',
    'use previous',
    'use previous caption',
    'paste last',
    'paste last caption',
    'copy last',
    'last one',
    'use last one',
  };
  static const _no = {
    'no',
    'nope',
    'not yet',
    'wait',
    'keep going',
    'hold on',
    'no thanks',
  };

  /// A command in [transcript], or null. Single words like "save" only
  /// count when they are the whole line, so "Bobrovsky saves" stays a verb.
  /// [asking]: a "save?" prompt is up, so "yes" / "no" count too.
  static VoiceCommandMatch? command(String transcript, {bool asking = false}) {
    final words = tokenize(transcript);
    if (words.isEmpty) return null;
    final whole = words.join(' ');
    if (_saveWhole.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.save, '');
    }
    if (_send.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.send, '');
    }
    if (_clear.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.clear, '');
    }
    if (_skip.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.skip, '');
    }
    if (_copy.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.copy, '');
    }
    if (_paste.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.paste, '');
    }
    if (_last.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.last, '');
    }
    if (asking && _yes.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.save, '');
    }
    if (asking && _no.contains(whole)) {
      return const VoiceCommandMatch(VoiceCommand.dismiss, '');
    }
    // "… save it" / "… send it" at the end of a line of picks.
    for (final n in [3, 2]) {
      if (words.length <= n) continue;
      final tail = words.sublist(words.length - n).join(' ');
      final rest = words.sublist(0, words.length - n).join(' ');
      if (_saveTail.contains(tail)) {
        return VoiceCommandMatch(VoiceCommand.save, rest);
      }
      if (_sendTail.contains(tail)) {
        return VoiceCommandMatch(VoiceCommand.send, rest);
      }
    }
    return null;
  }

  /// Lowercase words; hyphens split, apostrophes and other marks dropped.
  static List<String> tokenize(String text) {
    final cleaned =
        text.toLowerCase().replaceAll(RegExp(r"['’`.]"), '').replaceAllMapped(
              RegExp(r'(\d)([a-z])|([a-z])(\d)'),
              (m) => m[1] != null ? '${m[1]} ${m[2]}' : '${m[3]} ${m[4]}',
            );
    return [
      for (final w in cleaned.split(RegExp(r'[^a-z0-9]+')))
        if (w.isNotEmpty) w,
    ];
  }

  /// Crude stem so "scores", "scored", "scoring" and "score" meet.
  static String stem(String word) {
    var s = word;
    var stripped = false;
    if (s.length > 4 && s.endsWith('ing')) {
      s = s.substring(0, s.length - 3);
      stripped = true;
    } else if (s.length > 4 && s.endsWith('ed')) {
      s = s.substring(0, s.length - 2);
      stripped = true;
    } else if (s.length > 3 && s.endsWith('oes')) {
      s = s.substring(0, s.length - 2);
    } else if (s.length > 3 && s.endsWith('s') && !s.endsWith('ss')) {
      s = s.substring(0, s.length - 1);
    }
    if (stripped && s.length > 2) {
      final a = s[s.length - 1];
      if (a == s[s.length - 2] && !'aeiouslzf'.contains(a)) {
        s = s.substring(0, s.length - 1);
      }
    }
    if (s.length > 3 && s.endsWith('e')) s = s.substring(0, s.length - 1);
    return s;
  }

  static int _findFree(
    List<String> stems,
    List<bool> used,
    String want,
    List<int> taken,
  ) {
    for (var i = 0; i < stems.length; i++) {
      if (!used[i] && !taken.contains(i) && stems[i] == want) return i;
    }
    return -1;
  }

  /// The side named in [text]: true home, false away, null neither or both.
  /// Counts "home" / "away" / "visitors" and each team's own name words.
  static bool? sideIn(String text,
      {String homeTeam = '', String awayTeam = ''}) {
    final home = _teamWords(homeTeam);
    final away = _teamWords(awayTeam);
    final shared = home.intersection(away);
    home.removeAll(shared);
    away.removeAll(shared);
    var isHome = false, isAway = false;
    for (final t in tokenize(text)) {
      if (_homeWords.contains(t) || home.contains(t)) isHome = true;
      if (_awayWords.contains(t) || away.contains(t)) isAway = true;
    }
    return isHome == isAway ? null : isHome;
  }

  static Set<String> _teamWords(String team) => {
        for (final w in tokenize(team))
          if (w.length >= 3 && !_teamNoise.contains(w)) w,
      };

  /// Number starting at [i]: `(value, tokensUsed)`. Digits or words up to 999.
  static (int, int)? _numberAt(List<String> tokens, int i) {
    final t = tokens[i];
    if (RegExp(r'^\d{1,3}$').hasMatch(t)) return (int.parse(t), 1);
    final teen = _teens[t];
    if (teen != null) return (teen, 1);
    final ten = _tens[t];
    if (ten != null) {
      if (i + 1 < tokens.length) {
        final unit = _units[tokens[i + 1]];
        if (unit != null && unit > 0) return (ten + unit, 2);
      }
      return (ten, 1);
    }
    final unit = _units[t];
    if (unit != null) {
      // "one" on its own is too common in speech; keep it only as a number
      // when the word is the whole utterance part ("number one" is handled
      // by the caller via the "number" cue).
      if (t == 'one' && (i == 0 || tokens[i - 1] != 'number')) return null;
      // "zero zero" → 00 is rare; treat as 0.
      return (unit, 1);
    }
    return null;
  }

  static int? _jerseyValue(Player p) =>
      int.tryParse((p.jerseyNumber ?? '').trim());

  static List<Player> _byJersey(List<Player> roster, int n) => [
        for (final p in roster)
          if (_jerseyValue(p) == n) p,
      ];

  static bool _startsWith(List<String> a, List<String> prefix) {
    for (var i = 0; i < prefix.length; i++) {
      if (a[i] != prefix[i]) return false;
    }
    return true;
  }

  static bool _anyUsed(List<bool> used, int start, int length) {
    for (var k = 0; k < length; k++) {
      if (used[start + k]) return true;
    }
    return false;
  }

  static bool _samePlayer(Player a, Player b) =>
      a.fullName == b.fullName && a.jerseyNumber == b.jerseyNumber;

  static List<_NameMatch> _uniquePlayers(List<_NameMatch> matches) {
    final out = <_NameMatch>[];
    for (final m in matches) {
      if (!out.any(
          (o) => o.isHome == m.isHome && _samePlayer(o.player, m.player))) {
        out.add(m);
      }
    }
    return out;
  }

  /// Speech often misspells names by a letter or two ("mathews").
  static bool _closeEnough(String heard, String name) {
    if (name.length < 4 || heard.isEmpty || heard[0] != name[0]) return false;
    final limit = name.length >= 7 ? 2 : 1;
    if ((heard.length - name.length).abs() > limit) return false;
    return _levenshtein(heard, name) <= limit;
  }

  static int _levenshtein(String a, String b) {
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost]
            .reduce((x, y) => x < y ? x : y);
      }
      prev = cur;
    }
    return prev[b.length];
  }
}

class _NameMatch {
  const _NameMatch({
    required this.player,
    required this.isHome,
    required this.start,
    required this.length,
    required this.strength,
    required this.exact,
  });

  final Player player;
  final bool isHome;
  final int start;
  final int length;

  /// 2 = full name, 1 = last name.
  final int strength;

  /// Tokens that matched letter for letter.
  final int exact;
}
