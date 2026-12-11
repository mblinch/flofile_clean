import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';

/// Glide that lands with a hint of settle (keycap lift).
const _kKeyGlide = Cubic(0.22, 1.12, 0.36, 1);

/// A–Z index letter drawn as a keyboard key (they are shortcuts: typing
/// the letter jumps the search to it).
class LetterKeycap extends StatelessWidget {
  const LetterKeycap({
    super.key,
    required this.letter,
    required this.size,
    required this.ink,
    required this.lit,
    required this.dim,
    this.hot = false,
    this.pressed = false,
  });

  final String letter;
  final double size;
  final Color ink;

  /// Row holding the selected / pinned verb.
  final bool lit;

  /// No matches while searching, or nothing in this filter.
  final bool dim;

  /// Pointer is over this row: the key lifts and catches light.
  final bool hot;

  /// A verb in this row is being picked: the key sinks onto its lip.
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final lift = dim ? 0.0 : (pressed ? -1.0 : (hot ? 1.0 : 0.0));
    return TweenAnimationBuilder<double>(
      tween: Tween(end: lift),
      duration: pressed
          ? const Duration(milliseconds: 70)
          : const Duration(milliseconds: 260),
      curve: pressed ? Curves.easeOut : _kKeyGlide,
      builder: (context, t, _) => _cap(t),
    );
  }

  /// [t]: -1 sunk, 0 at rest, 1 lifted.
  Widget _cap(double t) {
    final up = t.clamp(0.0, 1.0);
    final down = (-t).clamp(0.0, 1.0);
    Color top = lit
        ? ffAdapt(const Color(0xFF2C4A5C))
        : dim
            ? ffAdapt(const Color(0xFF1A1E22))
            : ffAdapt(const Color(0xFF2B3137));
    final bottom = lit
        ? ffAdapt(const Color(0xFF1E3442))
        : dim
            ? ffAdapt(const Color(0xFF15181B))
            : ffAdapt(const Color(0xFF1F2429));
    top = Color.lerp(
        top,
        lit
            ? ffAdapt(const Color(0xFF37607A))
            : ffAdapt(const Color(0xFF39424B)),
        up)!;
    final rimA = (lit ? 0.7 : 0.10) + 0.12 * up;
    final rim = lit
        ? FfTokens.accentHover.withValues(alpha: rimA.clamp(0, 1))
        : ffAdapt(Colors.white).withValues(alpha: rimA);
    // Lip collapses as the key sinks.
    final lip = 1.5 * (1 - down) + 0.5 * up;
    final r = size * 0.26;
    return Transform.translate(
      offset: Offset(0, -0.75 * up + 1.25 * down),
      child: Opacity(
        opacity: dim ? 0.55 : 1,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [top, bottom],
            ),
            borderRadius: BorderRadius.circular(r),
            border: Border.all(color: rim),
            boxShadow: [
              BoxShadow(
                color: ffAdapt(const Color(0xCC000000)),
                offset: Offset(0, lip),
                blurRadius: 0,
              ),
              BoxShadow(
                color: ffAdapt(const Color(0x40000000)),
                offset: Offset(0, 3 * (1 - down) + 2 * up),
                blurRadius: 4 + 4 * up,
              ),
              if (up > 0 || lit)
                BoxShadow(
                  color: (lit
                          ? FfTokens.accentHover
                          : ffAdapt(const Color(0xFF94B3DA)))
                      .withValues(alpha: (lit ? 0.22 : 0) + 0.16 * up),
                  blurRadius: 10,
                  spreadRadius: -1,
                ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Specular sheen on the top face of the key.
              Positioned(
                left: 2,
                right: 2,
                top: 1,
                height: size * 0.42,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(r - 1),
                      bottom: Radius.circular(r * 0.6),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        ffAdapt(Colors.white)
                            .withValues(alpha: dim ? 0.02 : 0.07 + 0.06 * up),
                        ffAdapt(Colors.white).withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              Text(
                letter,
                textHeightBehavior: const TextHeightBehavior(
                  applyHeightToFirstAscent: false,
                  applyHeightToLastDescent: false,
                ),
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: size * 0.56,
                  fontWeight: FontWeight.w700,
                  height: 1,
                  color: lit
                      ? ffAdapt(Colors.white)
                      : Color.lerp(ink, ffAdapt(Colors.white), up),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Soft cool light under the verbs that follows the pointer.
class PointerSpotlightPainter extends CustomPainter {
  PointerSpotlightPainter(
    this.spot, {
    this.color = const Color(0xFF94B3DA),
    this.radius = 150,
    this.strength = 1,
  }) : super(repaint: spot);

  final ValueNotifier<Offset?> spot;

  /// Light colour (alpha is set here).
  final Color color;
  final double radius;

  /// 1 = default brightness.
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final p = spot.value;
    if (p == null) return;
    final r = radius;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: 0.08 * strength),
          color.withValues(alpha: 0.028 * strength),
          color.withValues(alpha: 0),
        ],
        stops: const [0, 0.45, 1],
      ).createShader(Rect.fromCircle(center: p, radius: r));
    canvas.drawCircle(p, r, paint);
  }

  @override
  bool shouldRepaint(covariant PointerSpotlightPainter old) =>
      old.spot != spot || old.color != color || old.radius != radius;
}
