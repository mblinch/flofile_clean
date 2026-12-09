import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';
import '../mobile/mobile_design.dart';

/// Freeform mode toggle — desktop caption header / mobile caption chrome.
class FreeformPill extends StatelessWidget {
  const FreeformPill({
    super.key,
    required this.on,
    required this.onTap,
    this.mobile = false,
    this.height = 26,
  });

  final bool on;
  final VoidCallback onTap;
  final bool mobile;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (mobile) return _mobilePill();
    return _desktopPill();
  }

  Widget _desktopPill() {
    final chip = ffAdapt(const Color(0xFF1A232D));
    final labelOff = ffAdapt(const Color(0xFFC9D0D6));
    final labelOn = ffAdapt(const Color(0xFFCFE7F3));
    final compact = height < 26;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(compact ? 6 : 7),
        child: Ink(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
          decoration: BoxDecoration(
            color: on ? ffAdapt(const Color(0xFF20313C)) : chip,
            borderRadius: BorderRadius.circular(compact ? 6 : 7),
            border: on
                ? Border.all(color: ffAdapt(const Color(0xFF3A6076)), width: 1)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.pencilSimpleLine,
                size: compact ? 12 : 13,
                color: on ? FfTokens.accentHover : FfTokens.nocturneT2,
              ),
              SizedBox(width: compact ? 5 : 6),
              Text(
                'Freeform',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: compact ? 11.5 : 12,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  color: on ? labelOn : labelOff,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mobilePill() {
    final secondary = MobileDesign.textSecondary;
    final primary = MobileDesign.text;
    final offFill = MobileDesign.hover;
    final offBorder = ffAdapt(const Color(0xFF4A5158));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Ink(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: on ? ffAdapt(const Color(0xFF20313C)) : offFill,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: on ? ffAdapt(const Color(0xFF3A6076)) : offBorder,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.pencilSimpleLine,
                size: 13,
                color: on ? ffAdapt(const Color(0xFF5A8EAB)) : secondary,
              ),
              const SizedBox(width: 4),
              Text(
                'Freeform',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1,
                  color: on ? primary : secondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
