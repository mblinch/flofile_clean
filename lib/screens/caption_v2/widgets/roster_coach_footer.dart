import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';
import '../data/staff_line.dart';

/// Coaching staff in the same History-style strip as Subjects.
class RosterCoachFooter extends StatelessWidget {
  const RosterCoachFooter({
    super.key,
    required this.controller,
    required this.isHome,
    required this.tokens,
    this.compactPadding = false,
    this.embedded = false,
  });

  final CaptionV2Controller controller;
  final bool isHome;
  final FfTokens tokens;

  /// Tighter outer pad when stacked above Subjects in the drum footer.
  final bool compactPadding;

  /// Skip outer pad/panel so a parent can stack this with Subjects in one block.
  final bool embedded;

  static const _kRowSidePad = 6.0;
  static const _kSepDotSize = 5.0;
  static const _kGap = 20.0;
  static const _kChipPad = 6.0;
  static const _kWrapSpacing = _kGap - _kChipPad * 2; // 8
  static const _kSepDotLeft = _kChipPad - _kGap / 2 - _kSepDotSize / 2;
  static Color get _kDot => ffAdapt(const Color(0xFF3A4148));
  static Color get _kSelectedFill => ffAdapt(const Color(0xFF20313C));
  static Color get _kSelectedEdge => ffAdapt(const Color(0xFF3A6076));
  static Color get _kHoverWash => ffAdapt(const Color(0x0FE8EEF4));
  static Color get _kPhraseInk => ffAdapt(const Color(0xFFD8DEE4));

  @override
  Widget build(BuildContext context) {
    final staff = isHome ? controller.homeStaff : controller.awayStaff;
    if (staff.isEmpty) return const SizedBox.shrink();

    // Same as Verb Index History: preferred = index size − 2.
    final chipFs = (controller.verbIndexFontSize - 2).clamp(
      CaptionV2Controller.verbIndexFontSizeMin,
      CaptionV2Controller.verbIndexFontSizeMax,
    );

    final row = Padding(
      padding: embedded
          ? const EdgeInsets.fromLTRB(_kRowSidePad, 4, 6, 4)
          : const EdgeInsets.fromLTRB(_kRowSidePad, 5, 8, 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'Coaching',
            style: TextStyle(
              inherit: false,
              fontFamily: FfTokens.fontFamily,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              height: 1,
              color: FfTokens.nocturneT3,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < staff.length; i++) ...[
                    if (i > 0) const SizedBox(width: _kWrapSpacing),
                    _CoachPhraseChip(
                      line: staff[i],
                      selected: controller.isStaffSelected(
                        staff[i],
                        isHome: isHome,
                      ),
                      showSep: i > 0,
                      fontSize: chipFs,
                      onTap: () => controller.toggleStaffLine(
                        staff[i],
                        isHome: isHome,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (embedded) return row;

    return Padding(
      // Keep space above the player grid; sit tight against Subjects below.
      padding: EdgeInsets.fromLTRB(
        4,
        compactPadding ? 8 : 10,
        4,
        compactPadding ? 2 : 8,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ffAdapt(const Color(0x144A7A96)),
          borderRadius: BorderRadius.circular(7),
          boxShadow: [
            BoxShadow(
              color: ffAdapt(const Color(0x2E4A7A96)),
              blurRadius: 0,
              spreadRadius: 1,
            ),
          ],
        ),
        child: row,
      ),
    );
  }
}

class _CoachPhraseChip extends StatefulWidget {
  const _CoachPhraseChip({
    required this.line,
    required this.selected,
    required this.showSep,
    required this.fontSize,
    required this.onTap,
  });

  final StaffLine line;
  final bool selected;
  final bool showSep;
  final double fontSize;
  final VoidCallback onTap;

  @override
  State<_CoachPhraseChip> createState() => _CoachPhraseChipState();
}

class _CoachPhraseChipState extends State<_CoachPhraseChip> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    final ink = widget.selected || _hot
        ? ffAdapt(Colors.white)
        : RosterCoachFooter._kPhraseInk;
    final fill = widget.selected
        ? RosterCoachFooter._kSelectedFill
        : (_hot ? RosterCoachFooter._kHoverWash : Colors.transparent);
    final edge = widget.selected
        ? RosterCoachFooter._kSelectedEdge
        : Colors.transparent;
    final label = '${widget.line.roleAbbrev} - ${widget.line.name}';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hot = true),
      onExit: (_) => setState(() => _hot = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (widget.showSep)
              Positioned(
                left: RosterCoachFooter._kSepDotLeft,
                top: (18 / 2) - (RosterCoachFooter._kSepDotSize / 2) + 1,
                child: SizedBox(
                  width: RosterCoachFooter._kSepDotSize,
                  height: RosterCoachFooter._kSepDotSize,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: RosterCoachFooter._kDot,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: edge),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RosterCoachFooter._kChipPad,
                  vertical: 2,
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    inherit: false,
                    fontFamily: FfTokens.fontFamily,
                    fontSize: widget.fontSize,
                    fontWeight: FontWeight.w400,
                    height: 1.2,
                    color: ink,
                    decoration: TextDecoration.none,
                    fontVariations: const [
                      FontVariation('wght', 300),
                      FontVariation('opsz', 22),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
