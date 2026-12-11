import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/mlb_api_service.dart';
import '../../../theme/ff_tokens.dart';
import '../data/caption_v2_controller.dart';
import '../data/effective_verb_catalog.dart';
import '../data/firebar_shorthand.dart';
import '../widgets/letter_keycap.dart';
import 'verb_accordion.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

/// Shared by the Firebar shell (period + bar), suggestions overlay, and
/// period controls so a tap on any of them stays inside Firebar.
const Object kFirebarTapGroup = Object();

/// Inline Firebar. Roster / verb columns remain the board reference list.
class CaptionV2SearchBar extends StatefulWidget {
  const CaptionV2SearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.textController,
    required this.onActivate,
    required this.onExit,
    this.onSave,
    this.onTransmit,
    this.embedded = false,
    this.bare = false,
    this.spotlightKey,
    this.palette = false,
    this.minimal = false,
    this.overlayLink,
    this.overlayHeight = 360,
    this.listOpen = false,
    this.onToggleList,
    this.listTapGroup,
    this.listTab,
    this.onListTab,
    this.listHeight,
    this.shortChips = false,
    this.trailing,
  });

  /// Phone: a player chip shows its full name when picked, then shrinks to
  /// the team letter and number ("H 34") to leave room in the bar.
  final bool shortChips;

  /// Shown right after the typing (the phone's sound wave).
  final Widget? trailing;

  /// Minimal Firebar layout: only the input is in the tree. Matches and the
  /// player / verb list fill the slot the screen reserves at [overlayLink]
  /// (so nothing covers the photo). [listOpen] shows the full list there.
  final bool minimal;
  final LayerLink? overlayLink;
  final double overlayHeight;
  final bool listOpen;
  final VoidCallback? onToggleList;

  /// Tap group for the floating list: taps on widgets in this group (the
  /// bar, outside toggles) don't close it. Defaults to the bar itself.
  final Object? listTapGroup;

  /// Minimal layout's pop-up panel: which tab shows ('teams' or 'verbs').
  /// When set, the panel has tabs instead of the three-column list.
  final String? listTab;
  final ValueChanged<String>? onListTab;

  /// Height of the Teams / Verbs pop-up (grows up over the photo); the
  /// matches while typing keep [overlayHeight].
  final double? listHeight;

  final CaptionV2Controller controller;
  final FocusNode focusNode;
  final TextEditingController textController;
  final VoidCallback onActivate;
  final VoidCallback onExit;
  final VoidCallback? onSave;
  final VoidCallback? onTransmit;

  /// When true, the parent draws the active orange border around Firebar +
  /// period — this bar stays borderless so the shell reads as one unit.
  final bool embedded;

  /// Minimal bar inside the Firebar layout's shared type-or-talk shell: the
  /// shell draws the border, glass and glow, so this bar draws none.
  final bool bare;

  /// Optional outer shell key (period + Firebar) used to cut the dim hole.
  final GlobalKey? spotlightKey;

  /// Firebar layout: a big command palette that fills its panel — large
  /// input with a fire halo, results listed in place (no dim overlay).
  final bool palette;

  @override
  State<CaptionV2SearchBar> createState() => _CaptionV2SearchBarState();
}

class _CaptionV2SearchBarState extends State<CaptionV2SearchBar>
    with SingleTickerProviderStateMixin {
  String? _completionQuery;
  late final AnimationController _ambNudge;
  bool _writtenToast = false;
  bool _hovered = false;

  /// Keeps the EditableText element alive across the amb ↔ typing layout swap
  /// so the caret is not dropped when H/V closes.
  final GlobalKey _firebarInputKey = GlobalKey();
  final GlobalKey _firebarBarKey = GlobalKey();
  final LayerLink _menuLink = LayerLink();

  /// Where you type in the Firebar layout: matches pop up just above it.
  final LayerLink _typingLink = LayerLink();

  /// Chips that already played their "locked in" pop.
  final Set<String> _poppedChips = {};

  /// A chip that just finished pops once (scale + orange flash + ring), so
  /// you can tell you've typed enough.
  Widget _pop(String key, Widget chip, {bool quiet = false}) {
    final fresh = _poppedChips.add(key) && !quiet;
    return _ChipPop(key: ValueKey('pop-$key'), animate: fresh, child: chip);
  }

  final OverlayPortalController _menuPortal = OverlayPortalController();

  /// [CaptionV2SearchBar.shortChips]: player chips already shrunk, and the
  /// timers that will shrink the fresh ones.
  final Set<String> _shortChips = {};
  final Map<String, Timer> _shrinkTimers = {};

  /// Whether chip [key] shows short now; a fresh one gets a moment at full
  /// length first.
  bool _chipShort(String key, {bool fresh = true}) {
    if (!widget.shortChips) return false;
    if (_shortChips.contains(key)) return true;
    if (!fresh) {
      _shortChips.add(key);
      return true;
    }
    _shrinkTimers[key] ??= Timer(const Duration(milliseconds: 1400), () {
      _shrinkTimers.remove(key);
      if (mounted) setState(() => _shortChips.add(key));
    });
    return false;
  }

  @override
  void initState() {
    super.initState();
    _ambNudge = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    widget.controller.addListener(_syncText);
    widget.focusNode.addListener(_onFocusOrController);
    widget.controller.addListener(_onFocusOrController);
  }

  /// Whether this bar listens to [CaptionV2Controller.firebarVoiceDraft]
  /// (hooked up on first build).
  CaptionV2Controller? _draftSource;

  void _listenToVoiceDraft() {
    if (identical(_draftSource, widget.controller)) return;
    _draftSource?.firebarVoiceDraft.removeListener(_onVoiceDraft);
    _draftSource?.firebarMicLive.removeListener(_onVoiceDraft);
    _draftSource = widget.controller;
    widget.controller.firebarVoiceDraft.addListener(_onVoiceDraft);
    widget.controller.firebarMicLive.addListener(_onVoiceDraft);
  }

  void _onVoiceDraft() {
    if (mounted) setState(() {});
  }

  /// Spoken words to show where you'd type (only while nothing's typed).
  FirebarVoiceDraft? get _voiceDraft {
    if (!widget.bare || widget.textController.text.isNotEmpty) return null;
    final d = widget.controller.firebarVoiceDraft.value;
    return d == null || d.text.trim().isEmpty ? null : d;
  }

  @override
  void didUpdateWidget(covariant CaptionV2SearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncText);
      oldWidget.controller.removeListener(_onFocusOrController);
      widget.controller.addListener(_syncText);
      widget.controller.addListener(_onFocusOrController);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusOrController);
      widget.focusNode.addListener(_onFocusOrController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncText);
    widget.controller.removeListener(_onFocusOrController);
    _draftSource?.firebarVoiceDraft.removeListener(_onVoiceDraft);
    _draftSource?.firebarMicLive.removeListener(_onVoiceDraft);
    widget.focusNode.removeListener(_onFocusOrController);
    if (_menuPortal.isShowing) _menuPortal.hide();
    for (final t in _shrinkTimers.values) {
      t.cancel();
    }
    _ambNudge.dispose();
    super.dispose();
  }

  void _onFocusOrController() {
    final controller = widget.controller;
    final query = controller.searchQuery;
    if (_completionQuery != query) {
      _completionQuery = query;
      final verb = controller.firebarWordCompletionResult;
      if (verb != null && verb.kind == FirebarResultKind.verb) {
        final index = controller.firebarMenuResults
            .indexWhere((result) => result.key == verb.key);
        if (index >= 0 && index != controller.firebarMenuIndex) {
          controller.hoverFirebarMenu(index);
        }
      }
    }
    _syncMenuPortal();
    if (mounted) setState(() {});
  }

  bool get _showSuggestions {
    final controller = widget.controller;
    return controller.searchOpen &&
        !controller.firebarJerseySideChoiceOpen &&
        controller.firebarMenuOpen &&
        controller.firebarMenuResults.isNotEmpty;
  }

  /// Dim the board while suggestions or the H/V question are open.
  bool get _showDimOverlay {
    if (widget.palette) return false;
    final controller = widget.controller;
    return controller.searchOpen &&
        (controller.firebarJerseySideChoiceOpen || _showSuggestions);
  }

  void _syncMenuPortal() {
    final show = _showDimOverlay;
    if (show && !_menuPortal.isShowing) {
      _menuPortal.show();
    } else if (!show && _menuPortal.isShowing) {
      _menuPortal.hide();
    }
  }

  void _cancelJerseySideFromOverlay() {
    final controller = widget.controller;
    if (!controller.firebarJerseySideChoiceOpen) return;
    controller.cancelFirebarJerseySidePrompt();
    _syncFieldFromController();
    _retainFirebarFocus();
  }

  Rect? _firebarBarGlobalRect() {
    final key = widget.spotlightKey ?? _firebarBarKey;
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _syncText() {
    final query = widget.controller.searchQuery;
    if (widget.textController.text == query) return;
    widget.textController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  void _syncFieldFromController() {
    final left = widget.controller.searchQuery;
    widget.textController.value = TextEditingValue(
      text: left,
      selection: TextSelection.collapsed(offset: left.length),
    );
  }

  /// After H/V or a menu pick, keep the cursor in the Firebar field.
  /// Layout may swap the field's parent; request focus now and for two frames
  /// so the caret lands on the visible, mounted TextField.
  void _retainFirebarFocus() {
    if (!widget.controller.searchOpen) {
      widget.controller.setSearchOpen(true);
    }
    _syncFieldFromController();
    void focusIfReady() {
      if (!mounted || !widget.controller.searchOpen) return;
      // Re-assert even if already focused so a remounted EditableText shows the caret.
      widget.focusNode.requestFocus();
    }

    focusIfReady();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      focusIfReady();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        focusIfReady();
      });
    });
  }

  bool _backspaceFirebarEntry() {
    final text = widget.textController.text;
    final sel = widget.textController.selection;
    if (!sel.isCollapsed || sel.baseOffset != text.length) return false;
    if (!widget.controller.backspaceFirebarShorthand()) return false;
    _syncFieldFromController();
    return true;
  }

  void _nudgeAmbiguous() {
    _ambNudge
      ..reset()
      ..forward();
  }

  Future<void> _flashWrittenToast() async {
    if (!mounted) return;
    setState(() => _writtenToast = true);
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (!mounted) return;
    setState(() => _writtenToast = false);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final controller = widget.controller;
    if (!controller.searchOpen || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final amb = controller.firebarJerseySideChoiceOpen;

    // While H/V is open: only h/v (or click). Esc cancels; block all else.
    if (amb) {
      if (event.logicalKey == LogicalKeyboardKey.keyH) {
        controller.chooseFirebarJerseySide(isHome: true);
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyV) {
        controller.chooseFirebarJerseySide(isHome: false);
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        controller.cancelFirebarJerseySidePrompt();
        _syncFieldFromController();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
          event.logicalKey == LogicalKeyboardKey.arrowDown) {
        controller.moveFirebarSelection(
          event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1,
        );
        _nudgeAmbiguous();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.space ||
          event.logicalKey == LogicalKeyboardKey.tab ||
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter) {
        _nudgeAmbiguous();
        return KeyEventResult.handled;
      }
      // Digits, letters, backspace — stay locked until H or V.
      return KeyEventResult.handled;
    }

    // Plain 1–6 pick a pop-up row when a digit can't be part of the word.
    if (!keys.isMetaPressed &&
        !keys.isControlPressed &&
        !keys.isAltPressed &&
        !keys.isShiftPressed &&
        controller.firebarMenuDigitPicks) {
      final digit = switch (event.logicalKey) {
        LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => 0,
        LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => 1,
        LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => 2,
        LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => 3,
        LogicalKeyboardKey.digit5 || LogicalKeyboardKey.numpad5 => 4,
        LogicalKeyboardKey.digit6 || LogicalKeyboardKey.numpad6 => 5,
        _ => -1,
      };
      final results = controller.firebarMenuResults;
      if (digit >= 0 && digit < results.length) {
        controller.hoverFirebarMenu(digit);
        controller.commitFirebarMenu();
        _syncFieldFromController();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
    }

    // ⌘1–⌘4 pick a suggestion directly.
    if ((keys.isMetaPressed || keys.isControlPressed) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed) {
      final digit = switch (event.logicalKey) {
        LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => 0,
        LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => 1,
        LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => 2,
        LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => 3,
        _ => -1,
      };
      if (digit >= 0) {
        final results = controller.firebarMenuResults;
        if (digit < results.length) {
          controller.hoverFirebarMenu(digit);
          controller.commitFirebarMenu();
          _retainFirebarFocus();
        }
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      final delta = event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1;
      if (controller.firebarMenuOpen) {
        // The screen's hardware key handler already moved the menu for
        // this key; moving again here made ↓ step twice (and wrap back).
      } else {
        controller.moveFirebarSelection(delta);
      }
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.tab) {
      if (controller.firebarMenuOpen) {
        controller.commitFirebarMenu();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.space) {
      // Shared jersey # → trailing space opens H/V (do not commit the menu).
      if (controller.firebarSpaceOpensJerseySide) {
        final raw = controller.searchQuery.trimRight();
        controller.setSearchQuery(raw.isEmpty ? ' ' : '$raw ');
        _syncFieldFromController();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      final q = controller.searchQuery.trim();
      if (q.isNotEmpty &&
          controller.firebarMenuOpen &&
          !controller.firebarJerseySideChoiceOpen) {
        controller.commitFirebarMenu();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      // Empty / mid-token space falls through to the field.
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (keys.isShiftPressed || keys.isMetaPressed || keys.isControlPressed) {
        return KeyEventResult.ignored;
      }
      // Pop-up open: Return takes the highlighted row (the one with ↵),
      // same as Tab or clicking it.
      if (controller.firebarMenuOpen &&
          controller.firebarMenuResults.isNotEmpty) {
        controller.commitFirebarMenu();
        _syncFieldFromController();
        _retainFirebarFocus();
        return KeyEventResult.handled;
      }
      final wrote = controller.applyFirebarLine();
      if (wrote) {
        _flashWrittenToast();
      } else if (controller.firebarJerseySideChoiceOpen) {
        _retainFirebarFocus();
        return KeyEventResult.handled;
      } else if (controller.firebarMenuOpen) {
        controller.commitFirebarMenu();
      }
      _retainFirebarFocus();
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onExit();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      // Empty field: the screen's hardware key handler already removed a
      // chip for this press, so don't remove a second one here.
      if (widget.textController.text.isEmpty &&
          controller.firebarOptions.isEmpty) {
        return KeyEventResult.handled;
      }
      if (_backspaceFirebarEntry()) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    _listenToVoiceDraft();
    if (widget.palette && widget.minimal) return _buildMinimal(context);
    if (widget.palette) return _buildPalette(context);
    final controller = widget.controller;
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = controller.searchOpen;
    final amb = controller.firebarJerseySideChoiceOpen;
    // While H/V is open, mute the title/chips so the Which? choices own the focus.
    final labelColor = amb
        ? const Color(0xFF6A6E73)
        : (active ? FfTokens.firebar : const Color(0xFF6A6E73));
    final iconColor = amb
        ? const Color(0xFF6A6E73)
        : (active ? FfTokens.firebar : FfTokens.accentHover);
    // Idle: an inset input well (darker fill + visible edge) so it reads as
    // a field you can type in; hover brightens the edge.
    final borderColor = widget.embedded
        ? Colors.transparent
        : (active
            ? FfTokens.firebar.withValues(alpha: 0.7)
            : (_hovered ? const Color(0x47E8EEF4) : FfTokens.nocturneLn2));

    // Keep portal visibility in sync even when rebuilds arrive without a
    // controller listener tick (e.g. focus-only paint paths).
    if (_showDimOverlay != _menuPortal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncMenuPortal();
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        OverlayPortal(
          controller: _menuPortal,
          overlayChildBuilder: (context) {
            final showSuggestions = _showSuggestions;
            final width = _menuLink.leaderSize?.width;
            // Cut a hole over the Firebar so the H/V question stays bright.
            final hole = amb ? _firebarBarGlobalRect() : null;
            final dim = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: amb ? _cancelJerseySideFromOverlay : widget.onExit,
              child: const ColoredBox(color: Color(0x99000000)),
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: hole == null
                      ? dim
                      : ClipPath(
                          clipper: _FirebarSpotlightClipper(hole: hole),
                          child: dim,
                        ),
                ),
                if (showSuggestions && width != null && width > 0)
                  CompositedTransformFollower(
                    link: _menuLink,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.bottomLeft,
                    followerAnchor: Alignment.topLeft,
                    offset: const Offset(0, 6),
                    child: Align(
                      alignment: Alignment.topLeft,
                      // At least as wide as the typing field; grow for long
                      // names so rows don't overflow.
                      child: SizedBox(
                        width: width.clamp(280.0, 420.0),
                        child: TapRegion(
                          groupId: kFirebarTapGroup,
                          child: Material(
                            type: MaterialType.transparency,
                            child: _FirebarInlineSuggestions(
                              key: const Key('firebar_suggestions_overlay'),
                              controller: controller,
                              tokens: tokens,
                              onCommit: (index) {
                                controller.hoverFirebarMenu(index);
                                controller.commitFirebarMenu();
                                _retainFirebarFocus();
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
          child: TapRegion(
            groupId: kFirebarTapGroup,
            onTapOutside: !active
                ? null
                : (_) {
                    if (amb) {
                      _cancelJerseySideFromOverlay();
                    } else {
                      widget.onExit();
                    }
                  },
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!active) widget.onActivate();
                  widget.focusNode.requestFocus();
                },
                child: AnimatedContainer(
                  key: _firebarBarKey,
                  duration: const Duration(milliseconds: 150),
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.fromLTRB(12, 2, 10, 2),
                  decoration: BoxDecoration(
                    color: widget.embedded
                        ? Colors.transparent
                        : (active
                            ? const Color(0xFF161C25)
                            : const Color(0xFF111518)),
                    borderRadius: BorderRadius.circular(10),
                    // Keep a 1px border when embedded (transparent) so activating
                    // Firebar does not shrink this row under the shared shell.
                    border: Border.all(
                      color: widget.embedded ? Colors.transparent : borderColor,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      PhosphorIcon(
                        PhosphorIconsFill.fire,
                        size: 15,
                        color: iconColor,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Firebar',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                          height: 1,
                          color: labelColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            // Chips only while Firebar is armed (incl. H/V choices).
                            if (active &&
                                controller.firebarCommitted.isNotEmpty) ...[
                              Flexible(
                                flex: 3,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (var index = 0;
                                          index <
                                              controller
                                                  .firebarCommitted.length;
                                          index++) ...[
                                        if (index > 0) const SizedBox(width: 6),
                                        _FirebarChip(
                                          result: controller
                                              .firebarCommitted[index],
                                          controller: controller,
                                          tokens: tokens,
                                          selected: index ==
                                              controller.firebarChipCursor,
                                          dimmed: amb,
                                          onSelect: () => controller
                                              .selectFirebarChip(index),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            // One TextField identity across amb ↔ typing layouts so
                            // H/V teardown does not dispose the EditableText / caret.
                            // LayerLink anchors the suggestions under this field.
                            if (amb)
                              SizedBox(
                                width: _shrunkInputWidth(
                                  widget.textController.text,
                                ),
                                child: CompositedTransformTarget(
                                  link: _menuLink,
                                  child: _buildTypingField(
                                    controller: controller,
                                    tokens: tokens,
                                    active: active,
                                    amb: true,
                                  ),
                                ),
                              )
                            else
                              Expanded(
                                child: CompositedTransformTarget(
                                  link: _menuLink,
                                  child: _buildTypingField(
                                    controller: controller,
                                    tokens: tokens,
                                    active: active,
                                    amb: false,
                                  ),
                                ),
                              ),
                            if (amb) ...[
                              const SizedBox(width: 4),
                              Container(
                                width: 1,
                                height: 16,
                                color: const Color(0x1EE8EEF4),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                flex: 5,
                                child: ClipRect(
                                  child: AnimatedBuilder(
                                    animation: _ambNudge,
                                    builder: (context, child) {
                                      final t = _ambNudge.value;
                                      final dx = t == 0
                                          ? 0.0
                                          : (t < 0.5 ? -2.0 : 2.0) *
                                              (1 - (t - 0.5).abs() * 2);
                                      return Transform.translate(
                                        offset: Offset(dx, 0),
                                        child: child,
                                      );
                                    },
                                    child: _FirebarJerseySideChoices(
                                      controller: controller,
                                      tokens: tokens,
                                      onPicked: _retainFirebarFocus,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (!amb &&
                                controller.firebarOptions.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        controller.firebarOptionPrompt ??
                                            'Choose:',
                                        style: tokens.metaStyle.copyWith(
                                          color: tokens.text,
                                          fontSize: 12,
                                        ),
                                      ),
                                      for (var index = 0;
                                          index <
                                              controller.filteredFirebarOptions
                                                  .length;
                                          index++) ...[
                                        const SizedBox(width: 4),
                                        _FirebarOptionButton(
                                          option: controller
                                              .filteredFirebarOptions[index],
                                          selected: index ==
                                              controller.firebarOptionIndex,
                                          controller: controller,
                                          tokens: tokens,
                                          onPicked: _retainFirebarFocus,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (active && !amb) ...[
                        const SizedBox(width: 8),
                        const _FirebarKbd('Tab accept'),
                        const SizedBox(width: 4),
                        const _FirebarKbd('↵ write'),
                        const SizedBox(width: 4),
                        const _FirebarKbd('Esc'),
                      ] else if (!active) ...[
                        const SizedBox(width: 8),
                        const _FirebarKbd('⌘K'),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_writtenToast) ...[
          const SizedBox(height: 6),
          const Row(
            children: [
              PhosphorIcon(
                PhosphorIconsBold.check,
                size: 14,
                color: Color(0xFF7FD6A0),
              ),
              SizedBox(width: 6),
              Text(
                'Written to caption',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  color: Color(0xFF7FD6A0),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ── Firebar layout: command palette ────────────────────────────────────

  Widget _buildPalette(BuildContext context) {
    final controller = widget.controller;
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final active = controller.searchOpen;
    final amb = controller.firebarJerseySideChoiceOpen;
    final results = active && !amb && controller.firebarMenuOpen
        ? controller.firebarMenuResults.take(8).toList()
        : const <FirebarResult>[];
    final selected = results.isEmpty
        ? -1
        : controller.firebarMenuIndex.clamp(0, results.length - 1);
    void commit(int index) {
      controller.hoverFirebarMenu(index);
      controller.commitFirebarMenu();
      _retainFirebarFocus();
    }

    final Widget body;
    if (results.isNotEmpty) {
      body = _PaletteResults(
        key: const ValueKey('palette-results'),
        controller: controller,
        results: results,
        selected: selected,
        query: controller.searchQuery,
        onHover: controller.hoverFirebarMenu,
        onCommit: commit,
      );
    } else if (!amb &&
        !_writtenToast &&
        controller.searchQuery.trim().isEmpty) {
      body = _PaletteDirectory(
        key: const ValueKey('palette-directory'),
        controller: controller,
        onPick: (result) {
          if (!controller.searchOpen) widget.onActivate();
          controller.commitFirebarResult(result);
          _retainFirebarFocus();
        },
      );
    } else {
      body = _PaletteIdle(
        key: ValueKey('palette-idle-$active-$amb-$_writtenToast'),
        active: active,
        ambiguous: amb,
        query: active ? controller.searchQuery.trim() : '',
        written: _writtenToast,
        onActivate: () {
          if (!active) widget.onActivate();
          widget.focusNode.requestFocus();
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _paletteInput(controller, tokens, active: active, amb: amb),
        const SizedBox(height: 14),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.015),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            ),
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current],
            ),
            child: body,
          ),
        ),
      ],
    );
  }

  // ── Minimal layout: input in place, list floating above ───────────────

  OverlayPortalController? _floatPortal;

  Widget _buildMinimal(BuildContext context) {
    final controller = widget.controller;
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final portal = _floatPortal ??= OverlayPortalController();
    if (!portal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !portal.isShowing) portal.show();
      });
    }
    return OverlayPortal(
      controller: portal,
      overlayChildBuilder: (context) => _floatingPanel(controller),
      // Same tap group as the floating list: clicks on the bar (its list
      // button included) don't count as clicking out of the list.
      child: TapRegion(
        groupId: _listTapGroup,
        child: Stack(
          children: [
            _paletteInput(
              controller,
              tokens,
              active: controller.searchOpen,
              amb: controller.firebarJerseySideChoiceOpen,
              minimal: true,
            ),
            // Save shortcuts, quietly at the right end of the bar.
            if (widget.listTapGroup != null &&
                !widget.bare &&
                controller.searchOpen &&
                !controller.firebarJerseySideChoiceOpen)
              const Positioned(
                right: 16,
                top: 0,
                bottom: 0,
                child: IgnorePointer(child: Center(child: _SaveKeysHint())),
              ),
          ],
        ),
      ),
    );
  }

  /// Tap group shared by the minimal bar and its floating list.
  Object get _listTapGroup => widget.listTapGroup ?? this;

  /// Click anywhere outside the bar and list closes the full list.
  void _closeListFromOutside(PointerDownEvent _) {
    if (widget.listOpen) widget.onToggleList?.call();
  }

  Widget _floatingPanel(CaptionV2Controller controller) {
    final link = widget.overlayLink ?? _menuLink;
    final size = link.leaderSize;
    if (size == null) return const SizedBox.shrink();
    final active = controller.searchOpen;
    final amb = controller.firebarJerseySideChoiceOpen;
    final results = active && !amb && controller.firebarMenuOpen
        ? controller.firebarMenuResults.take(8).toList()
        : const <FirebarResult>[];
    final selected = results.isEmpty
        ? -1
        : controller.firebarMenuIndex.clamp(0, results.length - 1);
    void commit(int index) {
      controller.hoverFirebarMenu(index);
      controller.commitFirebarMenu();
      _retainFirebarFocus();
    }

    // Firebar layout: a small pop-up just above where you type, only as
    // wide as the words in it.
    if (widget.listTapGroup != null &&
        !widget.listOpen &&
        _typingLink.leader != null) {
      return Positioned(
        left: 0,
        top: 0,
        child: CompositedTransformFollower(
          link: _typingLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.topCenter,
          followerAnchor: Alignment.bottomCenter,
          // Clear the bar's top edge (field is centred in a 54px bar).
          offset: const Offset(0, -24),
          // Stays mounted so it can shrink and fade away once you've
          // typed enough (or the matches run out).
          child: _TypingPopoverHost(
            controller: controller,
            results: results.take(6).toList(),
            selected: selected,
            query: controller.searchQuery,
            onHover: controller.hoverFirebarMenu,
            onCommit: commit,
          ),
        ),
      );
    }

    // Tall slot (list open, or a caption card): matches as rows; the whole
    // list when it's open. A short slot gets one slim row of matches.
    // Matches and the full list cover the slot (the caption card), growing
    // upward to at least [overlayHeight] so whole rows have room.
    final slotH = math.max(size.height, widget.overlayHeight);
    final tall = widget.listOpen || slotH >= 160;
    Widget panel;
    var panelKey = 'none';
    if (tall && results.isNotEmpty) {
      panelKey = 'results';
      panel = _framed(_PaletteResults(
        controller: controller,
        results: results,
        selected: selected,
        query: controller.searchQuery,
        onHover: controller.hoverFirebarMenu,
        onCommit: commit,
        dense: true,
      ));
    } else if (widget.listOpen && active) {
      // The full list only shows while the bar is in use.
      panelKey = 'directory';
      void pick(FirebarResult result) {
        controller.commitFirebarResult(result);
        _retainFirebarFocus();
      }

      panel = TapRegion(
        groupId: _listTapGroup,
        onTapOutside: _closeListFromOutside,
        child: widget.listTab != null
            ? _ListPopover(
                controller: controller,
                tab: widget.listTab!,
                onTab: (t) => widget.onListTab?.call(t),
                onClose: () => widget.onToggleList?.call(),
                onPick: pick,
              )
            : _framed(_PaletteDirectory(controller: controller, onPick: pick)),
      );
    } else if (results.isNotEmpty) {
      // Sits over the verb list (not the photo) while you type.
      panelKey = 'strip';
      panel = ColoredBox(
        color: FfTokens.nocturneDeep,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 44,
            child: _SuggestionStrip(
              controller: controller,
              results: results,
              selected: selected,
              onHover: controller.hoverFirebarMenu,
              onCommit: commit,
            ),
          ),
        ),
      );
    } else {
      panel = const SizedBox.shrink();
    }
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.bottomLeft,
        child: SizedBox(
          width: size.width,
          height: panelKey == 'directory'
              ? math.max(slotH, widget.listHeight ?? slotH)
              : slotH,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            reverseDuration: const Duration(milliseconds: 120),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) =>
                FadeTransition(opacity: anim, child: child),
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current],
            ),
            child: KeyedSubtree(key: ValueKey(panelKey), child: panel),
          ),
        ),
      ),
    );
  }

  Widget _framed(Widget child) => Container(
        decoration: BoxDecoration(
          color: FfTokens.nocturneDeep,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: FfTokens.nocturneLn2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );

  Widget _paletteInput(
    CaptionV2Controller controller,
    FfTokens tokens, {
    required bool active,
    required bool amb,
    bool minimal = false,
  }) {
    final committed =
        active ? controller.firebarCommitted : const <FirebarResult>[];
    final border = active
        ? FfTokens.firebar.withValues(alpha: amb ? 0.4 : (minimal ? 0.9 : 0.7))
        : (_hovered ? const Color(0x47E8EEF4) : FfTokens.nocturneLn2);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!active) widget.onActivate();
          widget.focusNode.requestFocus();
        },
        child: _FrostBehind(
          enabled: minimal && !widget.bare,
          radius: 16,
          child: AnimatedContainer(
            key: _firebarBarKey,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            // Phone: compact.
            height: widget.shortChips ? 38 : (minimal ? 54 : 64),
            padding: widget.shortChips
                ? EdgeInsets.zero
                : widget.bare
                    ? const EdgeInsets.fromLTRB(13, 0, 4, 0)
                    : const EdgeInsets.fromLTRB(15, 0, 14, 0),
            decoration: widget.bare
                ? const BoxDecoration()
                : BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      // Firebar layout: frosted glass (see the blur layer below).
                      colors: [
                        for (final c in active
                            ? const [Color(0xFF1B2025), Color(0xFF12171F)]
                            : const [Color(0xFF15191D), Color(0xFF111518)])
                          minimal ? c.withValues(alpha: 0.55) : c,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border, width: active ? 1.5 : 1),
                    boxShadow: [
                      if (active) ...[
                        // Fire-orange halo; kept soft in the Firebar layout, where
                        // the bar is always on.
                        BoxShadow(
                          color: FfTokens.firebar
                              .withValues(alpha: minimal ? 0.30 : 0.26),
                          blurRadius: minimal ? 18 : 30,
                        ),
                        BoxShadow(
                          color: FfTokens.firebar
                              .withValues(alpha: minimal ? 0.10 : 0.10),
                          blurRadius: minimal ? 48 : 80,
                          spreadRadius: minimal ? 2 : 6,
                        ),
                      ],
                      // No dark drop shadow under glass: it would show through.
                      if (!minimal)
                        const BoxShadow(
                          color: Color(0x80000000),
                          blurRadius: 18,
                          offset: Offset(0, 8),
                        ),
                    ],
                  ),
            child: Row(
              children: [
                // Type-or-talk bar: no fire icon, the mic beside it says it.
                if (!widget.bare) ...[
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: minimal ? 30 : 36,
                    height: minimal ? 30 : 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active
                          ? FfTokens.firebar.withValues(alpha: 0.14)
                          : const Color(0xFF1C2227),
                      boxShadow: active && !widget.bare
                          ? [
                              BoxShadow(
                                color: FfTokens.firebar.withValues(alpha: 0.35),
                                blurRadius: 14,
                              ),
                            ]
                          : null,
                    ),
                    child: Center(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          PhosphorIcon(
                            PhosphorIconsFill.fire,
                            size: minimal ? 16 : 19,
                            color: active && !amb
                                ? FfTokens.firebar
                                : const Color(0xFF6A6E73),
                          ),
                          // Type-or-talk bar: a little mic on the flame.
                          if (widget.bare)
                            Positioned(
                              right: -5,
                              bottom: -4,
                              child: Container(
                                width: 11,
                                height: 11,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF14181C),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.mic_rounded,
                                  size: 8.5,
                                  color: active && !amb
                                      ? FfTokens.firebar
                                      : const Color(0xFF8A9198),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: minimal ? 10 : 14),
                ],
                if (minimal && !amb && controller.firebarOptions.isEmpty)
                  Expanded(
                    // Chips and typing start at the left, after the fire icon.
                    child: LayoutBuilder(builder: (context, box) {
                      // Phone: always, so a name you say shows as a chip
                      // even when you aren't typing.
                      // The name just typed is already in the caption; its
                      // own chip shows it, so it isn't listed twice.
                      final heldKey = controller.firebarHeldChip?.key;
                      final fromCaption = active || widget.shortChips
                          ? [
                              for (final r in controller.firebarCaptionPlayers)
                                if (r.key != heldKey) r,
                            ]
                          : const <FirebarResult>[];
                      if (committed.isEmpty &&
                          controller.firebarHeldChip == null) {
                        _poppedChips.clear();
                      }
                      // A player who left shows their full name again the
                      // next time they're added.
                      final shownKeys = {
                        if (heldKey != null) heldKey,
                        for (final r in fromCaption) r.key,
                        for (final r in committed) r.key,
                      };
                      _shortChips.retainAll(shownKeys);
                      _shrinkTimers.removeWhere((key, timer) {
                        if (shownKeys.contains(key)) return false;
                        timer.cancel();
                        return true;
                      });
                      // Names already in the caption don't pop.
                      for (final r in fromCaption) {
                        _poppedChips.add(r.key);
                      }
                      // Phone and the desktop type-or-talk bar: an empty
                      // bar says it takes typing or voice.
                      final phoneHint = (widget.shortChips || widget.bare) &&
                          committed.isEmpty &&
                          fromCaption.isEmpty &&
                          controller.firebarHeldChip == null &&
                          widget.textController.text.isEmpty &&
                          _voiceDraft == null &&
                          // Mic on: the wave says it's listening.
                          !(widget.bare && controller.firebarMicLive.value);
                      return Row(
                        // Phone: chips, typing and the wave sit in the
                        // middle of the bar.
                        mainAxisAlignment: widget.shortChips
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        children: [
                          if (committed.isNotEmpty ||
                              fromCaption.isNotEmpty) ...[
                            ConstrainedBox(
                              // The word being typed (or its chip) keeps
                              // its room; finished chips scroll. Matters on
                              // a phone-width bar.
                              constraints: BoxConstraints(
                                maxWidth: math.max(
                                  0.0,
                                  math.min(
                                    box.maxWidth * 0.8,
                                    box.maxWidth - 10 - _typedWidth(controller),
                                  ),
                                ),
                              ),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                reverse: true,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // Players already in the caption (read-only).
                                    for (final r in fromCaption) ...[
                                      _FirebarChip(
                                        large: true,
                                        result: r,
                                        controller: controller,
                                        tokens: tokens,
                                        readOnly: true,
                                        navy: widget.shortChips,
                                        short: _chipShort(
                                            r.key), // full name first
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    for (var i = 0; i < committed.length; i++)
                                      // Typed again: its chip in the field
                                      // stands for both.
                                      if (committed[i].key != heldKey) ...[
                                        if (i > 0) const SizedBox(width: 6),
                                        _pop(
                                          committed[i].key,
                                          _FirebarChip(
                                            large: true,
                                            result: committed[i],
                                            controller: controller,
                                            tokens: tokens,
                                            short: _chipShort(committed[i].key),
                                            navy: widget.shortChips,
                                            selected: i ==
                                                controller.firebarChipCursor,
                                            dimmed: amb,
                                            onSelect: () =>
                                                controller.selectFirebarChip(i),
                                          ),
                                        ),
                                      ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Flexible(
                            child: CompositedTransformTarget(
                              link: _typingLink,
                              child: SizedBox(
                                width: math.max(
                                  _typedWidth(controller),
                                  !phoneHint
                                      ? 0.0
                                      : (widget.shortChips ? 128.0 : 520.0),
                                ),
                                child: _buildTypingField(
                                  controller: controller,
                                  tokens: tokens,
                                  active: active,
                                  amb: false,
                                  fontSize: 20,
                                  fieldHeight: 30,
                                  hint: phoneHint,
                                  voiceDraft: _voiceDraft,
                                  center: widget.shortChips,
                                  hintText: widget.shortChips
                                      ? 'Talk or type'
                                      : 'Talk or type numbers, names, and verbs',
                                ),
                              ),
                            ),
                          ),
                          if (widget.trailing != null) widget.trailing!,
                        ],
                      );
                    }),
                  )
                else ...[
                  if (committed.isNotEmpty) ...[
                    Flexible(
                      flex: minimal ? 12 : 3,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < committed.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              _FirebarChip(
                                result: committed[i],
                                controller: controller,
                                tokens: tokens,
                                selected: i == controller.firebarChipCursor,
                                dimmed: amb,
                                onSelect: () => controller.selectFirebarChip(i),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  if (amb) ...[
                    SizedBox(
                      width:
                          _shrunkInputWidth(widget.textController.text) * 1.6,
                      child: _buildTypingField(
                        controller: controller,
                        tokens: tokens,
                        active: active,
                        amb: true,
                        fontSize: 20,
                        fieldHeight: 30,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 5,
                      child: ClipRect(
                        child: AnimatedBuilder(
                          animation: _ambNudge,
                          builder: (context, child) {
                            final t = _ambNudge.value;
                            final dx = t == 0
                                ? 0.0
                                : (t < 0.5 ? -2.0 : 2.0) *
                                    (1 - (t - 0.5).abs() * 2);
                            return Transform.translate(
                              offset: Offset(dx, 0),
                              child: child,
                            );
                          },
                          child: _FirebarJerseySideChoices(
                            controller: controller,
                            tokens: tokens,
                            onPicked: _retainFirebarFocus,
                          ),
                        ),
                      ),
                    ),
                  ] else
                    Expanded(
                      flex: minimal && committed.isNotEmpty
                          ? (controller.searchQuery.trim().isEmpty ? 1 : 4)
                          : 4,
                      child: _buildTypingField(
                        controller: controller,
                        tokens: tokens,
                        active: active,
                        amb: false,
                        fontSize: 20,
                        fieldHeight: 30,
                      ),
                    ),
                  if (!amb && controller.firebarOptions.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 3,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              controller.firebarOptionPrompt ?? 'Choose:',
                              style: tokens.metaStyle.copyWith(
                                color: tokens.text,
                                fontSize: 13,
                              ),
                            ),
                            for (var i = 0;
                                i < controller.filteredFirebarOptions.length;
                                i++) ...[
                              const SizedBox(width: 6),
                              _FirebarOptionButton(
                                option: controller.filteredFirebarOptions[i],
                                selected: i == controller.firebarOptionIndex,
                                controller: controller,
                                tokens: tokens,
                                onPicked: _retainFirebarFocus,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
                // Minimal: match the fire icon's width on the right so the
                // middle really is the middle of the bar.
                SizedBox(
                    width: minimal && widget.listTapGroup != null ? 40 : 10),
                if (minimal &&
                    active &&
                    !amb &&
                    widget.listTapGroup == null) ...[
                  _ListToggle(
                    on: widget.listOpen,
                    onTap: () => widget.onToggleList?.call(),
                  ),
                  const SizedBox(width: 8),
                ],
                // Minimal (narrow) bar: no esc keycap; Esc still works.
                if (active && !amb && !minimal)
                  const _PaletteKey('esc', dim: true)
                else if (!active && !minimal)
                  const _PaletteKey('⌘K'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Width of what's typed (plus grey completion) at the minimal bar's 20pt,
  /// with room for the caret, so the field hugs its text.
  double _typedWidth(CaptionV2Controller controller) {
    final text = widget.textController.text.isEmpty && _voiceDraft != null
        ? _voiceDraft!.text
        : widget.textController.text + (_ghostSuffix(controller) ?? '');
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          height: 1.15,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final miss =
        widget.textController.text.isEmpty && (_voiceDraft?.miss ?? false);
    // Missed words draw smaller (0.75), with an X after them.
    final w = miss ? painter.width * 0.75 + 30 : painter.width + 6;
    painter.dispose();
    return math.max(w, _heldChipWidth(controller));
  }

  /// Room for the finished-word chip shown in place of the typed text.
  double _heldChipWidth(CaptionV2Controller controller) {
    final held = controller.firebarHeldChip;
    if (held == null) return 0;
    final isVerb = held.kind == FirebarResultKind.verb;
    final p = held.player;
    final name = isVerb
        ? (controller.verbDefinition(held.verbKey ?? '')?.label ??
            held.verbKey ??
            '')
        : _firebarLastName(p?.fullName ?? '');
    double measure(String t, double size) {
      if (t.isEmpty) return 0;
      final tp = TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: size,
            fontWeight: FontWeight.w600,
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final w = tp.width;
      tp.dispose();
      return w;
    }

    // Matches [FirebarChipFace] at its large size: 13 + … + 6, ×, 4, rims.
    final jersey = isVerb ? '' : (p?.jerseyNumber ?? '').trim();
    const ends = 13 + 6 + 22 + 4 + 2;
    if (jersey.isNotEmpty && _shortChips.contains(held.key)) {
      return ends + measure('H', 11) + 1 + 5 + measure(jersey, 13) + 3;
    }
    final shown = name.toUpperCase();
    var w = ends + measure(shown, 13) + shown.length * 1.1;
    if (jersey.isNotEmpty) w += measure(jersey, 17) + 9 + 1 + 9;
    if (!isVerb) {
      final abbr =
          (held.isHome == true ? controller.homeAbbr : controller.awayAbbr)
              .toUpperCase();
      if (abbr.isNotEmpty) w += 7 + measure(abbr, 9.5) + abbr.length * 0.9;
    }
    return w + 3;
  }

  /// Tight width for the typed # while the H/V chooser owns the bar.
  double _shrunkInputWidth(String text) {
    final chars = text.isEmpty ? 1 : text.length;
    return (chars * 9.0) + 2;
  }

  Widget? _heldChip(CaptionV2Controller controller, FfTokens tokens) {
    final held = controller.firebarHeldChip;
    if (held == null) return null;
    return _pop(
      held.key,
      _FirebarChip(
        large: true,
        result: held,
        controller: controller,
        tokens: tokens,
        navy: widget.shortChips,
        short: _chipShort(held.key),
        onRemove: () {
          controller.setSearchQuery('');
          _syncFieldFromController();
        },
      ),
    );
  }

  Widget _buildTypingField({
    required CaptionV2Controller controller,
    required FfTokens tokens,
    required bool active,
    required bool amb,
    double fontSize = 13,
    double fieldHeight = 24,
    bool center = false,
    bool hint = true,
    String hintText = 'Type a jersey #, name or verb…',
    FirebarVoiceDraft? voiceDraft,
  }) {
    return _FirebarTypingField(
      voiceDraft: voiceDraft,
      center: center,
      fontSize: fontSize,
      fieldHeight: fieldHeight,
      inputKey: _firebarInputKey,
      active: active,
      readOnly: amb,
      focusNode: widget.focusNode,
      textController: widget.textController,
      tokens: tokens,
      lineTokens: amb ? const [] : controller.firebarLineTokens,
      ghostCompletion: amb ? null : _ghostSuffix(controller),
      heldChip: amb ? null : _heldChip(controller, tokens),
      // Hint only on an empty bar: gone once you've typed or picked anything.
      placeholder: !hint || amb || controller.firebarCommitted.isNotEmpty
          ? null
          : hintText,
      onKey: _handleKey,
      onChanged: (value) {
        controller.setSearchQuery(value);
        if (controller.searchQuery != value) {
          _syncFieldFromController();
        }
      },
      // Outside taps are handled by the Firebar TapRegion (keeps H/V chips
      // and the suggestions menu inside the same group).
      onTapOutside: null,
      onSubmitted: amb
          ? () {}
          : () {
              final wrote = controller.applyFirebarLine();
              if (wrote) {
                _flashWrittenToast();
              } else if (controller.firebarMenuOpen) {
                controller.commitFirebarMenu();
              }
              _retainFirebarFocus();
            },
    );
  }

  /// Grey ghost completion after the caret (top unique / word completion).
  String? _ghostSuffix(CaptionV2Controller controller) {
    if (controller.firebarJerseySideChoiceOpen) return null;
    final typed = controller.searchQuery;
    if (typed.isEmpty) return null;
    final completion = controller.firebarWordCompletion;
    if (completion != null &&
        completion.toLowerCase().startsWith(typed.toLowerCase()) &&
        completion.length > typed.length) {
      return completion.substring(typed.length);
    }
    final sel = controller.firebarMenuSelection;
    if (sel == null) return null;
    final label = sel.kind == FirebarResultKind.player
        ? (sel.player?.fullName ?? '')
        : (controller.verbDefinition(sel.verbKey ?? '')?.label ??
            sel.verbKey ??
            '');
    if (label.isEmpty) return null;
    final lower = label.toLowerCase();
    final q = typed.toLowerCase();
    if (lower.startsWith(q)) return label.substring(typed.length);
    final words = lower.split(RegExp(r'\s+'));
    for (final w in words) {
      if (w.startsWith(q)) {
        final at = lower.indexOf(w);
        if (at >= 0) return '  → ${label.substring(at)}';
      }
    }
    return null;
  }
}

class _FirebarKbd extends StatelessWidget {
  const _FirebarKbd(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFF222C39),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          height: 1.1,
          color: Color(0xFF959AA0),
        ),
      ),
    );
  }
}

class _FirebarTypingField extends StatelessWidget {
  const _FirebarTypingField({
    required this.inputKey,
    required this.active,
    required this.focusNode,
    required this.textController,
    required this.tokens,
    required this.lineTokens,
    required this.onKey,
    required this.onChanged,
    required this.onSubmitted,
    this.readOnly = false,
    this.onTapOutside,
    this.ghostCompletion,
    this.center = false,
    this.placeholder,
    this.fontSize = 13,
    this.fieldHeight = 24,
    this.heldChip,
    this.voiceDraft,
  });

  /// Spoken words, typed out where you'd type until their chip lands.
  final FirebarVoiceDraft? voiceDraft;

  /// Finished verb/name waiting for Space: shown as a chip, not text.
  final Widget? heldChip;

  final double fontSize;
  final double fieldHeight;

  final GlobalKey inputKey;
  final bool active;
  final bool readOnly;
  final FocusNode focusNode;
  final TextEditingController textController;
  final FfTokens tokens;
  final List<FirebarShorthandToken> lineTokens;
  final FocusOnKeyEventCallback onKey;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final TapRegionCallback? onTapOutside;
  final String? ghostCompletion;

  /// Text, hint and caret sit in the middle of the field (Firebar layout).
  final bool center;

  /// Grey prompt while nothing is typed.
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      color: tokens.text,
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      height: 1.15,
    );
    final typed = textController.text;
    final errorStyle = baseStyle.copyWith(color: const Color(0xFFFF5A5A));
    final verbStyle = baseStyle.copyWith(
      color: FfTokens.firebar,
      fontWeight: FontWeight.w600,
    );
    final field = Focus(
      onKeyEvent: onKey,
      child: KeyedSubtree(
        key: const ValueKey('firebar-input'),
        child: TextField(
          key: inputKey,
          // Keep enabled while Firebar is open so focus/caret survive rebuilds.
          enabled: active,
          // H/V prompt: show the typed # but block edits until H or V.
          readOnly: readOnly,
          showCursor: active && !readOnly && heldChip == null,
          focusNode: focusNode,
          controller: textController,
          maxLines: 1,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: baseStyle.copyWith(color: Colors.transparent),
          cursorColor: FfTokens.firebar,
          cursorWidth: 2,
          decoration: const InputDecoration(
            border: InputBorder.none,
            isDense: true,
            contentPadding: EdgeInsets.symmetric(vertical: 2),
          ),
          onChanged: onChanged,
          onSubmitted: (_) => onSubmitted(),
          onTapOutside: onTapOutside,
        ),
      ),
    );

    final spans = <InlineSpan>[];
    if (typed.isEmpty && voiceDraft != null) {
      spans.add(
        TextSpan(
          text: voiceDraft!.text,
          style: baseStyle.copyWith(
            color:
                voiceDraft!.dim ? FfTokens.nocturneT3 : const Color(0xFFF1ECFA),
            fontWeight: voiceDraft!.dim ? FontWeight.w400 : FontWeight.w500,
            fontSize: voiceDraft!.dim
                ? (baseStyle.fontSize ?? 13) * 0.72
                : baseStyle.fontSize,
          ),
        ),
      );
    } else if (lineTokens.isEmpty || typed.isEmpty) {
      spans.add(
        TextSpan(
          text: typed.isEmpty ? (placeholder ?? (active ? '' : ' ')) : typed,
          style: typed.isEmpty && placeholder != null
              ? baseStyle.copyWith(
                  // Phone (centred): light enough to read on the blue bar.
                  color: center ? const Color(0xFFA9BCD0) : FfTokens.nocturneT3,
                  fontWeight: FontWeight.w400,
                  // The desktop bar's hint reads bigger; the phone's stays
                  // small to fit.
                  fontSize: (baseStyle.fontSize ?? 13) * (center ? 0.72 : 0.9),
                )
              : baseStyle,
        ),
      );
    } else {
      for (var i = 0; i < lineTokens.length; i++) {
        if (i > 0) spans.add(TextSpan(text: ' ', style: baseStyle));
        final token = lineTokens[i];
        final TextStyle tokenStyle;
        if (token.error) {
          tokenStyle = errorStyle;
        } else if (token.completed && token.isVerb) {
          tokenStyle = verbStyle;
        } else {
          tokenStyle = baseStyle;
        }
        spans.add(TextSpan(text: token.display, style: tokenStyle));
      }
      if (typed.endsWith(' ')) {
        spans.add(TextSpan(text: ' ', style: baseStyle));
      }
    }
    if (ghostCompletion != null && ghostCompletion!.isNotEmpty) {
      spans.add(
        TextSpan(
          text: ghostCompletion,
          style: baseStyle.copyWith(color: const Color(0xFF6A6E73)),
        ),
      );
    }

    return SizedBox(
      height: fieldHeight,
      child: Stack(
        alignment: center ? Alignment.center : Alignment.centerLeft,
        children: [
          field,
          if (heldChip != null)
            heldChip!
          else if (typed.isEmpty && voiceDraft != null && voiceDraft!.miss)
            IgnorePointer(
              child: _MissedWords(
                key: ValueKey('miss-${voiceDraft!.text}'),
                text: voiceDraft!.text,
                fontSize: fontSize,
              ),
            )
          else
            IgnorePointer(
              child: Text.rich(
                TextSpan(style: baseStyle, children: spans),
                textAlign: center ? TextAlign.center : TextAlign.start,
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
              ),
            ),
        ],
      ),
    );
  }
}

class _FirebarChip extends StatelessWidget {
  const _FirebarChip({
    required this.result,
    required this.controller,
    required this.tokens,
    this.selected = false,
    this.dimmed = false,
    this.onSelect,
    this.readOnly = false,
    this.onRemove,
    this.large = false,
    this.short = false,
    this.navy = false,
  });

  /// Phone: chips on Info's navy.
  final bool navy;

  /// Sized to the Firebar layout's taller bar; verbs and players alike.
  final bool large;

  /// Player: just the team letter and number ("H 34").
  final bool short;

  /// From the caption text, not picked in the bar (× drops the name).
  final bool readOnly;

  /// Overrides what × does.
  final VoidCallback? onRemove;

  final FirebarResult result;
  final CaptionV2Controller controller;
  final FfTokens tokens;
  final bool selected;
  final bool dimmed;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final player = result.player;
    final isVerb = result.kind == FirebarResultKind.verb;
    final isHome = result.isHome == true;
    final abbr = isVerb
        ? ''
        : (isHome ? controller.homeAbbr : controller.awayAbbr).toUpperCase();
    final jersey = (player?.jerseyNumber ?? '').trim();
    final name = isVerb
        ? (controller.verbDefinition(result.verbKey ?? '')?.label ??
            result.verbKey ??
            '')
        : _firebarLastName(player?.fullName ?? '');

    final face = FirebarChipFace(
      navy: navy,
      jersey: jersey,
      name: name,
      abbr: abbr,
      side: isVerb ? '' : (isHome ? 'H' : 'V'),
      short: short && !isVerb && jersey.isNotEmpty,
      isVerb: isVerb,
      selected: selected,
      dimmed: dimmed,
      large: large,
      text: tokens.text,
      onSelect: onSelect,
      // Caption-player chips: drop the name by rebuilding the caption
      // from the rest.
      onRemove: () => onRemove != null
          ? onRemove!()
          : readOnly
              ? controller.dropFirebarCaptionPlayer(result)
              : controller.removeFirebarChip(result),
    );
    // Shrinks smoothly from the full name to "H 34".
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.centerLeft,
      child: face,
    );
  }
}

/// The visual of a Firebar chip (player or verb), free of controller
/// wiring so it can be previewed on its own.
class FirebarChipFace extends StatelessWidget {
  const FirebarChipFace({
    super.key,
    required this.jersey,
    required this.name,
    required this.abbr,
    required this.isVerb,
    required this.onRemove,
    this.selected = false,
    this.dimmed = false,
    this.large = false,
    this.text = Colors.white,
    this.onSelect,
    this.side = '',
    this.short = false,
    this.navy = false,
  });

  /// Phone: chips on Info's navy instead of the desktop's violet.
  final bool navy;

  /// "H" or "V" for a player; shown in place of the name when [short].
  final String side;
  final bool short;

  final String jersey;
  final String name;
  final String abbr;
  final bool isVerb;
  final bool selected;
  final bool dimmed;
  final bool large;
  final Color text;
  final VoidCallback? onSelect;
  final VoidCallback onRemove;

  /// Ticket: a see-through stadium pill on a hairline edge; the number as a
  /// bare orange numeral, a perforation, then the name in spaced capitals.
  @override
  Widget build(BuildContext context) {
    const muted = Color(0xFF6A6E73);
    final h = large ? 32.0 : 22.0;
    final hasJersey = !isVerb && jersey.isNotEmpty;
    final on = selected && !dimmed;
    final accent = dimmed ? muted : FfTokens.firebar;
    // Phone ([navy]): verbs are white like the names.
    final nameColor =
        dimmed ? muted : (isVerb && !navy ? FfTokens.firebarSoft : text);

    return Container(
      height: h,
      padding: EdgeInsets.fromLTRB(large ? 13 : 9, 0, large ? 4 : 3, 0),
      decoration: BoxDecoration(
        // Bar chips (large) are solid with a dark halo, so the voice wave
        // running behind them really dims under and around them.
        color: large
            ? Color.alphaBlend(
                on
                    ? FfTokens.firebar.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: dimmed ? 0.1 : 0.2),
                navy ? const Color(0xFF13202F) : const Color(0xFF160C24),
              )
            : (on
                ? FfTokens.firebar.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: dimmed ? 0.25 : 0.45)),
        boxShadow: large
            ? [
                BoxShadow(
                  color:
                      navy ? const Color(0xE60C1622) : const Color(0xE6120820),
                  blurRadius: 12,
                  spreadRadius: 3,
                ),
              ]
            : null,
        borderRadius: BorderRadius.circular(h / 2),
        border: Border.all(
          color: on
              ? FfTokens.firebar.withValues(alpha: 0.85)
              : Colors.white.withValues(alpha: dimmed ? 0.05 : 0.12),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSelect,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (short && hasJersey) ...[
                  Text(
                    side,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: large ? 11 : 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      height: 1,
                      color:
                          Colors.white.withValues(alpha: dimmed ? 0.25 : 0.5),
                    ),
                  ),
                  SizedBox(width: large ? 5 : 4),
                  Text(
                    jersey,
                    // Same size as the names and verbs beside it.
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: large ? 13 : 10.5,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      color: accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ] else ...[
                  if (hasJersey) ...[
                    Text(
                      jersey,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: large ? 17 : 13,
                        fontWeight: FontWeight.w300,
                        height: 1,
                        color: accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    SizedBox(width: large ? 9 : 6),
                    CustomPaint(
                      size: Size(1, h * 0.55),
                      painter: _PerforationPainter(
                        Colors.white.withValues(alpha: dimmed ? 0.12 : 0.28),
                      ),
                    ),
                    SizedBox(width: large ? 9 : 6),
                  ],
                  Text(
                    // Verbs set like names: capitals, same spacing.
                    name.toUpperCase(),
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: large ? 13 : 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.1,
                      height: 1,
                      color: nameColor,
                    ),
                  ),
                  if (!isVerb && abbr.isNotEmpty) ...[
                    SizedBox(width: large ? 7 : 5),
                    Text(
                      abbr,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: large ? 9.5 : 8,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.9,
                        height: 1,
                        color:
                            Colors.white.withValues(alpha: dimmed ? 0.2 : 0.38),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          SizedBox(width: large ? 6 : 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => onRemove(),
            child: Container(
              width: h - (large ? 10 : 8),
              height: h - (large ? 10 : 8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: dimmed ? 0.03 : 0.07),
              ),
              child: Center(
                child: PhosphorIcon(
                  PhosphorIconsBold.x,
                  size: large ? 10 : 8,
                  color: Colors.white.withValues(alpha: dimmed ? 0.25 : 0.55),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A dotted vertical line, like a ticket's tear-off edge.
class _PerforationPainter extends CustomPainter {
  const _PerforationPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawCircle(Offset(size.width / 2, y + 0.75), 0.75, paint);
    }
  }

  @override
  bool shouldRepaint(_PerforationPainter old) => old.color != color;
}

/// Last token of a full name ("Auston Matthews" → "Matthews").
String _firebarLastName(String full) {
  final parts = full.trim().split(RegExp(r'\s+'));
  if (parts.length <= 1) return full.trim();
  return parts.sublist(1).join(' ');
}

/// Dim everything except the Firebar bar (H/V question stays interactive).
class _FirebarSpotlightClipper extends CustomClipper<Path> {
  const _FirebarSpotlightClipper({required this.hole});

  final Rect hole;

  @override
  Path getClip(Size size) {
    final path = Path()..addRect(Offset.zero & size);
    if (!hole.isEmpty) {
      path.addRRect(
        RRect.fromRectAndRadius(hole.inflate(2), const Radius.circular(10)),
      );
    }
    return path..fillType = PathFillType.evenOdd;
  }

  @override
  bool shouldReclip(covariant _FirebarSpotlightClipper oldClipper) =>
      oldClipper.hole != hole;
}

/// Prototype H/V chooser: "Which #22?" + [H] Name TOR · [V] Name OTT.
class _FirebarJerseySideChoices extends StatelessWidget {
  const _FirebarJerseySideChoices({
    required this.controller,
    required this.tokens,
    required this.onPicked,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final VoidCallback onPicked;

  @override
  Widget build(BuildContext context) {
    final options = controller.filteredFirebarOptions;
    final prompt = controller.firebarOptionPrompt ?? 'Which player?';
    String nameOf(FirebarOption o) {
      final label = o.label;
      final dash = label.indexOf('-');
      final raw = dash < 0 ? label : label.substring(dash + 1).trim();
      return _firebarLastName(raw);
    }

    FirebarOption? home;
    FirebarOption? away;
    for (final o in options) {
      if (o.jerseyIsHome == true) home = o;
      if (o.jerseyIsHome == false) away = o;
    }

    void pick(FirebarOption option) {
      controller.chooseFirebarOption(option);
      onPicked();
    }

    // Option A — keycap inside the chip: [H] last-name TOR
    return Row(
      children: [
        Text(
          prompt,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            height: 1,
            color: Color(0xFF959AA0),
          ),
        ),
        if (home != null) ...[
          const SizedBox(width: 8),
          Flexible(
            fit: FlexFit.loose,
            child: _AmbiguousPickButton(
              sideKey: 'H',
              name: nameOf(home),
              abbr: controller.homeAbbr.toUpperCase(),
              onTap: () => pick(home!),
            ),
          ),
        ],
        if (away != null) ...[
          const SizedBox(width: 8),
          Flexible(
            fit: FlexFit.loose,
            child: _AmbiguousPickButton(
              sideKey: 'V',
              name: nameOf(away),
              abbr: controller.awayAbbr.toUpperCase(),
              onTap: () => pick(away!),
            ),
          ),
        ],
      ],
    );
  }
}

class _AmbiguousPickButton extends StatefulWidget {
  const _AmbiguousPickButton({
    required this.sideKey,
    required this.name,
    required this.abbr,
    required this.onTap,
  });

  final String sideKey;
  final String name;
  final String abbr;
  final VoidCallback onTap;

  @override
  State<_AmbiguousPickButton> createState() => _AmbiguousPickButtonState();
}

class _AmbiguousPickButtonState extends State<_AmbiguousPickButton> {
  bool _hovered = false;

  static const _chipBg = Color(0xFF222C39);
  static const _chipBgHover = Color(0xFF26313D);
  static const _hairline = Color(0x1EE8EEF4); // rgba(232,238,244,.12)
  static const _hairlineHover = Color(0x99FF5A1F); // rgba(255,90,31,.6)
  static const _keycapBg = Color(0xFFFF5A1F);
  static const _keycapFg = Color(0xFF1A0A03);

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: [
        widget.sideKey,
        if (widget.name.isNotEmpty) widget.name,
        if (widget.abbr.isNotEmpty) widget.abbr,
      ].join(' · '),
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 22,
            padding: const EdgeInsets.fromLTRB(3, 0, 7, 0),
            decoration: BoxDecoration(
              color: _hovered ? _chipBgHover : _chipBg,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: _hovered ? _hairlineHover : _hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _keycapBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    widget.sideKey,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      height: 1,
                      color: _keycapFg,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.name,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      color: Color(0xFFE8EEF4),
                    ),
                  ),
                ),
                if (widget.abbr.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Text(
                    widget.abbr,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      letterSpacing: 0.4,
                      color: Color(0xFF6A6E73),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FirebarInlineSuggestions extends StatelessWidget {
  const _FirebarInlineSuggestions({
    super.key,
    required this.controller,
    required this.tokens,
    required this.onCommit,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final ValueChanged<int> onCommit;

  @override
  Widget build(BuildContext context) {
    final results = controller.firebarMenuResults.take(4).toList();
    if (results.isEmpty) return const SizedBox.shrink();
    final selected = controller.firebarMenuIndex.clamp(0, results.length - 1);

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF1A232D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x1EE8EEF4)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < results.length; i++)
            _SuggestionRow(
              controller: controller,
              result: results[i],
              selected: i == selected,
              hint: i == selected ? '↵' : '⌘${i + 1}',
              onHover: () => controller.hoverFirebarMenu(i),
              onCommit: () => onCommit(i),
            ),
        ],
      ),
    );
  }
}

class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({
    required this.controller,
    required this.result,
    required this.selected,
    required this.hint,
    required this.onHover,
    required this.onCommit,
  });

  final CaptionV2Controller controller;
  final FirebarResult result;
  final bool selected;
  final String hint;
  final VoidCallback onHover;
  final VoidCallback onCommit;

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final isPlayer = result.kind == FirebarResultKind.player;
    final player = result.player;
    final jersey = (player?.jerseyNumber ?? '').trim();
    final name = isPlayer
        ? (player?.fullName ?? '')
        : (widget.controller.verbDefinition(result.verbKey ?? '')?.label ??
            result.verbKey ??
            '');
    final abbr = isPlayer
        ? ((result.isHome == true
                ? widget.controller.homeAbbr
                : widget.controller.awayAbbr)
            .toUpperCase())
        : '';
    final fill = widget.selected
        ? const Color(0xFF26313D)
        : (_hovered ? const Color(0xFF222C39) : Colors.transparent);
    final showKbd = widget.selected || _hovered;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHover();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onCommit,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.arrowBendDownRight,
                size: 15,
                color: widget.selected
                    ? FfTokens.firebar
                    : const Color(0xFF6A6E73),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      color: Color(0xFFE8EEF4),
                    ),
                    children: [
                      if (isPlayer) ...[
                        TextSpan(
                          text: name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (jersey.isNotEmpty)
                          TextSpan(
                            text: ' #$jersey',
                            style: TextStyle(
                              color: FfTokens.firebarNumber,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (abbr.isNotEmpty)
                          TextSpan(
                            text: '  $abbr',
                            style: const TextStyle(
                              color: Color(0xFF6A6E73),
                              fontSize: 12,
                            ),
                          ),
                      ] else
                        TextSpan(
                          text: name,
                          style: TextStyle(
                            color: FfTokens.firebarSoft,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 10),
              Opacity(
                opacity: showKbd ? 1 : 0,
                child: _FirebarKbd(widget.hint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FirebarOptionButton extends StatelessWidget {
  const _FirebarOptionButton({
    required this.option,
    required this.selected,
    required this.controller,
    required this.tokens,
    required this.onPicked,
  });

  final FirebarOption option;
  final bool selected;
  final CaptionV2Controller controller;
  final FfTokens tokens;
  final VoidCallback onPicked;

  @override
  Widget build(BuildContext context) {
    final fill =
        selected ? FfTokens.firebar.withValues(alpha: 0.16) : tokens.badgeFill;
    final border =
        selected ? FfTokens.firebar.withValues(alpha: 0.42) : tokens.divider;
    final textColor = selected ? FfTokens.firebar : tokens.text;

    return InkWell(
      canRequestFocus: false,
      onTap: () {
        controller.chooseFirebarOption(option);
        onPicked();
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 22,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: border),
        ),
        child: Text(
          option.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: tokens.metaStyle.copyWith(
            color: textColor,
            fontSize: 11,
            height: 1,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

// ── Firebar layout pieces ────────────────────────────────────────────────

class _PaletteKey extends StatelessWidget {
  const _PaletteKey(this.label, {this.dim = false, this.hot = false});

  final String label;
  final bool dim;

  /// Fire-tinted (the key that commits the highlighted row).
  final bool hot;

  @override
  Widget build(BuildContext context) {
    final ink = hot
        ? FfTokens.firebar
        : (dim ? const Color(0xFF7D838A) : const Color(0xFFC4CAD0));
    final edge = hot
        ? FfTokens.firebar.withValues(alpha: 0.35)
        : const Color(0x18FFFFFF);
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: hot
              ? [
                  FfTokens.firebar.withValues(alpha: 0.24),
                  FfTokens.firebar.withValues(alpha: 0.12),
                ]
              : const [Color(0xFF2A3138), Color(0xFF1C2530)],
        ),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: edge),
        boxShadow: [
          BoxShadow(
            color: hot
                ? FfTokens.firebar.withValues(alpha: 0.35)
                : const Color(0xFF0B0E11),
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          height: 1,
          color: ink,
        ),
      ),
    );
  }
}

class _PaletteResults extends StatelessWidget {
  const _PaletteResults({
    super.key,
    required this.controller,
    required this.results,
    required this.selected,
    required this.query,
    required this.onHover,
    required this.onCommit,
    this.dense = false,
  });

  final bool dense;

  final CaptionV2Controller controller;
  final List<FirebarResult> results;
  final int selected;
  final String query;
  final ValueChanged<int> onHover;
  final ValueChanged<int> onCommit;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xE6101418),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x14E8EEF4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: dense
                ? const EdgeInsets.fromLTRB(16, 8, 16, 4)
                : const EdgeInsets.fromLTRB(18, 12, 18, 8),
            child: Row(
              children: [
                const Text(
                  'BEST MATCHES',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                    color: Color(0xFF6A6E73),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${results.length}',
                  style: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4A5057),
                  ),
                ),
              ],
            ),
          ),
          // Only whole rows: as many as fit, scrolled so the selected one
          // is always in view. No half-cut names.
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final rowH = dense ? 40.0 : 64.0;
              final room = math.max(0.0, box.maxHeight - 8);
              final fit = math.max(1, (room / rowH).floor());
              final shown = math.min(fit, results.length);
              final sel = selected < 0 ? 0 : selected;
              final start = (sel - shown + 1).clamp(0, results.length - shown);
              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = start; i < start + shown; i++)
                      SizedBox(
                        height: rowH,
                        child: _PaletteRow(
                          controller: controller,
                          result: results[i],
                          index: i,
                          selected: i == selected,
                          query: query,
                          onHover: () => onHover(i),
                          onCommit: () => onCommit(i),
                          dense: dense,
                        ),
                      ),
                  ],
                ),
              );
            }),
          ),
          if (!dense)
            Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0x10E8EEF4))),
              ),
              child: const Row(
                children: [
                  _PaletteHint(keys: ['↑', '↓'], label: 'move'),
                  SizedBox(width: 18),
                  _PaletteHint(keys: ['Tab'], label: 'accept'),
                  SizedBox(width: 18),
                  _PaletteHint(keys: ['↵'], label: 'write caption'),
                  SizedBox(width: 18),
                  _PaletteHint(keys: ['⌘1–4'], label: 'quick pick'),
                  Spacer(),
                  _PaletteHint(keys: ['esc'], label: 'step out'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "⇧↵ Save & next · ⌘⇧↵ FTP" in the Firebar bar.
class _SaveKeysHint extends StatelessWidget {
  const _SaveKeysHint();

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
      color: Color(0xFF6A6E73),
    );
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PaletteKey('⇧↵', dim: true),
        SizedBox(width: 6),
        Text('Save & next', style: label),
        SizedBox(width: 14),
        _PaletteKey('⌘⇧↵', dim: true),
        SizedBox(width: 6),
        Text('FTP', style: label),
      ],
    );
  }
}

/// Plays once when a chip locks in, typed or spoken: a band of fire sweeps
/// through it left to right, hot yellow at the front with an orange-to-magenta
/// tail; the rim glows, then cools.
class _ChipPop extends StatefulWidget {
  const _ChipPop({super.key, required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  State<_ChipPop> createState() => _ChipPopState();
}

class _ChipPopState extends State<_ChipPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
    value: widget.animate ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) => fireSweepFrame(_c.value, child!),
    );
  }
}

/// One frame of the chip's fire sweep at [t] (0…1) around [child].
@visibleForTesting
Widget fireSweepFrame(double t, Widget child) {
  if (t >= 1) return child;
  // The front of the band crosses in the first 80%.
  final front = Curves.easeInOutCubic.transform((t / 0.8).clamp(0.0, 1.0));
  // Rim heat: up fast, then cools.
  final double heat =
      t < 0.25 ? t / 0.25 : math.pow(1 - (t - 0.25) / 0.75, 2).toDouble();
  const clip = ShapeBorderClipper(shape: StadiumBorder());
  return DecoratedBox(
    decoration: ShapeDecoration(
      shape: const StadiumBorder(),
      shadows: [
        BoxShadow(
          color: const Color(0xFFFF7A2E).withValues(alpha: 0.45 * heat),
          blurRadius: 12,
        ),
      ],
    ),
    child: Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipPath(
              clipper: clip,
              child: CustomPaint(
                painter: _FireSweepPainter(front: front, t: t, heat: heat),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _FireSweepPainter extends CustomPainter {
  _FireSweepPainter({required this.front, required this.t, required this.heat});

  /// 0…1: where the white-hot front is across the chip.
  final double front;
  final double t;
  final double heat;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final rect = Offset.zero & size;
    // The band runs a little past both ends so it enters and leaves cleanly.
    final tail = math.max(34.0, w * 0.55);
    final x = -8 + front * (w + 16);
    final fade = t < 0.8 ? 1.0 : 1 - (t - 0.8) / 0.2;
    if (fade > 0) {
      // Only where the band is: a long cool tail, a hot soft front.
      final band = Rect.fromLTRB(x - tail, 0, x + 14, size.height);
      canvas.drawRect(
        band.intersect(rect),
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            colors: [
              const Color(0x00FF2E8A),
              const Color(0xFFFF2E8A).withValues(alpha: 0.22 * fade),
              const Color(0xFFFF6A2A).withValues(alpha: 0.5 * fade),
              const Color(0xFFFFB347).withValues(alpha: 0.75 * fade),
              const Color(0xFFFFE9A8).withValues(alpha: 0.8 * fade),
              const Color(0x00FFE9A8),
            ],
            stops: const [0, 0.35, 0.68, 0.84, 0.9, 1],
          ).createShader(band),
      );
    }
    // Rim glow.
    if (heat > 0.02) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(0.75),
          Radius.circular(size.height / 2),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = const Color(0xFFFF8A3D).withValues(alpha: 0.85 * heat),
      );
    }
  }

  @override
  bool shouldRepaint(_FireSweepPainter old) =>
      old.front != front || old.t != t || old.heat != heat;
}

/// Shows [_TypingPopover] while there are matches. When they go away it
/// keeps the last ones on screen just long enough to drop down toward the
/// bar and fade out, instead of vanishing.
class _TypingPopoverHost extends StatefulWidget {
  const _TypingPopoverHost({
    required this.controller,
    required this.results,
    required this.selected,
    required this.query,
    required this.onHover,
    required this.onCommit,
  });

  final CaptionV2Controller controller;
  final List<FirebarResult> results;
  final int selected;
  final String query;
  final ValueChanged<int> onHover;
  final ValueChanged<int> onCommit;

  @override
  State<_TypingPopoverHost> createState() => _TypingPopoverHostState();
}

class _TypingPopoverHostState extends State<_TypingPopoverHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 240),
    value: widget.results.isEmpty ? 0 : 1,
  );
  late List<FirebarResult> _shown = widget.results;
  late int _selected = widget.selected;
  late String _query = widget.query;

  @override
  void didUpdateWidget(covariant _TypingPopoverHost old) {
    super.didUpdateWidget(old);
    if (widget.results.isNotEmpty) {
      _shown = widget.results;
      _selected = widget.selected;
      _query = widget.query;
      _c.forward();
    } else if (_c.value > 0) {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = _c.value;
        if (v <= 0 || _shown.isEmpty) return const SizedBox.shrink();
        final out = _c.status == AnimationStatus.reverse;
        final e = out
            ? Curves.easeInCubic.transform(v)
            : Curves.easeOutCubic.transform(v);
        return IgnorePointer(
          ignoring: out,
          child: Opacity(
            opacity: e,
            child: Transform.translate(
              // Drops toward the bar as it goes, as if folding into the chip.
              offset: Offset(0, (1 - e) * (out ? 14 : 8)),
              child: Transform.scale(
                scale: out ? 0.82 + 0.18 * e : 0.94 + 0.06 * e,
                alignment: Alignment.bottomCenter,
                child: child,
              ),
            ),
          ),
        );
      },
      child: _TypingPopover(
        controller: widget.controller,
        results: _shown,
        selected: _selected,
        query: _query,
        onHover: widget.onHover,
        onCommit: widget.onCommit,
      ),
    );
  }
}

/// Matches while typing in the Firebar layout: a small card right above
/// the caret, sized to its longest row.
class _TypingPopover extends StatelessWidget {
  const _TypingPopover({
    required this.controller,
    required this.results,
    required this.selected,
    required this.query,
    required this.onHover,
    required this.onCommit,
  });

  final CaptionV2Controller controller;
  final List<FirebarResult> results;
  final int selected;
  final String query;
  final ValueChanged<int> onHover;
  final ValueChanged<int> onCommit;

  /// Widest name in the list (bold, as the match highlight draws it).
  double _nameWidth() {
    var w = 0.0;
    for (final r in results) {
      final name = r.kind == FirebarResultKind.player
          ? (r.player?.fullName ?? '')
          : (controller.verbDefinition(r.verbKey ?? '')?.label ??
              r.verbKey ??
              '');
      final tp = TextPainter(
        text: TextSpan(
          text: name,
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      w = math.max(w, tp.width);
      tp.dispose();
    }
    return math.min(w + 4, 260);
  }

  @override
  Widget build(BuildContext context) {
    final nameW = _nameWidth();
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 180, maxWidth: 440),
      child: IntrinsicWidth(
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: const Color(0xF2101418),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: FfTokens.nocturneLn2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < results.length; i++)
                  _PaletteRow(
                    controller: controller,
                    result: results[i],
                    index: i,
                    selected: i == selected,
                    query: query,
                    onHover: () => onHover(i),
                    onCommit: () => onCommit(i),
                    dense: true,
                    hug: true,
                    nameWidth: nameW,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteHint extends StatelessWidget {
  const _PaletteHint({required this.keys, required this.label});

  final List<String> keys;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final k in keys) ...[
          _PaletteKey(k, dim: true),
          const SizedBox(width: 3),
        ],
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: Color(0xFF6A6E73),
          ),
        ),
      ],
    );
  }
}

class _PaletteRow extends StatefulWidget {
  const _PaletteRow({
    required this.controller,
    required this.result,
    required this.index,
    required this.selected,
    required this.query,
    required this.onHover,
    required this.onCommit,
    this.dense = false,
    this.hug = false,
    this.nameWidth,
  });

  /// Shared name column width, so positions line up row to row.
  final double? nameWidth;

  /// Compact one-line row (minimal Firebar layout).
  final bool dense;

  /// Only as wide as its words (the small pop-up over the typing spot).
  final bool hug;

  final CaptionV2Controller controller;
  final FirebarResult result;
  final int index;
  final bool selected;
  final String query;
  final VoidCallback onHover;
  final VoidCallback onCommit;

  @override
  State<_PaletteRow> createState() => _PaletteRowState();
}

class _PaletteRowState extends State<_PaletteRow> {
  bool _hovered = false;

  static const _homeFallback = Color(0xFF2F4F86);
  static const _awayFallback = Color(0xFF6B2F3A);

  /// The word being typed, for highlighting inside the result name.
  String get _needle {
    final parts = widget.query.trim().split(RegExp(r'\s+'));
    final last = parts.isEmpty ? '' : parts.last.toLowerCase();
    return RegExp(r'^\d+$').hasMatch(last) ? '' : last;
  }

  List<TextSpan> _highlighted(String name, TextStyle base, TextStyle hit) {
    final needle = _needle;
    if (needle.isEmpty) return [TextSpan(text: name, style: base)];
    final lower = name.toLowerCase();
    var at = lower.startsWith(needle) ? 0 : -1;
    if (at < 0) {
      final m = RegExp('\\b${RegExp.escape(needle)}').firstMatch(lower);
      at = m?.start ?? -1;
    }
    if (at < 0) return [TextSpan(text: name, style: base)];
    return [
      if (at > 0) TextSpan(text: name.substring(0, at), style: base),
      TextSpan(text: name.substring(at, at + needle.length), style: hit),
      TextSpan(text: name.substring(at + needle.length), style: base),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final result = widget.result;
    final isPlayer = result.kind == FirebarResultKind.player;
    final player = result.player;
    final isHome = result.isHome == true;
    final jersey = (player?.jerseyNumber ?? '').trim();
    final verb = isPlayer ? null : c.verbDefinition(result.verbKey ?? '');
    final name = isPlayer
        ? (player?.fullName ?? '')
        : (verb?.label ?? result.verbKey ?? '');
    final abbr =
        isPlayer ? (isHome ? c.homeAbbr : c.awayAbbr).toUpperCase() : '';
    final position = (player?.position ?? '').trim();
    // Pop-up over the typing spot: team sits on the left, so the
    // subtitle only needs the position.
    final plain = widget.hug;
    final subtitle = isPlayer
        ? (plain
            ? position
            : [
                if (abbr.isNotEmpty) abbr,
                if (position.isNotEmpty) position,
                isHome ? 'Home' : 'Away',
              ].join('  ·  '))
        : (plain ? '' : 'Verb');

    final selected = widget.selected;
    final lit = selected || _hovered;
    // No team colours in the plain pop-up: grey badge, orange number.
    final teamColor = plain
        ? (lit ? const Color(0xFF2C343C) : const Color(0xFF202A36))
        : isPlayer
            ? ((isHome ? c.homeJerseySwatch : c.awayJerseySwatch) ??
                (isHome ? _homeFallback : _awayFallback))
            : FfTokens.firebar;
    final badgeInk = plain
        ? FfTokens.firebar
        : teamColor.computeLuminance() > 0.55
            ? const Color(0xFF111111)
            : Colors.white;

    final dense = widget.dense;
    final titleBase = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: dense ? 14 : 16,
      fontWeight: FontWeight.w600,
      height: 1.1,
      color: const Color(0xFFE8EEF4),
    );
    final titleStyle = isPlayer
        ? titleBase
        : titleBase.copyWith(color: FfTokens.firebarSoftLight);
    final hitStyle = titleStyle.copyWith(
      color: FfTokens.firebar,
      fontWeight: FontWeight.w800,
    );

    final Widget badge = isPlayer
        ? Container(
            width: dense ? 36 : 46,
            height: dense ? 28 : 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: plain ? teamColor : null,
              gradient: plain
                  ? null
                  : LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.lerp(teamColor, Colors.white, 0.12)!,
                        Color.lerp(teamColor, Colors.black, 0.18)!,
                      ],
                    ),
              border: Border.all(color: const Color(0x1FFFFFFF)),
              boxShadow: lit && !plain
                  ? [
                      BoxShadow(
                        color: teamColor.withValues(alpha: 0.45),
                        blurRadius: 14,
                      ),
                    ]
                  : null,
            ),
            child: Text(
              jersey.isEmpty ? '–' : jersey,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: dense ? 14 : 18,
                fontWeight: FontWeight.w800,
                height: 1,
                color: badgeInk,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          )
        : Container(
            width: dense ? 36 : 46,
            height: dense ? 28 : 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: FfTokens.firebar.withValues(alpha: lit ? 0.2 : 0.12),
              border: Border.all(
                color: FfTokens.firebar.withValues(alpha: 0.35),
              ),
            ),
            child: PhosphorIcon(
              PhosphorIconsFill.lightning,
              size: dense ? 14 : 18,
              color: FfTokens.firebar,
            ),
          );

    // Pop-up rows: a plain number picks the row when digits are free.
    final numberPick = plain && widget.index < 6 && c.firebarMenuDigitPicks;
    final Widget trailing = numberPick
        ? _PaletteKey('${widget.index + 1}', hot: selected, dim: !selected)
        : selected
            ? const _PaletteKey('↵', hot: true)
            : (widget.index < 4
                ? AnimatedOpacity(
                    opacity: _hovered ? 1 : 0.45,
                    duration: const Duration(milliseconds: 120),
                    child: _PaletteKey('⌘${widget.index + 1}', dim: true),
                  )
                : const SizedBox.shrink());

    // Verb that can't be used at this game timing: dimmed, not pickable
    // (the controller refuses it and says why).
    final blocked = !isPlayer && !c.verbFitsTiming(result.verbKey);
    final row = MouseRegion(
      cursor: blocked ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHover();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onCommit,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          height: dense ? 38 : 60,
          margin: EdgeInsets.only(bottom: dense ? 2 : 4),
          padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF1C2530)
                : (_hovered ? const Color(0xFF171E27) : Colors.transparent),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? FfTokens.firebar.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: FfTokens.firebar.withValues(alpha: 0.10),
                      blurRadius: 18,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: widget.hug ? MainAxisSize.min : MainAxisSize.max,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 3,
                height: selected ? (dense ? 18 : 28) : 0,
                decoration: BoxDecoration(
                  color: FfTokens.firebar,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 9),
              if (plain) ...[
                // Team on the left; same width every row so names line up.
                SizedBox(
                  width: 34,
                  child: Text(
                    abbr,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: Color(0xFF8A9198),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              badge,
              SizedBox(width: dense ? 11 : 14),
              if (dense && plain && widget.nameWidth != null) ...[
                SizedBox(
                  width: widget.nameWidth,
                  child: Text.rich(
                    TextSpan(
                      children: _highlighted(name, titleStyle, hitStyle),
                    ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(
                  width: 34,
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF6E757C),
                    ),
                  ),
                ),
              ] else if (dense)
                Flexible(
                  fit: widget.hug ? FlexFit.loose : FlexFit.tight,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        ..._highlighted(name, titleStyle, hitStyle),
                        if (subtitle.isNotEmpty)
                          TextSpan(
                            text: '   $subtitle',
                            style: const TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF6E757C),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          children: _highlighted(name, titleStyle, hitStyle),
                        ),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          height: 1,
                          color: Color(0xFF7D838A),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 12),
              trailing,
            ],
          ),
        ),
      ),
    );
    if (!blocked) return row;
    return Tooltip(
      message: c.verbTimingBlockedMessage(result.verbKey!),
      child: Opacity(opacity: 0.35, child: row),
    );
  }
}

class _PaletteIdle extends StatelessWidget {
  const _PaletteIdle({
    super.key,
    required this.active,
    required this.ambiguous,
    required this.query,
    required this.written,
    required this.onActivate,
  });

  final bool active;
  final bool ambiguous;
  final String query;
  final bool written;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final String title;
    final String sub;
    if (ambiguous) {
      title = 'Both teams wear that number';
      sub = 'Press H for home or V for away';
    } else if (written) {
      title = 'Written to the caption';
      sub = 'Keep typing to add more, or save when it reads right';
    } else if (query.isNotEmpty) {
      title = 'Nothing matches “$query”';
      sub = 'Try a jersey number, part of a name, or a verb';
    } else if (active) {
      title = 'Type to build the caption';
      sub = 'Numbers, names and verbs — one line, no clicking';
    } else {
      title = 'Firebar is resting';
      sub = 'Click here or press ⌘K to start typing';
    }
    final accent = written ? const Color(0xFF7FD6A0) : FfTokens.firebar;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: active ? null : onActivate,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: RadialGradient(
            center: const Alignment(0, -0.55),
            radius: 1.1,
            colors: [
              accent.withValues(alpha: active ? 0.07 : 0.035),
              Colors.transparent,
            ],
          ),
          border: Border.all(color: const Color(0x0FE8EEF4)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final roomy = box.maxHeight > 330;
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: 0.10),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.28),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: active ? 0.30 : 0.12),
                          blurRadius: 36,
                        ),
                      ],
                    ),
                    child: Center(
                      child: PhosphorIcon(
                        written
                            ? PhosphorIconsBold.check
                            : (ambiguous
                                ? PhosphorIconsBold.usersThree
                                : PhosphorIconsFill.fire),
                        size: 28,
                        color: accent.withValues(alpha: active ? 1 : 0.6),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFE8EEF4),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    sub,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF7D838A),
                    ),
                  ),
                  if (roomy && !ambiguous) ...[
                    const SizedBox(height: 26),
                    const Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        _PaletteTip(example: '34', label: 'Jersey number'),
                        _PaletteTip(example: 'mat', label: 'Player name'),
                        _PaletteTip(example: 'goes', label: 'Verb'),
                        _PaletteTip(example: 'Tab', label: 'Accept match'),
                        _PaletteTip(example: '↵', label: 'Write caption'),
                        _PaletteTip(example: '⌘Z', label: 'Undo last'),
                      ],
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PaletteTip extends StatelessWidget {
  const _PaletteTip({required this.example, required this.label});

  final String example;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF14191D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x12E8EEF4)),
      ),
      child: Row(
        children: [
          _PaletteKey(example),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Color(0xFFB4BAC0),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Firebar layout, nothing typed yet: everything you can fire, at a glance.
/// Home roster · verbs · away roster (same order as Info). Click to pick.
/// Sized to fit: each column flows into as many sub-columns as its width
/// allows, and rows shrink to fit the height before anything scrolls.
/// Firebar layout pop-up: one floating panel over the caption with Teams
/// and Verbs tabs. Click a name or verb to add it; Esc, a click outside or
/// the close button shuts it.
class _ListPopover extends StatelessWidget {
  const _ListPopover({
    required this.controller,
    required this.tab,
    required this.onTab,
    required this.onClose,
    required this.onPick,
  });

  final CaptionV2Controller controller;
  final String tab;
  final ValueChanged<String> onTab;
  final VoidCallback onClose;
  final ValueChanged<FirebarResult> onPick;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final teams = tab != 'verbs';

    Widget players(List<Player> roster, bool isHome) => _DirectoryColumn(
          title: (isHome ? c.homeTeam : c.awayTeam).toUpperCase(),
          swatch: (isHome ? c.homeJerseySwatch : c.awayJerseySwatch) ??
              (isHome
                  ? _PaletteRowState._homeFallback
                  : _PaletteRowState._awayFallback),
          count: roster.length,
          minCellWidth: 160,
          accentHeader: true,
          cell: (i, rowH, font) => _DirectoryPlayer(
            controller: c,
            result: FirebarResult.player(player: roster[i], isHome: isHome),
            rowHeight: rowH,
            fontSize: font,
            onPick: onPick,
          ),
        );

    final body = teams
        ? Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: players(c.homeRoster, true)),
                if (!c.singleTeamMode) ...[
                  Container(
                    width: 1,
                    margin:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    color: const Color(0x12E8EEF4),
                  ),
                  Expanded(child: players(c.awayRoster, false)),
                ],
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: FirebarVerbList(
              controller: c,
              showHeader: false,
              onPick: (key) => onPick(FirebarResult.verb(key)),
            ),
          );

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF70E1215),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: FfTokens.firebar.withValues(alpha: 0.28)),
        boxShadow: [
          const BoxShadow(
            color: Color(0x99000000),
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
          BoxShadow(
            color: FfTokens.firebar.withValues(alpha: 0.08),
            blurRadius: 40,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 42,
            padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0x12E8EEF4))),
            ),
            child: Row(
              children: [
                _PopoverTab(
                  label: 'Teams',
                  icon: Icons.groups_rounded,
                  on: teams,
                  onTap: () => onTab('teams'),
                ),
                const SizedBox(width: 4),
                _PopoverTab(
                  label: 'Verbs',
                  icon: Icons.bolt_rounded,
                  on: !teams,
                  onTap: () => onTab('verbs'),
                ),
                const Spacer(),
                if (!teams) ...[
                  ValueListenableBuilder<bool>(
                    valueListenable: firebarVerbsByCategory,
                    builder: (context, byCategory, _) => _VerbModeSwitch(
                      byCategory: byCategory,
                      onChanged: (v) => firebarVerbsByCategory.value = v,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                _PopoverClose(onTap: onClose),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _PopoverTab extends StatefulWidget {
  const _PopoverTab({
    required this.label,
    required this.icon,
    required this.on,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_PopoverTab> createState() => _PopoverTabState();
}

class _PopoverTabState extends State<_PopoverTab> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.on;
    final fg = on
        ? FfTokens.firebar
        : (_hover ? Colors.white : const Color(0xFF9AA0A6));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: on
                ? FfTokens.firebar.withValues(alpha: 0.14)
                : (_hover ? const Color(0xFF1C2227) : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PopoverClose extends StatefulWidget {
  const _PopoverClose({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_PopoverClose> createState() => _PopoverCloseState();
}

class _PopoverCloseState extends State<_PopoverClose> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Close',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hover ? const Color(0xFF1C2227) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 16,
              color: _hover ? Colors.white : const Color(0xFF9AA0A6),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteDirectory extends StatelessWidget {
  const _PaletteDirectory({
    super.key,
    required this.controller,
    required this.onPick,
  });

  final CaptionV2Controller controller;
  final ValueChanged<FirebarResult> onPick;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final verbs = c.verbCatalog.byKey.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final seen = <String>{};
    final uniqueVerbs = [
      for (final v in verbs)
        if (seen.add(v.label.toLowerCase())) v,
    ];

    Widget players(List<Player> roster, bool isHome) => _DirectoryColumn(
          title: (isHome ? c.homeAbbr : c.awayAbbr).toUpperCase(),
          swatch: (isHome ? c.homeJerseySwatch : c.awayJerseySwatch) ??
              (isHome
                  ? _PaletteRowState._homeFallback
                  : _PaletteRowState._awayFallback),
          count: roster.length,
          minCellWidth: 96,
          cell: (i, rowH, font) => _DirectoryPlayer(
            controller: c,
            result: FirebarResult.player(player: roster[i], isHome: isHome),
            rowHeight: rowH,
            fontSize: font,
            onPick: onPick,
          ),
        );

    final columns = <(int, Widget)>[
      (3, players(c.homeRoster, true)),
      (
        4,
        _DirectoryColumn(
          title: 'VERBS',
          swatch: FfTokens.firebar,
          count: uniqueVerbs.length,
          verbs: true,
          minCellWidth: 112,
          cell: (i, rowH, font) => _DirectoryVerb(
            label: uniqueVerbs[i].label,
            blockedMessage: c.verbFitsTiming(uniqueVerbs[i].key)
                ? null
                : c.verbTimingBlockedMessage(uniqueVerbs[i].key),
            selected: c.selectedVerb == uniqueVerbs[i].key,
            rowHeight: rowH,
            fontSize: font,
            onTap: () => onPick(FirebarResult.verb(uniqueVerbs[i].key)),
          ),
        ),
      ),
      if (!c.singleTeamMode) (3, players(c.awayRoster, false)),
    ];

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xE6101418),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x14E8EEF4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < columns.length; i++) ...[
                    if (i > 0)
                      Container(
                        width: 1,
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        color: const Color(0x10E8EEF4),
                      ),
                    Expanded(flex: columns[i].$1, child: columns[i].$2),
                  ],
                ],
              ),
            ),
          ),
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0x10E8EEF4))),
            ),
            child: Row(
              children: [
                PhosphorIcon(
                  PhosphorIconsFill.fire,
                  size: 11,
                  color: FfTokens.firebar,
                ),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Type to filter, or click to pick',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF9AA0A6),
                    ),
                  ),
                ),
                SizedBox(width: 12),
                Text(
                  'Tab accept  ·  ↵ write caption',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF6A6E73),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef _DirectoryCellBuilder = Widget Function(
  int index,
  double rowHeight,
  double fontSize,
);

class _DirectoryColumn extends StatelessWidget {
  const _DirectoryColumn({
    required this.title,
    required this.swatch,
    required this.count,
    required this.cell,
    required this.minCellWidth,
    this.verbs = false,
    this.accentHeader = false,
  });

  /// Pop-up style: orange bar + orange caps title, no team colour, no count.
  final bool accentHeader;

  final String title;
  final Color swatch;
  final int count;
  final _DirectoryCellBuilder cell;
  final double minCellWidth;
  final bool verbs;

  static const double _headerH = 24;
  static const double _maxRowH = 34;
  static const double _minRowH = 16;

  @override
  Widget build(BuildContext context) {
    final header = accentHeader
        ? SizedBox(
            height: _headerH + 6,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 14,
                    decoration: BoxDecoration(
                      color: FfTokens.firebar,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: FfTokens.firebar,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        : SizedBox(
            height: _headerH,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  // The action bolt stands in for a VERBS title (as in
                  // the Info layout's Verbs header).
                  if (verbs)
                    Tooltip(
                      message: 'Verbs',
                      waitDuration: const Duration(milliseconds: 400),
                      child: Icon(
                        Icons.bolt_rounded,
                        size: 16,
                        color: ffAdapt(Colors.white),
                        semanticLabel: 'Verbs',
                      ),
                    )
                  else
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: swatch,
                        borderRadius: BorderRadius.circular(2),
                        border: Border.all(color: const Color(0x33FFFFFF)),
                      ),
                    ),
                  const SizedBox(width: 6),
                  if (!verbs)
                    Text(
                      title,
                      style: const TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: Color(0xFFE8EEF4),
                      ),
                    ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF4A5057),
                    ),
                  ),
                ],
              ),
            ),
          );

    return LayoutBuilder(
      builder: (context, box) {
        final h =
            math.max(0.0, box.maxHeight - _headerH - (accentHeader ? 6 : 0));
        final w = box.maxWidth;
        final perRow = math.max(1, (w / minCellWidth).floor());
        final rows = (count / perRow).ceil();
        final fitH = rows == 0 ? _maxRowH : h / rows;
        final rowH = fitH.clamp(_minRowH, _maxRowH);
        final font = (rowH * 0.5).clamp(11.0, 15.0);
        final grid = Wrap(
          children: [
            for (var i = 0; i < count; i++)
              SizedBox(
                width: w / perRow,
                height: rowH,
                child: cell(i, rowH, font),
              ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(
              child: fitH >= _minRowH
                  ? ClipRect(child: grid)
                  : SingleChildScrollView(child: grid),
            ),
          ],
        );
      },
    );
  }
}

class _DirectoryPlayer extends StatefulWidget {
  const _DirectoryPlayer({
    required this.controller,
    required this.result,
    required this.onPick,
    this.rowHeight = 30,
    this.fontSize = 13,
  });

  final CaptionV2Controller controller;
  final FirebarResult result;
  final ValueChanged<FirebarResult> onPick;
  final double rowHeight;
  final double fontSize;

  @override
  State<_DirectoryPlayer> createState() => _DirectoryPlayerState();
}

class _DirectoryPlayerState extends State<_DirectoryPlayer> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final r = widget.result;
    final p = r.player!;
    final picked = c.isFirebarResultPicked(r);
    final jersey = (p.jerseyNumber ?? '').trim();
    final font = widget.fontSize;
    return Tooltip(
      message: p.fullName,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: picked ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: picked ? null : () => widget.onPick(r),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.all(1),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: picked
                  ? FfTokens.firebar.withValues(alpha: 0.12)
                  : (_hovered ? const Color(0xFF1F262C) : Colors.transparent),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                // Plain number, no badge: a quiet column before the name.
                SizedBox(
                  width: font * 1.7,
                  child: Text(
                    jersey.isEmpty ? '–' : jersey,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: font - 0.5,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      color: const Color(0xFF7D858D),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _firebarLastName(p.fullName),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: font,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                      color: picked
                          ? FfTokens.firebarSoftLight
                          : (_hovered ? Colors.white : const Color(0xFFDCE1E6)),
                    ),
                  ),
                ),
                if (picked)
                  PhosphorIcon(
                    PhosphorIconsBold.check,
                    size: font,
                    color: FfTokens.firebar,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DirectoryVerb extends StatefulWidget {
  const _DirectoryVerb({
    required this.label,
    required this.selected,
    required this.onTap,
    this.rowHeight = 30,
    this.fontSize = 13,
    this.blockedMessage,
  });

  /// Set when the verb can't be used at this game timing: dimmed, and the
  /// message shows on hover (a click is refused by the controller).
  final String? blockedMessage;

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double rowHeight;
  final double fontSize;

  @override
  State<_DirectoryVerb> createState() => _DirectoryVerbState();
}

class _DirectoryVerbState extends State<_DirectoryVerb> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    final blocked = widget.blockedMessage;
    final cell = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.all(1),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: sel
                ? FfTokens.firebar.withValues(alpha: 0.16)
                : (_hovered ? const Color(0xFF1F262C) : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: widget.fontSize,
              fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
              height: 1.1,
              color: sel || _hovered
                  ? FfTokens.firebarSoftLight
                  : const Color(0xFFC9CED3),
            ),
          ),
        ),
      ),
    );
    if (blocked == null) return cell;
    return Tooltip(
      message: blocked,
      child: Opacity(opacity: 0.3, child: cell),
    );
  }
}

/// Minimal layout: pin the player / verb list open (or let it hide).
class _ListToggle extends StatefulWidget {
  const _ListToggle({required this.on, required this.onTap});

  final bool on;
  final VoidCallback onTap;

  @override
  State<_ListToggle> createState() => _ListToggleState();
}

class _ListToggleState extends State<_ListToggle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.on;
    return Tooltip(
      message: on ? 'Hide players & verbs' : 'Show players & verbs',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 28,
            decoration: BoxDecoration(
              color: on
                  ? FfTokens.firebar.withValues(alpha: 0.18)
                  : (_hovered ? const Color(0xFF222C39) : Colors.transparent),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Center(
              child: PhosphorIcon(
                PhosphorIconsRegular.squaresFour,
                size: 16,
                color: on ? FfTokens.firebar : const Color(0xFF959AA0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimal Firebar: matches as one slim row just above the bar.
class _SuggestionStrip extends StatelessWidget {
  const _SuggestionStrip({
    required this.controller,
    required this.results,
    required this.selected,
    required this.onHover,
    required this.onCommit,
  });

  final CaptionV2Controller controller;
  final List<FirebarResult> results;
  final int selected;
  final ValueChanged<int> onHover;
  final ValueChanged<int> onCommit;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < results.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _SuggestionChip(
                  controller: controller,
                  result: results[i],
                  selected: i == selected,
                  onHover: () => onHover(i),
                  onTap: () => onCommit(i),
                ),
              ],
              const SizedBox(width: 12),
              const Text(
                'Tab to pick',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  color: Color(0xFF5C636A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SuggestionChip extends StatefulWidget {
  const _SuggestionChip({
    required this.controller,
    required this.result,
    required this.selected,
    required this.onHover,
    required this.onTap,
  });

  final CaptionV2Controller controller;
  final FirebarResult result;
  final bool selected;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  State<_SuggestionChip> createState() => _SuggestionChipState();
}

class _SuggestionChipState extends State<_SuggestionChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final r = widget.result;
    final isPlayer = r.kind == FirebarResultKind.player;
    final isHome = r.isHome == true;
    final jersey = (r.player?.jerseyNumber ?? '').trim();
    final name = isPlayer
        ? (r.player?.fullName ?? '')
        : (c.verbDefinition(r.verbKey ?? '')?.label ?? r.verbKey ?? '');
    final team = isPlayer
        ? ((isHome ? c.homeJerseySwatch : c.awayJerseySwatch) ??
            (isHome ? const Color(0xFF2F4F86) : const Color(0xFF6B2F3A)))
        : FfTokens.firebar;
    final ink =
        team.computeLuminance() > 0.55 ? const Color(0xFF111111) : Colors.white;
    final lit = widget.selected || _hover;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        widget.onHover();
      },
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 32,
          padding: EdgeInsets.fromLTRB(isPlayer ? 4 : 10, 0, 10, 0),
          decoration: BoxDecoration(
            color: widget.selected
                ? const Color(0xFF232A30)
                : (lit ? const Color(0xFF1C2227) : const Color(0xFF15191D)),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: widget.selected
                  ? FfTokens.firebar.withValues(alpha: 0.7)
                  : FfTokens.nocturneLn2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPlayer && jersey.isNotEmpty) ...[
                Container(
                  height: 24,
                  constraints: const BoxConstraints(minWidth: 26),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: team,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    jersey,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Text(
                name,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isPlayer
                      ? const Color(0xFFE8EEF4)
                      : FfTokens.firebarSoftLight,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Minimal Firebar: every verb, A–Z in tidy columns or grouped by category.
/// Verbs used this game read brighter; click one to add it.
/// A–Z or categories for the Firebar verb list; kept for the session and
/// shared with the pop-up's top bar switch.
final ValueNotifier<bool> firebarVerbsByCategory = ValueNotifier(false);

class FirebarVerbList extends StatefulWidget {
  const FirebarVerbList({
    super.key,
    required this.controller,
    required this.onPick,
    this.onHide,
    this.showHeader = true,
    this.accent,
  });

  /// Colour of the picked verb and its flare (Firebar orange by default;
  /// the Voice Bar uses its violet).
  final Color? accent;

  /// Off when a host (the pop-up) shows the A–Z / Categories switch itself.
  final bool showHeader;

  final CaptionV2Controller controller;
  final ValueChanged<String> onPick;

  /// Shows a "Hide" button in the header.
  final VoidCallback? onHide;

  @override
  State<FirebarVerbList> createState() => _FirebarVerbListState();
}

class _FirebarVerbListState extends State<FirebarVerbList> {
  bool get _byCategory => firebarVerbsByCategory.value;

  /// Letter whose verb is under the pointer (its keycap lifts) and the
  /// letter of a verb just picked (its keycap sinks for a beat).
  String? _hotLetter;
  String? _pressLetter;

  static String _letterOf(EffectiveVerb v) =>
      v.label.isEmpty ? '' : v.label[0].toUpperCase();

  void _modeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    firebarVerbsByCategory.addListener(_modeChanged);
  }

  @override
  void dispose() {
    firebarVerbsByCategory.removeListener(_modeChanged);
    super.dispose();
  }

  void _pick(EffectiveVerb v) {
    final letter = _letterOf(v);
    setState(() => _pressLetter = letter);
    Future.delayed(const Duration(milliseconds: 160), () {
      if (mounted && _pressLetter == letter) {
        setState(() => _pressLetter = null);
      }
    });
    widget.onPick(v.key);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final seen = <String>{};
    final verbs = [
      for (final v in (c.verbCatalog.byKey.values.toList()
        ..sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        )))
        // Verbs that don't fit the game timing (Pre / During / Post) hide.
        if (c.verbFitsTiming(v.key) && seen.add(v.label.toLowerCase())) v,
    ];
    final used = c.verbUsageThisGame(c.liveTimingTag, max: 6).used;

    Widget chip(EffectiveVerb v, {double font = 12.5}) => _VerbStripChip(
          label: v.label,
          accent: widget.accent,
          selected: c.selectedVerb == v.key,
          used: used.contains(v.key),
          fontSize: font,
          onTap: () => _pick(v),
          onHover: (on) {
            final letter = _letterOf(v);
            if (on) {
              if (_hotLetter != letter) setState(() => _hotLetter = letter);
            } else if (_hotLetter == letter) {
              setState(() => _hotLetter = null);
            }
          },
        );

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 0, 8),
      child: Row(
        children: [
          PhosphorIcon(
            PhosphorIconsFill.lightning,
            size: 11,
            color: FfTokens.firebar,
          ),
          const SizedBox(width: 6),
          Text(
            'VERBS  ${verbs.length}',
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Color(0xFF6A727A),
            ),
          ),
          const Spacer(),
          _VerbModeSwitch(
            byCategory: _byCategory,
            onChanged: (v) => firebarVerbsByCategory.value = v,
          ),
          if (widget.onHide != null) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Hide verbs',
              waitDuration: const Duration(milliseconds: 500),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: widget.onHide,
                  child: Container(
                    width: 26,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF12171F),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: FfTokens.nocturneLn2),
                    ),
                    child: const PhosphorIcon(
                      PhosphorIconsBold.caretDown,
                      size: 11,
                      color: Color(0xFF8B939B),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    // One list of rows (category headings + verbs, or verbs A–Z), flowed
    // down columns and sized so everything fits with no scrolling.
    final items = <(String?, EffectiveVerb?)>[];
    // Categories: each one (title + its verbs) is kept whole in a column.
    final blocks = <List<(String?, EffectiveVerb?)>>[];
    if (_byCategory) {
      for (final (name, list) in _groups(c, verbs)) {
        final block = <(String?, EffectiveVerb?)>[(name, null)];
        for (final v in list) {
          block.add((null, v));
        }
        blocks.add(block);
        items.addAll(block);
      }
    } else {
      for (final v in verbs) {
        items.add((null, v));
      }
    }
    final body = LayoutBuilder(builder: (context, box) {
      final n = math.max(1, items.length);
      var cols = math.max(2, (box.maxWidth / 150).floor());
      final maxCols = math.max(cols, (box.maxWidth / 92).floor());
      if (_byCategory) {
        while (cols < maxCols && box.maxHeight / (n / cols).ceil() < 22) {
          cols++;
        }
      } else {
        // A–Z: pick the column count that gives the largest type where the
        // longest verb still fits its column.
        final perPx = _longestLabel(verbs, 10) / 10;
        var bestFont = -1.0;
        for (var k = 1; k <= maxCols; k++) {
          final h = (box.maxHeight / (n / k).ceil()).clamp(16.0, 46.0);
          final key = (h - 6).clamp(12.0, 20.0);
          final avail = box.maxWidth / k - key - 7 - 20;
          final f = math.min(
            (h * 0.52).clamp(11.0, 21.0).toDouble(),
            perPx > 0 ? avail / perPx : 21.0,
          );
          // Prefer fewer columns on a tie (less to scan).
          if (f > bestFont + 0.25) {
            bestFont = f;
            cols = k;
          }
        }
      }
      // Column contents: A–Z flows straight down; categories are packed
      // whole, so a category never continues into the next column.
      final columns = <List<(String?, EffectiveVerb?)>>[];
      if (_byCategory && blocks.isNotEmpty) {
        var target = (items.length / cols).ceil();
        while (true) {
          columns.clear();
          var current = <(String?, EffectiveVerb?)>[];
          for (final b in blocks) {
            if (current.isNotEmpty && current.length + b.length > target) {
              columns.add(current);
              current = [];
            }
            current.addAll(b);
          }
          if (current.isNotEmpty) columns.add(current);
          if (columns.length <= cols) break;
          target++;
        }
      } else {
        final per = (items.length / cols).ceil();
        for (var i = 0; i < items.length; i += per) {
          columns.add(items.sublist(i, math.min(items.length, i + per)));
        }
      }
      final rows = columns.fold<int>(0, (m, col) => math.max(m, col.length));
      // Categories share the full width across the columns they use.
      final colW =
          box.maxWidth / (_byCategory ? math.max(1, columns.length) : cols);
      final rowH = rows == 0
          ? 26.0
          : (box.maxHeight / rows).clamp(16.0, 46.0).toDouble();
      final keySize = (rowH - 6).clamp(12.0, 20.0).toDouble();
      final lane = _byCategory ? 0.0 : keySize + 7;
      // Grow with the room, then shrink until the longest verb fits its
      // column on one line (no "…").
      var font = (rowH * 0.52).clamp(11.0, 21.0).toDouble();
      final longest = _longestLabel(verbs, font);
      final avail = colW - lane - 20;
      if (longest > avail && longest > 0) {
        font = math.max(9.0, font * avail / longest);
      }
      Widget cell((String?, EffectiveVerb?) item, bool firstInColumn) {
        final (heading, verb) = item;
        if (heading != null) {
          // Category title: orange bar + orange caps, so
          // groups read at a glance against the white verbs.
          final size = (font - 1).clamp(9.5, 11.5).toDouble();
          return Padding(
            padding: const EdgeInsets.only(left: 4, right: 10, top: 3),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: size + 3,
                  decoration: BoxDecoration(
                    color: FfTokens.firebar,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    heading.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: size,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                      color: FfTokens.firebar,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        final v = verb!;
        if (_byCategory) {
          return Row(children: [Flexible(child: chip(v, font: font))]);
        }
        final at = verbs.indexOf(v);
        return _letterRow(verbs, at, chip(v, font: font),
            firstInColumn: firstInColumn, keySize: keySize, lane: lane);
      }

      final grid = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final column in columns)
            SizedBox(
              width: colW,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var r = 0; r < column.length; r++)
                    SizedBox(
                      height: rowH,
                      child: cell(column[r], r == 0),
                    ),
                ],
              ),
            ),
        ],
      );
      return grid;
    });

    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showHeader) header,
            Expanded(child: ClipRect(child: body)),
          ],
        ),
      ),
    );
  }

  /// Widest verb label at [font], for the fit-to-column check.
  double _longestLabel(List<EffectiveVerb> verbs, double font) {
    final scaler = MediaQuery.textScalerOf(context);
    var w = 0.0;
    for (final v in verbs) {
      final tp = TextPainter(
        text: TextSpan(
          text: v.label,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: font,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      w = math.max(w, tp.width);
      tp.dispose();
    }
    return w;
  }

  /// A–Z row: a keycap where each letter starts (and at the top of each
  /// column); it lifts while you hover its verbs and sinks on a pick.
  Widget _letterRow(
    List<EffectiveVerb> verbs,
    int index,
    Widget chip, {
    required bool firstInColumn,
    required double keySize,
    required double lane,
  }) {
    final l = _letterOf(verbs[index]);
    final starts = index == 0 || l != _letterOf(verbs[index - 1]);
    final selected = widget.controller.selectedVerb;
    final lit = selected != null &&
        verbs.any((v) => v.key == selected && _letterOf(v) == l);
    return Row(
      children: [
        SizedBox(
          width: lane,
          child: starts || firstInColumn
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: LetterKeycap(
                    letter: l,
                    size: keySize,
                    ink: const Color(0xFFF2F6FA),
                    lit: lit,
                    dim: !starts,
                    hot: _hotLetter == l,
                    pressed: _pressLetter == l,
                  ),
                )
              : null,
        ),
        Flexible(child: chip),
      ],
    );
  }

  List<(String, List<EffectiveVerb>)> _groups(
    CaptionV2Controller c,
    List<EffectiveVerb> verbs,
  ) {
    final byCat = <String, List<EffectiveVerb>>{};
    final other = <EffectiveVerb>[];
    for (final v in verbs) {
      final cat = v.category;
      if (v.isCustom || cat.isEmpty || cat == 'Favorites' || cat == 'All') {
        other.add(v);
      } else {
        (byCat[cat] ??= <EffectiveVerb>[]).add(v);
      }
    }
    final out = <(String, List<EffectiveVerb>)>[];
    for (final name in verbCategoriesForDisplay(c.verbCategories)) {
      final list = byCat.remove(name);
      if (list != null && list.isNotEmpty) out.add((name, list));
    }
    for (final e in byCat.entries) {
      out.add((e.key, e.value));
    }
    if (other.isNotEmpty) out.add(('Other', other));
    return out;
  }
}

class _VerbModeSwitch extends StatelessWidget {
  const _VerbModeSwitch({required this.byCategory, required this.onChanged});

  final bool byCategory;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool on, VoidCallback tap) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: tap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: on ? const Color(0xFF262D33) : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: on ? const Color(0xFFE8EEF4) : const Color(0xFF6A727A),
                ),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF12171F),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FfTokens.nocturneLn2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg('A–Z', !byCategory, () => onChanged(false)),
          seg('Categories', byCategory, () => onChanged(true)),
        ],
      ),
    );
  }
}

class _VerbStripChip extends StatefulWidget {
  const _VerbStripChip({
    required this.label,
    required this.selected,
    required this.used,
    required this.onTap,
    this.onHover,
    this.fontSize = 12.5,
    this.accent,
  });

  /// Lit colour; Firebar orange when null.
  final Color? accent;

  final String label;
  final bool selected;
  final bool used;
  final VoidCallback onTap;
  final ValueChanged<bool>? onHover;
  final double fontSize;

  @override
  State<_VerbStripChip> createState() => _VerbStripChipState();
}

class _VerbStripChipState extends State<_VerbStripChip>
    with SingleTickerProviderStateMixin {
  bool _hover = false;

  /// Runs once when this verb gets picked (by voice, click or key): the
  /// chip flares up, then settles into its lit state.
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didUpdateWidget(covariant _VerbStripChip old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) {
      _flash.forward(from: 0);
      // Bring it into view if the list is scrolled away from it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: 0.5,
          duration: const Duration(milliseconds: 250),
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        );
      });
    }
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _flash,
      builder: (context, _) => _buildChip(context),
    );
  }

  Widget _buildChip(BuildContext context) {
    final sel = widget.selected;
    final accent = widget.accent ?? FfTokens.firebar;
    final ink = widget.accent == null
        ? FfTokens.firebarSoftLight
        : Color.lerp(accent, Colors.white, 0.45)!;
    // 1 at the moment of the pick, easing to 0.
    final flare = sel && _flash.isAnimating
        ? 1 - Curves.easeOut.transform(_flash.value)
        : 0.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        widget.onHover?.call(true);
      },
      onExit: (_) {
        setState(() => _hover = false);
        widget.onHover?.call(false);
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: Transform.scale(
          // Pops bigger on the pick, then eases back.
          scale: 1 + 0.32 * flare,
          alignment: Alignment.centerLeft,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.only(right: 2),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            // Glassy hover: a soft warm gradient with a hairline edge. The
            // border is always there so hover never changes the chip size.
            decoration: BoxDecoration(
              color: sel ? accent.withValues(alpha: 0.16 + 0.34 * flare) : null,
              boxShadow: [
                if (flare > 0)
                  BoxShadow(
                    color: accent.withValues(alpha: 0.55 * flare),
                    blurRadius: 16 * flare + 2,
                    spreadRadius: 1.5 * flare,
                  ),
              ],
              gradient: !sel && _hover
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        accent.withValues(alpha: 0.14),
                        accent.withValues(alpha: 0.04),
                      ],
                    )
                  : null,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: !sel && _hover
                    ? accent.withValues(alpha: 0.22)
                    : (flare > 0
                        ? accent.withValues(alpha: 0.8 * flare)
                        : Colors.transparent),
              ),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: widget.fontSize,
                fontWeight:
                    sel || widget.used ? FontWeight.w600 : FontWeight.w500,
                color: sel || _hover
                    ? Color.lerp(ink, Colors.white, flare)
                    : (widget.used
                        ? const Color(0xFFC9CED3)
                        : const Color(0xFF7D858D)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Blurs whatever is behind [child] inside a rounded rect, so a translucent
/// [child] reads as frosted glass. The child's own shadows stay unclipped.
class _FrostBehind extends StatelessWidget {
  const _FrostBehind({
    required this.child,
    required this.radius,
    this.enabled = true,
  });

  final Widget child;
  final double radius;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Spoken words that matched nothing: they sit after the chips with a red
/// X for a moment, then drop away.
class _MissedWords extends StatefulWidget {
  const _MissedWords({super.key, required this.text, required this.fontSize});

  final String text;
  final double fontSize;

  @override
  State<_MissedWords> createState() => _MissedWordsState();
}

class _MissedWordsState extends State<_MissedWords>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 700), () {
      if (mounted) _drop.forward();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _drop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.fontSize * 0.75;
    return AnimatedBuilder(
      animation: _drop,
      builder: (context, child) {
        final t = Curves.easeInCubic.transform(_drop.value);
        return Opacity(
          opacity: 1 - t,
          child: Transform.translate(
            offset: Offset(0, 12 * t),
            child: child,
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              widget.text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: size,
                height: 1.15,
                fontWeight: FontWeight.w500,
                color: Colors.white,
                decoration: TextDecoration.lineThrough,
                decorationColor: const Color(0xFFFF5A6E),
                decorationThickness: 2,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.close_rounded,
            size: size * 0.9,
            color: const Color(0xFFFF5A6E),
          ),
        ],
      ),
    );
  }
}
