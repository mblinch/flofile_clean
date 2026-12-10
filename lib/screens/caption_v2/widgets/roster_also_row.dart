import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';
import '../../../theme/ff_glass_sheen.dart';
import '../data/caption_v2_controller.dart';
import '../data/staff_line.dart';

/// Big Picture–style ALSO chips: coaching staff + Players / Team / Teammates.
///
/// Equal-width chips in one row (no Coaching/Subjects bars). Labels scale
/// down to stay inside the chip; coach chips show role + surname (full name
/// in the tooltip).
class RosterAlsoRow extends StatelessWidget {
  const RosterAlsoRow({
    super.key,
    required this.controller,
    required this.isHome,
    this.showStaff = true,
  });

  final CaptionV2Controller controller;
  final bool isHome;

  /// False when the roster grid already shows coaches as tiles.
  final bool showStaff;

  static const double height = 30;
  static const double _gap = 6;
  static Color get _chip => ffAdapt(const Color(0xFF131A27));
  static Color get _hairline => ffAdapt(const Color(0x12FFFFFF));

  @override
  Widget build(BuildContext context) {
    final staff = !showStaff
        ? const <StaffLine>[]
        : (isHome ? controller.homeStaff : controller.awayStaff);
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

    final chips = <Widget>[
      for (final line in staff)
        _AlsoChip(
          selected: controller.isStaffSelected(line, isHome: isHome),
          onTap: () => controller.toggleStaffLine(line, isHome: isHome),
          tooltip: line.name,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: line.roleAbbrev,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: ffAdapt(const Color(0xFF6A6E73)),
                  ),
                ),
                TextSpan(
                  text: ' ${line.shortLastName}',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.nocturneTx,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
          ),
        ),
      _AlsoChip(
        label: 'Players',
        selected: playersOn,
        onTap: () => controller.toggleTeamSubject(
          isHome: isHome,
          kind: TeamSubjectKind.players,
        ),
      ),
      _AlsoChip(
        label: 'Team',
        selected: teamOn,
        onTap: () => controller.toggleTeamSubject(
          isHome: isHome,
          kind: TeamSubjectKind.name,
        ),
      ),
      _AlsoChip(
        label: 'Teammates',
        selected: teammatesOn,
        onTap: () => controller.toggleTeamSubject(
          isHome: isHome,
          kind: TeamSubjectKind.teammates,
        ),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Equal shares while every chip stays readable; with coaches on
            // a narrow column, scroll sideways instead of crushing the names.
            const minChip = 84.0;
            final share = (constraints.maxWidth - _gap * (chips.length - 1)) /
                chips.length;
            if (share >= minChip) {
              return Row(
                children: [
                  for (var i = 0; i < chips.length; i++) ...[
                    if (i > 0) const SizedBox(width: _gap),
                    Expanded(child: chips[i]),
                  ],
                ],
              );
            }
            return ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chips.length,
              separatorBuilder: (_, __) => const SizedBox(width: _gap),
              itemBuilder: (_, i) => SizedBox(width: minChip, child: chips[i]),
            );
          },
        ),
      ),
    );
  }
}

class _AlsoChip extends StatelessWidget {
  const _AlsoChip({
    required this.selected,
    required this.onTap,
    this.label,
    this.child,
    this.tooltip,
  }) : assert(label != null || child != null);

  final bool selected;
  final VoidCallback onTap;
  final String? label;
  final Widget? child;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final labelChild = child ??
        Text(
          label!,
          maxLines: 1,
          softWrap: false,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: FfTokens.nocturneTx,
          ),
        );

    // Flat, like the roster tiles: one even cool-blue wash and a hairline.
    final wash = ffAdapt(const Color(0xFF94B3DA));
    final chip = Material(
      color: selected
          ? FfTokens.accentHover.withValues(alpha: 0.18)
          : wash.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        hoverColor: wash.withValues(alpha: 0.05),
        child: Container(
          height: RosterAlsoRow.height,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? FfTokens.accentHover.withValues(alpha: 0.9)
                  : wash.withValues(alpha: 0.08),
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: labelChild,
          ),
        ),
      ),
    );
    final tip = tooltip?.trim() ?? '';
    if (tip.isEmpty) return chip;
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 400),
      child: chip,
    );
  }
}
