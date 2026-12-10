import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/ff_tokens.dart';

/// Light-mode photo loading: a caption typing itself out over a thin
/// progress bar, with the status and percentage underneath. Pure type and
/// one line of colour, no card.
class FloCaptionTypingLoader extends StatefulWidget {
  const FloCaptionTypingLoader({
    super.key,
    required this.title,
    required this.status,
    this.progress,
    this.action,
    this.caption,
    this.captionSize = 20,
    this.width = 560,
  });

  /// Width of the block, and so of the progress bar.
  final double width;

  /// Font size of the typed line (the small labels keep their size).
  final double captionSize;

  /// The line to type. When set it is typed once and stays; when null the
  /// sample captions cycle.
  final String? caption;

  /// Small label above the caption, e.g. "Getting your game ready".
  final String title;

  /// Status copy under the bar (e.g. "Building thumbnails · 24 of 48").
  final String status;

  /// 0..1 when known; null runs an indeterminate sweep.
  final double? progress;

  /// Optional control under the status (e.g. a Stop button).
  final Widget? action;

  static const List<String> captions = [
    'TORONTO, CANADA – MARCH 3: Players line up for the anthem before the game.',
    'Fans cheer as the home side takes the ice for warm-up at the arena.',
    'A goaltender stretches in the crease before the opening face-off.',
  ];

  @override
  State<FloCaptionTypingLoader> createState() => _FloCaptionTypingLoaderState();
}

class _FloCaptionTypingLoaderState extends State<FloCaptionTypingLoader>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _elapsed = Duration.zero;

  static const double _cps = 26;

  /// Typing speed for the caller's own caption (the matchup line).
  static const double _ownCps = 60;
  static const double _hold = 2.2;
  static const double _erase = 0.5;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => setState(() => _elapsed = d))..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Which caption, how much of it is shown, and whether it is still typing.
  (String, int, bool) _typed(double t) {
    final own = widget.caption;
    if (own != null) {
      final n = (t * _ownCps).floor().clamp(0, own.length);
      return (own, n, n < own.length);
    }
    final lines = FloCaptionTypingLoader.captions;
    var i = 0;
    while (true) {
      final line = lines[i % lines.length];
      final dur = line.length / _cps + _hold + _erase;
      if (t < dur || i > 10000) break;
      t -= dur;
      i++;
    }
    final line = lines[i % lines.length];
    final typeS = line.length / _cps;
    if (t < typeS) return (line, (t * _cps).floor(), true);
    if (t < typeS + _hold) return (line, line.length, false);
    final k = 1 - (t - typeS - _hold) / _erase;
    return (line, (line.length * k).floor().clamp(0, line.length), false);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final t = _elapsed.inMicroseconds / 1e6;
    final (line, shown, typing) = reduce
        ? (
            widget.caption ?? FloCaptionTypingLoader.captions.first,
            (widget.caption ?? FloCaptionTypingLoader.captions.first).length,
            false
          )
        : _typed(t);
    final caretOn = typing || (t * 1.7) % 1.0 < 0.55;
    // The text types out first; only then do the bar and status start.
    // (The real loading runs underneath the whole time, so nothing waits.)
    final own = widget.caption;
    final ready = reduce || own == null || t >= own.length / _ownCps + 0.15;
    final p = ready ? widget.progress : 0.0;
    final caret = Opacity(
      opacity: caretOn ? 1 : 0,
      child: Container(
        width: 2,
        height: 22,
        margin: const EdgeInsets.only(left: 1),
        color: FfTokens.nocturneAc,
      ),
    );

    final captionStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: widget.captionSize,
      height: 1.45,
      fontWeight: FontWeight.w500,
      color: FfTokens.nocturneTx,
    );
    final metaStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12.5,
      height: 1.3,
      fontWeight: FontWeight.w500,
      color: FfTokens.nocturneT2,
    );

    return SizedBox(
      width: widget.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title.toUpperCase(),
            style: metaStyle.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              color: FfTokens.nocturneT3,
            ),
          ),
          const SizedBox(height: 12),
          // Two lines reserved so the bar never jumps as the text wraps.
          SizedBox(
            height: 20 * 1.45 * 2,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: line.substring(0, shown)),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: caret,
                  ),
                ],
              ),
              style: captionStyle,
              maxLines: 2,
            ),
          ),
          const SizedBox(height: 20),
          _bar(p, t, reduce),
          const SizedBox(height: 10),
          AnimatedOpacity(
            opacity: ready ? 1 : 0,
            duration: const Duration(milliseconds: 260),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  ),
                ),
                if (p != null)
                  Text(
                    '${(p.clamp(0.0, 1.0) * 100).round()}%',
                    style: metaStyle.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          if (widget.action != null) ...[
            const SizedBox(height: 8),
            AnimatedOpacity(
              opacity: ready ? 1 : 0,
              duration: const Duration(milliseconds: 260),
              child: IgnorePointer(ignoring: !ready, child: widget.action!),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bar(double? p, double t, bool reduce) {
    const h = 3.0;
    final track = FfTokens.nocturneTx.withValues(alpha: 0.08);
    final fill = FfTokens.nocturneAc;
    return ClipRRect(
      borderRadius: BorderRadius.circular(h / 2),
      child: SizedBox(
        height: h,
        width: widget.width,
        child: ColoredBox(
          color: track,
          child: p != null
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: p.clamp(0.0, 1.0)),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    builder: (context, v, _) => FractionallySizedBox(
                      widthFactor: v,
                      heightFactor: 1,
                      child: ColoredBox(color: fill),
                    ),
                  ),
                )
              : reduce
                  ? const SizedBox.shrink()
                  : LayoutBuilder(
                      builder: (context, c) {
                        final w = c.maxWidth;
                        final k =
                            Curves.easeInOutSine.transform((t / 1.6) % 1.0);
                        final segW = w * 0.3;
                        return Stack(
                          children: [
                            Positioned(
                              left: -segW + k * (w + segW),
                              top: 0,
                              bottom: 0,
                              width: segW,
                              child: ColoredBox(color: fill),
                            ),
                          ],
                        );
                      },
                    ),
        ),
      ),
    );
  }
}
