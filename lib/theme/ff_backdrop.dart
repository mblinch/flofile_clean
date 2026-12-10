import 'dart:async';

import 'package:flutter/material.dart';

import 'ff_tokens.dart' show ffLightMode;

/// How the grounds behind every view are painted (Preferences → Appearance).
enum FfBackdropStyle {
  /// Near black, with a hint of each mode's colour fading into black.
  noir,

  /// Neutral graphite, no colour.
  plain;

  static FfBackdropStyle fromName(String? name) => FfBackdropStyle.values
      .firstWhere((s) => s.name == name, orElse: () => FfBackdropStyle.noir);
}

/// App-wide background style. Set by PreferencesService.
final ValueNotifier<FfBackdropStyle> ffBackdropStyle =
    ValueNotifier(FfBackdropStyle.noir);

/// The ground behind every workspace panel: near black with a hint of the
/// layout's colour washing in from the corners, a faint light sweep and a
/// vignette. The frosted-glass panels ([FfPanel]) blur it, so each panel
/// picks up a different tint depending on where it sits.
///
/// Painted once (static) and isolated in its own layer, so the blur over it
/// stays cheap.
class FfBackdrop extends StatelessWidget {
  const FfBackdrop({
    super.key,
    this.ember = false,
    this.teal = false,
    this.violet = false,
    this.fade = const Duration(milliseconds: 500),
  });

  /// Violet / magenta palette (Voice layout).
  final bool violet;

  /// Orange-led palette (Firebar layout) instead of teal and blue.
  final bool ember;

  /// Teal-led palette (Visual layout).
  final bool teal;

  /// Cross-fade length when the palette changes.
  final Duration fade;

  @override
  Widget build(BuildContext context) {
    // Cross-fade when the palette changes with the layout (or the plain
    // preference flips).
    return ValueListenableBuilder<FfBackdropStyle>(
      valueListenable: ffBackdropStyle,
      builder: (context, style, _) => AnimatedSwitcher(
        duration: fade,
        transitionBuilder: ffBackdropOverlayFade,
        child: RepaintBoundary(
          key: ValueKey((ember, teal, violet, style, ffLightMode.value)),
          child: CustomPaint(
            painter: _BackdropPainter(
              ember: ember,
              teal: teal,
              violet: violet,
              style: style,
              light: ffLightMode.value,
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

/// Loading screens: drifts through the three layout palettes in turn —
/// Info (navy), Firebar (ember) and Visual (teal) — with a
/// slow cross-fade, so the wait previews the app's colours. Holds still
/// when [animate] is false or the system asks for reduced motion.
class FfBackdropCycle extends StatefulWidget {
  const FfBackdropCycle({
    super.key,
    this.animate = true,
    this.hold = const Duration(milliseconds: 2200),
    this.fade = const Duration(milliseconds: 2000),
  });

  final bool animate;

  /// How long each palette sits before the next one starts fading in.
  final Duration hold;

  /// Length of the cross-fade between palettes.
  final Duration fade;

  @override
  State<FfBackdropCycle> createState() => _FfBackdropCycleState();
}

class _FfBackdropCycleState extends State<FfBackdropCycle> {
  Timer? _timer;
  int _i = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(FfBackdropCycle old) {
    super.didUpdateWidget(old);
    if (old.hold != widget.hold) {
      _timer?.cancel();
      _timer = null;
    }
    _sync();
  }

  void _sync() {
    final run = widget.animate &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (run && _timer == null) {
      _timer = Timer.periodic(widget.hold, (_) {
        if (mounted) setState(() => _i = (_i + 1) % 3);
      });
    } else if (!run) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: widget.fade,
      transitionBuilder: ffBackdropOverlayFade,
      child: FfBackdrop(key: ValueKey(_i), ember: _i == 1, teal: _i == 2),
    );
  }
}

/// Cross-fade for opaque grounds: the outgoing palette stays fully opaque
/// underneath while the new one fades in on top. The default
/// [AnimatedSwitcher] fade dims both at once, so mid-way the lighter base
/// colour behind them showed through and the screen briefly went lighter.
Widget ffBackdropOverlayFade(Widget child, Animation<double> animation) =>
    FadeTransition(opacity: _HoldWhileOutgoing(animation), child: child);

class _HoldWhileOutgoing extends Animation<double>
    with AnimationWithParentMixin<double> {
  _HoldWhileOutgoing(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value => parent.status == AnimationStatus.reverse
      ? 1.0
      : Curves.easeInOutSine.transform(parent.value);
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({
    this.ember = false,
    this.teal = false,
    this.violet = false,
    this.style = FfBackdropStyle.noir,
    this.light = false,
  });

  final bool ember;
  final bool teal;
  final bool violet;
  final FfBackdropStyle style;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (light) {
      _paintLight(canvas, rect);
      return;
    }
    if (style == FfBackdropStyle.plain) {
      // Neutral graphite, a touch lighter at the top so frosted panels
      // still have something to catch.
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF15181B), Color(0xFF0E1012), Color(0xFF08090A)],
            stops: [0, 0.55, 1],
          ).createShader(rect),
      );
      _sweepAndVignette(canvas, rect);
      return;
    }
    _paintNoir(canvas, rect);
  }

  /// Light: a pale cool ground with the layout's colour washing faintly
  /// in from one corner (none for plain), and a soft edge falloff.
  void _paintLight(Canvas canvas, Rect rect) {
    // Neutral greys only: a soft top-to-bottom fall-off plus a faint
    // diagonal lift, no layout colour. Plain is flatter still.
    final plain = style == FfBackdropStyle.plain;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: plain
              ? const [Color(0xFFF2F3F4), Color(0xFFEBECED)]
              : const [Color(0xFFF6F6F7), Color(0xFFEDEEEF), Color(0xFFE3E4E6)],
          stops: plain ? const [0, 1] : const [0, 0.55, 1],
        ).createShader(rect),
    );
    if (!plain) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.55),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.6],
          ).createShader(rect),
      );
    }
  }

  /// Noir: black ground, one tinted corner fading diagonally into black,
  /// a fainter counter-tint in the opposite corner, and a dark core.
  void _paintNoir(Canvas canvas, Rect rect) {
    canvas.drawRect(rect, Paint()..color = const Color(0xFF020203));

    // (from, to, tint) for the main diagonal wash and the counter-tint.
    final Alignment from;
    final Color tint;
    final Alignment counterFrom;
    final Color counter;
    // How far the counter-tint reaches along its diagonal.
    var counterReach = 0.52;
    // A second wash of the main tint from the other top corner.
    var mirror = false;
    if (violet) {
      // Voice: studio violet rising from low left, a magenta glow top right.
      from = Alignment.bottomLeft;
      tint = const Color(0xFF34175A);
      counterFrom = Alignment.topRight;
      counter = const Color(0xFF4A1238);
      counterReach = 0.6;
    } else if (ember) {
      // Firebar: smouldering amber top right, a dying red ember low left.
      from = Alignment.topRight;
      tint = const Color(0xFF5A2A0C);
      counterFrom = Alignment.bottomLeft;
      counter = const Color(0xFF42140C);
    } else if (teal) {
      // Visual: steel blue (a touch of teal) from both top corners, so the
      // roster panel on the right frosts blue too; Info's navy low right.
      from = Alignment.topLeft;
      tint = const Color(0xFF1F4263);
      counterFrom = Alignment.bottomRight;
      counter = const Color(0xFF16345C);
      mirror = true;
    } else {
      // Info: midnight navy from both top corners, so the home and away
      // roster panels frost to the same blue, and a deeper navy low right.
      // No warm colour.
      from = Alignment.topLeft;
      tint = const Color(0xFF112A4B);
      counterFrom = Alignment.bottomRight;
      counter = const Color(0xFF0C2140);
      counterReach = 0.4;
      mirror = true;
    }

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: from,
          end: -from,
          colors: [tint, tint.withValues(alpha: 0)],
          stops: const [0, 0.72],
        ).createShader(rect),
    );
    if (mirror) {
      final other = Alignment(-from.x, from.y);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: other,
            end: -other,
            colors: [tint.withValues(alpha: 0.85), tint.withValues(alpha: 0)],
            stops: const [0, 0.72],
          ).createShader(rect),
      );
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: counterFrom,
          end: -counterFrom,
          colors: [counter, counter.withValues(alpha: 0)],
          stops: [0, counterReach],
        ).createShader(rect),
    );

    // A soft black core so the tints read as edges of light.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.7,
          colors: [
            Colors.black.withValues(alpha: 0.35),
            Colors.black.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );

    _sweepAndVignette(canvas, rect);
  }

  void _sweepAndVignette(Canvas canvas, Rect rect) {
    // A soft diagonal light sweep.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-1, -1),
          end: const Alignment(1, 1),
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.02),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.3, 0.5, 0.7],
        ).createShader(rect),
    );

    // Vignette.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [
            Colors.black.withValues(alpha: 0),
            Colors.black.withValues(alpha: 0.6),
          ],
          stops: const [0.45, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _BackdropPainter oldDelegate) =>
      oldDelegate.ember != ember ||
      oldDelegate.teal != teal ||
      oldDelegate.violet != violet ||
      oldDelegate.style != style ||
      oldDelegate.light != light;
}
