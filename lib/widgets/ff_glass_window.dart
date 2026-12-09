import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../theme/ff_panel.dart';
import '../theme/ff_tokens.dart';
import 'preferences_shared.dart';

/// A floating, frosted-glass window for desktop dialogs: a title bar you can
/// drag, edges and corners you can drag to resize, an optional footer, and
/// the same glass recipe as the workspace panels ([FfPanel]).
///
/// Use it as the whole body of a `showDialog` builder; it fills the dialog
/// route and positions itself. Double-click the title bar to restore the
/// starting size and centre it again.
///
/// With [compact], the window keeps [initialSize]'s width, hugs its content
/// vertically and isn't resizable: for short forms.
class FfGlassWindow extends StatefulWidget {
  const FfGlassWindow({
    super.key,
    required this.title,
    required this.child,
    this.onClose,
    this.subtitle,
    this.icon,
    this.footer,
    this.initialSize = const Size(1100, 720),
    this.minSize = const Size(720, 460),
    this.compact = false,
  });

  final String title;

  /// Shown after the title, dimmed (e.g. the current section).
  final String? subtitle;
  final IconData? icon;
  final Widget child;

  /// Null hides the close button (e.g. a required first-run step).
  final VoidCallback? onClose;

  /// Fixed width, height fits the content, no resize grips.
  final bool compact;

  /// Pinned under [child], above a hairline (e.g. a Save button row).
  final Widget? footer;

  /// Preferred starting size; shrunk to fit the screen.
  final Size initialSize;
  final Size minSize;

  @override
  State<FfGlassWindow> createState() => _FfGlassWindowState();
}

class _FfGlassWindowState extends State<FfGlassWindow> {
  /// Window frame within the dialog route. Null until the first layout.
  Rect? _rect;
  Size? _lastBounds;
  final _panelKey = GlobalKey();
  bool _centredOnContent = false;

  static const double _margin = 8;
  static const double _gripSize = 7;
  static const double _titleHeight = 42;

  FfTokens get _t => Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;

  Rect _initialRect(Size bounds) {
    final w = math.min(widget.initialSize.width, bounds.width - _margin * 4);
    final h = math.min(widget.initialSize.height, bounds.height - _margin * 4);
    return Rect.fromLTWH((bounds.width - w) / 2, (bounds.height - h) / 2, w, h);
  }

  double _minW(Size b) => math.min(widget.minSize.width, b.width - _margin * 2);
  double _minH(Size b) => widget.compact
      ? 0
      : math.min(widget.minSize.height, b.height - _margin * 2);

  /// Compact windows: track the content's real height so moving and
  /// clamping use it, and centre on it once it's first known.
  void _measureCompact(Size b) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _rect == null) return;
      final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final h = box.size.height;
      if (!_centredOnContent) {
        _centredOnContent = true;
        setState(() => _rect = Rect.fromLTWH(
              _rect!.left,
              math.max(_margin, (b.height - h) / 2),
              _rect!.width,
              h,
            ));
      } else if ((h - _rect!.height).abs() > 0.5) {
        setState(() => _rect = _clamp(
              Rect.fromLTWH(_rect!.left, _rect!.top, _rect!.width, h),
              b,
            ));
      }
    });
  }

  /// Keeps the window on screen and at least [minSize].
  Rect _clamp(Rect r, Size b) {
    final w = r.width.clamp(_minW(b), b.width - _margin * 2).toDouble();
    final h = r.height.clamp(_minH(b), b.height - _margin * 2).toDouble();
    final l = r.left.clamp(_margin, b.width - _margin - w).toDouble();
    final t = r.top.clamp(_margin, b.height - _margin - h).toDouble();
    return Rect.fromLTWH(l, t, w, h);
  }

  void _move(Offset d, Size b) {
    setState(() => _rect = _clamp(_rect!.shift(d), b));
  }

  /// [edge] is a unit vector: x -1 = left edge, 1 = right; y -1 = top, 1 = bottom.
  void _resize(Offset d, Alignment edge, Size b) {
    var r = _rect!;
    var l = r.left, t = r.top, rt = r.right, bt = r.bottom;
    if (edge.x < 0) {
      l = (l + d.dx).clamp(_margin, rt - _minW(b)).toDouble();
    } else if (edge.x > 0) {
      rt = (rt + d.dx).clamp(l + _minW(b), b.width - _margin).toDouble();
    }
    if (edge.y < 0) {
      t = (t + d.dy).clamp(_margin, bt - _minH(b)).toDouble();
    } else if (edge.y > 0) {
      bt = (bt + d.dy).clamp(t + _minH(b), b.height - _margin).toDouble();
    }
    setState(() => _rect = Rect.fromLTRB(l, t, rt, bt));
  }

  MouseCursor _cursorFor(Alignment a) {
    if (a.x != 0 && a.y != 0) {
      return (a.x == a.y)
          ? SystemMouseCursors.resizeUpLeftDownRight
          : SystemMouseCursors.resizeUpRightDownLeft;
    }
    return a.x != 0
        ? SystemMouseCursors.resizeLeftRight
        : SystemMouseCursors.resizeUpDown;
  }

  Widget _resizeGrip(Alignment edge, Size b) {
    final horizontalEdge = edge.y != 0 && edge.x == 0;
    final verticalEdge = edge.x != 0 && edge.y == 0;
    const corner = _gripSize * 2;
    return Positioned(
      left: edge.x < 0 ? -_gripSize / 2 : (horizontalEdge ? corner : null),
      right: edge.x > 0 ? -_gripSize / 2 : (horizontalEdge ? corner : null),
      top: edge.y < 0 ? -_gripSize / 2 : (verticalEdge ? corner : null),
      bottom: edge.y > 0 ? -_gripSize / 2 : (verticalEdge ? corner : null),
      width: verticalEdge ? _gripSize : (horizontalEdge ? null : corner),
      height: horizontalEdge ? _gripSize : (verticalEdge ? null : corner),
      child: MouseRegion(
        cursor: _cursorFor(edge),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanUpdate: (d) => _resize(d.delta, edge, b),
        ),
      ),
    );
  }

  Widget _titleBar(Size b) {
    final titleStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: _t.text,
      letterSpacing: 0.1,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => _move(d.delta, b),
      onDoubleTap: () => setState(() {
        _rect = _initialRect(b);
        _centredOnContent = false;
      }),
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: Container(
          height: _titleHeight,
          padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
          decoration: BoxDecoration(
            color: ffAdapt(Colors.white).withValues(alpha: 0.035),
            border: Border(
              bottom: BorderSide(color: ffAdapt(Colors.white).withValues(alpha: 0.07)),
            ),
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 15, color: _t.textSecondary),
                const SizedBox(width: 8),
              ],
              Text(widget.title, style: titleStyle),
              if (widget.subtitle != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '/',
                    style: titleStyle.copyWith(color: _t.textTertiary),
                  ),
                ),
                Expanded(
                  child: Text(
                    widget.subtitle!,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle.copyWith(
                      color: _t.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              if (widget.onClose != null)
                _CloseButton(onTap: widget.onClose!, t: _t)
              else
                const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }

  Widget _panel(Size b) {
    final compact = widget.compact;
    return Material(
      key: _panelKey,
      type: MaterialType.transparency,
      child: FfPanel(
        color: _t.bg,
        radius: FfTokens.radiusCard,
        child: Column(
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _titleBar(b),
            Flexible(
              fit: compact ? FlexFit.loose : FlexFit.tight,
              child: widget.child,
            ),
            if (widget.footer != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.10),
                  border: Border(
                    top: BorderSide(
                      color: ffAdapt(Colors.white).withValues(alpha: 0.07),
                    ),
                  ),
                ),
                child: widget.footer!,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final b = constraints.biggest;
        if (_rect == null) {
          _rect = _initialRect(b);
        } else if (_lastBounds != b) {
          _rect = _clamp(_rect!, b);
        }
        _lastBounds = b;
        final r = _rect!;
        if (widget.compact) {
          _measureCompact(b);
          return Stack(
            children: [
              Positioned(
                left: r.left,
                top: _centredOnContent ? r.top : _margin,
                width: r.width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: b.height - _margin * 2,
                  ),
                  // Invisible until centred on its real height.
                  child: Opacity(
                    opacity: _centredOnContent ? 1 : 0,
                    child: _panel(b),
                  ),
                ),
              ),
            ],
          );
        }
        return Stack(
          children: [
            Positioned.fromRect(
              rect: r,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(child: _panel(b)),
                  for (final edge in const [
                    Alignment.topCenter,
                    Alignment.bottomCenter,
                    Alignment.centerLeft,
                    Alignment.centerRight,
                    Alignment.topLeft,
                    Alignment.topRight,
                    Alignment.bottomLeft,
                    Alignment.bottomRight,
                  ])
                    _resizeGrip(edge, b),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap, required this.t});

  final VoidCallback onTap;
  final FfTokens t;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Close',
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          hoverColor: t.hover,
          mouseCursor: SystemMouseCursors.click,
          child: SizedBox(
            width: 28,
            height: 28,
            child:
                Icon(PhosphorIconsRegular.x, size: 15, color: t.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// The standard footer for a [FfGlassWindow]: a short note on the left and
/// a primary Save button bottom-right, with an optional Cancel beside it.
class GlassWindowSaveFooter extends StatelessWidget {
  const GlassWindowSaveFooter({
    super.key,
    required this.onSave,
    this.note,
    this.noteIcon = PhosphorIconsRegular.checkCircle,
    this.saveLabel = 'Save',
    this.saving = false,
    this.onCancel,
    this.padding = const EdgeInsets.fromLTRB(16, 10, 14, 10),
  });

  /// Null disables the button (e.g. a required field is empty).
  final VoidCallback? onSave;
  final String? note;
  final IconData noteIcon;
  final String saveLabel;

  /// Shows "Saving…" and disables the button.
  final bool saving;
  final VoidCallback? onCancel;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          if (note != null) ...[
            Icon(noteIcon, size: 14, color: t.textTertiary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                note!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  color: t.textTertiary,
                ),
              ),
            ),
          ] else
            const Spacer(),
          const SizedBox(width: 12),
          if (onCancel != null) ...[
            PreferencesButton(
              label: 'Cancel',
              height: 32,
              enabled: !saving,
              onPressed: onCancel,
            ),
            const SizedBox(width: 8),
          ],
          PreferencesButton(
            label: saving ? 'Saving…' : saveLabel,
            icon: PhosphorIconsRegular.floppyDisk,
            primary: true,
            height: 32,
            enabled: !saving && onSave != null,
            onPressed: onSave,
          ),
        ],
      ),
    );
  }
}
