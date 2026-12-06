import 'dart:math' as math;
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/material.dart';

import '../theme/ff_tokens.dart';

/// Frosted caption card that sits under the rocket on every loading surface.
///
/// - Brand line with a gradient "Captions" wordmark.
/// - Status line that cross-fades + lifts when the text changes, with a
///   breathing beacon dot so the screen never looks frozen.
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

  @override
  State<FloLoadingCaption> createState() => _FloLoadingCaptionState();
}

class _FloLoadingCaptionState extends State<FloLoadingCaption>
    with TickerProviderStateMixin {
  late final AnimationController _sweep;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _sweep = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
      _pulse
        ..stop()
        ..value = 1;
    } else {
      if (!_sweep.isAnimating) _sweep.repeat();
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    _pulse.dispose();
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
              colors: [
                FfTokens.nocturneEl.withValues(alpha: 0.62),
                FfTokens.nocturneDeep.withValues(alpha: 0.72),
              ],
            ),
            border: Border.all(color: FfTokens.nocturneLn),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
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
    );
  }

  Widget _title() {
    const base = TextStyle(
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
          const Text('FloFile ', style: base),
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => const LinearGradient(
              colors: [Color(0xFF9FD3EE), FfTokens.accentHover],
            ).createShader(rect),
            child: const Text('Captions', style: base),
          ),
        ],
      ),
    );
  }

  Widget _statusRow() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeTransition(
          opacity: Tween<double>(begin: 0.35, end: 1).animate(
            CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
          ),
          child: Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: FfTokens.accent2,
              boxShadow: [
                BoxShadow(color: Color(0x99E8763A), blurRadius: 6),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.center,
              children: [...previous, if (current != null) current],
            ),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.45),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            ),
            child: Text(
              widget.status,
              key: ValueKey<String>(widget.status),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.4,
                color: FfTokens.nocturneT2,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _track() {
    const w = FloLoadingCaption._trackWidth;
    const h = 4.0;
    final p = widget.progress;
    const fillGradient = LinearGradient(
      colors: [FfTokens.accentHover, Color(0xFF9FD3EE)],
    );
    const glow = [BoxShadow(color: Color(0x809FD3EE), blurRadius: 8)];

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
            decoration: const BoxDecoration(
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
            decoration: const BoxDecoration(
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
              color: Colors.white.withValues(alpha: 0.08),
              child: bar,
            ),
          ),
        ),
        if (p != null) ...[
          const SizedBox(height: 8),
          Text(
            '${(p.clamp(0.0, 1.0) * 100).round()}%',
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: FfTokens.nocturneT3,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}
