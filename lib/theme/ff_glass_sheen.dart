import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'ff_tokens.dart' show ffLightMode;

/// Glass face for small chips: paints over the chip's own fill (and, by
/// default, under its label so text stays crisp).
///
/// Two looks; [FfGlassSheen.style] picks one app-wide:
///
/// [FfGlassStyle.frosted] (default) — matte frosted glass, no reflection:
///  * haze — an even milky wash, a touch brighter at the top;
///  * edge diffusion — light softly glowing in from every edge, the way
///    frosted acrylic catches light at its borders;
///  * grain — a fine, faint speckle, like etched glass;
///  * rim — a quiet 1px edge, slightly brighter on top.
///
/// [FfGlassStyle.reflective] — glossy glass:
///  * gloss — a soft sheet of light over the top third that fades out
///    before the jersey number (no hard edge);
///  * hotspot — a small soft specular glint near the top-left corner;
///  * caustic — light catching the bottom edge, a faint shade above it;
///  * rim — a 1px edge, bright along the top and fading down the sides.
///
/// No BackdropFilter: on a solid card a per-chip blur costs a lot and
/// shows nothing, and a roster has dozens of chips.
enum FfGlassStyle { frosted, reflective }

class FfGlassSheen extends CustomPainter {
  const FfGlassSheen({
    required this.radius,
    this.pressed = false,
    this.strength = 1.0,
    this.selected = false,
  });

  /// Accent the selected glass is lit with.
  static const accent = Color(0xFF5A8EAB);

  /// App-wide chip glass look.
  static const style = FfGlassStyle.frosted;

  /// Chip fill made see-through so the coloured ground shows in the glass.
  /// Selected chips become dark blue glass: deep enough to stand out from
  /// the milky unselected chips, lit by the accent rim and inner glow.
  static Color tint(Color c, {bool selected = false}) => ffLightMode.value
      ? (selected ? const Color(0xFFE3EFF5) : const Color(0xFFFFFFFF))
      : selected
          ? const Color(0xFF08141D).withValues(alpha: 0.86)
          : c.withValues(alpha: 0.09);

  /// Drop shadow for see-through chips: an opaque chip's shadow would
  /// show through its own fill as a dark smudge, so keep it faint.
  /// Selected chips get a soft accent glow instead.
  static BoxShadow chipShadow({bool hovered = false, bool selected = false}) =>
      ffLightMode.value
          ? BoxShadow(
              color: const Color(0xFF18212B)
                  .withValues(alpha: hovered ? 0.12 : 0.06),
              blurRadius: hovered ? 6 : 2,
              offset: const Offset(0, 1),
            )
          : selected
              ? BoxShadow(
                  color: accent.withValues(alpha: hovered ? 0.5 : 0.38),
                  blurRadius: 14,
                  spreadRadius: -1,
                  offset: const Offset(0, 2),
                )
              : BoxShadow(
                  color: Colors.black.withValues(alpha: hovered ? 0.28 : 0.18),
                  blurRadius: hovered ? 12 : 6,
                  spreadRadius: -3,
                  offset: Offset(0, hovered ? 5 : 3),
                );

  final double radius;

  /// Pressed chips dim the glass, as if pushed out of the light.
  final bool pressed;

  /// Scales every layer.
  final double strength;

  /// Accent-lit glass: blue haze, blue glow inside the edge, brighter rim.
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || strength <= 0) return;
    final k = strength * (pressed ? 0.45 : 1.0);
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (ffLightMode.value) {
      // Classic light: a plain hairline, accent-tinted when selected.
      canvas.drawRRect(
        rrect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = selected
              ? const Color(0xFF9CC2D6)
              : const Color(0xFF18212B)
                  .withValues(alpha: pressed ? 0.20 : 0.12),
      );
      return;
    }
    switch (style) {
      case FfGlassStyle.frosted:
        _paintFrosted(canvas, rect, rrect, k);
      case FfGlassStyle.reflective:
        _paintReflective(canvas, rect, rrect, k);
    }
  }

  Color _white(double a, double k) =>
      Colors.white.withValues(alpha: (a * k).clamp(0, 1));

  /// Light colour for the frosted layers: white, or pale accent if selected.
  Color _lit(double a, double k) =>
      (selected ? Color.lerp(accent, Colors.white, 0.45)! : Colors.white)
          .withValues(alpha: (a * k).clamp(0, 1));

  void _paintFrosted(Canvas canvas, Rect rect, RRect rrect, double k) {
    canvas.save();
    canvas.clipRRect(rrect);

    // Haze: even milky wash, a little brighter toward the top.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: selected
              ? [_lit(0.06, k), _lit(0.02, k), _lit(0.01, k)]
              : [_lit(0.05, k), _lit(0.025, k), _lit(0.015, k)],
          stops: const [0, 0.5, 1],
        ).createShader(rect),
    );

    // Edge diffusion: a blurred band of light just inside the edge.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 7 : 5
        ..color = selected
            ? accent.withValues(alpha: (0.38 * k).clamp(0, 1))
            : _lit(0.07, k)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, selected ? 4.5 : 3.5),
    );

    // Grain: fine speckle, tiled from one small cached texture.
    final grain = _grain;
    if (grain != null) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ImageShader(
            grain,
            TileMode.repeated,
            TileMode.repeated,
            // Half-size texels: finer than a logical pixel on Retina.
            (Matrix4.identity()..scaleByDouble(0.5, 0.5, 1, 1)).storage,
          )
          ..color = Colors.black.withValues(alpha: (0.55 * k).clamp(0, 1)),
      );
    }
    canvas.restore();

    // Rim: quiet edge, slightly brighter on top.
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: selected
              ? [_lit(0.75, k), _lit(0.38, k), _lit(0.28, k)]
              : [_lit(0.22, k), _lit(0.09, k), _lit(0.06, k)],
          stops: const [0, 0.5, 1],
        ).createShader(rect),
    );
  }

  /// 64×64 speckle texture (light and dark dots at low alpha), built once.
  static ui.Image? _grainImage;
  static bool _grainTried = false;
  static ui.Image? get _grain {
    if (_grainTried) return _grainImage;
    _grainTried = true;
    try {
      const n = 64;
      final rnd = math.Random(7);
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      final light = Paint()..color = const Color(0x1AFFFFFF);
      final dark = Paint()..color = const Color(0x14000000);
      for (var i = 0; i < 700; i++) {
        final x = rnd.nextInt(n).toDouble();
        final y = rnd.nextInt(n).toDouble();
        c.drawRect(Rect.fromLTWH(x, y, 1, 1), rnd.nextBool() ? light : dark);
      }
      _grainImage = rec.endRecording().toImageSync(n, n);
    } catch (_) {
      _grainImage = null;
    }
    return _grainImage;
  }

  void _paintReflective(Canvas canvas, Rect rect, RRect rrect, double k) {
    final w = rect.width;
    final h = rect.height;
    canvas.save();
    canvas.clipRRect(rrect);

    // Gloss: a soft sheet of light that fades out by about a third of the
    // way down, so it lights the name band and stops above the number.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.15, -1),
          end: const Alignment(0.15, 1),
          colors: [
            _white(0.17, k),
            _white(0.075, k),
            _white(0.02, k),
            _white(0, k),
          ],
          stops: const [0, 0.14, 0.26, 0.34],
        ).createShader(rect),
    );

    // Hotspot: soft specular glint by the top-left corner.
    final glint = Offset(w * 0.2, h * 0.1);
    final gr = math.min(w, h) * 0.42;
    canvas.drawCircle(
      glint,
      gr,
      Paint()
        ..shader = RadialGradient(
          colors: [_white(0.22, k), _white(0.06, k), _white(0, k)],
          stops: const [0, 0.4, 1],
        ).createShader(Rect.fromCircle(center: glint, radius: gr)),
    );

    // Thickness: a touch darker toward the base…
    final shade = Rect.fromLTRB(0, h * 0.62, w, h);
    canvas.drawRect(
      shade,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0),
            Colors.black.withValues(alpha: 0.16 * strength),
          ],
        ).createShader(shade),
    );
    // …then caustic light caught along the very bottom edge.
    final caustic = Rect.fromLTRB(0, h - 3, w, h);
    canvas.drawRect(
      caustic,
      Paint()
        ..shader = LinearGradient(
          colors: [
            _white(0, k),
            _white(0.12, k),
            _white(0.05, k),
            _white(0, k),
          ],
          stops: const [0.08, 0.45, 0.75, 0.95],
        ).createShader(caustic),
    );
    canvas.restore();

    // Rim: lit top edge fading down the sides.
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_white(0.34, k), _white(0.07, k), _white(0.02, k)],
          stops: const [0, 0.5, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(FfGlassSheen old) =>
      old.radius != radius ||
      old.pressed != pressed ||
      old.strength != strength ||
      old.selected != selected;
}
