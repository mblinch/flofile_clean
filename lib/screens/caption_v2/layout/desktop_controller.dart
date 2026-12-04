import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';
import '../mobile/mobile_caption_workspace.dart';
import '../widgets/base_row.dart';
import '../widgets/celebration_dropdown.dart';
import '../widgets/rbi_row.dart';

/// Desktop caption board: home numbers, every verb, and away numbers
/// visible together. Same chips as the phone panes, without swiping.
class DesktopController extends StatelessWidget {
  const DesktopController({
    super.key,
    required this.controller,
    required this.gap,
    this.onEditRosters,
  });

  final CaptionV2Controller controller;
  final double gap;
  final VoidCallback? onEditRosters;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final single = controller.singleTeamMode;
    final homeTitle =
        controller.homeAbbr.trim().isEmpty ? 'Home' : controller.homeAbbr;
    final awayTitle =
        controller.awayAbbr.trim().isEmpty ? 'Away' : controller.awayAbbr;

    final home = _Pane(
      tokens: tokens,
      title: homeTitle,
      sub: 'Home',
      onEdit: onEditRosters,
      child: MobilePlayerPane(controller: controller, isHome: true),
    );
    final actions = _Pane(
      tokens: tokens,
      title: 'Actions',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _DesktopActions(controller: controller)),
          _ActionExtras(controller: controller),
        ],
      ),
    );
    final away = _Pane(
      tokens: tokens,
      title: awayTitle,
      sub: 'Away',
      onEdit: onEditRosters,
      child: MobilePlayerPane(controller: controller, isHome: false),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final stack = !single && constraints.maxWidth < 1100;
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 3,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: home),
                    SizedBox(width: gap),
                    Expanded(child: away),
                  ],
                ),
              ),
              SizedBox(height: gap),
              Expanded(flex: 4, child: actions),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 5, child: home),
            SizedBox(width: gap),
            Expanded(flex: single ? 8 : 7, child: actions),
            if (!single) ...[
              SizedBox(width: gap),
              Expanded(flex: 5, child: away),
            ],
          ],
        );
      },
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({
    required this.tokens,
    required this.title,
    required this.child,
    this.sub,
    this.onEdit,
  });

  final FfTokens tokens;
  final String title;
  final String? sub;
  final Widget child;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(FfTokens.radiusCard),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FfTokens.radiusCard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                  if (sub != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      sub!,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: tokens.textTertiary,
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (onEdit != null)
                    IconButton(
                      tooltip: 'Edit roster',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      onPressed: onEdit,
                      icon: Icon(
                        PhosphorIconsRegular.slidersHorizontal,
                        size: 15,
                        color: tokens.textTertiary,
                      ),
                    )
                  else
                    const SizedBox(width: 8),
                ],
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// All verbs in columns that fill down, then across. Wider panes get more
/// columns so the list stays on this screen.
class _DesktopActions extends StatelessWidget {
  const _DesktopActions({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const minCol = 132.0;
        final byWidth = (constraints.maxWidth / minCol).floor();
        final columns = byWidth.clamp(5, 8);
        return MobileActionsPane(
          controller: controller,
          columns: columns,
          scrollWhenTight: true,
        );
      },
    );
  }
}

class _ActionExtras extends StatelessWidget {
  const _ActionExtras({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final key = controller.selectedVerb;
    if (key == null) return const SizedBox.shrink();
    final showRbi = controller.verbNeedsRbi(key);
    final showBase = controller.verbNeedsBase(key);
    final showCelebration = controller.verbNeedsCelebration(key);
    if (!showRbi && !showBase && !showCelebration) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showRbi)
            RbiRow(
              value: controller.rbi,
              compact: true,
              homeRunStyle: key == 'Home Run',
              onChanged: controller.setRbi,
            ),
          if (showBase)
            BaseRow(
              value: controller.selectedBase,
              compact: true,
              onChanged: controller.setSelectedBase,
            ),
          if (showCelebration)
            CelebrationDropdown(
              compact: true,
              reactions: controller.reactionOptionsFor(key),
              celebrations: const <String>[],
              selected: controller.celebrationType,
              onChanged: controller.setCelebrationType,
            ),
        ],
      ),
    );
  }
}
