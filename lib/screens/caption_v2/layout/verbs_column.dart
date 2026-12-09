import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/ff_glow.dart';
import '../../../theme/ff_tokens.dart';
import '../../../services/mac_spell_check_service.dart';
import '../data/caption_v2_controller.dart';
import '../data/effective_verb_catalog.dart';
import '../widgets/verb_tile.dart';
import 'caption_v2_verb_editor.dart';
import 'roster_column.dart';
import 'verb_accordion.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

/// Verbs column with cascaded category headers and inline RBI controls.
class VerbsColumn extends StatefulWidget {
  const VerbsColumn({
    super.key,
    required this.controller,
    required this.focused,
    this.onDrumRequested,
    this.onInfiniteRequested,
  });

  final CaptionV2Controller controller;
  final bool focused;
  final VoidCallback? onDrumRequested;
  final VoidCallback? onInfiniteRequested;

  @override
  State<VerbsColumn> createState() => _VerbsColumnState();
}

class _VerbsColumnState extends State<VerbsColumn> {
  final _columnFocusNode = FocusNode(debugLabel: 'Verbs column');
  final _customVerbFocusNode = FocusNode(debugLabel: 'Custom verb');
  final _customVerbController = TextEditingController();
  final _accordionKey = GlobalKey<DefaultVerbAccordionState>();
  final _categoryFocusNodes = List.generate(
    12,
    (i) => FocusNode(debugLabel: 'Verb category $i'),
  );
  CaptionV2Controller get controller => widget.controller;

  List<String> get _categories {
    return controller.verbCategories;
  }

  Future<void> _showVerbEditor(
    String initialVerb, {
    bool createOnOpen = false,
  }) async {
    await showCaptionV2VerbEditor(
      context,
      controller,
      initialVerb,
      createOnOpen: createOnOpen,
    );
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _customVerbController.text = controller.customVerbPhrase;
    if (widget.focused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _columnFocusNode.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant VerbsColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focused && !oldWidget.focused) {
      _columnFocusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    _columnFocusNode.dispose();
    _customVerbFocusNode.dispose();
    _customVerbController.dispose();
    for (final node in _categoryFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (controller.searchOpen) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_customVerbFocusNode.hasFocus) return KeyEventResult.ignored;

    final accordion = _accordionKey.currentState;
    if (accordion != null) {
      final handled = accordion.onKeyEvent(event);
      if (handled == KeyEventResult.handled) return handled;
    }

    final digit = _digitForKey(event.logicalKey);
    final keyboard = HardwareKeyboard.instance;
    if (digit != null &&
        !keyboard.isShiftPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed) {
      final verbs = controller.verbsInCategory;
      if (digit <= verbs.length) controller.selectVerb(verbs[digit - 1]);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  int? _digitForKey(LogicalKeyboardKey key) {
    const keys = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    final index = keys.indexOf(key);
    return index < 0 ? null : index + 1;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final categories = _categories;
    final displayCustom = controller.customVerbPinned &&
            controller.customVerbPhrase.trim().isEmpty
        ? controller.lastCustomVerbPhrase
        : controller.customVerbPhrase;
    if (_customVerbController.text != displayCustom) {
      // Apply clears even while focused so save/navigation empty the box.
      // When a custom verb is pinned but temporarily overridden by a catalog
      // verb, keep showing the pinned phrase in the field.
      if (!_customVerbFocusNode.hasFocus ||
          displayCustom.isEmpty ||
          controller.customVerbPinned) {
        _customVerbController.value = TextEditingValue(
          text: displayCustom,
          selection: TextSelection.collapsed(offset: displayCustom.length),
        );
      }
    }

    return Focus(
      focusNode: _columnFocusNode,
      onKeyEvent: _handleKeyEvent,
      child: Listener(
        onPointerDown: (_) {
          if (controller.searchOpen) return;
          _columnFocusNode.requestFocus();
          controller.setColumnFocus(1);
        },
        child: CaptionV2ColumnCard(
          focused: widget.focused,
          accentOutline: true,
          header: Text('VERBS', style: FfTokens.panelLabel(color: t.text)),
          showHeader: false,
          child: controller.searchOpen
              ? _FirebarVerbReference(
                  categories: categories,
                  controller: controller,
                  tokens: t,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 26,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        // The action bolt (as on Visual's Verbs button)
                        // stands in for a VERBS title.
                        child: Tooltip(
                          message: 'Verbs',
                          waitDuration: const Duration(milliseconds: 400),
                          child: Icon(
                            Icons.bolt_rounded,
                            size: 16,
                            color: t.text,
                            semanticLabel: 'Verbs',
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: t.divider),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: controller,
                        builder: (context, _) => DefaultVerbAccordion(
                          key: _accordionKey,
                          controller: controller,
                          onEditVerb: _showVerbEditor,
                          onVerbArmed: _columnFocusNode.requestFocus,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            'CUSTOM',
                            style: FfTokens.panelLabel(color: t.textSecondary),
                            textHeightBehavior: const TextHeightBehavior(
                              applyHeightToFirstAscent: false,
                              applyHeightToLastDescent: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CustomVerbField(
                              textController: _customVerbController,
                              focusNode: _customVerbFocusNode,
                              tokens: t,
                              pinned: controller.customVerbPinned,
                              canUseLast: controller
                                  .lastCustomVerbPhrase
                                  .trim()
                                  .isNotEmpty,
                              onChanged: controller.setCustomVerbPhrase,
                              onTogglePin: controller.toggleCustomVerbPin,
                              onUseLast: controller.useLastCustomVerb,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _VerbRailItem extends StatefulWidget {
  const _VerbRailItem({
    required this.focusNode,
    required this.category,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  final FocusNode focusNode;
  final String category;
  final bool selected;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  State<_VerbRailItem> createState() => _VerbRailItemState();
}

class _VerbRailItemState extends State<_VerbRailItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final display = widget.category == 'Non Game-Action'
        ? 'Non game-action'
        : widget.category;
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('verb-rail-${widget.category}'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: widget.selected
                  ? widget.tokens.accent.withValues(alpha: 0.18)
                  : (_hovered
                      ? widget.tokens.text.withValues(alpha: 0.06)
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(FfTokens.radiusChip),
              border: widget.selected
                  ? Border.all(
                      color: widget.tokens.accent.withValues(alpha: 0.50),
                    )
                  : null,
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: widget.tokens.accent,
                        spreadRadius: FfTokens.focusOutlineOffset,
                        blurRadius: 0,
                      ),
                    ]
                  : null,
            ),
            child: Text(
              display,
              softWrap: true,
              style: widget.tokens.labelStyle.copyWith(
                fontSize: 14,
                height: 1.15,
                fontWeight: widget.selected
                    ? FfTokens.weightMedium
                    : FfTokens.weightRegular,
                color: widget.selected
                    ? widget.tokens.text
                    : widget.tokens.text.withValues(alpha: 0.75),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FirebarVerbReference extends StatefulWidget {
  const _FirebarVerbReference({
    required this.categories,
    required this.controller,
    required this.tokens,
  });

  final List<String> categories;
  final CaptionV2Controller controller;
  final FfTokens tokens;

  @override
  State<_FirebarVerbReference> createState() => _FirebarVerbReferenceState();
}

class _FirebarVerbReferenceState extends State<_FirebarVerbReference> {
  static const int _columnCount = 2;
  static const double _preferredRow = 18;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final tokens = widget.tokens;
    final matches = controller.firebarVerbResults;
    final matchByKey = {
      for (final result in matches)
        if (result.verbKey != null) result.verbKey!: result,
    };
    final groups = <_FirebarVerbGroup>[];
    for (final category in verbCategoriesForDisplay(widget.categories)) {
      if (category == 'Favorites' || category == 'All') continue;
      final verbs = controller.verbDefinitionsByCategory[category] ??
          const <EffectiveVerb>[];
      if (verbs.isEmpty) continue;
      groups.add(_FirebarVerbGroup(category, verbs));
    }
    final columns = List.generate(_columnCount, (_) => <_FirebarVerbGroup>[]);
    final weights = List.filled(_columnCount, 0);
    for (final group in groups) {
      var target = 0;
      for (var i = 1; i < _columnCount; i++) {
        if (weights[i] < weights[target]) target = i;
      }
      columns[target].add(group);
      weights[target] += 1 + group.verbs.length;
    }
    final selected = controller.firebarSelectedResult;
    final query = controller.searchQuery.trim();
    final dimUnmatched = query.isNotEmpty && matchByKey.isNotEmpty;
    final tallest = weights.fold<int>(0, (max, value) => value > max ? value : max);

    return Semantics(
      label: 'Verb shortcut reference',
      child: groups.isEmpty
          ? Center(
              child: Text(
                'No verbs',
                style: tokens.metaStyle.copyWith(
                  color: tokens.text.withValues(alpha: 0.34),
                ),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final fitted = tallest == 0
                    ? _preferredRow
                    : constraints.maxHeight / tallest - 0.01;
                final rowHeight = fitted.clamp(1.0, _preferredRow);
                final filled =
                    columns.where((column) => column.isNotEmpty).toList();
                return Row(
                  key: const ValueKey('firebar-verb-reference'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < filled.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final group in filled[i]) ...[
                              _categoryLabel(
                                group.category,
                                tokens,
                                rowHeight,
                                dimmed: dimUnmatched &&
                                    !group.verbs.any(
                                      (verb) =>
                                          matchByKey.containsKey(verb.key),
                                    ),
                              ),
                              for (final verb in group.verbs)
                                _verbRow(
                                  verb,
                                  match: matchByKey[verb.key],
                                  selectedKey: selected?.key,
                                  dimUnmatched: dimUnmatched,
                                  rowHeight: rowHeight,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }

  Widget _categoryLabel(
    String category,
    FfTokens tokens,
    double rowHeight, {
    bool dimmed = false,
  }) {
    final label =
        category == 'Non Game-Action' ? 'NON GAME-ACTION' : category.toUpperCase();
    return SizedBox(
      height: rowHeight,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Opacity(
          opacity: dimmed ? 0.3 : 1,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.microStyle.copyWith(
              color: ffAdapt(const Color(0xFFE8763A)),
              fontSize: (rowHeight * 0.5).clamp(6.0, 10.0),
              height: 1,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ),
    );
  }

  Widget _verbRow(
    EffectiveVerb verb, {
    required FirebarResult? match,
    required String? selectedKey,
    required bool dimUnmatched,
    required double rowHeight,
  }) {
    final controller = widget.controller;
    final committed = controller.firebarCommitted.any(
      (chip) =>
          chip.kind == FirebarResultKind.verb &&
          chip.verbKey == verb.key,
    );
    return VerbTile(
      code: '',
      label: verb.label,
      selected: committed,
      firebarSelected:
          !committed && match != null && match.key == selectedKey,
      highlightQuery: controller.firebarVerbHighlightQuery,
      pinned: false,
      dimmed: dimUnmatched && match == null && !committed,
      height: rowHeight,
      onTap: match == null
          ? null
          : () {
              final index = controller.firebarMenuResults
                  .indexWhere((row) => row.key == match.key);
              if (index >= 0) controller.hoverFirebarMenu(index);
              controller.commitFirebarMenu();
            },
    );
  }
}

class _FirebarVerbGroup {
  const _FirebarVerbGroup(this.category, this.verbs);

  final String category;
  final List<EffectiveVerb> verbs;
}

class _CascadeCategory extends StatefulWidget {
  const _CascadeCategory({
    required this.focusNode,
    required this.number,
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
    this.child,
  });

  final FocusNode focusNode;
  final int number;
  final String label;
  final bool selected;
  final FfTokens tokens;
  final VoidCallback onTap;
  final Widget? child;

  @override
  State<_CascadeCategory> createState() => _CascadeCategoryState();
}

class _CascadeCategoryState extends State<_CascadeCategory> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FocusableActionDetector(
          focusNode: widget.focusNode,
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (value) => setState(() => _hovered = value),
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: widget.selected
                      ? t.accent.withValues(alpha: 0.18)
                      : (_hovered || _focused
                          ? t.text.withValues(alpha: 0.10)
                          : t.badgeFill),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      child: Text(
                        '${widget.number}',
                        style: t.monoMetaStyle.copyWith(
                          fontSize: 10,
                          color: t.text.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    Icon(
                      widget.selected ? PhosphorIconsRegular.caretDown : PhosphorIconsRegular.caretRight,
                      size: 14,
                      color: widget.selected
                          ? t.text
                          : t.text.withValues(alpha: 0.75),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        widget.label,
                        style: t.labelStyle.copyWith(
                          fontSize: 14,
                          height: 1.15,
                          fontWeight: widget.selected
                              ? FfTokens.weightMedium
                              : FfTokens.weightRegular,
                          color: widget.selected
                              ? t.text
                              : t.text.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.child != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 1, 0, 0),
            child: widget.child!,
          ),
      ],
    );
  }
}

class _VerbList extends StatelessWidget {
  const _VerbList({
    required this.controller,
    required this.tokens,
    required this.onVerbTap,
    required this.onEditVerb,
    this.rowHeight = 26,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final VoidCallback onVerbTap;
  final ValueChanged<String> onEditVerb;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final verbs =
        controller.verbDefinitionsByCategory[controller.verbCategory] ??
            const <EffectiveVerb>[];
    if (verbs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: FfGlow(
            glowW: 240,
            glowH: 150,
            child: Text('No verbs', style: tokens.metaStyle),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < verbs.length; i++) ...[
          if (i > 0) const SizedBox(height: 1),
          _VerbListItem(
            controller: controller,
            verb: verbs[i],
            index: i,
            onVerbTap: onVerbTap,
            onEditVerb: onEditVerb,
            rowHeight: rowHeight,
          ),
        ],
      ],
    );
  }
}

class _VerbListItem extends StatelessWidget {
  const _VerbListItem({
    required this.controller,
    required this.verb,
    required this.index,
    required this.onVerbTap,
    required this.onEditVerb,
    required this.rowHeight,
  });

  final CaptionV2Controller controller;
  final EffectiveVerb verb;
  final int index;
  final VoidCallback onVerbTap;
  final ValueChanged<String> onEditVerb;
  final double rowHeight;

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
  ) async {
    final controller = this.controller;
    final action = await showCaptionV2PopupMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        details.globalPosition.dx,
        details.globalPosition.dy,
        details.globalPosition.dx,
        details.globalPosition.dy,
      ),
      items: [
        PopupMenuItem(
            value: 'pin',
            child: Text(
                controller.isVerbPinned(verb.key) ? 'Unpin Verb' : 'Pin Verb')),
        PopupMenuItem(
            value: 'favorite',
            child: Text(
              verb.isFavorite
                  ? 'Remove from Favorites'
                  : 'Add to Favorites',
            )),
        const PopupMenuItem(value: 'edit', child: Text('Edit verb…')),
        if (controller.verbCategory != 'All' && index > 0)
          const PopupMenuItem(value: 'up', child: Text('Move up')),
        if (controller.verbCategory != 'All' &&
            index <
                (controller.verbDefinitionsByCategory[controller.verbCategory]
                            ?.length ??
                        0) -
                    1)
          const PopupMenuItem(value: 'down', child: Text('Move down')),
        for (final category in controller.verbCategories)
          if (category != 'Favorites' &&
              category != 'All' &&
              category != verb.category)
            PopupMenuItem(
              value: 'move:$category',
              child: Text('Move to ${_displayCategoryLabel(category)}'),
            ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'delete', child: Text('Delete verb')),
      ],
    );
    if (action == null) return;
    switch (action) {
      case 'pin':
        controller.toggleVerbPin(verb.key, fromMenu: true);
        break;
      case 'favorite':
        await controller.toggleVerbFavorite(verb.key);
        break;
      case 'edit':
        onEditVerb(verb.key);
        break;
      case 'up':
        await controller.moveVerb(
          verb.key,
          controller.verbCategory == 'Favorites' ? 'Favorites' : verb.category,
          index - 1,
        );
        break;
      case 'down':
        await controller.moveVerb(
          verb.key,
          controller.verbCategory == 'Favorites' ? 'Favorites' : verb.category,
          index + 1,
        );
        break;
      case 'delete':
        await controller.deleteVerb(verb.key);
        break;
      default:
        if (action.startsWith('move:')) {
          await controller.moveVerb(
            verb.key,
            action.substring('move:'.length),
            9999,
          );
        }
    }
  }

  String _displayCategoryLabel(String category) =>
      category == 'Non Game-Action' ? 'Non game-action' : category;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedVerb == verb.key;
    final showRbi = selected && controller.verbNeedsRbi(verb.key);
    final showBase = selected && controller.verbNeedsBase(verb.key);
    final showCelebration =
        selected && controller.verbNeedsCelebration(verb.key);
    return Column(
      children: [
        VerbTile(
          code: '${index + 1}',
          label: verb.label,
          selected: selected,
          pinned: controller.isVerbPinned(verb.key),
          height: rowHeight,
          onTap: () {
            onVerbTap();
            controller.selectVerb(verb.key);
          },
          onPinTap: () =>
              controller.toggleVerbPin(verb.key, fromMenu: true),
          onSecondaryTapDown: (details) => _showContextMenu(context, details),
        ),
        if (selected)
          VerbExtrasPanel(
            controller: controller,
            verbKey: verb.key,
            showRbi: showRbi,
            showBase: showBase,
            showCelebration: showCelebration,
            tokens: Theme.of(context).extension<FfTokens>() ?? FfTokens.dark,
          ),
      ],
    );
  }
}

class _AddVerbButton extends StatelessWidget {
  const _AddVerbButton({required this.tokens, required this.onTap});

  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: _DashedRRectPainter(color: tokens.accent),
          child: SizedBox(
            height: 28,
            width: double.infinity,
            child: Center(
              child: Text(
                '+ Verb',
                style: tokens.labelStyle.copyWith(
                  fontSize: 11.5,
                  color: tokens.accent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomVerbField extends StatelessWidget {
  const _CustomVerbField({
    required this.textController,
    required this.focusNode,
    required this.tokens,
    required this.pinned,
    required this.canUseLast,
    required this.onChanged,
    required this.onTogglePin,
    required this.onUseLast,
  });

  final TextEditingController textController;
  final FocusNode focusNode;
  final FfTokens tokens;
  final bool pinned;
  final bool canUseLast;
  final ValueChanged<String> onChanged;
  final VoidCallback onTogglePin;
  final VoidCallback onUseLast;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      decoration: BoxDecoration(
        color: tokens.sunken,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: pinned ? FfTokens.pinned : tokens.divider,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: textController,
              focusNode: focusNode,
              readOnly: pinned,
              onChanged: onChanged,
              spellCheckConfiguration: floSpellCheckConfiguration(),
              contextMenuBuilder: floSpellCheckContextMenuBuilder,
              style: tokens.labelStyle.copyWith(
                fontSize: 11.5,
                color: tokens.text,
              ),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.fromLTRB(8, 6, 4, 6),
                border: InputBorder.none,
              ),
            ),
          ),
          _CustomVerbAction(
            icon: PhosphorIconsRegular.clockCounterClockwise,
            tooltip: 'Use last custom verb',
            tokens: tokens,
            enabled: canUseLast,
            onTap: onUseLast,
          ),
          _CustomVerbAction(
            icon: pinned ? PhosphorIconsFill.pushPin : PhosphorIconsRegular.pushPin,
            tooltip: pinned ? 'Unpin custom verb' : 'Pin custom verb',
            tokens: tokens,
            enabled: textController.text.trim().isNotEmpty,
            selected: pinned,
            onTap: onTogglePin,
          ),
        ],
      ),
    );
  }
}

class _CustomVerbAction extends StatelessWidget {
  const _CustomVerbAction({
    required this.icon,
    required this.tooltip,
    required this.tokens,
    required this.enabled,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final FfTokens tokens;
  final bool enabled;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 25,
          height: 28,
          child: PhosphorIcon(
            icon,
            size: 14,
            color: enabled
                ? (selected ? FfTokens.pinned : tokens.textSecondary)
                : tokens.divider,
          ),
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(8),
        ),
      );
    final paint = Paint()
      ..color = color.withValues(alpha: 0.50)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(distance, distance + 4),
          paint,
        );
        distance += 7;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
