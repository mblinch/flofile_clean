import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/voice_pick_channel.dart';
import '../../../services/voice_print.dart';
import '../../../theme/ff_tokens.dart';

/// Voice ID: read a few lines so the Voice Bar learns your voice, then test
/// it and choose how strict it is. With a voiceprint saved, the Voice Bar
/// ignores phrases that don't sound like you.
class VoiceIdDialog extends StatefulWidget {
  const VoiceIdDialog({super.key, this.hints = const []});

  /// Roster names / verbs, so the recognizer hears setup lines well.
  final List<String> hints;

  static Future<void> show(BuildContext context,
      {List<String> hints = const []}) async {
    await VoicePrintStore.load();
    if (!context.mounted) return;
    VoicePickChannel.borrowed.value = true;
    try {
      await showDialog<void>(
        context: context,
        barrierColor: const Color(0xCC07040D),
        builder: (_) => VoiceIdDialog(hints: hints),
      );
    } finally {
      VoicePickChannel.borrowed.value = false;
    }
  }

  @override
  State<VoiceIdDialog> createState() => _VoiceIdDialogState();
}

enum _Step { intro, room, reading, home }

class _VoiceIdDialogState extends State<VoiceIdDialog> {
  static const _ink = Color(0xFFF1ECFA);
  static const _violet = Color(0xFF9B6BFF);
  static const _pink = Color(0xFFFF4F9A);
  static const _green = Color(0xFF3DD68C);
  static const _amber = Color(0xFFF5A524);
  static const _red = Color(0xFFE5484D);

  /// Everyday sentences to read; each setup picks [_lineCount] at random.
  /// A mix of sounds (vowels, s / sh / th, b / p, r / l) so the voiceprint
  /// covers the whole voice.
  static const _pool = [
    'The coffee shop on the corner opens early on Sundays.',
    'She packed a warm sweater and two pairs of socks.',
    'We missed the bus, so we walked home in the rain.',
    'A small boat drifted slowly across the quiet lake.',
    'Please leave the keys on the table by the door.',
    'The kids built a tall snowman in the backyard.',
    'His old truck makes a strange noise in the morning.',
    'They planted tomatoes and peppers along the fence.',
    'The library stays open late on Thursday nights.',
    'I think the movie starts at a quarter past seven.',
    'Fresh bread smells wonderful when it comes out of the oven.',
    'The train was crowded, but we found two seats.',
    'My neighbour’s dog barks whenever the mail arrives.',
    'We watched the sun go down behind the mountains.',
    'Turn left at the lights and park behind the bank.',
    'The soup needs a little more salt and pepper.',
    'Thick fog rolled in from the harbour after dinner.',
    'She laughed so hard that she spilled her juice.',
    'Bring an umbrella, because the sky looks grey.',
    'The museum has a new show about ancient ships.',
    'Three birds sat on the wire outside my window.',
    'He fixed the squeaky chair with a single screw.',
    'Our flight was delayed for nearly two hours.',
    'The garden looks bright and green after the storm.',
  ];
  static const _lineCount = 7;
  List<String> _lines = _pickLines();

  static List<String> _pickLines() =>
      (List.of(_pool)..shuffle(math.Random())).take(_lineCount).toList();

  /// Speech needed from one line (10 ms frames).
  static const _minLineFrames = 60;

  // Room check.
  static const _roomSeconds = 3;
  final List<double> _roomLevels = [];
  bool _roomMeasuring = false;
  bool _roomTalk = false;
  int _roomLeft = _roomSeconds;
  Timer? _roomTimer;

  /// Room loudness 0…1 (same scale as the mic level), once measured.
  double? _roomLevel;

  /// Pieces of the current line (Apple can end listening mid-line).
  final List<VoiceUtterance> _pieces = [];

  late _Step _step =
      VoicePrintStore.profile.value == null ? _Step.intro : _Step.home;

  // Reading.
  int _line = 0;
  final List<List<double>> _samples = [];
  final List<int> _frames = [];
  String? _lineNote;

  // Mic.
  bool _micOn = false;
  bool _continuous = false;
  String _partial = '';
  double _level = 0;
  Timer? _pauseTimer;
  String? _error;
  StreamSubscription<String>? _partialSub;
  StreamSubscription<VoiceUtterance>? _endedSub;
  StreamSubscription<double>? _levelSub;

  // Testing.
  String? _testHeard;
  VoiceMatch? _testMatch;

  @override
  void initState() {
    super.initState();
    _partialSub = VoicePickChannel.partials.listen(_onPartial);
    _endedSub = VoicePickChannel.endedUtterances.listen(_onEnded);
    _levelSub = VoicePickChannel.levels.listen((v) {
      if (!mounted || !_micOn) return;
      if (_step == _Step.room && _roomMeasuring) _roomLevels.add(v);
      setState(() => _level = v > _level ? v : _level * 0.6 + v * 0.4);
    });
    if (_step == _Step.home) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startTest());
    }
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _roomTimer?.cancel();
    _partialSub?.cancel();
    _endedSub?.cancel();
    _levelSub?.cancel();
    if (_micOn) unawaited(VoicePickChannel.cancel());
    super.dispose();
  }

  // ---------------------------------------------------------------- mic

  Future<bool> _openMic({required bool continuous}) async {
    await _closeMic();
    try {
      await VoicePickChannel.start(hints: widget.hints, continuous: continuous);
      if (!mounted) {
        unawaited(VoicePickChannel.cancel());
        return false;
      }
      setState(() {
        _micOn = true;
        _continuous = continuous;
        _partial = '';
        _error = null;
      });
      return true;
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _error = e.message ?? 'Could not start the microphone');
      }
      return false;
    }
  }

  Future<void> _closeMic() async {
    _pauseTimer?.cancel();
    if (!_micOn) return;
    _micOn = false;
    _level = 0;
    await VoicePickChannel.cancel();
  }

  void _onPartial(String text) {
    if (!mounted || !_micOn) return;
    if (_step == _Step.room) {
      // Talking during the room check counts as noise.
      if (text.trim().isNotEmpty && _roomMeasuring) _roomTalk = true;
      return;
    }
    setState(() => _partial = text);
    _pauseTimer?.cancel();
    if (text.trim().isEmpty) return;
    if (_step == _Step.reading) {
      // Done once most of the line is in and they've paused.
      final want = _words(_lines[_line]).length;
      final heard = [for (final p in _pieces) p.text, text].join(' ');
      if (_words(heard).length >= (want * 0.6).ceil()) {
        _pauseTimer = Timer(const Duration(milliseconds: 1100), _finishLine);
      }
    } else if (_step == _Step.home) {
      _pauseTimer = Timer(const Duration(milliseconds: 900), _flushTest);
    }
  }

  void _onEnded(VoiceUtterance u) {
    if (!mounted || !_micOn) return;
    _pauseTimer?.cancel();
    if (_step == _Step.home && _continuous) _showTest(u);
    if (_step == _Step.reading) {
      // Apple closed this piece; listening carries on. Keep its voice.
      _pieces.add(u);
      final want = _words(_lines[_line]).length;
      final heard = [for (final p in _pieces) p.text].join(' ');
      if (_words(heard).length >= (want * 0.6).ceil()) {
        _pauseTimer = Timer(const Duration(milliseconds: 900), _finishLine);
      }
    }
  }

  /// One voiceprint from the pieces of a line (frame-weighted means, pooled
  /// spreads).
  static VoiceUtterance _combine(List<VoiceUtterance> parts) {
    final usable = [
      for (final p in parts)
        if (p.frames > 0 && p.print.isNotEmpty) p
    ];
    if (usable.isEmpty) return const VoiceUtterance('');
    if (usable.length == 1) return usable.first;
    final dims = usable.first.print.length ~/ 2;
    final total = usable.fold<int>(0, (a, p) => a + p.frames);
    final mean = List<double>.filled(dims, 0);
    for (final p in usable) {
      for (var d = 0; d < dims; d++) {
        mean[d] += p.print[d] * p.frames / total;
      }
    }
    final sd = List<double>.filled(dims, 0);
    for (final p in usable) {
      for (var d = 0; d < dims; d++) {
        final s = p.print[dims + d];
        final diff = p.print[d] - mean[d];
        sd[d] += (s * s + diff * diff) * p.frames / total;
      }
    }
    return VoiceUtterance(
      usable.map((p) => p.text).join(' '),
      print: [...mean, for (final v in sd) math.sqrt(v)],
      frames: total,
    );
  }

  static List<String> _words(String s) => s
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();

  // --------------------------------------------------------- room check

  /// Listen to the room in silence for a few seconds before reading.
  Future<void> _checkRoom() async {
    _roomTimer?.cancel();
    setState(() {
      _step = _Step.room;
      _roomLevels.clear();
      _roomLevel = null;
      _roomTalk = false;
      _roomLeft = _roomSeconds;
      _roomMeasuring = false;
    });
    if (!await _openMic(continuous: true)) return;
    // Let the mic settle before measuring.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _step != _Step.room) return;
    _roomMeasuring = true;
    _roomTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _roomLeft--);
      if (_roomLeft > 0) return;
      t.cancel();
      _roomMeasuring = false;
      final levels = [..._roomLevels]..sort();
      // Typical level (median) — a single cough doesn't fail the room.
      final room = levels.isEmpty ? 0.0 : levels[levels.length ~/ 2];
      setState(() => _roomLevel = room);
      unawaited(_closeMic());
      if (_roomVerdict == _RoomVerdict.quiet) {
        Timer(const Duration(milliseconds: 900), () {
          if (mounted && _step == _Step.room) unawaited(_beginReading());
        });
      }
    });
  }

  _RoomVerdict? get _roomVerdict {
    final room = _roomLevel;
    if (room == null) return null;
    if (_roomTalk || room >= 0.38) return _RoomVerdict.noisy;
    if (room >= 0.2) return _RoomVerdict.some;
    return _RoomVerdict.quiet;
  }

  // ------------------------------------------------------------ reading

  Future<void> _beginReading() async {
    setState(() {
      _step = _Step.reading;
      _lines = _pickLines();
      _line = 0;
      _samples.clear();
      _frames.clear();
      _pieces.clear();
      _lineNote = null;
    });
    await _openMic(continuous: true);
  }

  Future<void> _finishLine() async {
    if (!_micOn || _step != _Step.reading) return;
    _pauseTimer?.cancel();
    _micOn = false;
    try {
      _pieces.add(await VoicePickChannel.stopUtterance());
    } on PlatformException {
      // Keep what's already in.
    }
    final u = _combine(_pieces);
    _pieces.clear();
    debugPrint('Voice ID line: ${u.frames} speech frames, “${u.text}”');
    if (!mounted) return;
    if (u.frames < _minLineFrames || u.print.isEmpty) {
      setState(() {
        _lineNote =
            'Didn’t catch enough of that — read it again, a little louder.';
        _partial = '';
      });
      await _openMic(continuous: true);
      return;
    }
    _samples.add(u.print);
    _frames.add(u.frames);
    if (_line + 1 < _lines.length) {
      setState(() {
        _line++;
        _lineNote = null;
        _partial = '';
      });
      await _openMic(continuous: true);
      return;
    }
    final old = VoicePrintStore.profile.value;
    await VoicePrintStore.save(VoicePrintProfile(
      samples: List.of(_samples),
      sampleFrames: List.of(_frames),
      strictness: old?.strictness ?? VoiceIdStrictness.normal,
    ));
    if (!mounted) return;
    setState(() {
      _step = _Step.home;
      _testHeard = null;
      _testMatch = null;
    });
    await _startTest();
  }

  Future<void> _skipLine() async {
    // Moves on without this line (needs enough lines in the end).
    await _closeMic();
    _pieces.clear();
    if (!mounted) return;
    final left = _lines.length - _line - 1;
    if (_samples.length + left < VoicePrintProfile.minSamples) {
      setState(() => _lineNote =
          'Need at least ${VoicePrintProfile.minSamples} lines — please read this one.');
      await _openMic(continuous: true);
      return;
    }
    if (left == 0) {
      await _finishWithWhatWeHave();
      return;
    }
    setState(() {
      _line++;
      _lineNote = null;
      _partial = '';
    });
    await _openMic(continuous: true);
  }

  Future<void> _finishWithWhatWeHave() async {
    final old = VoicePrintStore.profile.value;
    await VoicePrintStore.save(VoicePrintProfile(
      samples: List.of(_samples),
      sampleFrames: List.of(_frames),
      strictness: old?.strictness ?? VoiceIdStrictness.normal,
    ));
    if (!mounted) return;
    setState(() => _step = _Step.home);
    await _startTest();
  }

  // -------------------------------------------------------------- test

  Future<void> _startTest() async {
    await _openMic(continuous: true);
  }

  Future<void> _flushTest() async {
    if (!_micOn || !_continuous) return;
    VoiceUtterance u;
    try {
      u = await VoicePickChannel.flushUtterance();
    } on PlatformException {
      return;
    }
    _showTest(u);
  }

  void _showTest(VoiceUtterance u) {
    if (!mounted || u.text.trim().isEmpty) return;
    final profile = VoicePrintStore.profile.value;
    setState(() {
      _partial = '';
      _testHeard = u.text.trim();
      _testMatch = profile?.match(u.print, u.frames);
    });
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1C1033), Color(0xFF120B20), Color(0xFF26102C)],
            ),
            border: Border.all(color: _violet.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: _violet.withValues(alpha: 0.25),
                blurRadius: 50,
                spreadRadius: -6,
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(26, 22, 26, 22),
          child: DefaultTextStyle(
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              color: _ink,
              fontSize: 14,
              height: 1.4,
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: switch (_step) {
                _Step.intro => _intro(),
                _Step.room => _room(),
                _Step.reading => _reading(),
                _Step.home => _home(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(String title, {String? subtitle}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.fingerprint_rounded, color: _pink, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded,
                    size: 18, color: Color(0x99F1ECFA)),
              ),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle,
                style:
                    const TextStyle(color: Color(0xA6F1ECFA), fontSize: 13.5)),
          ],
          const SizedBox(height: 18),
        ],
      );

  Widget _intro() => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(
            'Voice ID',
            subtitle:
                'Teach the Voice Bar your voice, so it only acts on you — '
                'not someone talking next to you.',
          ),
          _bullet(
              'Read ${_lines.length} short lines out loud, in your normal voice.'),
          _bullet(
              'Use the mic and spot you’ll caption from. About 30 seconds.'),
          const SizedBox(height: 6),
          const _PrivacyNote(),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: _red, fontSize: 13)),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _button('Not now', () => Navigator.of(context).pop()),
              const SizedBox(width: 10),
              _button('Start', _checkRoom,
                  primary: true, icon: Icons.mic_rounded),
            ],
          ),
        ],
      );

  Widget _bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 7, right: 10),
              width: 5,
              height: 5,
              decoration:
                  const BoxDecoration(color: _violet, shape: BoxShape.circle),
            ),
            Expanded(child: Text(text)),
          ],
        ),
      );

  Widget _room() {
    final verdict = _roomVerdict;
    final String title;
    final String body;
    final Color color;
    final IconData icon;
    switch (verdict) {
      case null:
        title = _roomMeasuring ? 'Stay quiet… $_roomLeft' : 'Getting ready…';
        body = 'Checking the room’s background noise before you read.';
        color = const Color(0xA6F1ECFA);
        icon = Icons.hearing_rounded;
      case _RoomVerdict.quiet:
        title = 'Quiet room';
        body = 'Good — starting the lines.';
        color = _green;
        icon = Icons.check_circle_rounded;
      case _RoomVerdict.some:
        title = 'A bit of background noise';
        body = 'That’s OK. For the best voiceprint, get closer to the mic '
            'or turn off anything humming nearby.';
        color = _amber;
        icon = Icons.graphic_eq_rounded;
      case _RoomVerdict.noisy:
        title = _roomTalk ? 'Heard someone talking' : 'The room is loud';
        body = _roomTalk
            ? 'Setup needs a few seconds of quiet — try again when it’s calm.'
            : 'Noise makes the voiceprint less reliable. Move somewhere '
                'quieter or closer to the mic, then check again.';
        color = _red;
        icon = Icons.volume_up_rounded;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header('Room check', subtitle: 'Stay silent for a moment.'),
        _LevelMeter(level: _micOn ? _level : 0, live: _micOn),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: verdict == null ? _ink : color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _error ?? body,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            color: _error != null ? _red : const Color(0xA6F1ECFA),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (verdict != null && verdict != _RoomVerdict.quiet) ...[
              _button('Check again', _checkRoom),
              const SizedBox(width: 10),
              _button(
                verdict == _RoomVerdict.noisy ? 'Continue anyway' : 'Continue',
                _beginReading,
                primary: true,
                icon: Icons.arrow_forward_rounded,
              ),
            ] else
              _button('Cancel', () => Navigator.of(context).pop()),
          ],
        ),
      ],
    );
  }

  Widget _reading() {
    final line = _lines[_line];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header('Read this out loud',
            subtitle: 'Line ${_line + 1} of ${_lines.length}'),
        _Progress(done: _line, total: _lines.length),
        const SizedBox(height: 22),
        Text(
          line,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.35,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 20),
        _LevelMeter(level: _micOn ? _level : 0, live: _micOn),
        const SizedBox(height: 10),
        SizedBox(
          height: 40,
          child: Text(
            _error ??
                _lineNote ??
                (_partial.isEmpty
                    ? (_micOn ? 'Listening…' : '')
                    : '“$_partial”'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              color: _error != null
                  ? _red
                  : (_lineNote != null ? _amber : const Color(0xA6F1ECFA)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _button('Start over', _beginReading),
            const Spacer(),
            _button('Skip line', _skipLine),
            const SizedBox(width: 10),
            _button('Done', _finishLine,
                primary: true, icon: Icons.check_rounded),
          ],
        ),
      ],
    );
  }

  Widget _home() {
    return ValueListenableBuilder<VoicePrintProfile?>(
      valueListenable: VoicePrintStore.profile,
      builder: (context, profile, _) {
        if (profile == null) return _intro();
        final match = _testMatch;
        final Widget verdict;
        if (_partial.isNotEmpty) {
          verdict = Text('“$_partial”',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600));
        } else if (_testHeard == null) {
          verdict = Text(
            _error ?? 'Say anything to test it — or have someone else talk.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: _error != null ? _red : const Color(0xA6F1ECFA),
            ),
          );
        } else {
          final short = match?.tooShort ?? true;
          final you = match?.isYou ?? false;
          final color = short ? _amber : (you ? _green : _red);
          verdict = Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    short
                        ? Icons.help_outline_rounded
                        : (you ? Icons.verified_rounded : Icons.block_rounded),
                    color: color,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    short
                        ? 'Too short to tell — say a bit more'
                        : (you ? 'That’s you' : 'Doesn’t sound like you'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text('“$_testHeard”',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 13, color: Color(0xA6F1ECFA))),
              if (match != null && !short) ...[
                const SizedBox(height: 10),
                _MatchMeter(closeness: match.closeness, you: you),
              ],
            ],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(
              'Voice ID',
              subtitle: profile.enabled
                  ? 'The Voice Bar only acts on your voice.'
                  : 'Off — the Voice Bar acts on anyone it hears.',
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: BoxDecoration(
                color: const Color(0x14F1ECFA),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  _LevelMeter(level: _micOn ? _level : 0, live: _micOn),
                  const SizedBox(height: 12),
                  SizedBox(height: 72, child: Center(child: verdict)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Expanded(
                  child: Text('Only listen to me',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                Switch(
                  value: profile.enabled,
                  activeThumbColor: _pink,
                  onChanged: (v) => unawaited(
                      VoicePrintStore.save(profile.copyWith(enabled: v))),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Expanded(
                  child: Text('Strictness',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                for (final s in VoiceIdStrictness.values) ...[
                  const SizedBox(width: 6),
                  _chip(s.label, profile.strictness == s, () {
                    unawaited(
                        VoicePrintStore.save(profile.copyWith(strictness: s)));
                    setState(() {
                      // Re-judge the last test with the new setting.
                      _testMatch = null;
                      _testHeard = null;
                    });
                  }),
                ],
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Stricter ignores more people, but may miss you in a noisy room.',
              style: TextStyle(fontSize: 12, color: Color(0x80F1ECFA)),
            ),
            const SizedBox(height: 16),
            const _PrivacyNote(),
            const SizedBox(height: 20),
            Row(
              children: [
                _button('Remove', () async {
                  await _closeMic();
                  await VoicePrintStore.save(null);
                  if (!mounted) return;
                  setState(() {
                    _step = _Step.intro;
                    _testHeard = null;
                    _testMatch = null;
                  });
                }, danger: true),
                const SizedBox(width: 10),
                _button('Redo setup', _checkRoom),
                const Spacer(),
                _button('Done', () => Navigator.of(context).pop(),
                    primary: true, icon: Icons.check_rounded),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) => Material(
        color: on ? _violet.withValues(alpha: 0.35) : const Color(0x12F1ECFA),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: on ? _ink : const Color(0xA6F1ECFA),
              ),
            ),
          ),
        ),
      );

  Widget _button(
    String label,
    VoidCallback onTap, {
    bool primary = false,
    bool danger = false,
    IconData? icon,
  }) {
    final fg = primary ? const Color(0xFF14091F) : (danger ? _red : _ink);
    return Material(
      color: primary ? _pink : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: primary
              ? null
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: danger
                        ? _red.withValues(alpha: 0.45)
                        : const Color(0x33F1ECFA),
                  ),
                ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _RoomVerdict { quiet, some, noisy }

/// Plain statement that voice never leaves the Mac.
class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0x143DD68C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x403DD68C)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_rounded, size: 16, color: Color(0xFF3DD68C)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Private: no voice data is ever transmitted. Speech is turned '
              'into text on this Mac, no audio is recorded or kept, and your '
              'voiceprint (a few numbers, not a recording) never leaves this '
              'computer.',
              style: TextStyle(
                  fontSize: 12.5, height: 1.4, color: Color(0xD9F1ECFA)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i < done
                    ? const Color(0xFFFF4F9A)
                    : (i == done
                        ? const Color(0xFF9B6BFF)
                        : const Color(0x22F1ECFA)),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Mirrored bars that swell with the mic level.
class _LevelMeter extends StatelessWidget {
  const _LevelMeter({required this.level, required this.live});

  final double level;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 29; i++)
            Builder(builder: (_) {
              final dist = (i - 14).abs() / 14;
              final shape = 0.35 + 0.65 * math.cos(dist * math.pi / 2);
              final h = live ? 3 + 27 * (level * shape).clamp(0.0, 1.0) : 3.0;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 80),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                width: 4,
                height: h,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: Color.lerp(
                    const Color(0xFF9B6BFF),
                    const Color(0xFFFF4F9A),
                    1 - dist,
                  )!
                      .withValues(alpha: live ? 0.9 : 0.3),
                ),
              );
            }),
        ],
      ),
    );
  }
}

/// How close the test voice was to the voiceprint; the tick is the limit.
class _MatchMeter extends StatelessWidget {
  const _MatchMeter({required this.closeness, required this.you});

  final double closeness;
  final bool you;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 260,
      height: 8,
      child: LayoutBuilder(builder: (context, box) {
        return Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                color: const Color(0x22F1ECFA),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: box.maxWidth * closeness,
              decoration: BoxDecoration(
                color: you ? const Color(0xFF3DD68C) : const Color(0xFFE5484D),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Positioned(
              left: box.maxWidth * 0.5 - 1,
              top: -2,
              bottom: -2,
              child: Container(width: 2, color: const Color(0xCCF1ECFA)),
            ),
          ],
        );
      }),
    );
  }
}
