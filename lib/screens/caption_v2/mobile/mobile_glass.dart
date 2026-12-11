import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_glass_sheen.dart';
import '../../../theme/ff_backdrop.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart' show ffLightMode;
import 'mobile_design.dart';

/// Frosted-glass pieces shared by the phone's Tag → FTP, FTP, import and
/// confirmation / warning sheets, so they all match the start screen.
abstract final class MobileGlass {
  /// Charcoal the frosted panels lean toward (same as the start screen hero).
  static const tint = Color(0xFF232B36);

  /// Modal barrier behind glass sheets.
  static const barrier = Color(0xA605080D);

  /// Track behind progress bars on glass.
  static const track = Color(0x1FFFFFFF);

  /// The teal action gradient (TealActionButton / Go time).
  static const actionGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF243848), Color(0xFF15242E), Color(0xFF0E181F)],
    stops: [0, 0.6, 1],
  );
  static const actionBorder = Color(0xF24A7A96);
  static const actionGlow = [
    BoxShadow(color: Color(0x404A7A96), blurRadius: 18),
  ];

  /// Near-opaque charcoal under see-through buttons, so whatever sits behind
  /// a sheet never shows through them.
  static const buttonBase = Color(0xEB10151D);
}

/// Ground behind the phone's screens: [MobileDesign.bg] midnight, a breath
/// lighter at the top so the frosted panels have something to catch.
class MobileBackdrop extends StatelessWidget {
  const MobileBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    if (ffLightMode.value) return const FfBackdrop();
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0D131C), MobileDesign.bg, Color(0xFF080C13)],
          stops: [0, 0.45, 1],
        ),
      ),
    );
  }
}

/// Large frosted panel: blurs what is behind it (one per screen or sheet).
class MobileGlassCard extends StatelessWidget {
  const MobileGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 16,
    this.rimColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? rimColor;

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: MobileGlass.tint,
      radius: radius,
      rimColor: rimColor,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Small see-through tile (no blur of its own, so long lists stay cheap):
/// a milky fill with the frosted sheen and rim painted over it. [glow]
/// tints it and draws a coloured rim instead.
class MobileGlassTile extends StatelessWidget {
  const MobileGlassTile({
    super.key,
    required this.child,
    this.glow,
    this.padding,
    this.radius = 12,
  });

  final Widget child;
  final Color? glow;
  final EdgeInsetsGeometry? padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final glow = this.glow;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: glow == null
            ? Colors.white.withValues(alpha: 0.06)
            : Color.alphaBlend(
                glow.withValues(alpha: 0.14),
                Colors.white.withValues(alpha: 0.05),
              ),
        borderRadius: BorderRadius.circular(radius),
        border: glow == null
            ? null
            : Border.all(color: glow.withValues(alpha: 0.5)),
      ),
      child: CustomPaint(
        foregroundPainter: glow == null ? FfGlassSheen(radius: radius) : null,
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }
}

enum MobileNoticeTone { warning, error, info }

/// Warning / error / info line on glass: a tinted tile with a coloured rim.
class MobileGlassNotice extends StatelessWidget {
  const MobileGlassNotice({
    super.key,
    required this.message,
    this.tone = MobileNoticeTone.warning,
    this.icon,
    this.selectable = false,
  });

  final String message;
  final MobileNoticeTone tone;
  final IconData? icon;
  final bool selectable;

  Color get color => switch (tone) {
        MobileNoticeTone.warning => MobileDesign.gold,
        MobileNoticeTone.error => MobileDesign.danger,
        MobileNoticeTone.info => MobileDesign.accentBright,
      };

  Color get _textColor => switch (tone) {
        MobileNoticeTone.warning => MobileDesign.text,
        MobileNoticeTone.error => MobileDesign.errorFg,
        MobileNoticeTone.info => MobileDesign.text,
      };

  IconData get _icon =>
      icon ??
      switch (tone) {
        MobileNoticeTone.warning => PhosphorIconsFill.warning,
        MobileNoticeTone.error => PhosphorIconsRegular.warningCircle,
        MobileNoticeTone.info => PhosphorIconsRegular.info,
      };

  @override
  Widget build(BuildContext context) {
    final style = MobileDesign.textStyle(
      size: 13,
      weight: FontWeight.w600,
      color: _textColor,
      height: 1.35,
    );
    return MobileGlassTile(
      glow: color,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(_icon, size: 17, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: selectable
                ? SelectableText(message, style: style)
                : Text(message, style: style),
          ),
        ],
      ),
    );
  }
}

enum MobileSheetButtonKind { primary, danger, plain }

/// Full-width sheet / bottom-bar button: the teal action gradient for
/// primary, red glass for danger, frosted glass for everything else.
class MobileSheetButton extends StatelessWidget {
  const MobileSheetButton({
    super.key,
    required this.label,
    required this.onTap,
    this.kind = MobileSheetButtonKind.plain,
    this.icon,
    this.height = 52,
    this.muted = false,
  });

  final String label;
  final VoidCallback? onTap;
  final MobileSheetButtonKind kind;
  final IconData? icon;
  final double height;

  /// Plain buttons only: secondary text colour (Cancel / Not now).
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    const r = 14.0;
    final radius = BorderRadius.circular(r);
    final Color fg;
    final BoxDecoration decoration;
    if (!enabled) {
      fg = MobileDesign.textMuted;
      decoration = BoxDecoration(
        borderRadius: radius,
        color: Color.alphaBlend(
          Colors.white.withValues(alpha: 0.03),
          MobileGlass.buttonBase,
        ),
        border: Border.all(color: MobileDesign.line),
      );
    } else {
      switch (kind) {
        case MobileSheetButtonKind.primary:
          fg = Colors.white;
          decoration = BoxDecoration(
            borderRadius: radius,
            gradient: MobileGlass.actionGradient,
            border: Border.all(color: MobileGlass.actionBorder),
          );
        case MobileSheetButtonKind.danger:
          fg = MobileDesign.danger;
          decoration = BoxDecoration(
            borderRadius: radius,
            color: Color.alphaBlend(
              MobileDesign.danger.withValues(alpha: 0.14),
              Color.alphaBlend(
                Colors.white.withValues(alpha: 0.04),
                MobileGlass.buttonBase,
              ),
            ),
            border: Border.all(
              color: MobileDesign.danger.withValues(alpha: 0.5),
            ),
          );
        case MobileSheetButtonKind.plain:
          fg = muted ? MobileDesign.textSecondary : MobileDesign.text;
          decoration = BoxDecoration(
            borderRadius: radius,
            color: Color.alphaBlend(
              Colors.white.withValues(alpha: 0.07),
              MobileGlass.buttonBase,
            ),
          );
      }
    }
    final glassFace = enabled && kind == MobileSheetButtonKind.plain;

    Widget content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              maxLines: 1,
              style: MobileDesign.textStyle(
                size: 15.5,
                weight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
    if (glassFace) {
      content = CustomPaint(
        foregroundPainter: const FfGlassSheen(radius: r),
        child: Center(child: content),
      );
    } else {
      content = Center(child: content);
    }

    // The glow sits outside the Material: ink decorations are clipped to
    // the button's box, which would cut the glow into a square.
    final glow = enabled && kind == MobileSheetButtonKind.primary;
    return Container(
      height: height,
      decoration: glow
          ? BoxDecoration(
              borderRadius: radius,
              boxShadow: MobileGlass.actionGlow,
            )
          : null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Ink(decoration: decoration, child: content),
        ),
      ),
    );
  }
}

/// Round frosted ✕ / icon button for sheet headers and list rows.
class MobileGlassIconButton extends StatelessWidget {
  const MobileGlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 30,
    this.iconSize = 14,
    this.circle = true,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool circle;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final r = circle ? size / 2 : 8.0;
    Widget button = Material(
      color: Colors.white.withValues(alpha: 0.08),
      shape: circle
          ? const CircleBorder()
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(r)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: CustomPaint(
          foregroundPainter: FfGlassSheen(radius: r),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Icon(
                icon,
                size: iconSize,
                color: MobileDesign.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) button = Tooltip(message: tooltip, child: button);
    return button;
  }
}

/// Two-or-more option switch on glass (replaces Material's SegmentedButton).
class MobileGlassSegments<T> extends StatelessWidget {
  const MobileGlassSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return MobileGlassTile(
      radius: 12,
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          for (final entry in options.entries)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(entry.key),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: entry.key == selected
                        ? FfGlassSheen.tint(Colors.white, selected: true)
                        : Colors.transparent,
                    border: Border.all(
                      color: entry.key == selected
                          ? Colors.white.withValues(alpha: 0.35)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    entry.value,
                    style: MobileDesign.textStyle(
                      size: 13,
                      weight: FontWeight.w600,
                      color: entry.key == selected
                          ? MobileDesign.text
                          : MobileDesign.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom confirmation sheet: a frosted card on top, then a stack of
/// full-width buttons. Used for FTP / Share / Delete, Stop sending,
/// FTP failed and camera prompts.
class MobileGlassActionSheet extends StatelessWidget {
  const MobileGlassActionSheet({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.iconColor,
    this.body = const [],
    required this.actions,
  });

  final String title;
  final String? message;
  final IconData? icon;
  final Color? iconColor;

  /// Extra content under the message (warnings, bullet lists).
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tint = iconColor ?? MobileDesign.accentBright;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MobileGlassCard(
              radius: 18,
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  children: [
                    if (icon != null) ...[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tint.withValues(alpha: 0.14),
                          border:
                              Border.all(color: tint.withValues(alpha: 0.5)),
                          boxShadow: [
                            BoxShadow(
                              color: tint.withValues(alpha: 0.18),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: Icon(icon, size: 22, color: tint),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: MobileDesign.textStyle(
                        size: 16,
                        weight: FontWeight.w700,
                      ),
                    ),
                    if (message != null && message!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        message!,
                        textAlign: TextAlign.center,
                        style: MobileDesign.textStyle(
                          size: 13,
                          height: 18 / 13,
                          color: MobileDesign.textSecondary,
                        ),
                      ),
                    ],
                    ...body,
                  ],
                ),
              ),
            ),
            for (final action in actions) ...[
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: action),
            ],
          ],
        ),
      ),
    );
  }
}

/// A yes/no question as a frosted glass sheet: the phone's stand-in for
/// the desktop confirm dialog. Returns true only when [confirmLabel] is
/// tapped.
Future<bool> showMobileGlassConfirm({
  required BuildContext context,
  required String title,
  String? message,
  IconData? icon,
  Color? iconColor,
  List<Widget> body = const [],
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  MobileSheetButtonKind confirmKind = MobileSheetButtonKind.primary,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    barrierColor: MobileGlass.barrier,
    isScrollControlled: true,
    builder: (ctx) => MobileGlassActionSheet(
      title: title,
      message: message,
      icon: icon,
      iconColor: iconColor,
      body: body,
      actions: [
        MobileSheetButton(
          kind: confirmKind,
          label: confirmLabel,
          onTap: () => Navigator.of(ctx).pop(true),
        ),
        MobileSheetButton(
          label: cancelLabel,
          muted: true,
          onTap: () => Navigator.of(ctx).pop(false),
        ),
      ],
    ),
  );
  return ok == true;
}
