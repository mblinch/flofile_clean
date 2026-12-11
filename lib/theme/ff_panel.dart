import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'ff_tokens.dart' show ffLightMode;

/// One surface recipe for every desktop workspace panel.
///
/// Instead of a flat fill plus a hairline outline, the panel is lit from
/// above: a 1px rim that is brighter along the top edge and fades toward the
/// bottom, a fill that is a touch lighter at the top, and a soft drop shadow
/// for depth. Depth does the separating, so panels don't need outlines.
class FfPanel extends StatelessWidget {
  const FfPanel({
    super.key,
    required this.child,
    required this.color,
    this.radius = 12,
    this.rimColor,
    this.elevated = true,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;

  /// Base fill. The top of the panel is lifted slightly toward white.
  final Color color;
  final double radius;

  /// Override the rim, e.g. an accent rim for a focused or alert state.
  /// When null the default lit-from-above rim is used.
  final Color? rimColor;

  /// Draws the soft drop shadow under the panel.
  final bool elevated;
  final Clip clipBehavior;

  /// How strongly panels tint the blurred backdrop (1 = desktop). The
  /// phone lowers it so its glass reads as see-through.
  static double tintScale = 1.0;

  static const rimTop = Color(0x40FFFFFF); // white @ 25%
  static const rimBottom = Color(0x0FFFFFFF); // white @ 6%

  static const List<BoxShadow> depth = [
    BoxShadow(
      color: Color(0xCC000000),
      blurRadius: 28,
      spreadRadius: -6,
      offset: Offset(0, 12),
    ),
    BoxShadow(
      color: Color(0x66000000),
      blurRadius: 4,
      offset: Offset(0, 1),
    ),
  ];

  /// Lighter shadow for glass: a heavy one would darken the panel through
  /// its own translucent fill.
  static const List<BoxShadow> glassDepth = [
    BoxShadow(
      color: Color(0x73000000),
      blurRadius: 30,
      spreadRadius: -10,
      offset: Offset(0, 16),
    ),
  ];

  static const List<BoxShadow> glassDepthLight = [
    BoxShadow(
      color: Color(0x1F18212B),
      blurRadius: 24,
      spreadRadius: -8,
      offset: Offset(0, 10),
    ),
    BoxShadow(
      color: Color(0x0F18212B),
      blurRadius: 2,
      offset: Offset(0, 1),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    // Frosted glass: blur the backdrop behind the panel, tint it with the
    // panel colour (lighter at the top), and trace a lit rim on top.
    // A slight lean toward midnight blue.
    final light = ffLightMode.value;
    // Light: frosted white. Any dark colour a caller still passes is pulled
    // most of the way to white so the panel reads light either way.
    final base = light
        ? const Color(0xFFFFFFFF)
        : Color.lerp(color, const Color(0xFF08121F), 0.42)!;
    final top = light
        ? const Color(0xFFFFFFFF)
        : Color.lerp(base, const Color(0xFFB8CCE0), 0.03)!;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: elevated ? (light ? glassDepthLight : glassDepth) : null,
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
          child: CustomPaint(
            foregroundPainter:
                _RimPainter(radius: radius, color: rimColor, light: light),
            child: Container(
              clipBehavior: clipBehavior,
              decoration: BoxDecoration(
                borderRadius: r,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    top.withValues(alpha: light ? 1.0 : 0.50 * tintScale),
                    base.withValues(alpha: light ? 1.0 : 0.68 * tintScale),
                  ],
                  stops: const [0, 0.6],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _RimPainter extends CustomPainter {
  const _RimPainter({required this.radius, this.color, this.light = false});

  final double radius;
  final Color? color;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    // Glass sheen: a soft light catching the top-left of the pane.
    final full = Offset.zero & size;
    if (!light) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(full, Radius.circular(radius)),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: const Alignment(0.2, 0.4),
            colors: [
              Colors.white.withValues(alpha: 0.055),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(full),
      );
    }

    final rect = full.deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (color != null) {
      paint.color = color!;
    } else {
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: light
            ? const [Color(0x1F18212B), Color(0x1F18212B)]
            : const [FfPanel.rimTop, FfPanel.rimBottom],
        stops: const [0, 0.5],
      ).createShader(rect);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius - 0.5)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _RimPainter old) =>
      old.radius != radius || old.color != color || old.light != light;
}
