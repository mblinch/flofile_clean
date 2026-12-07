import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';

/// Header pin control shown when nothing is pinned in a column.
///
/// Idle: a single pin icon. Tap → pin mode, where the header reads
/// "Click a player to pin · Esc" and the next tap in the column pins.
class PinModeButton extends StatefulWidget {
  const PinModeButton({
    super.key,
    required this.noun,
    required this.active,
    required this.onTap,
  });

  /// "player" or "verb".
  final String noun;

  /// True while this column is choosing what to pin.
  final bool active;

  /// Toggles pin mode for this column.
  final VoidCallback onTap;

  @override
  State<PinModeButton> createState() => _PinModeButtonState();
}

class _PinModeButtonState extends State<PinModeButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final ink = active
        ? FfTokens.nocturneTx
        : (_hovered ? FfTokens.nocturneTx : FfTokens.nocturneT2);

    final child = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      height: 24,
      padding: EdgeInsets.symmetric(horizontal: active ? 8 : 6),
      decoration: BoxDecoration(
        color: active
            ? FfTokens.nocturneAccentSoft
            : (_hovered ? FfTokens.nocturneHv : Colors.transparent),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: active ? FfTokens.nocturneAccentEdge : Colors.transparent,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PhosphorIcon(
            active ? PhosphorIconsFill.pushPin : PhosphorIconsRegular.pushPin,
            size: 13,
            color: active ? FfTokens.focus : ink,
          ),
          if (active) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Click a ${widget.noun} to pin · Esc',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  color: ink,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Tooltip(
      message: active
          ? 'Cancel pinning'
          : 'Pin a ${widget.noun}: it stays selected on every photo\n'
              'Shortcut: ⌘-Click or long press a ${widget.noun}',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: child,
        ),
      ),
    );
  }
}

/// Soft teal outline around a column while it is in pin mode, so it is clear
/// the next click does something different.
class PinModeFrame extends StatelessWidget {
  const PinModeFrame({
    super.key,
    required this.active,
    required this.child,
    this.radius = 12,
  });

  final bool active;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: active ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: FfTokens.focus, width: 1.5),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
