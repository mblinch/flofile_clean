import 'dart:async';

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

/// Floating menu card used by the New Session team dropdown.
class FfMenuSurface extends StatelessWidget {
  const FfMenuSurface({
    super.key,
    required this.child,
    this.maxHeight = 300,
    this.color,
    Color? borderColor,
  }) : _borderColor = borderColor;

  final Widget child;
  final double maxHeight;
  final Color? color;
  final Color? _borderColor;
  Color get borderColor => _borderColor ?? FfTokens.sessionLn2;

  static final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
    side: BorderSide(color: FfTokens.sessionLn2),
  );

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        boxShadow: [
          BoxShadow(
            color: FfTokens.sessionMenuShadow,
            blurRadius: 40,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Material(
        color: color ?? FfTokens.sessionEl,
        elevation: 0,
        shadowColor: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Container(
          constraints: BoxConstraints(maxHeight: maxHeight),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: child,
        ),
      ),
    );
  }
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
              color: chrome.fill,
              borderColor: chrome.border,
              child: _FfMenuBody(
                children: [
                  for (var i = 0; i < widget.choices.length; i++)
                    if (widget.choices[i].divider)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: chrome.divider,
                        ),
                      )
                    else
                      KeyedSubtree(
                        key: _keyFor(i),
                        child: _FfMenuRow(
                          enabled: widget.choices[i].enabled,
                          selected: widget.choices[i].selected ||
                              _openSubmenuIndex == i,
                          hoverColor: chrome.hover,
                          selectedColor: chrome.selected,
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
          color: chrome.fill,
          borderColor: chrome.border,
          child: _FfMenuBody(
            children: [
              for (final choice in choices)
                if (choice.divider)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: chrome.divider,
                    ),
                  )
                else
                  _FfMenuRow(
                    enabled: choice.enabled,
                    selected: choice.selected,
                    hoverColor: chrome.hover,
                    selectedColor: chrome.selected,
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
