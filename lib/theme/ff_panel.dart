import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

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

  @override
  Widget build(BuildContext context) {
    // Frosted glass: blur the backdrop behind the panel, tint it with the
    // panel colour (lighter at the top), and trace a lit rim on top.
    final top = Color.lerp(color, Colors.white, 0.06)!;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: elevated ? glassDepth : null,
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
          child: CustomPaint(
            foregroundPainter: _RimPainter(radius: radius, color: rimColor),
            child: Container(
              clipBehavior: clipBehavior,
              decoration: BoxDecoration(
                borderRadius: r,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    top.withValues(alpha: 0.34),
                    color.withValues(alpha: 0.50),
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
  const _RimPainter({required this.radius, this.color});

  final double radius;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    // Glass sheen: a soft light catching the top-left of the pane.
    final full = Offset.zero & size;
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
    final rect = full.deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (color != null) {
      paint.color = color!;
    } else {
      paint.shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [FfPanel.rimTop, FfPanel.rimBottom],
        stops: [0, 0.5],
      ).createShader(rect);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius - 0.5)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _RimPainter old) =>
      old.radius != radius || old.color != color;
}
