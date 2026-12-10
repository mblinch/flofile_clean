import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../flo_layout_constants.dart';
import '../theme/app_tokens.dart';
import '../theme/ff_tokens.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'ff_menu.dart';

/// When enabled, shared dialog controls use Caption V2 [FfTokens] instead of
/// the classic white/teal chrome.
class AppDialogFfStyle extends InheritedWidget {
  const AppDialogFfStyle({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppDialogFfStyle>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(AppDialogFfStyle oldWidget) =>
      enabled != oldWidget.enabled;
}

/// Caption V2 tokens when [AppDialogFfStyle] is enabled; otherwise null.
FfTokens? appDialogTokens(BuildContext context) {
  if (!AppDialogFfStyle.of(context)) return null;
  return Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
}

TextStyle appDialogFieldTextStyleOf(
  BuildContext context, {
  bool enabled = true,
}) {
  final t = appDialogTokens(context);
  if (t != null) {
    return t.metaStyle.copyWith(
      fontSize: 11,
      color: enabled ? t.text : t.textSecondary,
      height: 1.25,
    );
  }
  return kAppDialogFieldTextStyle.copyWith(
    color: enabled ? kAppDialogFieldTextStyle.color : const Color(0xFFB0B0B0),
  );
}

TextStyle appDialogFieldLabelStyleOf(BuildContext context) {
  final t = appDialogTokens(context);
  if (t != null) {
    return TextStyle(
      fontFamily: FfTokens.labelFamily,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      height: 1.2,
      color: t.text.withValues(alpha: 0.72),
    );
  }
  return kAppDialogFieldLabelStyle;
}

TextStyle appDialogHintStyleOf(BuildContext context) {
  final t = appDialogTokens(context);
  if (t != null) {
    return t.metaStyle.copyWith(fontSize: 11, color: t.textSecondary);
  }
  return const TextStyle(
    fontFamily: 'Inter',
    fontSize: 11,
    color: Color(0xFFB0B0B0),
  );
}

/// Matches [KeyboardFirePanel] FTP / burst primary actions (`keyboard_fire_dialog.dart`).
const Color kAppDialogPrimaryBlue = Color(0xFF0052CC);

/// Full verb editor (in-app + admin) — browser + editor.
const double kVerbEditDialogWidth = 1100.0;

/// Left rail: category + verb browser.
const double kVerbEditDialogBrowserWidth = 200.0;

/// Fixed width when [VerbEditSubOptionsSection] is shown as a side card (admin).
const double kVerbEditDialogSubOptionsWidth = 280.0;

const TextStyle kAppDialogTitleStyle = TextStyle(
  fontFamily: AppTokens.titleFontFamily,
  fontFamilyFallback: AppTokens.titleFontFallback,
  fontSize: 14,
  fontWeight: FontWeight.w600,
  color: Colors.black87,
  height: 1.35,
  letterSpacing: -0.2,
);

/// Matches [kFloAppHeaderHeight] / [AppHeaderWidget] / [FloChromeHeader].
const double kAppDialogTitleBarHeight = kFloAppHeaderHeight;

/// White title text for [AppDialogTealTitleBar] / chrome-style dialog headers.
const TextStyle kAppDialogTealTitleStyle = TextStyle(
  fontFamily: AppTokens.titleFontFamily,
  fontFamilyFallback: AppTokens.titleFontFallback,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  color: Colors.white,
  letterSpacing: 0.2,
  height: 1.0,
);

/// Teal gradient header matching the main app chrome (34px).
///
/// Default for app popups. Use with [AlertDialog.titlePadding] = [EdgeInsets.zero]
/// so the bar is flush with the dialog edges.
class AppDialogTealTitleBar extends StatelessWidget {
  const AppDialogTealTitleBar({
    super.key,
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: kAppDialogTitleBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        gradient: kFloTealGradientHorizontal,
        border: Border(
          bottom: BorderSide(color: Colors.black.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: kAppDialogTealTitleStyle,
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

const TextStyle kAppDialogFieldTextStyle = TextStyle(
  fontFamily: 'Inter',
  fontSize: 11,
  color: Color(0xFF333333),
);

const TextStyle kAppDialogLabelTextStyle = TextStyle(
  fontFamily: 'Inter',
  fontSize: 11,
  color: Colors.black87,
);

/// Shared title above inputs. [appDialogFieldLabelStyleOf] is the themed copy.
const TextStyle kAppDialogFieldLabelStyle = TextStyle(
  fontFamily: 'Inter',
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: Color(0xFF6B6B6B),
  letterSpacing: 0.2,
  height: 1.2,
);

const List<BoxShadow> kAppDialogCardShadow = [
  BoxShadow(
    color: Color(0x12000000),
    blurRadius: 10,
    offset: Offset(0, 3),
  ),
  BoxShadow(
    color: Color(0x06000000),
    blurRadius: 2,
    offset: Offset(0, 1),
  ),
];

/// White elevated surface for verb editor panels and example cards.
BoxDecoration appDialogCardDecoration({double radius = 6}) => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0xFFE4E4E4)),
      boxShadow: kAppDialogCardShadow,
    );

/// Standard [AlertDialog] shell for form dialogs (verb editor, admin, etc.).
ShapeBorder get kAppDialogShape => const RoundedRectangleBorder(
      borderRadius: BorderRadius.zero,
    );

/// Shared control height so text fields and dropdowns line up in verb editors.
const double kAppDialogControlHeight = 34.0;

/// Shared label-row height so Dual-column fields stay vertically aligned.
const double kAppDialogLabelRowHeight = 18.0;

/// Outlined input — label sits above via [AppDialogLabeledField], not in the border.
InputDecoration appDialogFieldDecoration({String? hintText}) => InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 11,
        color: Color(0xFFB0B0B0),
      ),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFFE4E4E4)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFFE4E4E4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: kFloTealLight, width: 1.2),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
    );

/// Borderless input for use inside [AppDialogControlShell].
InputDecoration appDialogBareFieldDecoration({String? hintText}) =>
    InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 11,
        color: Color(0xFFB0B0B0),
      ),
      isDense: true,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      contentPadding: EdgeInsets.zero,
      filled: false,
    );

/// Shared outer chrome so text fields and dropdowns share one height.
/// Matches [appDialogCardDecoration] border + elevation (Options panel).
BoxDecoration appDialogControlBoxDecoration({bool enabled = true}) =>
    BoxDecoration(
      color: enabled ? Colors.white : const Color(0xFFF5F5F5),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: enabled ? const Color(0xFFE4E4E4) : Colors.grey.shade300,
      ),
      boxShadow: enabled ? kAppDialogCardShadow : null,
    );

/// Fixed-height shell used by dialog text fields and dropdowns.
/// Uses [Material] elevation so the Options-style shadow isn’t clipped away.
class AppDialogControlShell extends StatelessWidget {
  const AppDialogControlShell({
    super.key,
    required this.child,
    this.onTap,
    this.enabled = true,
    this.height = kAppDialogControlHeight,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = appDialogTokens(context);
    final fill = t != null
        ? (enabled ? t.sunken : t.badgeFill)
        : (enabled ? Colors.white : const Color(0xFFF5F5F5));
    final border = t != null
        ? t.divider
        : (enabled ? const Color(0xFFE4E4E4) : Colors.grey.shade300);
    final radius = t != null ? FfTokens.radiusChip : 6.0;
    final box = Material(
      color: fill,
      elevation: t != null ? 0 : (enabled ? 2 : 0),
      shadowColor: const Color(0x33000000),
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        height: height,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: border),
        ),
        child: child,
      ),
    );
    if (onTap == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(radius),
        child: box,
      ),
    );
  }
}

/// Label stacked above a form control.
class AppDialogLabeledField extends StatelessWidget {
  const AppDialogLabeledField({
    super.key,
    required this.label,
    required this.child,
    this.labelLeading,
    this.labelTrailing,
    this.required = false,
    this.spacing = 5,
    this.bottomGap = 12,
    this.labelRowHeight = kAppDialogLabelRowHeight,
    this.labelStyle,
  });

  final String label;
  final Widget child;

  /// Optional control before the label (e.g. plural checkbox).
  final Widget? labelLeading;

  /// Optional control beside the label (e.g. actions on the right).
  final Widget? labelTrailing;
  final bool required;
  final double spacing;
  final double bottomGap;
  final double labelRowHeight;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    final showLabel = label.trim().isNotEmpty ||
        labelLeading != null ||
        labelTrailing != null ||
        required;
    final labelStyle = this.labelStyle ?? appDialogFieldLabelStyleOf(context);
    final t = appDialogTokens(context);
    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showLabel) ...[
            SizedBox(
              height: labelRowHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (labelLeading != null) ...[
                    labelLeading!,
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: labelStyle,
                        children: [
                          TextSpan(text: label),
                          if (required)
                            TextSpan(
                              text: ' *',
                              style: labelStyle.copyWith(
                                color: t != null
                                    ? FfTokens.danger
                                    : const Color(0xFFF07167),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (labelTrailing != null) labelTrailing!,
                ],
              ),
            ),
            SizedBox(height: spacing),
          ],
          child,
        ],
      ),
    );
  }
}

class AppDialogLabeledTextField extends StatelessWidget {
  const AppDialogLabeledTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hintText,
    this.onChanged,
    this.enabled = true,
    this.autofocus = false,
    this.obscureText = false,
    this.keyboardType,
    this.maxLines = 1,
    this.required = false,
    this.bottomGap = 12,
  });

  final String label;
  final TextEditingController controller;
  final String? hintText;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool autofocus;
  final bool obscureText;
  final TextInputType? keyboardType;
  final int maxLines;
  final bool required;
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    final t = appDialogTokens(context);
    final hint = appDialogHintStyleOf(context);
    final field = TextField(
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      obscureText: obscureText,
      keyboardType: keyboardType,
      maxLines: obscureText ? 1 : maxLines,
      style: appDialogFieldTextStyleOf(context, enabled: enabled),
      onChanged: onChanged,
      decoration: appDialogBareFieldDecoration(hintText: hintText).copyWith(
        hintStyle: hint.copyWith(fontSize: hint.fontSize ?? 11),
      ),
    );
    final radius = t != null ? FfTokens.radiusChip : 6.0;
    return AppDialogLabeledField(
      label: label,
      required: required,
      bottomGap: bottomGap,
      child: maxLines == 1
          ? AppDialogControlShell(enabled: enabled, child: field)
          : Material(
              color: t != null
                  ? (enabled ? t.sunken : t.badgeFill)
                  : (enabled ? Colors.white : const Color(0xFFF5F5F5)),
              elevation: t != null ? 0 : (enabled ? 2 : 0),
              shadowColor: const Color(0x33000000),
              borderRadius: BorderRadius.circular(radius),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: t != null
                        ? t.divider
                        : (enabled
                            ? const Color(0xFFE4E4E4)
                            : Colors.grey.shade300),
                  ),
                ),
                child: field,
              ),
            ),
    );
  }
}

class AppDialogLabeledDropdown<T> extends StatelessWidget {
  const AppDialogLabeledDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.labelTrailing,
    this.bottomGap = 12,
    this.onDeleteItem,
    this.canDeleteItem,
  });

  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final Widget? labelTrailing;
  final double bottomGap;

  /// Optional per-row delete action (e.g. trash beside each category).
  final ValueChanged<T>? onDeleteItem;

  /// When set with [onDeleteItem], return false to hide trash for that value.
  final bool Function(T value)? canDeleteItem;

  Widget _selectedChild() {
    for (final item in items) {
      if (item.value == value) return item.child;
    }
    if (items.isNotEmpty) return items.first.child;
    return const SizedBox.shrink();
  }

  bool _deletable(T? itemValue) {
    if (onDeleteItem == null || itemValue == null) return false;
    if (canDeleteItem == null) return true;
    return canDeleteItem!(itemValue);
  }

  Future<void> _openMenu(BuildContext context) async {
    if (onChanged == null) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final size = box.size;
    final textStyle = appDialogFieldTextStyleOf(context);
    final selected = await showFfMenu<T>(
      context: context,
      anchorGlobal: origin & size,
      width: size.width < 160 ? 220 : size.width,
      choices: [
        for (final item in items)
          FfMenuChoice<T>(
            value: item.value,
            enabled: item.enabled,
            selected: item.value == value,
            trailingBuilder: _deletable(item.value)
                ? (menuContext, close) {
                    return Tooltip(
                      message: 'Delete category',
                      child: GestureDetector(
                        onTap: () {
                          final toDelete = item.value;
                          close();
                          if (toDelete == null) return;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            onDeleteItem!(toDelete);
                          });
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: PhosphorIcon(
                            PhosphorIconsRegular.trash,
                            size: 15,
                            color: Color(0xFFF07167),
                          ),
                        ),
                      ),
                    );
                  }
                : null,
            child: DefaultTextStyle(
              style: textStyle.copyWith(color: FfTokens.sessionTx),
              child: item.child,
            ),
          ),
      ],
    );
    if (selected != null) onChanged!(selected.value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final t = appDialogTokens(context);
    return AppDialogLabeledField(
      label: label,
      bottomGap: bottomGap,
      labelTrailing: labelTrailing,
      child: Builder(
        builder: (buttonContext) {
          return AppDialogControlShell(
            enabled: enabled,
            onTap: enabled ? () => _openMenu(buttonContext) : null,
            child: Row(
              children: [
                Expanded(
                  child: DefaultTextStyle(
                    style: appDialogFieldTextStyleOf(context, enabled: enabled),
                    child: _selectedChild(),
                  ),
                ),
                PhosphorIcon(
                  PhosphorIconsRegular.caretDown,
                  size: 18,
                  color: enabled
                      ? (t?.textSecondary ?? const Color(0xFF666666))
                      : (t?.textSecondary ?? const Color(0xFFB0B0B0)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Neutral preview box for live caption examples inside form dialogs.
class AppDialogExamplePreview extends StatelessWidget {
  const AppDialogExamplePreview({
    super.key,
    required this.title,
    required this.text,
    this.enabled = true,
    this.compact = false,
  });

  final String title;
  final String text;
  final bool enabled;

  /// Smaller card for narrow panels (e.g. Modifiers column).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final titleStyle = kAppDialogFieldLabelStyle.copyWith(
      fontSize: compact ? 9 : kAppDialogFieldLabelStyle.fontSize,
      color:
          enabled ? kAppDialogFieldLabelStyle.color : const Color(0xFFB0B0B0),
    );
    final textStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: compact ? 10 : 11,
      color: enabled ? const Color(0xFF444444) : const Color(0xFFB0B0B0),
      height: 1.35,
    );
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(
        minHeight: compact ? 0 : (enabled ? 130 : 88),
      ),
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
        color: enabled ? Colors.white : const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: enabled ? const Color(0xFFE4E4E4) : const Color(0xFFE0E0E0),
        ),
        boxShadow: enabled ? kAppDialogCardShadow : const [],
      ),
      alignment: Alignment.topLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: titleStyle),
          SizedBox(height: compact ? 4 : 6),
          Text(
            text,
            style: textStyle,
            softWrap: true,
          ),
        ],
      ),
    );
  }
}

/// Compact confirm dialog — Caption V2 [FfTokens] chrome (dark or light).
Future<bool?> showAppConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String cancelLabel = 'Cancel',
  String confirmLabel = 'OK',
  bool barrierDismissible = true,
}) {
  final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
  return showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) {
      final screenW = MediaQuery.sizeOf(ctx).width;
      final dialogW = math.min(420.0, screenW * 0.92);
      return AppDialogFfStyle(
        enabled: true,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: 280, maxWidth: dialogW),
              // Frosted glass — same recipe as the account menu.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: ffAdapt(const Color(0xFF161C25))
                            .withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: ffAdapt(Colors.white).withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: ffAdapt(Colors.white)
                                      .withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.labelStyle.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => Navigator.pop(ctx, false),
                                    borderRadius: BorderRadius.circular(6),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: PhosphorIcon(
                                        PhosphorIconsRegular.x,
                                        size: 16,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                            child: Text(
                              message,
                              style: tokens.bodyStyle.copyWith(
                                fontSize: 13,
                                height: 1.4,
                                color: tokens.text.withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                ElevatedGreyButton(
                                  label: cancelLabel,
                                  fontSize: 11,
                                  onPressed: () => Navigator.pop(ctx, false),
                                ),
                                const SizedBox(width: 8),
                                ElevatedGreyButton(
                                  label: confirmLabel,
                                  fontSize: 11,
                                  isPrimary: true,
                                  onPressed: () => Navigator.pop(ctx, true),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// App-wide right-click context menu on the shared frosted-glass surface.
/// Default row height for [AppPopupMenu.tile] in context menus.
const double kAppContextMenuItemHeight = 28;

/// Text / icon ink for rows on the glass menu (follows light and dark mode).
Color get appContextMenuInk => FfTokens.nocturneTx;
Color get appContextMenuIconInk => FfTokens.nocturneT2;

TextStyle get kAppContextMenuTextStyle => TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.1,
      color: appContextMenuInk,
    );

/// Builds a [RelativeRect] so [showAppContextMenu] anchors near [globalPosition].
///
/// Do **not** pass `fromLTRB(dx, dy, dx+1, dy+1)` — those “right/bottom” values are
/// insets from the overlay edges; using dx there pulls the menu far left.
RelativeRect appContextMenuPosition(
  BuildContext context,
  Offset globalPosition,
) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final size = overlay.size;
  return RelativeRect.fromLTRB(
    globalPosition.dx,
    globalPosition.dy,
    size.width - globalPosition.dx,
    size.height - globalPosition.dy,
  );
}

Future<T?> showAppContextMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  Color? color,
  double? elevation,
}) {
  final navigator = Navigator.of(context);
  return navigator.push<T>(
    _AppContextMenuRoute<T>(
      position: position,
      items: items,
      panelColor: color,
      elevation: elevation ?? 0,
      capturedThemes:
          InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

class _AppContextMenuRoute<T> extends PopupRoute<T> {
  _AppContextMenuRoute({
    required this.position,
    required this.items,
    this.panelColor,
    this.elevation = 0,
    required this.capturedThemes,
  });

  final RelativeRect position;
  final List<PopupMenuEntry<T>> items;
  final Color? panelColor;
  final double elevation;
  final CapturedThemes capturedThemes;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return capturedThemes.wrap(
      CustomSingleChildLayout(
        delegate: _AppContextMenuLayoutDelegate(position),
        child: IntrinsicWidth(
          child: _AppContextMenuPanel<T>(
            items: items,
            panelColor: panelColor,
            elevation: elevation,
          ),
        ),
      ),
    );
  }
}

class _AppContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _AppContextMenuLayoutDelegate(this.position);

  final RelativeRect position;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(constraints.biggest);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double x = position.left;
    double y = position.top;

    if (x + childSize.width > size.width - position.right) {
      x = size.width - position.right - childSize.width;
    }
    if (y + childSize.height > size.height - position.bottom) {
      y = size.height - position.bottom - childSize.height;
    }

    return Offset(x.clamp(0.0, size.width - childSize.width),
        y.clamp(0.0, size.height - childSize.height));
  }

  @override
  bool shouldRelayout(_AppContextMenuLayoutDelegate oldDelegate) {
    return position != oldDelegate.position;
  }
}

class _AppContextMenuPanel<T> extends StatelessWidget {
  const _AppContextMenuPanel({
    required this.items,
    // Kept for callers; every menu uses the same glass tint.
    // ignore: unused_element_parameter
    this.panelColor,
    // ignore: unused_element_parameter
    this.elevation = 0,
  });

  final List<PopupMenuEntry<T>> items;
  final Color? panelColor;
  final double elevation;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 168),
      child: FfMenuSurface(
        maxHeight: double.infinity,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: DefaultTextStyle(
            style: kAppContextMenuTextStyle,
            child: IconTheme(
              data: IconThemeData(size: 14, color: appContextMenuIconInk),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in items) _buildEntry(context, item),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEntry(BuildContext context, PopupMenuEntry<T> item) {
    if (item is PopupMenuDivider) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Divider(
          height: 1,
          thickness: 1,
          color: FfMenuSurface.glassDivider,
        ),
      );
    }
    if (item is PopupMenuItem<T>) {
      return _AppContextMenuItemRow<T>(item: item);
    }
    return SizedBox(height: item.height);
  }
}

class _AppContextMenuItemRow<T> extends StatefulWidget {
  const _AppContextMenuItemRow({required this.item});

  final PopupMenuItem<T> item;

  @override
  State<_AppContextMenuItemRow<T>> createState() =>
      _AppContextMenuItemRowState<T>();
}

class _AppContextMenuItemRowState<T> extends State<_AppContextMenuItemRow<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final enabled = item.enabled;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: enabled ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                item.onTap?.call();
                Navigator.pop<T>(context, item.value);
              }
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          // Legacy callers pass rows as short as 26; keep a comfortable floor.
          height: math.max(item.height, kAppContextMenuItemHeight),
          decoration: BoxDecoration(
            color: _hovered ? FfMenuSurface.glassHover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.centerLeft,
          child: Opacity(opacity: enabled ? 1 : 0.4, child: item.child),
        ),
      ),
    );
  }
}

/// Grey bordered action used on startup (Pick folder, Metadata Preset, etc.).
class AppSecondaryButton extends StatelessWidget {
  const AppSecondaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.enabled = true,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool enabled;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final child = Container(
      width: fullWidth ? double.infinity : null,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: enabled ? Colors.grey.shade100 : Colors.grey.shade300,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (icon != null) ...[
            PhosphorIcon(
              icon!,
              size: 11,
              color: enabled ? Colors.grey.shade700 : Colors.grey.shade600,
            ),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: enabled ? Colors.grey.shade700 : Colors.grey.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    if (!enabled || onTap == null) return child;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: child),
    );
  }
}

/// Elevated grey button with hover lift, press feedback, and optional danger state.
class ElevatedGreyButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isPrimary;
  final bool isTealGradient;

  /// Gold chrome for admin-only actions.
  final bool isAdmin;
  final bool isDanger;
  final bool fullWidth;
  final double fontSize;
  final IconData? icon;

  const ElevatedGreyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isPrimary = false,
    this.isTealGradient = false,
    this.isAdmin = false,
    this.isDanger = false,
    this.fullWidth = false,
    this.fontSize = 13,
    this.icon,
  });

  @override
  State<ElevatedGreyButton> createState() => _ElevatedGreyButtonState();
}

class _ElevatedGreyButtonState extends State<ElevatedGreyButton> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final danger = widget.isDanger && _hovered && enabled;
    final admin = widget.isAdmin;
    final teal = widget.isTealGradient && !admin;
    final ff = appDialogTokens(context);

    if (ff != null && !admin && !teal) {
      // Primary matches the caption Copy / Paste chips (dark teal).
      // Gold is admin-only. Danger confirm stays solid red.
      final isDangerConfirm = widget.isDanger && widget.isPrimary;
      final tealPrimary = widget.isPrimary && !isDangerConfirm;
      final fill = !enabled
          ? (isDangerConfirm
              ? FfTokens.danger.withValues(alpha: 0.4)
              : tealPrimary
                  ? const Color(0xFF15242E).withValues(alpha: 0.55)
                  : ff.badgeFill)
          : isDangerConfirm
              ? FfTokens.danger
              : danger
                  ? FfTokens.dangerBg
                  : tealPrimary
                      ? null
                      : (_pressed
                          ? ff.badgeFill
                          : (_hovered ? ff.surface : ff.sunken));
      final fg = !enabled
          ? (tealPrimary || isDangerConfirm
              ? Colors.white.withValues(alpha: 0.4)
              : ff.textSecondary)
          : isDangerConfirm
              ? FfTokens.inkOnGold
              : danger
                  ? FfTokens.danger
                  : tealPrimary
                      ? Colors.white
                      : ff.text;
      return MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
        onExit: enabled ? (_) => setState(() => _hovered = false) : null,
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: widget.fullWidth ? double.infinity : null,
            padding: EdgeInsets.symmetric(
              horizontal: widget.isPrimary ? 12 : 10,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: fill,
              gradient: tealPrimary && enabled
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: _pressed
                          ? const [
                              Color(0xFF1A2A36),
                              Color(0xFF0C141A),
                              Color(0xFF080E12),
                            ]
                          : _hovered
                              ? const [
                                  Color(0xFF2E4658),
                                  Color(0xFF1A2E3A),
                                  Color(0xFF121F28),
                                ]
                              : const [
                                  Color(0xFF243848),
                                  Color(0xFF15242E),
                                  Color(0xFF0E181F),
                                ],
                      stops: const [0.0, 0.45, 1.0],
                    )
                  : null,
              borderRadius: BorderRadius.circular(FfTokens.radiusChip),
              border: Border.all(
                color: !enabled
                    ? ff.divider
                    : isDangerConfirm
                        ? FfTokens.danger
                        : danger
                            ? FfTokens.dangerBorder
                            : tealPrimary
                                ? (_hovered
                                    ? Colors.white.withValues(alpha: 0.92)
                                    : FfTokens.nocturneAc
                                        .withValues(alpha: 0.95))
                                : ff.divider,
              ),
              boxShadow: tealPrimary && enabled
                  ? FfTokens.accentButtonGlow(
                      _hovered ? Colors.white : FfTokens.nocturneAc,
                    )
                  : null,
            ),
            child: Row(
              mainAxisSize:
                  widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[
                  PhosphorIcon(widget.icon!, size: widget.fontSize, color: fg),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: widget.fontSize,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.3,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: enabled ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: widget.fullWidth ? double.infinity : null,
          transform: Matrix4.translationValues(
              0, enabled && !_pressed && _hovered ? -1 : 0, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: !enabled
                  ? ((teal || admin)
                      ? Colors.grey.shade300
                      : const Color(0x1A000000))
                  : danger
                      ? FfTokens.dangerBorder
                      : admin
                          ? kFloAdminGoldDark
                          : teal
                              ? kFloTealDark
                              : const Color(0x2E000000),
              width: (teal || admin) ? 0.7 : 0.5,
            ),
            gradient: !enabled
                ? null
                : admin
                    ? (_pressed
                        ? kFloAdminGoldGradientVertical
                        : kFloAdminGoldGradientHorizontal)
                    : teal
                        ? (_pressed
                            ? kFloTealGradientVertical
                            : (_hovered
                                ? kFloTealGradientHorizontal
                                : kFloTealGradientHorizontal))
                        : LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: _pressed
                                ? [
                                    const Color(0xFFE0E0E0),
                                    const Color(0xFFF0F0F0)
                                  ]
                                : danger
                                    ? [
                                        FfTokens.dangerBg,
                                        FfTokens.dangerBg,
                                      ]
                                    : _hovered
                                        ? [
                                            const Color(0xFFFFFFFF),
                                            const Color(0xFFFAFAFA)
                                          ]
                                        : [
                                            const Color(0xFFFFFFFF),
                                            const Color(0xFFFAFAFA)
                                          ],
                          ),
            color: !enabled
                ? ((teal || admin)
                    ? Colors.grey.shade300
                    : const Color(0xFFF0F0F0))
                : null,
            boxShadow: !enabled
                ? null
                : _pressed
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 1.5,
                          offset: const Offset(0, 0.75),
                        )
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(
                              alpha: _hovered
                                  ? 0.18
                                  : ((teal || admin) ? 0.14 : 0.13)),
                          blurRadius:
                              _hovered ? 4.5 : ((teal || admin) ? 3.5 : 2.5),
                          offset: Offset(0,
                              _hovered ? 1.5 : ((teal || admin) ? 1.5 : 1.25)),
                        ),
                      ],
          ),
          padding: EdgeInsets.symmetric(
            horizontal: (teal || admin) ? 14 : (widget.isPrimary ? 10 : 8),
            vertical: (teal || admin) ? 6 : 5,
          ),
          child: Row(
            mainAxisSize:
                widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.icon != null) ...[
                PhosphorIcon(
                  widget.icon!,
                  size: widget.fontSize,
                  color: !enabled
                      ? ((teal || admin)
                          ? Colors.grey.shade600
                          : const Color(0xFFAAAAAA))
                      : danger
                          ? FfTokens.danger
                          : admin
                              ? kFloAdminGoldText
                              : teal
                                  ? FfTokens.nocturneBg
                                  : const Color(0xFF555555),
                ),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: widget.fontSize,
                    fontVariations: const [FontVariation('wght', 500)],
                    letterSpacing: -0.5,
                    color: !enabled
                        ? ((teal || admin)
                            ? Colors.grey.shade600
                            : const Color(0xFFAAAAAA))
                        : danger
                            ? FfTokens.danger
                            : admin
                                ? kFloAdminGoldText
                                : teal
                                    ? FfTokens.nocturneBg
                                    : const Color(0xFF555555),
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

/// Compact [PopupMenuItem] rows for [showAppContextMenu].
class AppPopupMenu {
  AppPopupMenu._();

  static PopupMenuItem<T> tile<T>({
    required T value,
    required String label,
    IconData? icon,
    bool destructive = false,
    double height = kAppContextMenuItemHeight,
  }) {
    final Color c = destructive ? FfTokens.danger : appContextMenuInk;
    return PopupMenuItem<T>(
      value: value,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            PhosphorIcon(
              icon!,
              size: 14,
              color: destructive ? c : appContextMenuIconInk,
            ),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: kAppContextMenuTextStyle.copyWith(color: c),
          ),
        ],
      ),
    );
  }
}
