import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/voice_pick_channel.dart';
import '../../../services/voice_pick_parser.dart';
import '../../../services/voice_print.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../caption_v2_shortcuts.dart';
import '../data/caption_v2_controller.dart';
import 'voice_id_dialog.dart';

/// Voice layout's mic: always listening while on screen. Each pause applies
/// what was said (players, numbers, verb) to the caption; then it asks to
/// save. "save" saves and goes to the next photo; "send it" saves and FTPs;
/// "clear" starts over; "skip" moves on without saving.
///
/// Pauses itself while Flo File is in the background. With Voice ID set up,
/// phrases that don't sound like the user are ignored.
class VoiceLivePanel extends StatefulWidget {
  const VoiceLivePanel({
    super.key,
    required this.controller,
    required this.onSave,
    required this.onClear,
    required this.onSkip,
    this.onLast,
    this.onCopy,
    this.onPaste,
    this.clipboard,
    this.onSend,
    this.compact = false,
    this.typing,
    this.typingWithWave,
    this.typingActive = false,
    this.trailing,
  });

  /// Desktop type-or-talk bar: a top line above the mic and typing (the
  /// period picker in the Firebar layout).
  final Widget? trailing;

  /// Phone: builds [typing] with the sound wave inside it, so the wave sits
  /// in the middle of the bar right after what's typed.
  final Widget Function(Widget wave)? typingWithWave;

  /// Firebar layout: the Firebar itself, drawn bare. The panel becomes one
  /// type-or-talk bar around it: typing on the left, the wave and mic on the
  /// right, what was heard on a line underneath. Spoken picks land as the
  /// Firebar's chips, and a number on both teams is asked in the Firebar.
  final Widget? typing;

  /// The Firebar is open (orange border when nothing is being said).
  final bool typingActive;

  /// Phone layout: one slim line, with questions on their own line.
  final bool compact;

  final CaptionV2Controller controller;

  /// Save and go to the next photo.
  final VoidCallback onSave;

  /// Save, FTP and go to the next photo (null when FTP is off).
  final VoidCallback? onSend;
  final VoidCallback onClear;
  final VoidCallback onSkip;

  /// Paste the last caption ("use last caption").
  final VoidCallback? onLast;

  /// "copy" / "paste": the caption, to and from the clipboard.
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;

  /// The caption last copied, for the little clipboard in the bar.
  final ValueListenable<String?>? clipboard;

  @override
  State<VoiceLivePanel> createState() => _VoiceLivePanelState();
}

class _VoiceLivePanelState extends State<VoiceLivePanel>
    with SingleTickerProviderStateMixin {
  static const _red = Color(0xFFE5484D);
  static const _green = Color(0xFF3DD68C);
  static const _violet = Color(0xFF9B6BFF);
  static const _pink = Color(0xFFFF4F9A);

  /// A pause this long ends an utterance.
  /// Silence that ends a phrase.
  static const _pause = Duration(milliseconds: 450);

  /// Shorter for a whole command ("save", "next", "last caption").
  static const _commandPause = Duration(milliseconds: 300);
  static const _barCount = 400;

  bool _live = false;
  bool _starting = false;

  /// Paused by the user (click). Background pauses don't set this.
  // Starts off: entering Voice Bar never opens the mic by itself; click
  // the mic (or hold V) to go live.
  bool _userPaused = true;

  /// Turned itself off after [_idleLimit] without the user's voice.
  bool _idleOff = false;
  static const _idleLimit = Duration(minutes: 1);
  DateTime _lastVoiceAt = DateTime.now();
  Timer? _idleTimer;
  bool _appActive = true;
  String? _error;

  /// What is being said right now.
  String _partial = '';

  /// Last finished line and what came of it.
  String? _heard;

  /// A number worn on both teams is waiting for "home" or "away".
  int? _askSide;

  /// When the save prompt last came up.
  DateTime _askedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Bumped per phrase, so each one's dropped words animate afresh.
  int _heardSeq = 0;

  /// Desktop type-or-talk bar: what was heard shows for a few seconds after
  /// it lands, then the line goes.
  Timer? _heardFade;
  int _heardShownSeq = 0;
  bool _heardFresh = false;

  /// Words in [_heard] that weren't used for the caption (shown with ✗).
  Set<String> _unused = const {};
  List<String> _notes = const [];
  bool _heardMatched = false;

  /// The last line wasn't the user's voice (Voice ID) and was ignored.
  bool _ignored = false;

  /// When a phrase last passed Voice ID (short phrases lean on this).
  DateTime? _lastYouAt;

  /// "Save this caption?" is up.
  bool _askSave = false;

  /// Recent mic levels, newest last (drives the bars).
  // Growable: levels are pushed on the end and dropped off the front.
  final List<double> _levels =
      List<double>.filled(_barCount, 0, growable: true);
  double _smoothed = 0;

  Timer? _pauseTimer;
  Future<void> _queue = Future.value();
  StreamSubscription<String>? _partialSub;
  StreamSubscription<VoiceUtterance>? _endedSub;
  StreamSubscription<double>? _levelSub;
  StreamSubscription<void>? _deviceSub;
  StreamSubscription<({double music, double crowd, double speech})>? _soundSub;

  /// What the classifier heard since the last phrase ended: a phrase that
  /// came with music or crowd noise and no speech is the arena, not you.
  bool _phraseNoise = false;
  bool _phraseSpeech = false;

  /// How much of the last few seconds was noisy (0…1, smoothed), and
  /// whether that's enough to warn.
  double _noiseScore = 0;
  bool _tooNoisy = false;

  void _onSound(({double music, double crowd, double speech}) s) {
    if (!mounted) return;
    if (s.speech > 0.35) _phraseSpeech = true;
    final noise = s.music > 0.5 || s.crowd > 0.5;
    if (noise) _phraseNoise = true;
    // Noisy: music or crowd, or a loud steady room level, for a few
    // seconds running (about four readings a second).
    final loud = noise || _floor > 0.55;
    _noiseScore += ((loud ? 1.0 : 0.0) - _noiseScore) * 0.12;
    final warn = _tooNoisy ? _noiseScore > 0.25 : _noiseScore > 0.75;
    if (warn != _tooNoisy) setState(() => _tooNoisy = warn);
  }

  /// The Mac's current microphone, shown beside Voice ID.
  String? _inputName;

  Future<void> _refreshInput() async {
    final name = await VoicePickChannel.inputName();
    if (mounted && name != _inputName) setState(() => _inputName = name);
  }

  AppLifecycleListener? _lifecycle;
  late final AnimationController _tick = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );

  @override
  void initState() {
    super.initState();
    _partialSub = VoicePickChannel.partials.listen(_onPartial);
    unawaited(_refreshInput());
    // Headphones connected / removed: the mic carried on with the new one.
    _deviceSub = VoicePickChannel.deviceChanges.listen((_) {
      // Still listening, now on the new mic: just show its name.
      unawaited(_refreshInput());
    });
    _soundSub = VoicePickChannel.sounds.listen(_onSound);
    _endedSub = VoicePickChannel.endedUtterances.listen((u) {
      if (!_live) return;
      _pauseTimer?.cancel();
      _enqueue(u);
    });
    VoicePickChannel.borrowed.addListener(_onBorrowed);
    VoicePrintStore.profile.addListener(_onProfile);
    unawaited(VoicePrintStore.load());
    _levelSub = VoicePickChannel.levels.listen(_onLevel);
    _lifecycle = AppLifecycleListener(
      onInactive: () => _setAppActive(false),
      onHide: () => _setAppActive(false),
      onResume: () => _setAppActive(true),
      onShow: () => _setAppActive(true),
    );
    HardwareKeyboard.instance.addHandler(_onKey);
    if (_fused) {
      _chipCount = widget.controller.firebarCommitted.length;
      _chipPath = widget.controller.currentPath;
      _pickKeys = _currentPickKeys();
      widget.controller.addListener(_onController);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _startMic());
  }

  @override
  void dispose() {
    final drafts = widget.controller.firebarVoiceDraft;
    if (drafts.value != null) {
      SchedulerBinding.instance
          .addPostFrameCallback((_) => drafts.value = null);
    }
    final micLive = widget.controller.firebarMicLive;
    if (micLive.value) {
      SchedulerBinding.instance
          .addPostFrameCallback((_) => micLive.value = false);
    }
    _levelTick.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    widget.controller.removeListener(_onController);
    VoicePickChannel.borrowed.removeListener(_onBorrowed);
    VoicePrintStore.profile.removeListener(_onProfile);
    _lifecycle?.dispose();
    _pauseTimer?.cancel();
    _idleTimer?.cancel();
    _heardFade?.cancel();
    _partialSub?.cancel();
    _endedSub?.cancel();
    _soundSub?.cancel();
    _levelSub?.cancel();
    _deviceSub?.cancel();
    _tick.dispose();
    // Leaving Voice Bar always turns the mic off, whatever state it's in.
    unawaited(VoicePickChannel.cancel());
    super.dispose();
  }

  bool get _fused => widget.typing != null;

  /// Superbar: typing is on. With the mic that makes three ways to work:
  /// type, talk, or both at once. One of the two is always on.
  bool _typeOn = true;

  void _toggleType() {
    final talkOnly = !_typeOn;
    setState(() => _typeOn = !_typeOn);
    // Typing off leaves talking: make sure the mic is on.
    if (!talkOnly && _userPaused) _togglePause();
  }

  void _toggleTalk() {
    // Mic going off with typing off: back to typing.
    if (!_userPaused && !_typeOn) setState(() => _typeOn = true);
    if (widget.compact) _typeOn = true;
    _togglePause();
  }

  /// Firebar chips last seen and the photo they were on (fused bar): a new
  /// chip, typed or spoken, brings up the save prompt.
  int _chipCount = 0;
  String? _chipPath;

  /// The picks (players and verb) last seen on this photo: when one goes
  /// (its chip deleted), the ticked "what you said" line goes with it.
  Set<String> _pickKeys = const {};

  Set<String> _currentPickKeys() {
    final c = widget.controller;
    return {
      for (final r in c.firebarCaptionPlayers) r.key,
      for (final r in c.firebarCommitted) r.key,
      if (c.selectedVerb != null) 'verb:${c.selectedVerb}',
    };
  }

  void _onController() {
    if (!mounted) return;
    final c = widget.controller;
    final n = c.firebarCommitted.length;
    final path = c.currentPath;
    final grew = path == _chipPath && n > _chipCount;
    final gone = path != _chipPath || (n == 0 && _chipCount > 0);
    final picks = _currentPickKeys();
    final removed =
        path == _chipPath && _pickKeys.any((k) => !picks.contains(k));
    _pickKeys = picks;
    if (removed && (_heard != null || _notes.isNotEmpty)) {
      void clearHeard() {
        if (!mounted) return;
        setState(() {
          _heard = null;
          _unused = const {};
          _notes = const [];
          _heardMatched = false;
        });
      }

      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => clearHeard());
      } else {
        clearHeard();
      }
    }
    _chipCount = n;
    _chipPath = path;
    final bool? ask = grew && _askSide == null ? true : (gone ? false : null);
    if (ask == null || ask == _askSave) return;
    void apply() {
      if (!mounted) return;
      setState(() {
        _askSave = ask;
        if (ask) _askedAt = DateTime.now();
      });
    }

    // The controller can notify while the tree is building.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  bool get _shouldListen =>
      !_userPaused && _appActive && !VoicePickChannel.borrowed.value;

  void _onProfile() {
    if (mounted) setState(() {});
  }

  /// Voice setup has the mic: let go without acting on anything, then take
  /// it back afterwards.
  void _onBorrowed() {
    if (VoicePickChannel.borrowed.value) {
      _pauseTimer?.cancel();
      if (_live) {
        _live = false;
        _tick.stop();
        _levels.fillRange(0, _levels.length, 0);
        _smoothed = 0;
        _partial = '';
        if (mounted) setState(() {});
      }
    } else {
      unawaited(_startMic());
    }
  }

  Future<void> _openVoiceId() async {
    await VoiceIdDialog.show(context, hints: widget.controller.voicePickHints);
  }

  void _setAppActive(bool active) {
    if (_appActive == active) return;
    _appActive = active;
    if (active) {
      // Coming back to the window (or clicking into the bar) never turns
      // the mic on: only the mic button or ⌘T does. A mic that was on
      // before you left picks up again.
      unawaited(_startMic());
    } else {
      unawaited(_stopMic());
    }
  }

  Future<void> _startMic() async {
    unawaited(_refreshInput());
    if (!mounted || _live) return;
    if (_starting) {
      // Asked again while opening (e.g. coming back from the permission
      // prompt): check once this start settles.
      _restartPending = true;
      return;
    }
    if (!_shouldListen) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await VoicePickChannel.start(
        hints: widget.controller.voicePickHints,
        continuous: true,
      );
      if (!mounted) {
        // Left Voice Bar while the mic was opening: shut it again.
        unawaited(VoicePickChannel.cancel());
        return;
      }
      setState(() {
        _live = true;
        _starting = false;
        _partial = '';
      });
      _tick.repeat();
      _lastVoiceAt = DateTime.now();
      _idleTimer?.cancel();
      _idleTimer =
          Timer.periodic(const Duration(seconds: 5), (_) => _checkIdle());
      // Paused or backgrounded while the mic was opening.
      if (!_shouldListen) unawaited(_stopMic());
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = e.message ?? 'Could not start the microphone';
      });
    }
    // The first tap brings up iOS's permission prompts, which briefly make
    // the app inactive: the mic can open while "away" and shut again, and
    // the return to the app lands while it was still opening. Try again
    // now, so the bar doesn't say "Say a name…" with the mic closed.
    if (_restartPending) {
      _restartPending = false;
      if (mounted && !_live && _error == null && _shouldListen) {
        unawaited(_startMic());
      }
    }
  }

  /// [_startMic] was asked for while a start was still in flight.
  bool _restartPending = false;

  Future<void> _stopMic() async {
    _pauseTimer?.cancel();
    _idleTimer?.cancel();
    if (!_live) return;
    _live = false;
    _tick.stop();
    _levels.fillRange(0, _levels.length, 0);
    _smoothed = 0;
    if (mounted) setState(() {});
    VoiceUtterance u;
    try {
      u = await VoicePickChannel.stopUtterance();
    } on PlatformException {
      u = VoiceUtterance(_partial);
    }
    _enqueue(u);
  }

  /// A minute without the user's voice (with Voice ID, only theirs counts):
  /// turn the mic off. The mic button turns it back on.
  void _checkIdle() {
    if (!_live || _partial.trim().isNotEmpty) return;
    if (DateTime.now().difference(_lastVoiceAt) < _idleLimit) return;
    _idleTimer?.cancel();
    setState(() {
      _userPaused = true;
      _idleOff = true;
      _typeOn = true;
    });
    unawaited(_stopMic());
  }

  void _togglePause() {
    setState(() {
      _userPaused = !_userPaused;
      _idleOff = false;
    });
    if (_userPaused) {
      unawaited(_stopMic());
    } else {
      unawaited(_startMic());
    }
  }

  void _onPartial(String text) {
    if (!mounted || !_live) return;
    setState(() => _partial = text);
    _pauseTimer?.cancel();
    if (text.trim().isEmpty) return;
    final isCommand = VoicePickParser.command(text, asking: _askSave) != null;
    _pauseTimer = Timer(isCommand ? _commandPause : _pause, _endUtterance);
  }

  Future<void> _endUtterance() async {
    if (!_live) return;
    VoiceUtterance u;
    try {
      u = await VoicePickChannel.flushUtterance();
    } on PlatformException {
      u = VoiceUtterance(_partial);
    }
    _enqueue(u);
  }

  /// Room noise level (raw 0…1), tracked so silence draws flat.
  double _floor = 0.3;

  /// Bumped on every new level so the wave repaints right away.
  final ValueNotifier<int> _levelTick = ValueNotifier<int>(0);

  void _onLevel(double level) {
    if (!mounted || !_live) return;
    final raw = level.clamp(0.0, 1.0);
    // Floor drops at once to quieter sound, creeps up slowly, so a steady
    // hum settles to flat but your voice stands well above it.
    _floor = raw < _floor ? raw : _floor + 0.0008;
    final over = ((raw - _floor - 0.03) / 0.075).clamp(0.0, 1.0);
    // Fast attack, quick release: bars jump with each syllable.
    final v = math.pow(over, 0.6).toDouble();
    _smoothed = v > _smoothed ? v : _smoothed * 0.35 + v * 0.65;
    // Two bars per reading (a blend, then the new level), so the wave
    // travels twice as fast and looks livelier.
    final prev = _levels.last;
    _levels
      ..removeRange(0, 2)
      ..add((prev + _smoothed) / 2)
      ..add(_smoothed);
    _levelTick.value++;
  }

  /// Utterances are handled one at a time, in order.
  void _enqueue(VoiceUtterance u) {
    _queue = _queue.then((_) => _handle(u));
  }

  /// Voice ID: is this the user? Null when it should be acted on, else why
  /// it's ignored.
  String? _voiceIdBlock(VoiceUtterance u) {
    final profile = VoicePrintStore.profile.value;
    if (profile == null || !profile.enabled) return null;
    // Still checked on a mic it wasn't recorded on, with more room: the
    // same voice sounds different through another microphone.
    final m = profile.match(
      u.print,
      u.frames,
      slack: VoicePrintStore.fitsMic(_inputName) ? 1 : 1.6,
    );
    debugPrint('Voice ID: “${u.text.trim()}” frames=${u.frames} '
        'distance=${m.distance.toStringAsFixed(2)} '
        'limit=${m.limit.toStringAsFixed(2)} '
        '${m.tooShort ? 'too short' : (m.isYou ? 'you' : 'not you')}');
    final now = DateTime.now();
    if (m.tooShort) {
      // One word ("pregame", "Matthews") is too short to check. Let picks
      // through; only save / send / clear / skip need you to have been
      // heard recently, so someone else can't save your photo.
      final command = VoicePickParser.command(u.text, asking: _askSave);
      // Clearing only undoes picks, so it's allowed like a pick; saving,
      // sending and skipping need to be you.
      final risky = command != null &&
          command.command != VoiceCommand.dismiss &&
          command.command != VoiceCommand.copy &&
          command.command != VoiceCommand.paste &&
          command.command != VoiceCommand.clear;
      if (!risky) return null;
      final last = _lastYouAt;
      if (last != null && now.difference(last) < const Duration(seconds: 30)) {
        return null;
      }
      return 'Too short to tell it’s you — say a little more';
    }
    if (!m.isYou) return 'Not your voice — ignored';
    _lastYouAt = now;
    return null;
  }

  Future<void> _handle(VoiceUtterance u) async {
    if (!mounted) return;
    final heard = u.text.trim();
    if (_partial.trim() == heard || heard.isEmpty) {
      setState(() => _partial = '');
    }
    // Music detector: a phrase that came with music and no speech is the
    // arena's music, not you. Drop it, so lyrics can't become picks.
    final noiseOnly = _phraseNoise && !_phraseSpeech;
    _phraseNoise = false;
    _phraseSpeech = false;
    if (heard.isEmpty) return;
    if (noiseOnly) {
      setState(() => _partial = '');
      return;
    }
    final blocked = _voiceIdBlock(u);
    if (blocked == null) _lastVoiceAt = DateTime.now();
    if (blocked != null) {
      // Not your voice: drop it quietly, no warning on the bar.
      setState(() {
        _partial = '';
        _ignored = false;
      });
      return;
    }
    // Fused bar: the Firebar is asking "Which #22?" — a spoken "home" or
    // "away" answers it, anything else drops the question.
    final bar = widget.controller;
    if (_fused && bar.firebarJerseySideChoiceOpen) {
      final side = VoicePickParser.sideIn(
        heard,
        homeTeam: bar.homeTeam,
        awayTeam: bar.awayTeam,
      );
      if (side != null && VoicePickParser.tokenize(heard).length <= 4) {
        bar.chooseFirebarJerseySide(isHome: side);
        setState(() {
          _heard = heard;
          _heardSeq++;
          _unused = const {};
          _notes = const [];
          _ignored = false;
          _heardMatched = true;
        });
        return;
      }
      bar.cancelFirebarJerseySidePrompt();
      bar.setSearchQuery('');
    }
    // Answering "home or away?" for a number on both teams.
    final pending = _askSide;
    if (pending != null) {
      final c = widget.controller;
      final side = VoicePickParser.sideIn(
        heard,
        homeTeam: c.homeTeam,
        awayTeam: c.awayTeam,
      );
      if (side != null && VoicePickParser.tokenize(heard).length <= 4) {
        _pickSide(side, heard: heard);
        return;
      }
      // Said something else: drop the question and carry on.
      setState(() => _askSide = null);
    }
    // "custom walks off with the trainer": everything after "custom" is the
    // caption's action, word for word. Anything before it is still picks.
    final customAt =
        RegExp(r'^(.*?)\bcustom\b[\s,:]*(.*)$', caseSensitive: false)
            .firstMatch(heard);
    final customPhrase = customAt?.group(2)?.trim() ?? '';
    final isCustom = customAt != null;
    final match =
        isCustom ? null : VoicePickParser.command(heard, asking: _askSave);
    // A lone "no" right after the prompt appears is the recognizer mishearing
    // the tail of what was just said, not an answer: nobody replies that
    // fast. Drop it and leave the prompt up.
    if (match?.command == VoiceCommand.dismiss &&
        DateTime.now().difference(_askedAt) <
            const Duration(milliseconds: 1800)) {
      setState(() => _partial = '');
      return;
    }
    final picksText = isCustom
        ? customAt.group(1)!.trim()
        : (match == null ? heard : match.rest);
    var matched = false;
    var picked = false;
    var notes = const <String>[];
    var unused = const <String>{};
    int? askSide;
    if (picksText.isNotEmpty) {
      final result = widget.controller.applyVoicePick(picksText);
      matched = !result.isEmpty;
      // Only a player or verb makes the caption worth saving; a period or
      // pre / post game switch alone doesn't ask.
      picked = result.hasPicks;
      notes = result.notes;
      unused = result.unusedWords;
      if (result.ambiguousNumbers.isNotEmpty) {
        askSide = result.ambiguousNumbers.first;
        // The prompt asks it; no need for the note as well.
        notes = [
          for (final n in notes)
            if (!n.contains('both teams')) n,
        ];
      }
    }
    if (isCustom) {
      if (customPhrase.isEmpty) {
        notes = [...notes, 'Say “custom” and then the words you want'];
      } else {
        widget.controller.setCustomVerbPhrase(customPhrase);
        matched = true;
        picked = true;
      }
    }
    // Fused bar: the Firebar asks which team, in its own H / V prompt.
    if (askSide != null && _fused && bar.askFirebarJerseySide(askSide)) {
      askSide = null;
      picked = false;
    }
    setState(() {
      _heard = heard;
      _heardSeq++;
      _unused = unused;
      _notes = notes;
      _ignored = false;
      _heardMatched = matched || match != null;
      if (picked) {
        _askSave = true;
        _askedAt = DateTime.now();
      }
      if (askSide != null) {
        // Ask which team before anything else.
        _askSide = askSide;
        _askSave = false;
      }
    });
    // A command moves on (or starts over): clear the bar instead of leaving
    // "save" up on the next photo.
    if (match != null && match.command != VoiceCommand.dismiss) {
      setState(() {
        _heard = null;
        _notes = const [];
        _heardMatched = false;
      });
    }
    switch (match?.command) {
      case VoiceCommand.save:
        _save();
      case VoiceCommand.send:
        _send();
      case VoiceCommand.clear:
        setState(() => _askSave = false);
        widget.onClear();
      case VoiceCommand.skip:
        setState(() => _askSave = false);
        widget.onSkip();
      case VoiceCommand.last:
        widget.onLast?.call();
        // Then "save" as usual.
        if (widget.onLast != null) setState(() => _askSave = true);
      case VoiceCommand.copy:
        widget.onCopy?.call();
      case VoiceCommand.paste:
        widget.onPaste?.call();
        // Then "save" as usual.
        if (widget.onPaste != null) {
          setState(() {
            _askSave = true;
            _askedAt = DateTime.now();
          });
        }
      case VoiceCommand.dismiss:
        setState(() => _askSave = false);
      case null:
        break;
    }
  }

  /// [text] with a green ✓ after each run of words that was used, and a
  /// red ✗ on each word that wasn't (those then drop out).
  /// The words of what was heard that didn't turn into anything (fillers
  /// like "and" or "the" left out); empty when every word was used.
  String _unmatchedWords(String text) {
    final out = <String>[];
    for (final piece in text.split(RegExp(r'\s+'))) {
      if (piece.isEmpty) continue;
      final words = VoicePickParser.tokenize(piece);
      if (words.isEmpty || words.every(VoicePickParser.isFiller)) continue;
      if (!_heardMatched || words.every(_unused.contains)) out.add(piece);
    }
    return out.join(' ');
  }

  List<InlineSpan> _markUnused(String text, Color color) {
    final spans = <InlineSpan>[];
    // Used words waiting for their ✓ (a verb like "celebrates a goal" gets
    // one tick, not three).
    var run = '';
    var gap = '';
    void flushRun() {
      if (run.isEmpty) return;
      spans.add(TextSpan(text: run));
      spans.add(const WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: EdgeInsets.only(left: 3),
          child: Icon(Icons.check_rounded, size: 14, color: _green),
        ),
      ));
      run = '';
    }

    for (final m in RegExp(r'\S+|\s+').allMatches(text)) {
      final piece = m.group(0)!;
      if (piece.trim().isEmpty) {
        gap += piece;
        continue;
      }
      final words = VoicePickParser.tokenize(piece);
      final miss = words.isNotEmpty && words.every(_unused.contains);
      final filler = words.isEmpty || words.every(VoicePickParser.isFiller);
      if (!miss) {
        if (!_heardMatched || (filler && run.isEmpty)) {
          // Nothing to tick: plain text.
          spans.add(TextSpan(text: gap + piece));
        } else if (filler) {
          run += gap + piece;
        } else if (run.isEmpty) {
          spans.add(TextSpan(text: gap));
          run = piece;
        } else {
          run += gap + piece;
        }
        gap = '';
        continue;
      }
      flushRun();
      spans.add(TextSpan(text: gap));
      gap = '';
      // Shown with a ✗ for a beat, then it drops out of the line.
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: _DumpWord(
          key: ValueKey('dump-$_heardSeq-${m.start}'),
          text: piece,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            height: 1.25,
            color: color.withValues(alpha: 0.45),
          ),
        ),
      ));
    }
    flushRun();
    if (gap.isNotEmpty) spans.add(TextSpan(text: gap));
    return spans;
  }

  /// Home or away chosen (by voice or button) for the waiting number.
  void _pickSide(bool home, {String? heard}) {
    final n = _askSide;
    if (n == null) return;
    final result =
        widget.controller.applyVoicePick('${home ? 'home' : 'away'} number $n');
    setState(() {
      _askSide = null;
      if (heard != null) {
        _heard = heard;
        _heardSeq++;
      }
      _unused = const {};
      _notes = result.notes;
      _ignored = false;
      _heardMatched = result.hasPicks;
      if (result.hasPicks) {
        _askSave = true;
        _askedAt = DateTime.now();
      }
    });
  }

  void _save() {
    setState(() {
      _askSave = false;
      _heard = null;
      _notes = const [];
    });
    widget.onSave();
  }

  void _send() {
    final send = widget.onSend;
    if (send == null) return _save();
    setState(() => _askSave = false);
    send();
  }

  /// Superbar: ⌘T turns the mic on and off. With typing switched off,
  /// letters and digits don't reach the Firebar (Enter, Backspace, arrows
  /// and shortcuts still do).
  bool _onSuperbarKey(KeyEvent event) {
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final keys = HardwareKeyboard.instance;
    final command = keys.isMetaPressed || keys.isControlPressed;
    if (event.logicalKey == LogicalKeyboardKey.keyT &&
        command &&
        !keys.isShiftPressed &&
        !keys.isAltPressed) {
      if (event is KeyDownEvent) _toggleTalk();
      return true;
    }
    if (_typeOn || command || event is KeyUpEvent) return false;
    final ch = event.character;
    return ch != null && ch.isNotEmpty && ch.codeUnitAt(0) >= 0x20;
  }

  /// Enter saves while the prompt is up (outside text fields).
  bool _onKey(KeyEvent event) {
    if (_fused && _onSuperbarKey(event)) return true;
    if (!_askSave || event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return false;
    }
    // Fused bar: the caret lives in the Firebar. Enter saves once the field
    // is empty and nothing in the bar is waiting for an answer.
    final c = widget.controller;
    final barIdle = _fused &&
        c.searchQuery.trim().isEmpty &&
        c.firebarOptions.isEmpty &&
        !c.firebarMenuOpen;
    if (captionV2FocusIsEditable() && !barIdle) return false;
    _save();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    const ink = Color(0xFFF1ECFA);
    final listening = _live;
    final String status;
    final Color statusColor;
    if (_error != null) {
      status = 'Mic off';
      statusColor = _red;
    } else if (_idleOff) {
      status = 'Idle';
      statusColor = t.textTertiary;
    } else if (_userPaused) {
      status = 'Paused';
      statusColor = t.textTertiary;
    } else if (VoicePickChannel.borrowed.value) {
      status = 'Setup';
      statusColor = t.textTertiary;
    } else if (!_appActive) {
      status = 'Away';
      statusColor = t.textTertiary;
    } else if (_starting) {
      status = 'Opening';
      statusColor = t.textTertiary;
    } else {
      status = 'On air';
      statusColor = _pink;
    }

    final speaking = _partial.trim().isNotEmpty;
    final String mainText;
    final Color mainColor;
    if (_error != null) {
      mainText = _error!;
      mainColor = _red;
    } else if (speaking) {
      mainText = _partial;
      mainColor = ink;
    } else if (_idleOff && !widget.compact) {
      // Phone: no room for this; the mic switch shows it's off.
      mainText =
          'Mic off after a minute without your voice — click the mic to resume';
      mainColor = ink.withValues(alpha: 0.5);
    } else if (_heard != null) {
      mainText = '“$_heard”';
      mainColor =
          _heardMatched ? ink : ink.withValues(alpha: _ignored ? 0.35 : 0.55);
    } else if (_userPaused) {
      mainText = widget.compact
          ? 'Tap the mic, then say a name, number or verb'
          : (_fused
              ? 'Mic is off — click the mic to talk instead of type'
              : 'Mic is off — click the mic to start');
      mainColor = ink.withValues(alpha: 0.45);
    } else {
      // Just enough to get going: who/what, and how to change the time.
      final unit = widget.controller.timingUnitNoun;
      mainText =
          'Say a name, number or verb · “pregame”, “2nd $unit”, “postgame”';
      mainColor = ink.withValues(alpha: 0.4);
    }
    final isHint = _heard == null && !speaking;

    final voiceId = VoicePrintStore.profile.value;
    final statusBlock = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          _RoundButton(
            tooltip: 'Try the mic again',
            icon: Icons.refresh_rounded,
            color: _red,
            onTap: () => unawaited(_startMic()),
          )
        else ...[
          // The mic pulses while live; the ON AIR lamp says so too.
          _MicButton(
            live: listening,
            tooltip: listening
                ? 'Mic on — click to turn it off'
                : (_userPaused ? 'Mic off — click to turn it on' : status),
            onTap: _togglePause,
          ),
        ],
      ],
    );

    Widget dot() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Text(
            '·',
            style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.25)),
          ),
        );
    // Top line, edge to edge: what you can say on the left, the mic and
    // Voice ID on the right. Quiet, so the wave and your words lead.
    Widget buildTopLine({
      List<Widget> trailing = const [],
      bool showInput = true,
    }) =>
        SizedBox(
          height: 24,
          child: Row(
            children: [
              // The hints give way (clipped) when the bar is narrow.
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  child: Row(
                    children: [
                      Text(
                        'SAY',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                          height: 1,
                          color: ink.withValues(alpha: 0.38),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (widget.onLast != null) ...[
                        _SayHint(
                            label: 'use last caption', onTap: widget.onLast!),
                        dot(),
                      ],
                      if (widget.onCopy != null) ...[
                        _SayHint(label: 'copy', onTap: widget.onCopy!),
                        dot(),
                      ],
                      if (widget.onPaste != null) ...[
                        _SayHint(label: 'paste', onTap: widget.onPaste!),
                        dot(),
                      ],
                      _SayHint(label: 'clear', onTap: widget.onClear),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (widget.clipboard != null)
                ValueListenableBuilder<String?>(
                  valueListenable: widget.clipboard!,
                  builder: (context, copied, _) => copied == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _ClipboardBadge(
                            key: ValueKey(copied),
                            text: copied,
                            onTap: widget.onPaste,
                          ),
                        ),
                ),
              if (showInput && _inputName != null) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 230),
                  child: _VoiceIdPill(
                    icon: Icons.mic_none_rounded,
                    label: _inputName!,
                    on: false,
                    tooltip: 'Microphone in use — click to change it '
                        'in Sound settings',
                    onTap: () => unawaited(
                      VoicePickChannel.openSoundSettings(),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              _VoiceIdPill(
                label: voiceId == null
                    ? 'Set up Voice ID'
                    : (voiceId.enabled ? 'Voice ID on' : 'Voice ID off'),
                on: voiceId?.enabled == true,
                onTap: () => unawaited(_openVoiceId()),
              ),
              ...trailing,
            ],
          ),
        );
    final topLine = buildTopLine();
    final waveRow = SizedBox(
      height: 56,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _BarsPainter(
            levels: _levels,
            live: listening,
            repaint: _levelTick,
            idle: const Color(0x33F1ECFA),
          ),
        ),
      ),
    );
    // Bottom line, centred under the whole bar: what was heard.
    final heardLine = SizedBox(
      height: 24,
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 120),
          child: Text.rich(
            TextSpan(
              children: _heard != null && !speaking && !_ignored && !_idleOff
                  ? _markUnused(mainText, mainColor)
                  : [TextSpan(text: mainText)],
            ),
            key: ValueKey('$speaking$mainText'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: isHint ? 12 : 15,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              height: 1.25,
              color: mainColor,
              decoration:
                  _ignored && !speaking ? TextDecoration.lineThrough : null,
              decorationColor: mainColor,
            ),
          ),
        ),
      ),
    );

    // The question on the bar, if any: which team, or save.
    final Widget? prompt = _askSide != null
        ? _SidePrompt(
            number: _askSide!,
            home: widget.controller.homeTeam,
            away: widget.controller.awayTeam,
            onPick: (home) => _pickSide(home),
            onCancel: () => setState(() => _askSide = null),
          )
        : (_askSave
            ? _SavePrompt(
                tokens: t,
                ink: ink,
                canSend: widget.onSend != null,
                onSave: _save,
                onSend: _send,
                onNotYet: () => setState(() => _askSave = false),
              )
            : null);
    final notesLine = Text(
      _notes.join(' · '),
      textAlign: TextAlign.center,
      maxLines: widget.compact ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        height: 1.3,
        color: _ignored ? _red : const Color(0xFFF5A524),
      ),
    );

    if (_fused) {
      // Superbar, kept quiet: one row (type on the left, mic on the right).
      // The wave only shows while the mic is on, and the line underneath
      // only while there is something to read.
      final c = widget.controller;
      final sideOpen = c.firebarJerseySideChoiceOpen;
      final Color edge;
      // Voice Bar colours: violet edge while listening or typing, magenta
      // when asking to save, a faint lilac hairline at rest.
      if (_askSave && !sideOpen) {
        edge = _pink.withValues(alpha: 0.75);
      } else if (listening || widget.typingActive) {
        edge = _violet.withValues(alpha: 0.55);
      } else {
        edge = const Color(0x22F1ECFA);
      }
      final glow = listening || (widget.typingActive && !_askSave);
      final micOn = listening || _starting;
      final showLine = sideOpen ||
          micOn ||
          _error != null ||
          (_idleOff && !widget.compact) ||
          _heard != null ||
          _notes.isNotEmpty;
      final quiet = TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        height: 1.3,
        color: ink.withValues(alpha: 0.5),
      );
      final Widget lineText = sideOpen
          ? Text(
              'Press H or V, or say “home” or “away”',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: quiet,
            )
          : Text.rich(
              TextSpan(
                children: [
                  ...(_heard != null && !speaking && !_ignored && !_idleOff
                      ? _markUnused(mainText, mainColor)
                      : [TextSpan(text: mainText)]),
                  if (!speaking && _notes.isNotEmpty)
                    TextSpan(
                      text: '   ${_notes.join(' · ')}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFF5A524),
                      ),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: isHint
                  ? quiet
                  : TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: mainColor,
                    ),
            );
      Widget link(String label, String tip, VoidCallback onTap,
              {Color? color}) =>
          Tooltip(
            message: tip,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: quiet.copyWith(
                    fontSize: 11.5,
                    color: color ?? ink.withValues(alpha: 0.42),
                  ),
                ),
              ),
            ),
          );
      final Widget? fusedPrompt = sideOpen
          ? null
          : (_askSide != null
              ? prompt
              // Saving is the dock's (or Return, or saying "save"), on the
              // desktop and the phone: no second set of buttons in the bar.
              : null);
      final fusedDecoration = BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: _voiceBarGradient,
        border: Border.all(width: 1.2, color: edge),
        boxShadow: [
          if (glow)
            BoxShadow(
              color: _violet.withValues(alpha: listening ? 0.22 : 0.14),
              blurRadius: 30,
              spreadRadius: -4,
            ),
        ],
      );
      // What you said shows in the Firebar's chip row (desktop and phone):
      // only the words that matched nothing, crossed out, then dropped.
      if (_heardSeq != _heardShownSeq) {
        _heardShownSeq = _heardSeq;
        _heardFresh = true;
        _heardFade?.cancel();
        _heardFade = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _heardFresh = false);
        });
      }
      // No line underneath: what you say types out in the chip row,
      // where you'd type, and its chip takes its place once it matches.
      // Words that matched nothing (and mic notes) linger there, dim.
      final FirebarVoiceDraft? draft;
      if (sideOpen) {
        draft = const FirebarVoiceDraft(
          'Press H or V, or say “home” or “away”',
          dim: true,
        );
      } else if (_error != null) {
        draft = FirebarVoiceDraft(_error!, dim: true);
      } else if (_idleOff) {
        draft = const FirebarVoiceDraft(
          'Mic off after a minute without your voice — click the mic',
          dim: true,
        );
      } else if (_heardFresh &&
          _heard != null &&
          _unmatchedWords(_heard!).isNotEmpty) {
        // Only what didn't match: matched words became their chips.
        draft = FirebarVoiceDraft(
          _unmatchedWords(_heard!),
          dim: true,
          miss: true,
        );
      } else if (_heardFresh && _notes.isNotEmpty) {
        draft = FirebarVoiceDraft(_notes.join(' · '), dim: true);
      } else {
        draft = null;
      }
      final micLive = widget.controller.firebarMicLive;
      if (micLive.value != listening) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) micLive.value = listening;
        });
      }
      final drafts = widget.controller.firebarVoiceDraft;
      if (drafts.value != draft) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) drafts.value = draft;
        });
      }
      if (!widget.compact) {
        // Desktop: as plain as it gets. The mic, then the Firebar's chips
        // and typing; the wave and the save question only when needed, and
        // a line underneath only when there is something to read.
        final mic = _error != null
            ? _RoundButton(
                tooltip: 'Try the mic again',
                icon: Icons.refresh_rounded,
                color: _red,
                onTap: () => unawaited(_startMic()),
              )
            : _MicButton(
                live: listening,
                tooltip: listening
                    ? 'Mic on — click to turn it off  ⌘T'
                    : (_userPaused
                        ? 'Mic off — click to turn it on  ⌘T'
                        : status),
                onTap: _togglePause,
              );
        // The outline is alive: white lines run round it and the rim
        // breathes; quicker while you talk or type.
        return _LiveOutline(
          radius: 16,
          lively: listening || widget.typingActive,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            decoration: fusedDecoration,
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(builder: (context, box) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top bar, edge to edge: the period picker on a
                  // matte magenta-purple strip.
                  if (widget.trailing != null)
                    Container(
                      height: 40,
                      // Hot magenta on the left melting into the bar's violet,
                      // and a glowing magenta seam
                      // underneath.
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            Color(0xFFB0247E),
                            Color(0xFF6A1F6E),
                            Color(0xFF2E1450),
                          ],
                          stops: [0, 0.45, 1],
                        ),
                        border: Border(
                          bottom: BorderSide(color: Color(0xCCFF4F9A)),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x66FF4F9A),
                            blurRadius: 10,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      // Matte: flat colour, no gloss.
                      child: DecoratedBox(
                        decoration: const BoxDecoration(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              // The sport's own unit: PERIOD, INNING, QUARTER…
                              Text(
                                c.timingUnitNoun.toUpperCase(),
                                style: const TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 10,
                                  height: 1,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.4,
                                  color: Color(0xB3FFE6F4),
                                ),
                              ),
                              const SizedBox(width: 12),
                              // One segmented control: a dark inset track with
                              // the periods in it; the lit one is a white tab.
                              Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: const Color(0x4D0A0E14),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: const Color(0x2EFFFFFF),
                                  ),
                                ),
                                child: widget.trailing!,
                              ),
                              const Spacer(),
                              // Too much background noise: a warning,
                              // only while the mic is on.
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 250),
                                child: listening && _tooNoisy
                                    ? const _NoiseWarning()
                                    : const SizedBox.shrink(),
                              ),
                              const SizedBox(width: 12),
                              _FirebarWordmark(
                                active: widget.typingActive || listening,
                              ),
                              const SizedBox(width: 10),
                              _StripIconButton(
                                icon: PhosphorIconsBold.gearSix,
                                tooltip: 'Voice settings',
                                onTap: () => unawaited(_openVoiceId()),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      widget.trailing != null ? 6 : 8,
                      14,
                      6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: 50,
                          child: Stack(
                            children: [
                              // The wave runs the whole length of the bar,
                              // behind the chips, while the mic is live.
                              Positioned(
                                left: 58,
                                right: 0,
                                top: 2,
                                bottom: 2,
                                child: IgnorePointer(
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 220),
                                    opacity: listening ? 0.55 : 0,
                                    child: waveRow,
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  mic,
                                  const SizedBox(width: 14),
                                  Expanded(child: widget.typing!),
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    child: fusedPrompt == null
                                        ? const SizedBox(width: 0)
                                        : Padding(
                                            padding:
                                                const EdgeInsets.only(left: 12),
                                            child: fusedPrompt,
                                          ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }),
          ),
        );
      }
      // Phone: Info's navy glass and a blue edge; magenta only while you're
      // in the bar (typing or talking).
      final inBar = listening || widget.typingActive;
      final phoneEdge = inBar
          ? const Color(0xFFFF4F9A).withValues(alpha: 0.6)
          : const Color(0x3394B3DA);
      // The same frosted blue glass as the caption and roster panels
      // (FfPanel): the backdrop blurred, tinted charcoal.
      const panelBase = Color(0xFF18202C); // phone panel charcoal
      const panelTop = Color(0xFF1D2530);
      return _LiveOutline(
        radius: 14,
        lively: inBar,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              if (inBar)
                BoxShadow(
                  color: const Color(0xFFFF4F9A)
                      .withValues(alpha: listening ? 0.20 : 0.14),
                  blurRadius: 26,
                  spreadRadius: -6,
                ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      panelTop.withValues(alpha: 0.50 * FfPanel.tintScale),
                      panelBase.withValues(alpha: 0.68 * FfPanel.tintScale),
                    ],
                    stops: const [0, 0.6],
                  ),
                  border: Border.all(width: 1.2, color: phoneEdge),
                ),
                child: LayoutBuilder(builder: (context, box) {
                  // The wave is only there while the mic is on, and gives way to a
                  // question or a narrow window.
                  // With typing off the wave takes the room the typing would.
                  // Phone: a small wave beside the mic, so you can see it hearing you.
                  // (The phone's Save / Send prompt has its own line.)
                  // Phone: the wave goes inside the typing, in the middle of the bar.
                  final waveInside =
                      widget.compact && widget.typingWithWave != null;
                  final waveW = !listening ||
                          waveInside ||
                          (fusedPrompt != null && !widget.compact)
                      ? 0.0
                      : widget.compact
                          ? 56.0
                          : box.maxWidth < 600
                              ? 0.0
                              : (_typeOn
                                  ? (box.maxWidth * 0.2)
                                      .clamp(90.0, 220.0)
                                      .toDouble()
                                  : box.maxWidth * 0.5);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (waveInside)
                        // Phone: typing centred across the whole bar, the wave the
                        // length of it behind, and the mic over the right end.
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              left: 10,
                              right: 52,
                              top: 6,
                              bottom: 6,
                              child: IgnorePointer(
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 220),
                                  opacity: listening ? 0.55 : 0,
                                  child: waveRow,
                                ),
                              ),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 50),
                              child: widget
                                  .typingWithWave!(const SizedBox.shrink()),
                            ),
                            Positioned(
                              right: 8,
                              child: _error != null
                                  ? _RoundButton(
                                      tooltip: 'Try the mic again',
                                      icon: Icons.refresh_rounded,
                                      color: _red,
                                      onTap: () => unawaited(_startMic()),
                                    )
                                  : _TypeTalkSwitch(
                                      typeOn: _typeOn,
                                      talkOn: !_userPaused,
                                      live: listening,
                                      onType: _toggleType,
                                      onTalk: _toggleTalk,
                                      showType: false,
                                    ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: IgnorePointer(
                                ignoring: !_typeOn,
                                child: widget.typing!,
                              ),
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              width: waveW,
                              height: 30,
                              child: waveW == 0
                                  ? null
                                  : IgnorePointer(
                                      child: RepaintBoundary(
                                        child: CustomPaint(
                                          painter: _BarsPainter(
                                            levels: _levels,
                                            live: listening,
                                            repaint: _levelTick,
                                            idle: const Color(0x00000000),
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                            // Phone: the question gets its own line (no room here).
                            if (fusedPrompt != null && !widget.compact) ...[
                              const SizedBox(width: 8),
                              fusedPrompt,
                            ],
                            const SizedBox(width: 8),
                            if (_error != null)
                              _RoundButton(
                                tooltip: 'Try the mic again',
                                icon: Icons.refresh_rounded,
                                color: _red,
                                onTap: () => unawaited(_startMic()),
                              )
                            else
                              _TypeTalkSwitch(
                                typeOn: _typeOn,
                                talkOn: !_userPaused,
                                live: listening,
                                onType: _toggleType,
                                onTalk: _toggleTalk,
                                // Phone: typing is always on; just the mic.
                                showType: !widget.compact,
                              ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      if (widget.compact)
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: fusedPrompt == null
                              ? const SizedBox(width: double.infinity)
                              : Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(8, 0, 8, 6),
                                  child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: fusedPrompt,
                                    ),
                                  ),
                                ),
                        ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: !showLine || waveInside
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                padding: widget.compact
                                    ? const EdgeInsets.fromLTRB(14, 0, 8, 6)
                                    : const EdgeInsets.fromLTRB(53, 0, 6, 8),
                                child: SizedBox(
                                  height: 22,
                                  child: Row(
                                    children: [
                                      Expanded(child: lineText),
                                      if (micOn && box.maxWidth >= 700) ...[
                                        if (_inputName != null)
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 190),
                                            child: link(
                                              _inputName!,
                                              'Microphone in use — click to change '
                                              'it in Sound settings',
                                              () => unawaited(
                                                VoicePickChannel
                                                    .openSoundSettings(),
                                              ),
                                            ),
                                          ),
                                        link(
                                          voiceId == null
                                              ? 'Set up Voice ID'
                                              : (voiceId.enabled
                                                  ? 'Voice ID on'
                                                  : 'Voice ID off'),
                                          'Voice ID settings',
                                          () => unawaited(_openVoiceId()),
                                          color: voiceId?.enabled == true
                                              ? _pink.withValues(alpha: 0.85)
                                              : null,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                      ),
                      // Phone: the period picker along the bottom of the bar.
                      if (waveInside && widget.trailing != null)
                        _PhoneTitleStrip(
                          picker: widget.trailing!,
                          noisy: listening && _tooNoisy,
                          active: widget.typingActive || listening,
                        ),
                    ],
                  );
                }),
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: _voiceBarGradient,
        border: Border.all(
          width: 1.2,
          color: _askSave
              ? _pink.withValues(alpha: 0.75)
              : (listening
                  ? _violet.withValues(alpha: 0.55)
                  : const Color(0x22F1ECFA)),
        ),
        boxShadow: [
          if (listening)
            BoxShadow(
              color: _violet.withValues(alpha: 0.22),
              blurRadius: 30,
              spreadRadius: -4,
            ),
        ],
      ),
      padding: widget.compact
          ? const EdgeInsets.fromLTRB(8, 6, 10, 6)
          : const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: widget.compact
          // Phone: mic and wave on one line, the words under it, and the
          // question (save / home or away) on its own line so it fits.
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    statusBlock,
                    const SizedBox(width: 10),
                    Expanded(
                      child: listening
                          ? SizedBox(height: 46, child: waveRow)
                          : SizedBox(height: 46, child: heardLine),
                    ),
                    if (voiceId != null) ...[
                      const SizedBox(width: 6),
                      _VoiceIdPill(
                        label: voiceId.enabled ? 'Voice ID' : 'ID off',
                        on: voiceId.enabled,
                        onTap: () => unawaited(_openVoiceId()),
                      ),
                    ],
                  ],
                ),
                if (listening) heardLine,
                if (!speaking && _notes.isNotEmpty) notesLine,
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: prompt == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 2),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: prompt,
                            ),
                          ),
                        ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                topLine,
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(height: 56, child: Center(child: statusBlock)),
                    const SizedBox(width: 12),
                    Expanded(child: waveRow),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: prompt == null
                          ? const SizedBox(width: 0)
                          : Container(
                              height: 56,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.only(left: 12),
                              child: prompt,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                heardLine,
                if (!speaking && _notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  notesLine,
                ],
              ],
            ),
    );
  }
}

/// Superbar's switch: keyboard and mic, each on or off, so the bar can be
/// typed into, talked to, or both. (The panel keeps one of them on.)
class _TypeTalkSwitch extends StatelessWidget {
  const _TypeTalkSwitch({
    required this.typeOn,
    required this.talkOn,
    required this.live,
    required this.onType,
    required this.onTalk,
    this.showType = true,
  });

  /// The keyboard half; without it typing is always on.
  final bool showType;

  final bool typeOn;
  final bool talkOn;

  /// The mic is actually open (red), not just switched on.
  final bool live;
  final VoidCallback onType;
  final VoidCallback onTalk;

  @override
  Widget build(BuildContext context) {
    Widget side(
      IconData icon,
      bool on,
      Color lit,
      String tip,
      VoidCallback onTap,
    ) =>
        Tooltip(
          message: tip,
          child: Material(
            color: on ? lit.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 36,
                height: 30,
                child: Icon(
                  icon,
                  size: 18,
                  color: on
                      ? lit
                      : showType
                          ? const Color(0x73F1ECFA)
                          : const Color(0xFFC3D2E2),
                ),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0x0FF1ECFA),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showType) ...[
            side(
              Icons.keyboard_alt_outlined,
              typeOn,
              FfTokens.firebar,
              typeOn
                  ? (talkOn
                      ? 'Typing on — click to talk only'
                      : 'Typing on — click to switch to talking')
                  : 'Typing off — click to type as well',
              onType,
            ),
            const SizedBox(width: 2),
          ],
          side(
            talkOn ? Icons.mic_rounded : Icons.mic_none_rounded,
            talkOn,
            live ? _onAirRed : const Color(0xFFB08CFF),
            talkOn
                ? (typeOn
                    ? 'Mic on — click to type only  ⌘T'
                    : 'Mic on — click to switch to typing  ⌘T')
                : 'Mic off — click to talk as well  ⌘T',
            onTalk,
          ),
        ],
      ),
    );
  }
}

/// On-air red, like the lamp over a studio door.
const _onAirRed = Color(0xFFFF3B30);

/// The Voice Bar's deep violet ground, shared by the Firebar's type-or-talk
/// bar.
const _voiceBarGradient = LinearGradient(
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
  colors: [Color(0xEB1A1030), Color(0xEB120B20), Color(0xEB22102A)],
);

/// The mic: pulses red while live, still and grey while off.
class _MicButton extends StatefulWidget {
  const _MicButton({
    required this.live,
    required this.tooltip,
    required this.onTap,
  });

  final bool live;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _MicButton old) {
    super.didUpdateWidget(old);
    if (old.live != widget.live) _sync();
  }

  void _sync() {
    if (widget.live) {
      _pulse.repeat();
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: widget.live
          ? _onAirRed.withValues(alpha: 0.22)
          : const Color(0x1AF1ECFA),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: widget.onTap,
        child: SizedBox(
          width: 46,
          height: 46,
          child: Icon(
            widget.live ? Icons.mic_rounded : Icons.mic_off_rounded,
            size: 26,
            color: widget.live ? Colors.white : const Color(0x80F1ECFA),
          ),
        ),
      ),
    );
    return Tooltip(
      message: widget.tooltip,
      child: !widget.live
          ? button
          : AnimatedBuilder(
              animation: _pulse,
              child: button,
              builder: (context, child) {
                // A ring that grows out from the mic and fades.
                final ring = _pulse.value;
                // Fixed 46×46 footprint: the ring draws outside it, so
                // nothing beside the mic moves.
                return SizedBox(
                  width: 46,
                  height: 46,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      IgnorePointer(
                        child: OverflowBox(
                          maxWidth: 70,
                          maxHeight: 70,
                          child: Container(
                            width: 46 + 20 * ring,
                            height: 46 + 20 * ring,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: 2,
                                color: _onAirRed.withValues(
                                  alpha: 0.75 * (1 - ring),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      child!,
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// A heard word that wasn't used: shows with a red ✗, then falls away and
/// the line closes up.
class _DumpWord extends StatefulWidget {
  const _DumpWord({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_DumpWord> createState() => _DumpWordState();
}

class _DumpWordState extends State<_DumpWord>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  Timer? _hold;

  @override
  void initState() {
    super.initState();
    // Long enough to read the ✗.
    _hold = Timer(const Duration(milliseconds: 900), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        // First it falls and fades, then its space closes.
        final fall = Curves.easeIn.transform((_c.value / 0.6).clamp(0.0, 1.0));
        final close = Curves.easeInOut
            .transform(((_c.value - 0.45) / 0.55).clamp(0.0, 1.0));
        return ClipRect(
          clipper: _NoVerticalClip(),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1 - close,
            child: Opacity(
              opacity: 1 - fall,
              child: Transform.translate(
                offset: Offset(0, 16 * fall),
                child: Transform.rotate(angle: 0.12 * fall, child: child),
              ),
            ),
          ),
        );
      },
      child: Text.rich(
        TextSpan(
          text: widget.text,
          children: const [
            TextSpan(
              text: '✗',
              style: TextStyle(
                color: _VoiceLivePanelState._red,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        style: widget.style,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

/// Clips left and right only, so the word can fall below its line.
class _NoVerticalClip extends CustomClipper<Rect> {
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -40, size.width, size.height + 40);

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) => false;
}

/// "#22 — home or away?" for a number worn on both teams.
class _SidePrompt extends StatelessWidget {
  const _SidePrompt({
    required this.number,
    required this.home,
    required this.away,
    required this.onPick,
    required this.onCancel,
  });

  final int number;
  final String home;
  final String away;
  final ValueChanged<bool> onPick;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    const violet = _VoiceLivePanelState._violet;
    const ink = Color(0xFFF1ECFA);
    Widget button(String top, String team, VoidCallback onTap) => Material(
          color: violet.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Text(
                team.trim().isEmpty ? top : '$top · ${team.trim()}',
                maxLines: 1,
                style: const TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  height: 1,
                  color: ink,
                ),
              ),
            ),
          ),
        );
    return Tooltip(
      message: 'Say “home” or “away” (or the team name)',
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 5, 5),
        decoration: BoxDecoration(
          color: violet.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: violet.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '#$number — home or away?',
              style: const TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            const SizedBox(width: 8),
            button('Home', home, () => onPick(true)),
            const SizedBox(width: 5),
            button('Away', away, () => onPick(false)),
            const SizedBox(width: 2),
            IconButton(
              onPressed: onCancel,
              tooltip: 'Never mind',
              visualDensity: VisualDensity.compact,
              iconSize: 15,
              color: ink.withValues(alpha: 0.6),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// A little clipboard that shows a caption is copied; hover to read it,
/// click to paste it onto this photo.
class _ClipboardBadge extends StatelessWidget {
  const _ClipboardBadge({super.key, required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF3DD68C);
    return Tooltip(
      richMessage: TextSpan(
        children: [
          const TextSpan(
            text: 'Copied — say “paste” or click\n',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(text: text),
        ],
      ),
      constraints: const BoxConstraints(maxWidth: 420),
      waitDuration: const Duration(milliseconds: 150),
      // Pops in when something new is copied.
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1.5, end: 1),
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: Material(
          color: ink.withValues(alpha: 0.14),
          shape: StadiumBorder(
            side: BorderSide(color: ink.withValues(alpha: 0.45)),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Icon(Icons.content_paste_rounded, size: 14, color: ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// A phrase you can say, as a quiet pill (clicking it does the same).
class _SayHint extends StatelessWidget {
  const _SayHint({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: Text(
          '“$label”',
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            height: 1.1,
            color: Color(0xA6F1ECFA),
          ),
        ),
      ),
    );
  }
}

class _VoiceIdPill extends StatelessWidget {
  const _VoiceIdPill({
    required this.label,
    required this.on,
    required this.onTap,
    this.icon,
    this.tooltip = 'Voice ID settings',
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final IconData? icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    const pink = _VoiceLivePanelState._pink;
    final ink = on ? pink : const Color(0x99F1ECFA);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: on ? pink.withValues(alpha: 0.12) : const Color(0x14F1ECFA),
        shape: StadiumBorder(
          side: BorderSide(color: ink.withValues(alpha: 0.35)),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 12, color: ink),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ink,
                      height: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  /// Icon colour (lit); default is the plain ink.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x1AF1ECFA),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child:
                Icon(icon, size: 18, color: color ?? const Color(0xFFF1ECFA)),
          ),
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({
    required this.active,
    required this.color,
    required this.tick,
  });

  final bool active;
  final Color color;
  final Animation<double> tick;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tick,
      builder: (context, _) {
        final glow =
            active ? 0.5 + 0.5 * math.sin(tick.value * math.pi * 2) : 0.0;
        return Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: active
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.35 + 0.45 * glow),
                      blurRadius: 4 + 8 * glow,
                    ),
                  ]
                : null,
          ),
        );
      },
    );
  }
}

/// A sound meter: one bar per recent level, newest on the right, scrolling
/// left; each bar grows up and down from the middle with your voice.
class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.levels,
    required this.live,
    required Listenable repaint,
    required this.idle,
  }) : super(repaint: repaint);

  /// Shared, updated in place (oldest first).
  final List<double> levels;
  final bool live;
  final Color idle;

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty || size.width <= 0) return;
    const gap = 2.5;
    const barW = 4.0;
    // As many bars as fit; the newest levels, right-aligned.
    final n = ((size.width + gap) / (barW + gap)).floor().clamp(1, 400);
    final mid = size.height / 2;
    final rect = Offset.zero & size;
    // Violet → magenta → hot pink, newest (right) hottest.
    final shader = const LinearGradient(
      colors: [
        Color(0xFF6E56CF),
        _VoiceLivePanelState._violet,
        _VoiceLivePanelState._pink,
        Color(0xFFFF6B9A),
      ],
      stops: [0, 0.45, 0.85, 1],
    ).createShader(rect);
    final total = n * barW + (n - 1) * gap;
    final x0 = size.width - total;
    final bars = <RRect>[];
    final heights = <double>[];
    for (var i = 0; i < n; i++) {
      // Bar i shows level (n - 1 - i) steps back from the newest.
      final idx = levels.length - n + i;
      final level = live && idx >= 0 ? levels[idx] : 0.0;
      final h = math.max(barW, level * size.height);
      heights.add(level);
      bars.add(RRect.fromRectAndRadius(
        Rect.fromLTWH(x0 + i * (barW + gap), mid - h / 2, barW, h),
        const Radius.circular(barW / 2),
      ));
    }
    if (!live) {
      final p = Paint()..color = idle;
      for (final r in bars) {
        canvas.drawRRect(r, p);
      }
      return;
    }
    // Soft glow under the loud bars.
    final glow = Paint()
      ..shader = shader
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    for (var i = 0; i < bars.length; i++) {
      if (heights[i] > 0.1) canvas.drawRRect(bars[i], glow);
    }
    // The bars, older ones fading out to the left.
    canvas.saveLayer(rect, Paint());
    final fill = Paint()..shader = shader;
    for (final r in bars) {
      canvas.drawRRect(r, fill);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          colors: [Color(0x00000000), Color(0x99000000), Color(0xFF000000)],
          stops: [0, 0.35, 1],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      old.live != live || old.idle != idle || old.levels != levels;
}

class _SavePrompt extends StatelessWidget {
  const _SavePrompt({
    required this.tokens,
    required this.ink,
    required this.canSend,
    required this.onSave,
    required this.onSend,
    required this.onNotYet,
    this.bare = false,
  });

  /// Superbar: just the buttons, no "SAY" label or tray around them.
  final bool bare;

  final FfTokens tokens;
  final Color ink;
  final bool canSend;
  final VoidCallback onSave;
  final VoidCallback onSend;
  final VoidCallback onNotYet;

  @override
  Widget build(BuildContext context) {
    // Magenta, not green: the Voice Bar's accent.
    const green = _VoiceLivePanelState._pink;
    // The words to say, as quiet pills: Save leads in magenta, the rest ghost.
    Widget word(String label, VoidCallback onTap, {bool primary = false}) {
      final fg = primary ? green : ink.withValues(alpha: 0.82);
      return Material(
        color: primary
            ? green.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.04),
        shape: StadiumBorder(
          side: BorderSide(
            color: primary
                ? green.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: primary ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: -0.1,
                height: 1,
                color: fg,
              ),
            ),
          ),
        ),
      );
    }

    if (bare) {
      return Tooltip(
        message: 'Press ⏎ or say “save” to save and go to the next photo'
            '${canSend ? ' · “send” saves and FTPs' : ''}',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            word('Save  ⏎', onSave, primary: true),
            if (canSend) ...[
              const SizedBox(width: 5),
              word('Send', onSend),
            ],
            const SizedBox(width: 2),
            IconButton(
              tooltip: 'Not yet',
              onPressed: onNotYet,
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              color: ink.withValues(alpha: 0.5),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      );
    }
    return Tooltip(
      message: 'Say “save” or press ⏎ to save and go to the next photo'
          '${canSend ? ' · “send” saves and FTPs' : ''}',
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 5, 5, 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'SAY',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
                height: 1,
                color: ink.withValues(alpha: 0.45),
              ),
            ),
            const SizedBox(width: 10),
            word('Save', onSave, primary: true),
            if (canSend) ...[
              const SizedBox(width: 5),
              word('Send', onSend),
            ],
            const SizedBox(width: 5),
            word('Not yet', onNotYet),
          ],
        ),
      ),
    );
  }
}

/// The Firebar's mark for its top strip: a hot flame and an italic
/// FIREBAR wordmark, both in a white-to-pink fire gradient.
class _FirebarWordmark extends StatefulWidget {
  const _FirebarWordmark({
    this.active = false,
    this.flameOnly = false,
    this.restBlue = false,
  });

  /// Phone: a blue flame until you're in the bar, then magenta.
  final bool restBlue;

  /// Phone: just the flame, no FIREBAR word.
  final bool flameOnly;

  /// You're in the bar (typing or talking): the flame lights up and
  /// flickers gently.
  final bool active;

  @override
  State<_FirebarWordmark> createState() => _FirebarWordmarkState();
}

class _FirebarWordmarkState extends State<_FirebarWordmark>
    with TickerProviderStateMixin {
  static const _fire = LinearGradient(
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
    colors: [Color(0xFFFF8A3D), Color(0xFFFF4F9A), Color(0xFFFFD6EC)],
    stops: [0, 0.55, 1],
  );

  /// Steady flicker while active.
  late final AnimationController _flicker = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  /// A little flare up when you click in.
  late final AnimationController _ignite = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  /// Eases the lit look in and out.
  late final AnimationController _lit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _lit.value = 1;
      _flicker.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _FirebarWordmark old) {
    super.didUpdateWidget(old);
    if (widget.active == old.active) return;
    if (widget.active) {
      _lit.forward();
      _ignite.forward(from: 0);
      _flicker.repeat();
    } else {
      _lit.reverse();
      _flicker.stop();
    }
  }

  @override
  void dispose() {
    _flicker.dispose();
    _ignite.dispose();
    _lit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_flicker, _ignite, _lit]),
      builder: (context, _) {
        final lit = Curves.easeOut.transform(_lit.value);
        final t = _flicker.value * 2 * math.pi;
        // Two out-of-step waves, so the flicker never looks like a loop.
        final wobble = (math.sin(t) * 0.6 + math.sin(t * 2.3 + 1.1) * 0.4);
        final flare =
            math.sin(_ignite.value * math.pi) * (1 - _ignite.value * 0.3);
        final scaleY = 1 + lit * 0.05 * wobble + 0.18 * flare;
        final scaleX = 1 - lit * 0.02 * wobble + 0.08 * flare;
        final tilt = lit * 0.045 * math.sin(t * 1.3 + 0.4);
        final glow = 0.4 + lit * (0.25 + 0.12 * wobble) + 0.4 * flare;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The flame in solid magenta, with a soft glow; it flickers
            // from its base while you're in the bar.
            Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..rotateZ(tilt)
                ..scaleByDouble(scaleX, scaleY, 1, 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: (widget.restBlue
                              ? Color.lerp(
                                  const Color(0xFF5A9BD8),
                                  const Color(0xFFFF2E9A),
                                  lit,
                                )!
                              : const Color(0xFFFF2E9A))
                          .withValues(alpha: glow.clamp(0.0, 1.0)),
                      blurRadius: 8 + 6 * lit,
                    ),
                  ],
                  shape: BoxShape.circle,
                ),
                child: PhosphorIcon(
                  PhosphorIconsFill.fire,
                  size: 17,
                  color: Color.lerp(
                    widget.restBlue
                        ? Color.lerp(
                            const Color(0xFF7FB6EA),
                            const Color(0xFFFF2E9A),
                            lit,
                          )!
                        : const Color(0xFFFF2E9A),
                    const Color(0xFFFF5CB8),
                    lit * (0.5 + 0.5 * wobble),
                  ),
                ),
              ),
            ),
            if (!widget.flameOnly) const SizedBox(width: 4),
            if (!widget.flameOnly)
              Opacity(
                opacity: 0.85 + 0.15 * lit,
                child: ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (r) => _fire.createShader(r),
                  child: const Text(
                    'FIREBAR',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      letterSpacing: 1.6,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A small round glass button on the Firebar's top strip.
class _StripIconButton extends StatefulWidget {
  const _StripIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_StripIconButton> createState() => _StripIconButtonState();
}

class _StripIconButtonState extends State<_StripIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _hover ? const Color(0x33FFFFFF) : const Color(0x1AFFFFFF),
              border: Border.all(color: const Color(0x33FFFFFF)),
            ),
            child: PhosphorIcon(
              widget.icon,
              size: 15,
              color: _hover ? Colors.white : const Color(0xD9FFE6F4),
            ),
          ),
        ),
      ),
    );
  }
}

/// Brings a bar's outline to life: two faint white lines wander round the
/// border, each on its own: their own speed, now and then easing to a stop
/// and heading back the other way. The rim breathes faintly.
/// [lively] (talking or typing) speeds them up a little.
class _LiveOutline extends StatefulWidget {
  const _LiveOutline({
    required this.child,
    required this.radius,
    this.lively = false,
  });

  final Widget child;
  final double radius;
  final bool lively;

  @override
  State<_LiveOutline> createState() => _LiveOutlineState();
}

/// One wandering line: where it is round the border (turns), how fast and
/// which way it's going, and when it next changes its mind.
class _Streak {
  _Streak(this.pos, this.vel, this.target, this.nextTurn, this.length);

  double pos;
  double vel;
  double target;
  double nextTurn;

  /// Tail length, as a share of the usual (0.7…1.3).
  final double length;
}

class _LiveOutlineState extends State<_LiveOutline>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  )..repeat();

  final math.Random _rnd = math.Random();
  late final List<_Streak> _streaks = [
    for (var i = 0; i < 2; i++)
      _Streak(
        _rnd.nextDouble(),
        0,
        _pickSpeed(),
        2 + _rnd.nextDouble() * 10,
        0.7 + _rnd.nextDouble() * 0.6,
      ),
  ];
  double _clock = 0;
  double _breath = 0;
  double _energy = 0;
  Duration _last = Duration.zero;

  /// A lap in roughly 30–60 s, either way round (a bit more often forward).
  double _pickSpeed() {
    final lap = 30 + _rnd.nextDouble() * 30;
    final dir = _rnd.nextDouble() < 0.7 ? 1.0 : -1.0;
    return dir / lap;
  }

  void _step(double dt) {
    _clock += dt;
    final boost = 1 + 0.4 * _energy;
    for (final s in _streaks) {
      if (_clock >= s.nextTurn) {
        // Change its mind: a new pace, and maybe the other way round.
        s.target = _rnd.nextDouble() < 0.35
            ? -s.target.sign / (30 + _rnd.nextDouble() * 30)
            : _pickSpeed();
        s.nextTurn = _clock + 6 + _rnd.nextDouble() * 14;
      }
      // Ease toward it, so a reversal slows, stops and sets off again.
      s.vel += (s.target - s.vel) * math.min(1.0, dt * 0.6);
      s.pos = (s.pos + s.vel * boost * dt) % 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final now = _c.lastElapsedDuration ?? Duration.zero;
        var dt = (now - _last).inMicroseconds / 1e6;
        _last = now;
        if (dt <= 0 || dt > 0.1) dt = 1 / 60;
        final target = widget.lively ? 1.0 : 0.0;
        _energy += (target - _energy) * math.min(1.0, dt * 4);
        _breath = (_breath + dt / 6) % 1;
        _step(dt);
        return CustomPaint(
          foregroundPainter: _LiveOutlinePainter(
            streaks: [
              for (final s in _streaks)
                (pos: s.pos, vel: s.vel, length: s.length),
            ],
            breath: _breath,
            energy: _energy,
            radius: widget.radius,
          ),
          child: child,
        );
      },
    );
  }
}

class _LiveOutlinePainter extends CustomPainter {
  _LiveOutlinePainter({
    required this.streaks,
    required this.breath,
    required this.energy,
    required this.radius,
  });

  final List<({double pos, double vel, double length})> streaks;
  final double breath;
  final double energy;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.6),
      Radius.circular(radius),
    );
    const white = Color(0xFFFFFFFF);
    Color w(double a) => white.withValues(alpha: a);
    // Measured along the border, so the lines keep one speed and length
    // on the long edges and round the corners alike.
    final metric = (Path()..addRRect(rrect)).computeMetrics().first;
    final total = metric.length;
    const steps = 14;
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    Iterable<Path> span(double from, double to) sync* {
      // [from, to] along the border, wrapping past the start.
      final len = (to - from).abs();
      from %= total;
      to = from + len;
      if (to <= total) {
        yield metric.extractPath(from, to);
      } else {
        yield metric.extractPath(from, total);
        yield metric.extractPath(0, to - total);
      }
    }

    for (final st in streaks) {
      final head = st.pos * total;
      // The tail trails behind the way it's moving; a line that's nearly
      // stopped (mid-reversal) shrinks and dims.
      final speed = (st.vel.abs() * 45).clamp(0.0, 1.0);
      final dir = st.vel >= 0 ? 1.0 : -1.0;
      final tailLen = (60.0 + 30.0 * energy) * st.length * (0.3 + 0.7 * speed);
      final fade = 0.4 + 0.6 * speed;
      for (var i = 0; i < steps; i++) {
        final f0 = i / steps;
        final f1 = (i + 1) / steps;
        final a = math.pow(f1, 2.2).toDouble() * fade;
        final p0 = head - dir * tailLen * (1 - f0);
        final p1 = head - dir * tailLen * (1 - f1) + dir * 0.5;
        for (final p
            in span(math.min(p0, p1) + total, math.max(p0, p1) + total)) {
          canvas.drawPath(p, glow..color = w(0.04 * a));
          canvas.drawPath(p, line..color = w((0.12 + 0.04 * energy) * a));
        }
      }
    }
    // The whole rim breathes faintly.
    final pulse = 0.5 - 0.5 * math.cos(breath * 2 * math.pi);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = w(0.01 + 0.015 * pulse),
    );
  }

  @override
  bool shouldRepaint(_LiveOutlinePainter old) => true;
}

/// "Noisy room" pill for the Firebar's top strip.
class _NoiseWarning extends StatelessWidget {
  const _NoiseWarning();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Lots of background noise (music or crowd). '
          'Music and crowd are tuned out, but speak close to the mic '
          'so your words come through.',
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0x33F5A524),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x99F5A524)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PhosphorIcon(
              PhosphorIconsFill.warning,
              size: 13,
              color: const Color(0xFFF5A524),
            ),
            const SizedBox(width: 6),
            const Text(
              'Noisy — speak close to the mic',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1,
                color: Color(0xFFFFD58A),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Phone Firebar's period strip, along the bottom of the bar: the desktop's
/// magenta strip, slimmer, with the period picker and the flame.
/// Tells the period picker in the phone's strip whether the bar is at rest
/// (blue) or in use (magenta).
class FirebarStripTone extends InheritedWidget {
  const FirebarStripTone({super.key, required this.rest, required super.child});

  final bool rest;

  static bool restOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FirebarStripTone>()?.rest ??
      false;

  /// True inside the phone's strip, where the picker is finger-sized.
  static bool isIn(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FirebarStripTone>() != null;

  @override
  bool updateShouldNotify(FirebarStripTone old) => old.rest != rest;
}

class _PhoneTitleStrip extends StatelessWidget {
  const _PhoneTitleStrip({
    required this.picker,
    required this.noisy,
    required this.active,
  });

  final Widget picker;
  final bool noisy;
  final bool active;

  static const _magenta = [
    Color(0xFFB0247E),
    Color(0xFF6A1F6E),
    Color(0xFF2E1450),
  ];

  /// Resting: midnight, like the phone's panels; magenta only once
  /// you're in the bar.
  static const _blue = [
    Color(0xFF1E2630),
    Color(0xFF171E28),
    Color(0xFF10161E),
  ];

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: active ? 1 : 0),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      builder: (context, t, child) => Container(
        height: 44,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              for (var i = 0; i < 3; i++) Color.lerp(_blue[i], _magenta[i], t)!,
            ],
            stops: const [0, 0.45, 1],
          ),
          border: Border(
            top: BorderSide(
              color: Color.lerp(
                const Color(0x2694B3DA),
                const Color(0xCCFF4F9A),
                t,
              )!,
            ),
          ),
        ),
        child: child,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: const Color(0x4D0A0E14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0x2EFFFFFF)),
                    ),
                    child: FirebarStripTone(rest: !active, child: picker),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Too noisy: just the warning sign (no room for words).
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: noisy
                  ? const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: Tooltip(
                        message: 'Noisy — speak close to the mic',
                        child: Icon(
                          Icons.warning_rounded,
                          size: 18,
                          color: Color(0xFFF5A524),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            _FirebarWordmark(active: active, flameOnly: true, restBlue: true),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
