import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Shows the pointing-hand cursor over clickable controls.
///
/// Material uses an arrow for buttons on desktop. This wraps the app and
/// switches to a hand when the control under the pointer accepts a tap.
/// Text, resize, grab, and other explicit cursors stay as they are.
///
/// Intentionally a parent [MouseRegion], not a Stack overlay. A full-screen
/// translucent overlay steals hover from widgets underneath (photo loupe).
///
/// On iOS/Android this is a no-op.
class ClickHandCursor extends StatefulWidget {
  const ClickHandCursor({super.key, required this.child});

  final Widget child;

  @override
  State<ClickHandCursor> createState() => _ClickHandCursorState();
}

class _ClickHandCursorState extends State<ClickHandCursor> {
  MouseCursor _cursor = MouseCursor.defer;

  static bool get _isTouchPrimaryPlatform {
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
        return true;
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        return false;
    }
  }

  void _onHover(PointerHoverEvent event) {
    if (!mounted) return;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      event.position,
      event.viewId,
    );
    final next = _cursorFor(result);
    if (!mounted) return;
    if (next != _cursor) setState(() => _cursor = next);
  }

  void _clearCursor() {
    if (!mounted) return;
    if (_cursor != MouseCursor.defer) {
      setState(() => _cursor = MouseCursor.defer);
    }
  }

  MouseCursor _cursorFor(HitTestResult result) {
    final self = context.findRenderObject();
    var clickable = false;
    for (final entry in result.path) {
      final target = entry.target;
      if (identical(target, self)) continue;
      if (target is RenderMouseRegion) {
        final cursor = target.cursor;
        if (cursor != MouseCursor.defer && cursor != SystemMouseCursors.basic) {
          return MouseCursor.defer;
        }
      }
      if (target is RenderSemanticsGestureHandler && target.onTap != null) {
        clickable = true;
      } else if (target is RenderSemanticsAnnotations &&
          target.properties.onTap != null) {
        clickable = true;
      }
    }
    return clickable ? SystemMouseCursors.click : MouseCursor.defer;
  }

  @override
  Widget build(BuildContext context) {
    if (_isTouchPrimaryPlatform) {
      return widget.child;
    }
    return MouseRegion(
      cursor: _cursor,
      onHover: _onHover,
      onExit: (_) => _clearCursor(),
      child: widget.child,
    );
  }
}
