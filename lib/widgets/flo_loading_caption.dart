import 'dart:math' as math;
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/material.dart';

import '../theme/ff_tokens.dart';

/// Frosted caption card that sits under the rocket on every loading surface.
///
/// - Brand line with a gradient "Captions" wordmark.
/// - Status line in a fixed slot that cross-fades in place when it changes.
/// - Progress track: shimmering indeterminate sweep, or a determinate fill
///   (with a soft glow + percentage) when [progress] is known.
///
/// Always paints its own dark glass backing so it reads on the nocturne
/// starfield and on any surface behind it.
class FloLoadingCaption extends StatefulWidget {
  const FloLoadingCaption({
    super.key,
    required this.status,
    this.title,
    this.progress,
    this.action,
  });

  /// Status copy (e.g. "Loading services…"); changes cross-fade.
  final String status;

  /// Optional heading above the status. Null shows the FloFile wordmark.
  final String? title;

  /// 0..1 when known; null runs the indeterminate sweep.
  final double? progress;

  /// Optional trailing control (e.g. a Stop button) under the track.
  final Widget? action;

  static const double _trackWidth = 200;

  /// Fixed card width so changing status copy never resizes the card.
  /// (SizedBox still shrinks to fit if the parent is narrower.)
  static const double _cardWidth = 320;

  /// Status text metrics; the status slot always reserves two lines.
  static const double _statusFontSize = 13;
  static const double _statusLineHeight = 1.3;
  static const double _statusSlotHeight =
      _statusFontSize * _statusLineHeight * 2;

  @override
  State<FloLoadingCaption> createState() => _FloLoadingCaptionState();
}

class _FloLoadingCaptionState extends State<FloLoadingCaption>
    with TickerProviderStateMixin {
  late final AnimationController _sweep;

  @override
  void initState() {
    super.initState();
    _sweep = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
    } else {
      if (!_sweep.isAnimating) _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: ffLightMode.value
                  ? const [Color(0xFFFFFFFF), Color(0xFFFFFFFF)]
                  : [
                      FfTokens.nocturneEl.withValues(alpha: 0.62),
                      FfTokens.nocturneDeep.withValues(alpha: 0.72),
                    ],
            ),
            border: Border.all(color: FfTokens.nocturneLn),
            boxShadow: [
              BoxShadow(
                color: ffLightMode.value
                    ? const Color(0x1A18212B)
                    : const Color(0x66000000),
                blurRadius: ffLightMode.value ? 18 : 32,
                offset: Offset(0, ffLightMode.value ? 6 : 12),
              ),
            ],
          ),
          child: SizedBox(
            width: FloLoadingCaption._cardWidth,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 20, 28, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _title(),
                  const SizedBox(height: 10),
                  _statusRow(),
                  const SizedBox(height: 16),
                  _track(),
                  if (widget.action != null) ...[
                    const SizedBox(height: 10),
                    widget.action!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title() {
    final base = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 20,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.3,
      color: FfTokens.nocturneTx,
      height: 1.15,
    );
    final custom = widget.title;
    if (custom != null) {
      return Text(custom, textAlign: TextAlign.center, style: base);
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('FloFile ', style: base),
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => LinearGradient(
              colors: [Color(0xFF9FD3EE), FfTokens.accentHover],
            ).createShader(rect),
            child: Text('Captions', style: base),
          ),
        ],
      ),
    );
  }

  Widget _statusRow() {
    // Full-width, fixed-height slot with the first line pinned at the top,
    // so messages of any length land in the same spot. Changes only
    // cross-fade in place: no slide, no reflow.
    return SizedBox(
      width: double.infinity,
      height: FloLoadingCaption._statusSlotHeight,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          fit: StackFit.expand,
          children: [...previous, if (current != null) current],
        ),
        child: Text(
          widget.status,
          key: ValueKey<String>(widget.status),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: FloLoadingCaption._statusFontSize,
            height: FloLoadingCaption._statusLineHeight,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.4,
            color: FfTokens.nocturneT2,
          ),
        ),
      ),
    );
  }

  Widget _track() {
    const w = FloLoadingCaption._trackWidth;
    const h = 4.0;
    final p = widget.progress;
    final fillGradient = LinearGradient(
      colors: [FfTokens.accentHover, Color(0xFF9FD3EE)],
    );
    final glow = ffLightMode.value
        ? const <BoxShadow>[]
        : const [BoxShadow(color: Color(0x809FD3EE), blurRadius: 8)];

    final Widget bar;
    if (p != null) {
      final v = p.clamp(0.0, 1.0);
      bar = TweenAnimationBuilder<double>(
        tween: Tween(end: v),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: math.max(h, w * value),
            height: h,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.all(Radius.circular(h / 2)),
              gradient: fillGradient,
              boxShadow: glow,
            ),
          ),
        ),
      );
    } else {
      bar = AnimatedBuilder(
        animation: _sweep,
        builder: (context, child) {
          final t = Curves.easeInOutSine.transform(_sweep.value);
          // Segment travels from fully left of the track to fully right.
          final dx = -w * 0.45 + t * (w * 1.45);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: w * 0.45,
            height: h,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.all(Radius.circular(h / 2)),
              gradient: LinearGradient(
                colors: [
                  Color(0x005A8EAB),
                  FfTokens.accentHover,
                  Color(0xFF9FD3EE),
                  Color(0x009FD3EE),
                ],
                stops: [0, 0.35, 0.7, 1],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: w,
          height: h,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(h / 2),
            child: ColoredBox(
              color: ffLightMode.value
                  ? const Color(0x1418212B)
                  : Colors.white.withValues(alpha: 0.08),
              child: bar,
            ),
          ),
        ),
        // Always reserve the percentage line so the card height doesn't
        // jump when progress switches between known and unknown.
        const SizedBox(height: 8),
        Opacity(
          opacity: p == null ? 0 : 1,
          child: Text(
            p == null ? '100%' : '${(p.clamp(0.0, 1.0) * 100).round()}%',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: FfTokens.nocturneT3,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
