import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// App-wide preference: true swaps every coloured ground for a plain,
/// neutral dark one (Preferences → Appearance). Set by PreferencesService.
final ValueNotifier<bool> ffPlainBackdrop = ValueNotifier(false);

/// The stylised ground behind every workspace panel: deep night with soft
/// pools of teal, ice blue and a low ember glow, a faint light sweep and a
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
    this.fade = const Duration(milliseconds: 500),
  });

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
    return ValueListenableBuilder<bool>(
      valueListenable: ffPlainBackdrop,
      builder: (context, plain, _) => AnimatedSwitcher(
        duration: fade,
        transitionBuilder: ffBackdropOverlayFade,
        child: RepaintBoundary(
          key: ValueKey((ember, teal, plain)),
          child: CustomPaint(
            painter: _BackdropPainter(ember: ember, teal: teal, plain: plain),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

/// Loading screens: drifts through the three layout palettes in turn —
/// Info (navy / burnt orange), Firebar (ember) and Visual (teal) — with a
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
    this.plain = false,
  });

  final bool ember;
  final bool teal;

  /// No colour pools: neutral graphite with the same sweep and vignette.
  final bool plain;

  void _pool(
    Canvas canvas,
    Size size, {
    required Offset center,
    required double radius,
    required Color color,
    double squash = 1,
  }) {
    final c = Offset(center.dx * size.width, center.dy * size.height);
    final r = radius * math.max(size.width, size.height);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(1, squash);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color, color.withValues(alpha: 0)],
        stops: const [0, 1],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    canvas.drawCircle(Offset.zero, r, paint);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (plain) {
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
    // Night base, a touch bluer at the top.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF080C0F), Color(0xFF06080A), Color(0xFF040506)],
          stops: [0, 0.55, 1],
        ).createShader(rect),
    );

    // (x, y, radius, colour, alpha, squash) per pool, in paint order.
    final List<(double, double, double, int, double, double)> pools;
    if (ember) {
      // Firebar: a diagonal flow of fire, hot amber top right sweeping to a
      // deep red-orange on the left and embers along the foot.
      pools = const [
        (0.30, 0.04, 0.40, 0xFFF2A040, 0.12, 0.7),
        (0.92, 0.04, 0.58, 0xFFF07A2A, 0.40, 0.72),
        (1.02, 0.50, 0.46, 0xFFF26A1E, 0.32, 1.1),
        (0.98, 0.96, 0.42, 0xFFE8601E, 0.30, 0.8),
        (0.00, 0.45, 0.50, 0xFFC2441C, 0.24, 0.8),
        (0.76, 0.68, 0.42, 0xFF8C2A3A, 0.22, 0.75),
        (0.52, 1.00, 0.55, 0xFFE8601E, 0.24, 0.6),
      ];
    } else if (teal) {
      // Visual: teal from the top centre, deep sea-teal down the left, a
      // cyan pool low right and a whisper of warmth in the far corner.
      pools = const [
        (0.50, -0.02, 0.66, 0xFF18B0A0, 0.50, 0.6),
        (0.00, 0.42, 0.54, 0xFF12948C, 0.50, 0.85),
        (0.62, 0.56, 0.48, 0xFF0C7070, 0.36, 0.7),
        (0.96, 0.92, 0.52, 0xFF1CA8B8, 0.48, 0.75),
        (0.06, 1.00, 0.30, 0xFFC0561C, 0.10, 0.8),
      ];
    } else {
      // Info: the menu mock-up's stage — deep navy glowing at left of
      // centre, a dark wine red low right, on near black.
      // Previous (teal / purple / orange), kept for an easy swap back:
      //   (0.12, 0.08, 0.60, 0xFF1A8A98, 0.46, 0.8),
      //   (0.60, 0.28, 0.46, 0xFF18A09A, 0.28, 0.7),
      //   (0.72, 0.40, 0.42, 0xFF5A3CB8, 0.12, 0.7),
      //   (0.24, 0.86, 0.34, 0xFF6A3AA0, 0.09, 0.75),
      //   (0.98, 0.02, 0.36, 0xFFE0702A, 0.24, 0.75),
      //   (0.95, 0.96, 0.55, 0xFFDC641E, 0.46, 0.72),
      //   (0.02, 0.98, 0.38, 0xFF158C84, 0.30, 0.8),
      pools = const [
        (0.25, 0.40, 0.56, 0xFF1A4472, 1.0, 0.67),
        (0.85, 0.80, 0.48, 0xFF6A2E12, 1.0, 0.76),
      ];
    }
    for (final (x, y, r, c, a, sq) in pools) {
      _pool(
        canvas,
        size,
        center: Offset(x, y),
        radius: r,
        color: Color(c).withValues(alpha: a),
        squash: sq,
      );
    }

    // Info: a soft streak of black slanting through the middle, so the
    // colour pools read as two lit sides.
    if (!ember && !teal) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: const Alignment(-1, -0.6),
            end: const Alignment(1, 0.6),
            colors: [
              Colors.black.withValues(alpha: 0),
              Colors.black.withValues(alpha: 0.55),
              Colors.black.withValues(alpha: 0.55),
              Colors.black.withValues(alpha: 0),
            ],
            stops: const [0.34, 0.47, 0.53, 0.66],
          ).createShader(rect),
      );
    }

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
      oldDelegate.plain != plain;
}
