import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';

/// Whole-side subjects in a History-style strip.
///
/// Matches the past-used verbs strip in the Verb Index: soft teal panel,
/// accent icon column, and dotted clickable options on one row with the title.
class TeamPlayersButton extends StatelessWidget {
  const TeamPlayersButton({
    super.key,
    required this.controller,
    required this.isHome,
    required this.tokens,
    this.compactTop = false,
    this.embedded = false,
  });

  final CaptionV2Controller controller;
  final bool isHome;
  final FfTokens tokens;

  /// Less top pad when stacked under the Coaching strip.
  final bool compactTop;

  /// Skip outer pad/panel so a parent can stack this with Coaching in one block.
  final bool embedded;

  static const _kRowSidePad = 6.0;
  static const _kSepDotSize = 5.0;

  /// Match Verb Index History: text-to-text gap 20, chip pad 6 each side.
  static const _kGap = 20.0;
  static const _kChipPad = 6.0;
  static const _kWrapSpacing = _kGap - _kChipPad * 2; // 8
  static const _kSepDotLeft = _kChipPad - _kGap / 2 - _kSepDotSize / 2; // -6.5
  static Color get _kDot => ffAdapt(const Color(0xFF3A4148));
  static Color get _kSelectedFill => ffAdapt(const Color(0xFF20313C));
  static Color get _kSelectedEdge => ffAdapt(const Color(0xFF3A6076));
  static Color get _kHoverWash => ffAdapt(const Color(0x0FE8EEF4));
  static Color get _kPhraseInk => ffAdapt(const Color(0xFFD8DEE4));

  @override
  Widget build(BuildContext context) {
    final playersOn = controller.isTeamSubjectSelected(
      isHome: isHome,
      kind: TeamSubjectKind.players,
    );
    final teamOn = controller.isTeamSubjectSelected(
      isHome: isHome,
      kind: TeamSubjectKind.name,
    );
    final teammatesOn = controller.withTeammatesIsHome == isHome ||
        controller.isTeamSubjectSelected(
          isHome: isHome,
          kind: TeamSubjectKind.teammates,
        );

    final phrases = <({String label, bool selected, VoidCallback onTap})>[
      (
        label: 'Players',
        selected: playersOn,
        onTap: () => controller.toggleTeamSubject(
              isHome: isHome,
              kind: TeamSubjectKind.players,
            ),
      ),
      (
        label: 'Team',
        selected: teamOn,
        onTap: () => controller.toggleTeamSubject(
              isHome: isHome,
              kind: TeamSubjectKind.name,
            ),
      ),
      (
        label: 'Teammates',
        selected: teammatesOn,
        onTap: () => controller.toggleTeamSubject(
              isHome: isHome,
              kind: TeamSubjectKind.teammates,
            ),
      ),
    ];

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
            'Subjects',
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
            // Embedded (mobile one-line): same chip size as Coaching — scroll,
            // don't scale down. Desktop strip still uses FittedBox to fit.
            child: embedded
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < phrases.length; i++) ...[
                          if (i > 0) const SizedBox(width: _kWrapSpacing),
                          _QuickPhraseChip(
                            label: phrases[i].label,
                            selected: phrases[i].selected,
                            showSep: i > 0,
                            fontSize: chipFs,
                            onTap: phrases[i].onTap,
                          ),
                        ],
                      ],
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < phrases.length; i++) ...[
                          if (i > 0) const SizedBox(width: _kWrapSpacing),
                          _QuickPhraseChip(
                            label: phrases[i].label,
                            selected: phrases[i].selected,
                            showSep: i > 0,
                            fontSize: chipFs,
                            onTap: phrases[i].onTap,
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
      padding: EdgeInsets.fromLTRB(4, compactTop ? 2 : 8, 4, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ffAdapt(const Color(0x144A7A96)), // rgba(74,122,150,.08)
          borderRadius: BorderRadius.circular(7),
          boxShadow: [
            BoxShadow(
              color: ffAdapt(const Color(0x2E4A7A96)), // rgba(74,122,150,.18)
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

class _QuickPhraseChip extends StatefulWidget {
  const _QuickPhraseChip({
    required this.label,
    required this.selected,
    required this.showSep,
    required this.fontSize,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool showSep;
  final double fontSize;
  final VoidCallback onTap;

  @override
  State<_QuickPhraseChip> createState() => _QuickPhraseChipState();
}

class _QuickPhraseChipState extends State<_QuickPhraseChip> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    final ink = widget.selected || _hot
        ? ffAdapt(Colors.white)
        : TeamPlayersButton._kPhraseInk;
    final fill = widget.selected
        ? TeamPlayersButton._kSelectedFill
        : (_hot ? TeamPlayersButton._kHoverWash : Colors.transparent);
    final edge =
        widget.selected ? TeamPlayersButton._kSelectedEdge : Colors.transparent;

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
                left: TeamPlayersButton._kSepDotLeft,
                top: (18 / 2) - (TeamPlayersButton._kSepDotSize / 2) + 1,
                child: SizedBox(
                  width: TeamPlayersButton._kSepDotSize,
                  height: TeamPlayersButton._kSepDotSize,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: TeamPlayersButton._kDot,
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
                  horizontal: TeamPlayersButton._kChipPad,
                  vertical: 2,
                ),
                child: Text(
                  widget.label,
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
