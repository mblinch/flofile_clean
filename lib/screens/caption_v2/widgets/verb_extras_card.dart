import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';

/// The picked verb's follow-up choices (baseball): runs on a home run, RBI on
/// a hit, the base on a running play, and the reaction.
///
/// One labelled card so the choices read as part of the verb instead of
/// loose controls: a title naming the verb, then one row per question with
/// full-word buttons. Renders nothing when the verb has no follow-ups.
class VerbExtrasCard extends StatelessWidget {
  const VerbExtrasCard({
    super.key,
    required this.controller,
    this.padding = const EdgeInsets.fromLTRB(8, 8, 8, 0),
    this.narrow = false,
  });

  /// Narrow card (one verb button wide): each question's label sits above
  /// its buttons instead of beside them.
  final bool narrow;

  final CaptionV2Controller controller;
  final EdgeInsetsGeometry padding;

  /// Verb whose pop-up the user closed (by clicking away); it stays closed
  /// until that verb is clicked again or another verb is picked.
  static final dismissedFor = ValueNotifier<String?>(null);

  /// Whether the pop-up for [c]'s picked verb is showing.
  static bool isOpen(CaptionV2Controller c) =>
      hasExtras(c) && dismissedFor.value != c.selectedVerb;

  /// Whether [controller]'s picked verb has anything to ask.
  static bool hasExtras(CaptionV2Controller c) {
    final key = c.selectedVerb;
    if (key == null) return false;
    return c.verbNeedsRbi(key) ||
        c.verbNeedsBase(key) ||
        c.verbNeedsCelebration(key);
  }

  /// Height of the card itself (without [padding]) for [c]'s picked verb;
  /// zero when it has no follow-ups. Lets a fitted grid reserve the room.
  static double heightFor(CaptionV2Controller c, {bool narrow = false}) {
    final key = c.selectedVerb;
    if (key == null) return 0;
    final rows = (c.verbNeedsRbi(key) ? 1 : 0) +
        (c.verbNeedsBase(key) ? 1 : 0) +
        (c.verbNeedsCelebration(key) ? 1 : 0);
    // 8 top pad + 12 title + 10 bottom pad + 2 border, then 8 gap + 30 a row.
    // Narrow adds a 10px label and 5px gap above each row of buttons.
    return rows == 0 ? 0 : 32 + (narrow ? 53.0 : 38.0) * rows;
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final key = c.selectedVerb;
    if (key == null || !hasExtras(c)) return const SizedBox.shrink();
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final label = c.verbDefinition(key)?.label ?? key;
    final homeRun = key == 'Home Run';

    final rows = <Widget>[
      if (c.verbNeedsRbi(key))
        _Row(
          narrow: narrow,
          tokens: t,
          label: homeRun ? 'Runs' : 'RBI',
          options: homeRun
              ? const [
                  _Option('Solo', 1),
                  _Option('2-run', 2),
                  _Option('3-run', 3),
                  _Option('Slam', 4),
                ]
              : const [
                  _Option('1', 1),
                  _Option('2', 2),
                  _Option('3', 3),
                ],
          selected: c.rbi == 0 ? null : c.rbi,
          // Tapping the lit choice again clears it.
          onPick: (value) => c.setRbi(c.rbi == value ? 0 : value as int),
        ),
      if (c.verbNeedsBase(key))
        _Row(
          narrow: narrow,
          tokens: t,
          label: 'Base',
          options: const [
            _Option('1st', '1B'),
            _Option('2nd', '2B'),
            _Option('3rd', '3B'),
            _Option('Home', 'Home'),
          ],
          selected: c.selectedBase,
          onPick: (value) => c.setSelectedBase(
            c.selectedBase == value ? null : value as String,
          ),
        ),
      if (c.verbNeedsCelebration(key))
        _Row(
          narrow: narrow,
          tokens: t,
          label: 'Reaction',
          options: [
            for (final option in c.reactionOptionsFor(key))
              _Option(option, option),
          ],
          selected: c.celebrationType,
          // setCelebrationType already clears on a second tap.
          onPick: (value) => c.setCelebrationType(value as String),
        ),
    ];

    final light = ffLightMode.value;
    final radius = BorderRadius.circular(12);
    return Padding(
      padding: padding,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: light ? FfPanel.glassDepthLight : FfPanel.glassDepth,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
              // Frosted glass: a see-through fill lit from the top, with a rim
              // that is brighter along the top edge.
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color:
                      light ? const Color(0x2418212B) : const Color(0x38FFFFFF),
                ),
              ),
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: light
                      ? const [Color(0xE6FFFFFF), Color(0xCCF3F6F9)]
                      : const [Color(0x8C2A3948), Color(0x99101821)],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 3,
                        height: 12,
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          label.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: t.text,
                            height: 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'DETAILS',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.9,
                          color: t.textTertiary,
                          height: 1,
                        ),
                      ),
                    ],
                  ),
                  for (final row in rows) ...[
                    const SizedBox(height: 8),
                    row,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wraps the picked verb's button and floats its [VerbExtrasCard] just under
/// it, over whatever is below (nothing moves to make room). Clicking away
/// closes it; clicking the verb again brings it back.
class VerbExtrasAnchor extends StatefulWidget {
  const VerbExtrasAnchor({
    super.key,
    required this.controller,
    required this.child,
    this.matchWidth = false,
    this.width = 300,
  });

  final CaptionV2Controller controller;
  final Widget child;

  /// Pop-up as wide as the button (Visual's verb tiles); else [width].
  final bool matchWidth;
  final double width;

  @override
  State<VerbExtrasAnchor> createState() => _VerbExtrasAnchorState();
}

class _VerbExtrasAnchorState extends State<VerbExtrasAnchor> {
  final _portal = OverlayPortalController();
  final _targetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _portal.show();
  }

  void _dismiss() {
    final key = widget.controller.selectedVerb;
    if (key != null && VerbExtrasCard.isOpen(widget.controller)) {
      VerbExtrasCard.dismissedFor.value = key;
    }
  }

  static const _gap = 4.0;
  static const _edge = 8.0;

  /// Where the pop-up goes, in the overlay's own coordinates. Measured after
  /// each frame, once the verb button has its final place.
  Rect? _place;

  void _measure() {
    if (!mounted) return;
    final box = _targetKey.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || overlay is! RenderBox) return;
    final target = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final area = overlay.size;
    final room = (area.width - _edge * 2).clamp(120.0, 4000.0);
    final w =
        (widget.matchWidth ? target.width.clamp(190.0, 4000.0) : widget.width)
            .clamp(120.0, room)
            .toDouble();
    final h = VerbExtrasCard.heightFor(
      widget.controller,
      narrow: widget.matchWidth,
    );
    final maxX = area.width - w - _edge;
    final x = maxX <= _edge ? _edge : target.left.clamp(_edge, maxX);
    var y = target.bottom + _gap;
    // No room below: open above the verb instead.
    if (y + h > area.height - _edge) y = target.top - _gap - h;
    final place = Rect.fromLTWH(x.toDouble(), y, w, h);
    if (place != _place) setState(() => _place = place);
  }

  @override
  Widget build(BuildContext context) {
    // Re-place when the window is resized.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final place = _place;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (overlayContext) {
        if (place == null) return const SizedBox.shrink();
        return Positioned(
          left: place.left,
          top: place.top,
          width: place.width,
          child: ListenableBuilder(
            listenable: Listenable.merge(
              [widget.controller, VerbExtrasCard.dismissedFor],
            ),
            builder: (context, _) {
              if (!VerbExtrasCard.isOpen(widget.controller)) {
                return const SizedBox.shrink();
              }
              return TapRegion(
                groupId: this,
                onTapOutside: (_) => _dismiss(),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(
                      offset: Offset(0, -4 * (1 - v)),
                      child: child,
                    ),
                  ),
                  child: VerbExtrasCard(
                    controller: widget.controller,
                    padding: EdgeInsets.zero,
                    narrow: widget.matchWidth,
                  ),
                ),
              );
            },
          ),
        );
      },
      child: TapRegion(
        groupId: this,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          // Clicking the verb again re-opens a closed pop-up.
          onPointerDown: (_) => VerbExtrasCard.dismissedFor.value = null,
          child: KeyedSubtree(key: _targetKey, child: widget.child),
        ),
      ),
    );
  }
}

class _Option {
  const _Option(this.label, this.value);

  final String label;
  final Object value;
}

class _Row extends StatelessWidget {
  const _Row({
    required this.narrow,
    required this.tokens,
    required this.label,
    required this.options,
    required this.selected,
    required this.onPick,
  });

  final bool narrow;
  final FfTokens tokens;
  final String label;
  final List<_Option> options;
  final Object? selected;
  final ValueChanged<Object> onPick;

  @override
  Widget build(BuildContext context) {
    final choices = Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) SizedBox(width: narrow ? 4 : 6),
          Expanded(
            child: _Choice(
              tokens: tokens,
              label: options[i].label,
              selected: options[i].value == selected,
              onTap: () => onPick(options[i].value),
            ),
          ),
        ],
      ],
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 10,
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: tokens.textTertiary,
                height: 1,
              ),
            ),
          ),
          const SizedBox(height: 5),
          choices,
        ],
      );
    }
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: tokens.textSecondary,
              height: 1,
            ),
          ),
        ),
        Expanded(child: choices),
      ],
    );
  }
}

class _Choice extends StatefulWidget {
  const _Choice({
    required this.tokens,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final FfTokens tokens;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            height: 30,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: selected
                  ? t.accent.withValues(alpha: 0.22)
                  : (_hovered
                      ? t.text.withValues(alpha: 0.08)
                      : t.text.withValues(alpha: 0.04)),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: selected ? t.accent.withValues(alpha: 0.85) : t.divider,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                widget.label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? t.text : t.textSecondary,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
