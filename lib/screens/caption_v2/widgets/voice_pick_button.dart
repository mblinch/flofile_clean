import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/voice_pick_channel.dart';
import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';

/// Hold-to-talk from the keyboard: the caption screen sets this true while
/// V is held and false on release. The header [VoicePickButton] listens.
class VoicePushToTalk {
  VoicePushToTalk._();

  static final ValueNotifier<bool> held = ValueNotifier<bool>(false);
}

/// Mic pill for the caption header: click, say "home 34 Matthews scores",
/// click again (or pause) and the player, number and verb are selected.
/// What it heard floats in a bubble under the pill, so the header never
/// grows. macOS only for now — check [VoicePickChannel.supported].
class VoicePickButton extends StatefulWidget {
  const VoicePickButton({
    super.key,
    required this.controller,
    this.height = 24,
    this.panel = false,
  });

  final CaptionV2Controller controller;
  final double height;

  /// Voice layout: a big mic card with the transcript inside it instead of a
  /// header pill with a floating bubble.
  final bool panel;

  @override
  State<VoicePickButton> createState() => _VoicePickButtonState();
}

class _VoicePickButtonState extends State<VoicePickButton>
    with SingleTickerProviderStateMixin {
  static const _red = Color(0xFFE5484D);

  /// Mounted buttons, oldest first. Only the newest answers to holding V,
  /// so two on screen never open the mic twice.
  static final List<_VoicePickButtonState> _mounted = [];
  bool get _ownsHold => _mounted.isNotEmpty && identical(_mounted.last, this);

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  final _link = LayerLink();
  final _bubble = OverlayPortalController();

  bool _listening = false;
  bool _starting = false;
  bool _finishing = false;
  String _live = '';
  String? _result;
  bool _resultIsError = false;
  StreamSubscription<String>? _partialSub;
  StreamSubscription<String>? _endedSub;
  Timer? _resultTimer;

  /// This session was opened by holding V (release stops it).
  bool _fromHold = false;

  void _onHoldChanged() {
    if (!mounted || !_ownsHold) return;
    if (VoicePushToTalk.held.value) {
      if (_listening || _starting || _finishing) return;
      _fromHold = true;
      unawaited(_toggle());
    } else if (_fromHold && _listening && !_finishing) {
      unawaited(_toggle());
    }
    // Released while still starting: [_toggle] stops once the mic is open.
  }

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
    VoicePushToTalk.held.addListener(_onHoldChanged);
    _partialSub = VoicePickChannel.partials.listen((text) {
      if (!mounted || !_listening) return;
      setState(() => _live = text);
    });
    _endedSub = VoicePickChannel.ended.listen((text) {
      if (!mounted || !_listening) return;
      _apply(text);
    });
  }

  @override
  void dispose() {
    _mounted.remove(this);
    VoicePushToTalk.held.removeListener(_onHoldChanged);
    _pulse.dispose();
    _partialSub?.cancel();
    _endedSub?.cancel();
    _resultTimer?.cancel();
    if (_listening) unawaited(VoicePickChannel.cancel());
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_starting || _finishing) return;
    if (_listening) {
      setState(() => _finishing = true);
      String text;
      try {
        text = await VoicePickChannel.stop();
      } on PlatformException {
        text = _live;
      }
      if (!mounted) return;
      _apply(text);
      return;
    }
    _resultTimer?.cancel();
    setState(() {
      _starting = true;
      _live = '';
      _result = null;
    });
    try {
      await VoicePickChannel.start(hints: widget.controller.voicePickHints);
      if (!mounted) return;
      setState(() {
        _listening = true;
        _starting = false;
      });
      // V was let go before the mic finished opening.
      if (_fromHold && !VoicePushToTalk.held.value) {
        unawaited(_toggle());
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      _fromHold = false;
      setState(() => _starting = false);
      _showResult(e.message ?? 'Could not start the microphone', error: true);
    }
  }

  void _apply(String text) {
    // A key-up lost to another app must not leave V "held".
    if (_fromHold) VoicePushToTalk.held.value = false;
    _fromHold = false;
    setState(() {
      _listening = false;
      _finishing = false;
    });
    final result = widget.controller.applyVoicePick(text);
    final heard = text.trim();
    if (heard.isEmpty) {
      _showResult('Nothing heard', error: true);
    } else {
      _showResult(
        '“$heard”'
        '${result.notes.isEmpty ? '' : '\n${result.notes.join('\n')}'}',
        error: result.isEmpty,
      );
    }
  }

  void _showResult(String text, {required bool error}) {
    _resultTimer?.cancel();
    setState(() {
      _result = text;
      _resultIsError = error;
    });
    _resultTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _result = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = _listening || _starting;
    if (active && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!active && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
    if (widget.panel) return _buildPanel(t, active);
    final caption = _listening ? (_live.isEmpty ? 'Listening…' : _live) : null;
    final bubbleText = caption ?? _result;
    // Show or hide the floating bubble after this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (bubbleText != null && !_bubble.isShowing) _bubble.show();
      if (bubbleText == null && _bubble.isShowing) _bubble.hide();
    });

    final compact = widget.height < 26;
    final chip = ffAdapt(const Color(0xFF1A232D));
    final label = active ? _red : ffAdapt(const Color(0xFFC9D0D6));

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _bubble,
        overlayChildBuilder: (context) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(0, 6),
            child: IgnorePointer(
              child: _Bubble(
                text: bubbleText ?? '',
                listening: caption != null,
                error: caption == null && _resultIsError,
                tokens: t,
              ),
            ),
          ),
        ),
        child: Tooltip(
          message: _listening
              ? (_fromHold
                  ? 'Let go of V to select what you said'
                  : 'Click to stop and select what you said')
              : 'Say a player, number and action — e.g. '
                  '“home 34 Matthews scores”. Click, or hold V.',
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _toggle,
              borderRadius: BorderRadius.circular(compact ? 6 : 7),
              child: Ink(
                height: widget.height,
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
                decoration: BoxDecoration(
                  color: active ? _red.withValues(alpha: 0.18) : chip,
                  borderRadius: BorderRadius.circular(compact ? 6 : 7),
                  border: active ? Border.all(color: _red, width: 1) : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_starting || _finishing)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: _red,
                        ),
                      )
                    else
                      Icon(
                        _listening
                            ? Icons.stop_rounded
                            : Icons.mic_none_rounded,
                        size: compact ? 13 : 14,
                        color: active ? _red : FfTokens.nocturneT2,
                      ),
                    SizedBox(width: compact ? 5 : 6),
                    Text(
                      _listening ? 'Stop' : 'Voice',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: compact ? 11.5 : 12,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: label,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on _VoicePickButtonState {
  Widget _buildPanel(FfTokens t, bool active) {
    const red = _VoicePickButtonState._red;
    final listening = _listening;
    final busy = _starting || _finishing;
    final String headline;
    if (listening) {
      headline =
          _fromHold ? 'Listening — let go of V' : 'Listening — click to stop';
    } else if (_finishing) {
      headline = 'Picking…';
    } else if (_starting) {
      headline = 'Opening the mic…';
    } else {
      headline = 'Hold V and talk';
    }
    final body = listening
        ? (_live.isEmpty ? 'Say a number, a name and what happened' : _live)
        : (_result ?? '“home 34 Matthews scores”');
    final bodyIsHint =
        (listening && _live.isEmpty) || (!listening && _result == null);
    final bodyIsError = !listening && _result != null && _resultIsError;
    final ink = ffAdapt(const Color(0xFFE8EEF4));

    final mic = AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final v = _pulse.value;
        return SizedBox(
          width: 76,
          height: 76,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (active)
                for (final phase in [0.0, 0.5])
                  Builder(builder: (context) {
                    final p = (v + phase) % 1.0;
                    return Container(
                      width: 52 + 24 * p,
                      height: 52 + 24 * p,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: red.withValues(alpha: 0.55 * (1 - p)),
                          width: 2,
                        ),
                      ),
                    );
                  }),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? red : ffAdapt(const Color(0xFF222C36)),
                  boxShadow: [
                    BoxShadow(
                      color: (active ? red : Colors.black)
                          .withValues(alpha: active ? 0.45 : 0.35),
                      blurRadius: active ? 18 : 10,
                    ),
                  ],
                ),
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        listening ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 26,
                        color: active ? Colors.white : ink,
                      ),
              ),
            ],
          ),
        );
      },
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _toggle,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: active
                ? red.withValues(alpha: 0.10)
                : ffAdapt(const Color(0xFF13171A)),
            border: Border.all(
              color: active
                  ? red.withValues(alpha: 0.7)
                  : ffAdapt(const Color(0x1FE8EEF4)),
            ),
          ),
          child: Row(
            children: [
              mic,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      headline.toUpperCase(),
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        height: 1.2,
                        color: active ? red : t.textTertiary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 150),
                      child: Text(
                        body,
                        key: ValueKey(body),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                          color: bodyIsError
                              ? red
                              : (bodyIsHint ? t.textTertiary : ink),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.text,
    required this.listening,
    required this.error,
    required this.tokens,
  });

  final String text;
  final bool listening;
  final bool error;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Material(
        color: FfTokens.viewerChrome,
        elevation: 6,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: error
                  ? _VoicePickButtonState._red.withValues(alpha: 0.6)
                  : tokens.divider,
            ),
          ),
          child: Text(
            text,
            textAlign: TextAlign.right,
            style: tokens.metaStyle.copyWith(
              fontSize: 11,
              color: listening ? tokens.textSecondary : tokens.text,
            ),
          ),
        ),
      ),
    );
  }
}
