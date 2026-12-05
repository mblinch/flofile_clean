import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../theme/ff_tokens.dart';

class PreferencesPageHeader extends StatelessWidget {
  const PreferencesPageHeader({
    super.key,
    required this.title,
    required this.description,
    this.trailing,
  });

  final String title;
  final String description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: t.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  color: t.textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class PreferencesSection extends StatelessWidget {
  const PreferencesSection({
    super.key,
    required this.label,
    required this.child,
    this.badge,
  });

  final String label;
  final String? badge;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label.toUpperCase(),
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
                color: t.textTertiary,
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 8),
              PreferencesBadge.gold(badge!),
            ],
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class PreferencesCard extends StatelessWidget {
  const PreferencesCard({
    super.key,
    required this.child,
    this.borderColor,
  });

  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor ?? const Color(0x0FE8EEF4)),
      ),
      child: child,
    );
  }
}

class PreferencesRowsCard extends StatelessWidget {
  const PreferencesRowsCard({
    super.key,
    required this.rows,
    this.borderColor,
  });

  final List<Widget> rows;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return PreferencesCard(
      borderColor: borderColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: Color(0x12E8EEF4)),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class PreferencesRow extends StatelessWidget {
  const PreferencesRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.trailing,
    this.isActive = false,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.minHeight = 60,
    this.iconColor,
    this.iconBackgroundColor,
    this.titleSuffix,
    this.opacity = 1,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? trailing;
  final bool isActive;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double minHeight;
  final Color? iconColor;
  final Color? iconBackgroundColor;
  final Widget? titleSuffix;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final row = Opacity(
      opacity: opacity,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            PreferencesIconTile(
              icon: icon,
              color: iconColor ??
                  (isActive ? FfTokens.accentHover : t.textSecondary),
              backgroundColor: iconBackgroundColor,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: t.text,
                          ),
                        ),
                      ),
                      if (titleSuffix != null) ...[
                        const SizedBox(width: 6),
                        titleSuffix!,
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      height: 16 / 12,
                      color: t.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 14),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: trailing,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final withClip = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: row,
    );

    if (onTap == null) return withClip;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: withClip,
      ),
    );
  }
}

class PreferencesIconTile extends StatelessWidget {
  const PreferencesIconTile({
    super.key,
    required this.icon,
    this.color,
    this.backgroundColor,
  });

  final IconData icon;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: backgroundColor ?? FfTokens.nocturneEl,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: PhosphorIcon(
          icon,
          size: 16,
          color: color ?? t.textSecondary,
        ),
      ),
    );
  }
}

class PreferencesButton extends StatelessWidget {
  const PreferencesButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.primary = false,
    this.enabled = true,
    this.outline = false,
    this.danger = false,
    this.height = 30,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool enabled;
  final bool outline;
  final bool danger;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = enabled && onPressed != null;
    final bg = danger
        ? FfTokens.dangerBg
        : outline
            ? Colors.transparent
            : primary
                ? null
                : FfTokens.nocturneHv;
    final border = danger
        ? FfTokens.dangerBorder
        : outline
            ? FfTokens.nocturneLn2
            : primary
                ? const Color(0xF24A7A96)
                : const Color(0x14E8EEF4);
    final textColor = danger
        ? FfTokens.danger
        : primary
            ? Colors.white
            : t.text;
    final iconColor = danger
        ? FfTokens.danger
        : primary
            ? const Color(0xFF9FC3D8)
            : t.textSecondary;

    Widget content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          PhosphorIcon(icon!, size: 14, color: iconColor),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
      ],
    );

    return Opacity(
      opacity: active ? 1 : 0.45,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: active ? onPressed : null,
          borderRadius: BorderRadius.circular(8),
          child: Ink(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: bg,
              gradient: primary
                  ? const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFF243848),
                        Color(0xFF15242E),
                        Color(0xFF0E181F),
                      ],
                      stops: [0, 0.6, 1],
                    )
                  : null,
              border: Border.all(color: border),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class PreferencesTextLink extends StatelessWidget {
  const PreferencesTextLink({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.enabled = true,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = enabled && onPressed != null;
    return Opacity(
      opacity: active ? 1 : 0.6,
      child: InkWell(
        onTap: active ? onPressed : null,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                PhosphorIcon(
                  icon!,
                  size: 14,
                  color: active ? FfTokens.accentHover : t.textTertiary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: active ? FfTokens.accentHover : t.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PreferencesToggle extends StatelessWidget {
  const PreferencesToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        width: 38,
        height: 22,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? FfTokens.nocturneAc : FfTokens.nocturneHv,
          borderRadius: BorderRadius.circular(11),
          border: value ? null : Border.all(color: const Color(0x14E8EEF4)),
        ),
        child: Align(
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: value ? Colors.white : const Color(0xFFB9C0C6),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }
}

class PreferencesBadge extends StatelessWidget {
  const PreferencesBadge._({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
  });

  factory PreferencesBadge.gold(String label) => PreferencesBadge._(
        label: label,
        backgroundColor: FfTokens.gold.withValues(alpha: 0.14),
        textColor: FfTokens.gold,
      );

  factory PreferencesBadge.accent(String label) => PreferencesBadge._(
        label: label,
        backgroundColor: FfTokens.nocturneAccentSoft,
        textColor: const Color(0xFF9FC3D8),
      );

  final String label;
  final Color backgroundColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: textColor,
          height: 1,
        ),
      ),
    );
  }
}
