import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../theme/ff_tokens.dart';

/// Colors for [showFfMenu]. [session] is the New Session screen.
/// [of] follows the caption workspace theme.
class FfMenuColors {
  const FfMenuColors({
    required this.fill,
    required this.hover,
    required this.selected,
    required this.text,
    required this.border,
    required this.divider,
  });

  final Color fill;
  final Color hover;
  final Color selected;
  final Color text;
  final Color border;
  final Color divider;

  static final session = FfMenuColors(
    fill: FfTokens.sessionPanel,
    hover: FfTokens.sessionHv,
    selected: FfTokens.sessionHv,
    text: FfTokens.sessionTx,
    border: FfTokens.sessionLn2,
    divider: FfTokens.sessionLn2,
  );

  static FfMenuColors of(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return FfMenuColors(
      fill: tokens.surface,
      hover: tokens.hover,
      selected: tokens.selected,
      text: tokens.text,
      border: tokens.inputBorder,
      divider: tokens.divider,
    );
  }
}

/// Floating menu card: frosted glass, same recipe as the account menu and
/// the styled dialogs (blurred backdrop, translucent tint, lit rim).
///
/// Every right-click menu and dropdown in the app sits on this surface, so
/// they all read as one family.
class FfMenuSurface extends StatelessWidget {
  const FfMenuSurface({
    super.key,
    required this.child,
    this.maxHeight = 300,
    this.radius = 12,
    // Kept for callers; glass uses one tint and rim everywhere.
    Color? color,
    Color? borderColor,
  });

  final Widget child;
  final double maxHeight;
  final double radius;

  static final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
    side: BorderSide(color: FfTokens.sessionLn2),
  );

  /// Glass tint laid over the blurred backdrop.
  static Color get glassFill => ffLightMode.value
      ? const Color(0xFFFFFFFF).withValues(alpha: 0.80)
      : const Color(0xFF161C25).withValues(alpha: 0.62);

  /// Row washes that sit on glass (opaque fills would kill the frost).
  static Color get glassHover => ffLightMode.value
      ? const Color(0x1218212B)
      : const Color(0x17FFFFFF);
  static Color get glassSelected => ffLightMode.value
      ? const Color(0x1F18212B)
      : const Color(0x24FFFFFF);
  static Color get glassDivider => ffLightMode.value
      ? const Color(0x1A18212B)
      : const Color(0x1AFFFFFF);

  @override
  Widget build(BuildContext context) {
    final light = ffLightMode.value;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: light ? 0.16 : 0.38),
            blurRadius: 28,
            spreadRadius: -4,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: CustomPaint(
            foregroundPainter: _FfMenuRimPainter(radius: radius, light: light),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                constraints: BoxConstraints(maxHeight: maxHeight),
                decoration: BoxDecoration(borderRadius: r, color: glassFill),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Soft top-left sheen plus a 1px rim that is brighter along the top edge.
class _FfMenuRimPainter extends CustomPainter {
  const _FfMenuRimPainter({required this.radius, required this.light});

  final double radius;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    if (!light) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(full, Radius.circular(radius)),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: const Alignment(0.2, 0.4),
            colors: [
              Colors.white.withValues(alpha: 0.05),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(full),
      );
    }
    final rect = full.deflate(0.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius - 0.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0x2418212B), Color(0x2418212B)]
              : const [Color(0x38FFFFFF), Color(0x14FFFFFF)],
          stops: const [0, 0.5],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _FfMenuRimPainter old) =>
      old.radius != radius || old.light != light;
}

/// One row in [showFfMenu]. A null [value] is a real choice, not a dismiss.
///
/// When [submenu] is set, hovering (or tapping) the row opens a flyout to the
/// right; choosing a submenu item closes the whole menu with that value.
class FfMenuChoice<T> {
  const FfMenuChoice({
    required this.child,
    this.value,
    this.enabled = true,
    this.selected = false,
    this.trailingBuilder,
    this.submenu,
    this.submenuWidth = 200,
  }) : divider = false;

  const FfMenuChoice.divider()
      : child = const SizedBox.shrink(),
        value = null,
        enabled = false,
        selected = false,
        trailingBuilder = null,
        submenu = null,
        submenuWidth = 200,
        divider = true;

  final Widget child;
  final T? value;
  final bool enabled;
  final bool selected;
  final bool divider;
  final Widget Function(BuildContext context, VoidCallback close)?
      trailingBuilder;
  final List<FfMenuChoice<T>>? submenu;
  final double submenuWidth;

  bool get hasSubmenu => submenu != null && submenu!.isNotEmpty;
}

class FfMenuResult<T> {
  const FfMenuResult(this.value);
  final T? value;
}

final ffMenuTextStyle = TextStyle(
  fontFamily: FfTokens.fontFamily,
  fontSize: 13,
  fontWeight: FontWeight.w500,
  color: FfTokens.sessionTx,
);

/// Where a menu sits relative to [showFfMenu]'s anchor.
enum FfMenuPlace { below, left, right }

/// Opens a menu anchored under [anchorGlobal], matching the session team menu.
Future<FfMenuResult<T>?> showFfMenu<T>({
  required BuildContext context,
  required Rect anchorGlobal,
  required List<FfMenuChoice<T>> choices,
  double? width,
  double maxHeight = 300,
  bool scrollable = true,
  Color? color,
  FfMenuColors? colors,
  FfMenuPlace place = FfMenuPlace.below,
}) {
  final overlayState = Overlay.of(context);
  final overlayBox =
      overlayState.context.findRenderObject() as RenderBox?;
  if (overlayBox == null || !overlayBox.hasSize) return Future.value();

  final resolved = colors ?? FfMenuColors.of(context);
  final chrome = color == null
      ? resolved
      : FfMenuColors(
          fill: color,
          hover: resolved.hover,
          selected: resolved.selected,
          text: resolved.text,
          border: resolved.border,
          divider: resolved.divider,
        );
  final topLeft = overlayBox.globalToLocal(anchorGlobal.topLeft);
  final menuWidth = width ?? anchorGlobal.width;
  final anchor = Rect.fromLTWH(
    topLeft.dx,
    topLeft.dy,
    anchorGlobal.width,
    anchorGlobal.height,
  );

  final completer = Completer<FfMenuResult<T>?>();
  late OverlayEntry entry;
  var closed = false;

  void close([FfMenuResult<T>? result]) {
    if (closed) return;
    closed = true;
    entry.remove();
    if (!completer.isCompleted) completer.complete(result);
  }

  entry = OverlayEntry(
    builder: (menuContext) {
      return _FfMenuOverlay<T>(
        anchor: anchor,
        menuWidth: menuWidth,
        place: place,
        choices: choices,
        chrome: chrome,
        scrollable: scrollable,
        maxHeight: maxHeight,
        onSelect: (value) => close(FfMenuResult(value)),
        onDismiss: () => close(),
      );
    },
  );
  overlayState.insert(entry);
  return completer.future;
}

class _FfMenuOverlay<T> extends StatefulWidget {
  const _FfMenuOverlay({
    required this.anchor,
    required this.menuWidth,
    required this.place,
    required this.choices,
    required this.chrome,
    required this.scrollable,
    required this.maxHeight,
    required this.onSelect,
    required this.onDismiss,
  });

  final Rect anchor;
  final double menuWidth;
  final FfMenuPlace place;
  final List<FfMenuChoice<T>> choices;
  final FfMenuColors chrome;
  final bool scrollable;
  final double maxHeight;
  final ValueChanged<T?> onSelect;
  final VoidCallback onDismiss;

  @override
  State<_FfMenuOverlay<T>> createState() => _FfMenuOverlayState<T>();
}

class _FfMenuOverlayState<T> extends State<_FfMenuOverlay<T>> {
  int? _openSubmenuIndex;
  Rect? _submenuAnchor;
  final Map<int, GlobalKey> _rowKeys = {};
  Timer? _closeTimer;

  GlobalKey _keyFor(int index) =>
      _rowKeys.putIfAbsent(index, GlobalKey.new);

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _cancelClose() {
    _closeTimer?.cancel();
    _closeTimer = null;
  }

  void _scheduleClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() {
        _openSubmenuIndex = null;
        _submenuAnchor = null;
      });
    });
  }

  void _openSubmenu(int index) {
    _cancelClose();
    final box =
        _keyFor(index).currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.hasSize) return;
    final origin = overlayBox.globalToLocal(box.localToGlobal(Offset.zero));
    final next = origin & box.size;
    if (_openSubmenuIndex == index && _submenuAnchor == next) return;
    setState(() {
      _openSubmenuIndex = index;
      _submenuAnchor = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final chrome = widget.chrome;
    final openIndex = _openSubmenuIndex;
    final openChoice =
        openIndex != null ? widget.choices[openIndex] : null;
    final submenuAnchor = _submenuAnchor;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onDismiss,
            onSecondaryTap: widget.onDismiss,
          ),
        ),
        CustomSingleChildLayout(
          delegate: _FfMenuPositionDelegate(
            anchor: widget.anchor,
            menuWidth: widget.menuWidth,
            place: widget.place,
          ),
          child: Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                widget.onDismiss();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: FfMenuSurface(
              maxHeight:
                  widget.scrollable ? widget.maxHeight : double.infinity,
              child: _FfMenuBody(
                children: [
                  for (var i = 0; i < widget.choices.length; i++)
                    if (widget.choices[i].divider)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: FfMenuSurface.glassDivider,
                        ),
                      )
                    else
                      KeyedSubtree(
                        key: _keyFor(i),
                        child: _FfMenuRow(
                          enabled: widget.choices[i].enabled,
                          selected: widget.choices[i].selected ||
                              _openSubmenuIndex == i,
                          hoverColor: FfMenuSurface.glassHover,
                          selectedColor: FfMenuSurface.glassSelected,
                          onHoverChanged: (hovered) {
                            if (!widget.choices[i].enabled) return;
                            if (hovered) {
                              if (widget.choices[i].hasSubmenu) {
                                _openSubmenu(i);
                              } else {
                                _scheduleClose();
                              }
                            } else if (widget.choices[i].hasSubmenu) {
                              _scheduleClose();
                            }
                          },
                          onTap: !widget.choices[i].enabled
                              ? null
                              : widget.choices[i].hasSubmenu
                                  ? () => _openSubmenu(i)
                                  : () => widget
                                      .onSelect(widget.choices[i].value),
                          trailing: widget.choices[i].hasSubmenu
                              ? PhosphorIcon(
                                  PhosphorIconsRegular.caretRight,
                                  size: 14,
                                  color: chrome.text,
                                )
                              : widget.choices[i].trailingBuilder?.call(
                                  context,
                                  widget.onDismiss,
                                ),
                          child: DefaultTextStyle(
                            style:
                                ffMenuTextStyle.copyWith(color: chrome.text),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            child: IconTheme(
                              data: IconThemeData(
                                size: 16,
                                color: chrome.text,
                              ),
                              child: widget.choices[i].child,
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
        if (submenuAnchor != null &&
            openChoice != null &&
            openChoice.hasSubmenu)
          _FfSubmenuLayer<T>(
            anchorGlobal: submenuAnchor,
            width: openChoice.submenuWidth,
            choices: openChoice.submenu!,
            chrome: chrome,
            onSelect: widget.onSelect,
            onHoverChanged: (hovered) {
              if (hovered) {
                _cancelClose();
              } else {
                _scheduleClose();
              }
            },
          ),
      ],
    );
  }
}

class _FfSubmenuLayer<T> extends StatelessWidget {
  const _FfSubmenuLayer({
    required this.anchorGlobal,
    required this.width,
    required this.choices,
    required this.chrome,
    required this.onSelect,
    required this.onHoverChanged,
  });

  final Rect anchorGlobal;
  final double width;
  final List<FfMenuChoice<T>> choices;
  final FfMenuColors chrome;
  final ValueChanged<T?> onSelect;
  final ValueChanged<bool> onHoverChanged;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final preferRight =
        anchorGlobal.right + 6 + width <= size.width - 8;
    final left = preferRight
        ? anchorGlobal.right + 6
        : (anchorGlobal.left - width - 6).clamp(8.0, size.width - width);
    final top = anchorGlobal.top.clamp(8.0, size.height - 8);

    return Positioned(
      left: left,
      top: top,
      width: width,
      child: MouseRegion(
        onEnter: (_) => onHoverChanged(true),
        onExit: (_) => onHoverChanged(false),
        child: FfMenuSurface(
          maxHeight: double.infinity,
          child: _FfMenuBody(
            children: [
              for (final choice in choices)
                if (choice.divider)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: FfMenuSurface.glassDivider,
                    ),
                  )
                else
                  _FfMenuRow(
                    enabled: choice.enabled,
                    selected: choice.selected,
                    hoverColor: FfMenuSurface.glassHover,
                    selectedColor: FfMenuSurface.glassSelected,
                    onTap: choice.enabled
                        ? () => onSelect(choice.value)
                        : null,
                    trailing: choice.trailingBuilder?.call(context, () {}),
                    child: DefaultTextStyle(
                      style: ffMenuTextStyle.copyWith(color: chrome.text),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      child: IconTheme(
                        data: IconThemeData(
                          size: 16,
                          color: chrome.text,
                        ),
                        child: choice.child,
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FfMenuBody extends StatelessWidget {
  const _FfMenuBody({
    required this.children,
  });

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      primary: false,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// Keeps the menu inside the overlay. A menu that would run past the bottom
/// shifts up; one taller than the screen pins to the top and scrolls.
class _FfMenuPositionDelegate extends SingleChildLayoutDelegate {
  const _FfMenuPositionDelegate({
    required this.anchor,
    required this.menuWidth,
    required this.place,
  });

  final Rect anchor;
  final double menuWidth;
  final FfMenuPlace place;

  static const double _pad = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth =
        (constraints.maxWidth - _pad * 2).clamp(0.0, double.infinity);
    final maxHeight =
        (constraints.maxHeight - _pad * 2).clamp(0.0, double.infinity);
    final width = menuWidth.clamp(0.0, maxWidth);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var left = switch (place) {
      FfMenuPlace.left => anchor.left - childSize.width - 6,
      FfMenuPlace.right => anchor.right + 6,
      FfMenuPlace.below => anchor.left,
    };
    final maxLeft = size.width - _pad - childSize.width;
    if (maxLeft <= _pad) {
      left = _pad;
    } else {
      left = left.clamp(_pad, maxLeft);
    }

    final top = place == FfMenuPlace.below ? anchor.bottom + 4 : anchor.top;
    final maxTop = size.height - _pad - childSize.height;
    final y = maxTop <= _pad ? _pad : top.clamp(_pad, maxTop);
    return Offset(left, y);
  }

  @override
  bool shouldRelayout(_FfMenuPositionDelegate oldDelegate) {
    return anchor != oldDelegate.anchor ||
        menuWidth != oldDelegate.menuWidth ||
        place != oldDelegate.place;
  }
}

class _FfMenuRow extends StatefulWidget {
  const _FfMenuRow({
    required this.child,
    required this.enabled,
    required this.selected,
    required this.hoverColor,
    required this.selectedColor,
    required this.onTap,
    this.trailing,
    this.onHoverChanged,
  });

  final Widget child;
  final bool enabled;
  final bool selected;
  final Color hoverColor;
  final Color selectedColor;
  final VoidCallback? onTap;
  final Widget? trailing;
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<_FfMenuRow> createState() => _FfMenuRowState();
}

class _FfMenuRowState extends State<_FfMenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.selected
        ? widget.selectedColor
        : _hovered
            ? widget.hoverColor
            : Colors.transparent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) {
          setState(() => _hovered = true);
          widget.onHoverChanged?.call(true);
        },
        onExit: (_) {
          setState(() => _hovered = false);
          widget.onHoverChanged?.call(false);
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(child: widget.child),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// Small menu header (e.g. the item the menu is about).
class FfMenuHeader extends StatelessWidget {
  const FfMenuHeader(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 5),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1,
          color: FfTokens.nocturneT3,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}

/// One hoverable row on a glass menu: optional icon, label, optional keycap.
class FfMenuActionRow extends StatefulWidget {
  const FfMenuActionRow({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.shortcut,
    this.destructive = false,
    this.height = 30,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final String? shortcut;
  final bool destructive;
  final double height;

  @override
  State<FfMenuActionRow> createState() => _FfMenuActionRowState();
}

class _FfMenuActionRowState extends State<FfMenuActionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final ink = widget.destructive ? FfTokens.danger : FfTokens.nocturneTx;
    final text = enabled ? ink : ink.withValues(alpha: 0.4);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered && enabled
                ? FfMenuSurface.glassHover
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                PhosphorIcon(
                  widget.icon!,
                  size: 14,
                  color: widget.destructive
                      ? text
                      : FfTokens.nocturneT2
                          .withValues(alpha: enabled ? 1 : 0.4),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1,
                    color: text,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (widget.shortcut != null) ...[
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: FfMenuSurface.glassHover,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: FfMenuSurface.glassDivider),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      widget.shortcut!,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: FfTokens.nocturneT2,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a free-form glass popover at [globalPosition] (kept on screen).
/// [builder] gets a `close` callback; the future completes with its value,
/// or null when dismissed by an outside click or Escape.
Future<T?> showFfPopover<T>({
  required BuildContext context,
  required Offset globalPosition,
  required Widget Function(BuildContext context, void Function([T? value]) close)
      builder,
  double? width,
}) {
  final overlayState = Overlay.of(context);
  final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
  if (overlayBox == null || !overlayBox.hasSize) return Future<T?>.value();
  final origin = overlayBox.globalToLocal(globalPosition);
  final completer = Completer<T?>();
  late OverlayEntry entry;
  var closed = false;

  void close([T? value]) {
    if (closed) return;
    closed = true;
    entry.remove();
    if (!completer.isCompleted) completer.complete(value);
  }

  entry = OverlayEntry(
    builder: (menuContext) {
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => close(),
              onSecondaryTap: () => close(),
            ),
          ),
          CustomSingleChildLayout(
            delegate: _FfPopoverPlace(origin: origin, width: width),
            child: Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  close();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: FfMenuSurface(
                maxHeight: double.infinity,
                child: builder(menuContext, close),
              ),
            ),
          ),
        ],
      );
    },
  );
  overlayState.insert(entry);
  return completer.future;
}

class _FfPopoverPlace extends SingleChildLayoutDelegate {
  const _FfPopoverPlace({required this.origin, this.width});

  final Offset origin;
  final double? width;

  static const double _pad = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW = (constraints.maxWidth - _pad * 2).clamp(0.0, double.infinity);
    final maxH = (constraints.maxHeight - _pad * 2).clamp(0.0, double.infinity);
    final w = width?.clamp(0.0, maxW);
    return BoxConstraints(
      minWidth: w ?? 0,
      maxWidth: w ?? maxW,
      maxHeight: maxH,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = size.width - _pad - childSize.width;
    final maxY = size.height - _pad - childSize.height;
    final x = maxX <= _pad ? _pad : origin.dx.clamp(_pad, maxX);
    final y = maxY <= _pad ? _pad : origin.dy.clamp(_pad, maxY);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _FfPopoverPlace old) =>
      origin != old.origin || width != old.width;
}


/// Right-click menu for text fields (spelling fixes, Cut / Copy / Paste) on
/// the same glass surface as every other menu.
class FfTextContextMenu extends StatelessWidget {
  const FfTextContextMenu({
    super.key,
    required this.anchors,
    required this.buttonItems,
  });

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> buttonItems;

  @override
  Widget build(BuildContext context) {
    if (buttonItems.isEmpty) return const SizedBox.shrink();
    final pad = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 8 + pad.top, 8, 8 + pad.bottom),
      child: CustomSingleChildLayout(
        delegate: DesktopTextSelectionToolbarLayoutDelegate(
          anchor: anchors.primaryAnchor - Offset(8, 8 + pad.top),
        ),
        child: SizedBox(
          width: 200,
          child: FfMenuSurface(
            maxHeight: double.infinity,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in buttonItems)
                    FfMenuActionRow(
                      label: AdaptiveTextSelectionToolbar.getButtonLabel(
                        context,
                        item,
                      ),
                      onTap: item.onPressed,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
