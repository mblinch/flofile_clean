import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../../../widgets/top_toast.dart';
import '../../../services/claude_verb_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:phosphor_icons/phosphor_icons.dart';

import '../widgets/verb_extras_card.dart';
import '../../../caption_style/verb_index_filter_mode.dart';
import '../../../services/bluetooth_remote/wheel_categories.dart';
import '../../../theme/ff_glass_sheen.dart';
import '../../../theme/ff_tokens.dart';
import '../caption_v2_shortcuts.dart';
import '../data/caption_v2_controller.dart';
import '../data/effective_verb_catalog.dart';
import '../../../widgets/ff_menu.dart';
import 'caption_v2_verb_editor.dart';
import 'verb_accordion.dart';
import '../widgets/letter_keycap.dart';
import '../widgets/pin_mode_button.dart';

/// Motion system from Verb Index v3 / Verb Panel Polish.
const _kEase = Cubic(0.2, 0.8, 0.2, 1);
const _kPillMs = Duration(milliseconds: 90);
const _kUiMs = Duration(milliseconds: 220);
const _kHoldMs = Duration(milliseconds: 900);

/// A step below the white column titles, so verbs read as content.
Color get _kVerbInk => ffAdapt(const Color(0xFFB9C1C9));
Color get _kDimVerb => ffAdapt(const Color(0xFF454C52));
Color get _kDimLetter => ffAdapt(const Color(0xFF2F363C));
Color get _kFilterDim => ffAdapt(const Color(0xFF5A6168));
Color get _kDot => ffAdapt(const Color(0xFF3A4148));

/// Inter-verb separator sizes — stars on Quick strip, dots on A–Z rows.
const _kSepStarSize = 7.0;
const _kSepDotSize = 3.0;
Color get _kSepStarInk => ffAdapt(const Color(0xFF5A6570));
Color get _kMatch => ffAdapt(const Color(0xFFE8763A));

/// Suggest strip verb size: about what the Verb Index fits to on a
/// typical window, so suggestions read like the list.
const _kSuggestedFontSize = 15.0;
Color get _kPill => ffAdapt(const Color(0xFF2F363C));
Color get _kSelectedFill => ffAdapt(const Color(0xFF20313C));
Color get _kSelectedEdge => ffAdapt(const Color(0xFF3A6076));
Color get _kGold => ffAdapt(const Color(0xFFE8C547));
Color get _kGoldInk => ffAdapt(const Color(0xFF1A1606));

/// Verbs already used in a caption this game.

/// Index letter ink — matches roster jersey numbers.
Color get _kLetterInk => ffAdapt(const Color(0xFFF2F6FA));
Color get _kDivider => ffAdapt(const Color(0x0FE8EEF4)); // ~.06
Color get _kHoverWash =>
    ffAdapt(const Color(0x0FE8EEF4)); // rgba(232,238,244,.06)
const _kHomeRow = 'asdfjkl';

/// Shared letter/icon column + gap for Quick verbs and letter rows.
/// Header Fix: grid 28px / 2px, list inset 10, row left pad 6.
const _kLetterColW = 34.0;
const _kLetterColGap = 2.0;
const _kListSidePad = 10.0;

const _kRowSidePad = 6.0;

/// 2-column arrangement: gap between the columns, a tighter letter lane and
/// almost no right pad so long verbs keep their room.
const _kColumnGap = 6.0;

/// Category heading size for a given verb font size.
double _categoryHeadSize(double verbFont) =>
    (verbFont * 0.66).clamp(8.0, 13.0).toDouble();

/// Largest the verbs may be drawn: the column titles (TOR / FLA) are 16px.
const _kVerbMaxShownSize = 16.0;
const _kCompactLetterColW = 25.0;
const _kCompactRightPad = 2.0;

/// Space under the last letter row; CUSTOM adds its own 6px above it.
const _kListBottomPad = 2.0;

/// Match player-lane header height ([_RosterTopBar.barHeight] = 36).
const _kTopBarH = 36.0;

const _kFiller = {'to', 'the', 'a', 'off', 'in', 'of', 'on'};

/// Index letters + verb chips on Inter. Chips at weight 300 / opsz 22
/// (between text and display — a bit less crunchy than opsz 14).
/// `inherit: false` so Theme/DefaultTextStyle can't re-bold chips.
TextStyle _verbIndexTextStyle({
  required double fontSize,
  required Color color,
  FontWeight weight = FontWeight.w300,
  double height = 1,
  double? letterSpacing,
  bool thinFace = false,
  List<Shadow>? shadows,
}) {
  final wght = weight.value.toDouble();
  return TextStyle(
    inherit: false,
    fontFamily: FfTokens.fontFamily,
    fontSize: fontSize,
    fontWeight: FontWeight.w400,
    height: height,
    letterSpacing: letterSpacing,
    color: color,
    shadows: shadows,
    decoration: TextDecoration.none,
    fontVariations: [
      FontVariation('wght', thinFace ? 300.0 : wght),
      FontVariation('opsz', thinFace ? 22.0 : fontSize.clamp(14.0, 32.0)),
    ],
  );
}

/// Soft text glow for index letters — same recipe as roster jersey numbers.
List<Shadow> _letterGlow({
  required bool gold,
  required bool emphasized,
}) {
  return [
    Shadow(
      color: gold
          ? ffAdapt(const Color(0x8CE8C547))
          : ffAdapt(Colors.white).withValues(alpha: emphasized ? 0.55 : 0.35),
      blurRadius: gold ? 8 : (emphasized ? 10 : 6),
    ),
  ];
}

class VerbIndexDensityMetrics {
  const VerbIndexDensityMetrics({
    required this.lineHeight,
    required this.pad,
    required this.gap,
    this.chipPad = defaultChipPad,
  });

  final double lineHeight;
  final double pad;
  final double gap;

  /// Chip highlight pad each side. Keep ≤ gap/2 − 1 so wrapSpacing can
  /// cancel both pads and text-to-text distance equals [gap].
  final double chipPad;

  /// Default chip highlight pad (padding:0 6px; margin:0 -6px).
  static const double defaultChipPad = 6;

  /// Cozy spacing for the verb index (lh ≈ fs+5 so A–W fits).
  factory VerbIndexDensityMetrics.from(double fontSize) {
    // Same text-to-text gap / chip pad as the Quick verbs strip so stars
    // sit centered without leftover pad after each label.
    return VerbIndexDensityMetrics(
      lineHeight: fontSize + 5,
      pad: 1,
      gap: 10,
      chipPad: 4,
    );
  }

  /// Wrap spacing so text-to-text distance equals [gap] (padding cancels).
  double get wrapSpacing => math.max(2, gap - chipPad * 2);

  /// Separator left inset — centered in the actual Wrap gap between chip boxes
  /// (uses [wrapSpacing], not raw [gap], so a floored spacing still centers).
  double sepDotLeft({double sepSize = _kSepDotSize}) =>
      -wrapSpacing / 2 - sepSize / 2;
}

/// How many wrap rows [verbs] need at [fontSize] inside [wrapWidth].
int estimateVerbWrapLines({
  required List<EffectiveVerb> verbs,
  required double fontSize,
  required VerbIndexDensityMetrics dens,
  required double wrapWidth,
  required TextScaler textScaler,
}) {
  if (verbs.isEmpty) return 1;
  final style = _verbIndexTextStyle(
    fontSize: fontSize,
    color: _kVerbInk,
    thinFace: true,
  );
  var lines = 1;
  var x = 0.0;
  final chrome = dens.chipPad * 2 + 2;
  for (var i = 0; i < verbs.length; i++) {
    final painter = TextPainter(
      text: TextSpan(text: verbs[i].label, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final chipW = painter.width + chrome;
    if (i == 0) {
      x = chipW;
      continue;
    }
    final next = x + dens.wrapSpacing + chipW;
    if (next > wrapWidth + 0.5) {
      lines++;
      x = chipW;
    } else {
      x = next;
    }
  }
  return lines;
}

/// Largest type ≤ [preferredFs] that keeps history verbs within [maxLines].
double historyFontToFit({
  required List<EffectiveVerb> verbs,
  required double preferredFs,
  required double wrapWidth,
  required TextScaler textScaler,
  double minFs = 11,
  int maxLines = 3,
  double? gap,
  double? chipPad,
}) {
  if (verbs.isEmpty || wrapWidth < 1) return preferredFs;
  final steps = math.max(0, ((preferredFs - minFs) * 10).round());
  for (var i = 0; i <= steps; i++) {
    final fs = preferredFs - i / 10.0;
    final base = VerbIndexDensityMetrics.from(fs);
    final dens = (gap == null && chipPad == null)
        ? base
        : VerbIndexDensityMetrics(
            lineHeight: base.lineHeight,
            pad: base.pad,
            gap: gap ?? base.gap,
            chipPad: chipPad ?? base.chipPad,
          );
    if (estimateVerbWrapLines(
          verbs: verbs,
          fontSize: fs,
          dens: dens,
          wrapWidth: wrapWidth,
          textScaler: textScaler,
        ) <=
        maxLines) {
      return fs;
    }
  }
  return minFs;
}

class VerbMatchScore {
  const VerbMatchScore({required this.rank, required this.ranges});

  final int rank;
  final List<(int, int)> ranges;
}

/// Whole-label prefix, any-word prefix, or initials skipping filler words.
VerbMatchScore? scoreVerbMatch(String label, String query) {
  final s = query.trim().toLowerCase();
  if (s.isEmpty) return null;
  final lo = label.toLowerCase();
  final words = lo.split(RegExp(r'\s+'));
  if (lo.startsWith(s)) {
    return VerbMatchScore(rank: 0, ranges: [(0, s.length)]);
  }
  var p = 0;
  for (final w in words) {
    if (w.startsWith(s)) {
      return VerbMatchScore(rank: 1, ranges: [(p, s.length)]);
    }
    p += w.length + 1;
  }
  if (s.length > 1) {
    final hl = <(int, int)>[];
    var j = 0;
    p = 0;
    for (final w in words) {
      if (j < s.length &&
          !_kFiller.contains(w) &&
          w.isNotEmpty &&
          w[0] == s[j]) {
        hl.add((p, 1));
        j++;
      }
      p += w.length + 1;
    }
    if (j == s.length) return VerbMatchScore(rank: 2, ranges: hl);
  }
  return null;
}

class _UndoSnap {
  _UndoSnap({
    required this.selectedVerb,
    required this.history,
    required this.burstMemory,
    required this.hadSelected,
  });

  final String? selectedVerb;
  final List<String> history;
  final String? burstMemory;
  final bool hadSelected;
}

/// Scrollable Verb Index body (Quick verbs + letter / category rows).
class VerbIndexPanel extends StatefulWidget {
  const VerbIndexPanel({
    super.key,
    required this.controller,
    required this.filterController,
    required this.filterFocusNode,
    required this.tokens,
    required this.onVerbArmed,
    required this.onToggleFavorite,
    this.onAddCustom,
    this.onMatchCountChanged,
  });

  final CaptionV2Controller controller;
  final TextEditingController filterController;
  final FocusNode filterFocusNode;
  final FfTokens tokens;
  final ValueChanged<EffectiveVerb> onVerbArmed;
  final Future<void> Function(String key) onToggleFavorite;
  final ValueChanged<String>? onAddCustom;
  final ValueChanged<int>? onMatchCountChanged;

  @override
  State<VerbIndexPanel> createState() => VerbIndexPanelState();
}

class VerbIndexPanelState extends State<VerbIndexPanel> {
  /// Fit snaps to the chosen size. Skip the chip/letter tween for that frame.
  static bool suppressMotion = false;
  final _scroll = ScrollController();
  final _listKey = GlobalKey();
  final _verbKeys = <String, GlobalKey>{};
  final _pressing = <String>{};

  String? _hoveredKey;
  String? _hoveredGroup;
  String? _focusKey;

  /// Index always lays letter rows out full width; two columns live in A–Z.
  bool get _columnsActive => false;

  bool _keyboardMode = false;
  bool _cmdHeld = false;
  bool _altHints = false;
  bool _shortcutsOpen = false;
  String _altBuf = '';

  Rect? _pillRect;
  bool _pillVisible = false;
  bool _pillSnap = false;

  List<String> _matchKeys = [];
  Map<String, VerbMatchScore> _scores = {};

  _UndoSnap? _undo;
  Timer? _holdTimer;
  int _dotsTick = 0;
  double? _lastFs;
  VerbIndexFilterMode? _lastFilterMode;
  bool _lastHideOthers = false;
  bool _dotsScheduled = false;
  bool _canScrollDown = false;

  // Game timing: verbs that don't fit leave the list (fade, then the rest
  // glide to their new spots).
  Set<String> _timingHidden = {};
  Set<String> _timingAppearing = {};
  Map<String, Rect> _morphFrom = const {};
  int _morphEpoch = 0;
  List<_MorphGhost> _ghosts = const [];
  Timer? _ghostTimer;
  List<String> _shownGroupIds = const [];

  CaptionV2Controller get c => widget.controller;

  Size? _lastWindowSize;
  Size? _lastListSize;
  bool _fitScheduled = false;

  /// How far the unscaled index runs past its box (0 when it fits).
  /// Reported by [_ScaleToFitHeight] so Fit can shrink type to match.
  double _fitOverflow = 0;
  double _fitScale = 1;
  String? _lastContentSig;

  /// Narrowest unscaled width that keeps the longest verb on one line in
  /// the current arrangement.
  double _minIndexWidth(VerbIndexDensityMetrics dens) {
    // Measure text, not chip boxes: a clipped chip reports its clipped width.
    final style = _verbIndexTextStyle(
      fontSize: c.verbIndexFontSize,
      color: _kVerbInk,
      thinFace: true,
    );
    final scaler = MediaQuery.textScalerOf(context);
    var longest = 0.0;
    for (final v in _allVerbs()) {
      final tp = TextPainter(
        text: TextSpan(text: v.label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      longest = math.max(longest, tp.width + dens.chipPad * 2 + 2);
      tp.dispose();
    }
    if (longest <= 0) return 0;
    if (c.verbIndexSortByCategory) return longest + 16;
    if (_columnsActive) {
      final column =
          longest + _kCompactLetterColW + _kLetterColGap + _kCompactRightPad;
      return column * 2 + _kColumnGap;
    }
    return longest + _kLetterColW + _kLetterColGap + 8;
  }

  void _onFitReport(double overflow, double scale) {
    final changed = (overflow - _fitOverflow).abs() > 0.5 ||
        (scale - _fitScale).abs() > 0.005;
    _fitOverflow = overflow;
    _fitScale = scale;
    if (changed && overflow > 0.5) _scheduleFitToBox();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final window = MediaQuery.sizeOf(context);
    final changed = _lastWindowSize != null && _lastWindowSize != window;
    _lastWindowSize = window;
    if (!changed) return;
    _scheduleFitToBox();
  }

  void _scheduleFitToBox() {
    if (_fitScheduled) return;
    _fitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitScheduled = false;
      if (mounted) fitToBox();
    });
  }

  void _onListSizeMaybeChanged(Size size) {
    if (_lastListSize != null &&
        (_lastListSize!.width - size.width).abs() < 0.5 &&
        (_lastListSize!.height - size.height).abs() < 0.5) {
      return;
    }
    final first = _lastListSize == null;
    _lastListSize = size;
    // Initial layout already fits via [_fitWhenReady]; only re-fit on change.
    if (!first) _scheduleFitToBox();
  }

  @override
  void initState() {
    super.initState();
    c.verbIndexPanelsShown++;
    _timingHidden = _timingBlockedNow();
    _focusPath = c.currentPath;
    c.addListener(_onTimingMaybeChanged);
    widget.filterController.addListener(_onFilterChanged);
    _scroll.addListener(_onScroll);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyBurstPrefocus();
      _recomputeMatches();
      _fitWhenReady();
    });
  }

  @override
  void dispose() {
    // Its hover / focus preview goes with it (no notify while unmounting).
    if (--c.verbIndexPanelsShown <= 0) {
      c.verbIndexPanelsShown = 0;
      c.verbGhostPreview = null;
    }
    c.removeListener(_onTimingMaybeChanged);
    _ghostTimer?.cancel();
    widget.filterController.removeListener(_onFilterChanged);
    _scroll.removeListener(_onScroll);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _scroll.dispose();
    _holdTimer?.cancel();
    super.dispose();
  }

  void _onScroll() {
    final key = _hoveredKey ?? (_keyboardMode ? _focusKey : null);
    if (key != null) _movePillTo(key);
    _updateScrollFade();
  }

  void _updateScrollFade() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final next =
        pos.maxScrollExtent > 2 && pos.pixels < pos.maxScrollExtent - 2;
    if (next != _canScrollDown) {
      setState(() => _canScrollDown = next);
    }
  }

  /// Largest type that still fills the list box without scrolling.
  ///
  /// Chosen in 0.1px steps from the current chip widths and the gap under
  /// the last row, then applied once.
  Future<void> fitToBox() async {
    if (!_scroll.hasClients || !mounted) return;
    final size = _fitSizeFromChips();
    if (size == null) return;
    // Remember Fit so aA stepping can return to this size.
    c.rememberVerbIndexFitFontSize(size);
    if ((size - c.verbIndexFontSize).abs() < 0.05) return;
    VerbIndexPanelState.suppressMotion = true;
    try {
      await c.setVerbIndexFontSize(size);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      await WidgetsBinding.instance.endOfFrame;
      VerbIndexPanelState.suppressMotion = false;
      if (mounted) setState(() {});
    }
  }

  void _fitWhenReady({int attempt = 0}) {
    if (!mounted) return;
    if (!_scroll.hasClients || _visualGap() == null) {
      if (attempt < 8) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fitWhenReady(attempt: attempt + 1),
        );
      }
      return;
    }
    fitToBox();
  }

  /// Largest 0.1px size that still fits. Null when the list is not laid out.
  /// [budgetOnly] returns the height budget (from the current layout) instead
  /// of a size; pass it back as [budget] to fit a list that is about to change.
  double? _fitSizeFromChips({double? budget, bool budgetOnly = false}) {
    final viewport = _scroll.position.viewportDimension;
    final listBox = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.hasSize || viewport <= 0) return null;
    final contentW =
        (listBox.size.width - _kListSidePad * 2).clamp(1.0, listBox.size.width);
    final verbs = _allVerbs();
    final groups = c.verbIndexSortByCategory
        ? _categoryGroups(verbs)
        : _letterGroups(verbs);
    if (groups.isEmpty) return null;
    final widths = <String, double>{};
    for (final verb in verbs) {
      final box =
          _keyFor(verb.key).currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.size.width > 0) {
        widths[verb.key] = box.size.width;
      }
    }
    final scaler = MediaQuery.textScalerOf(context);
    final fromFont = c.verbIndexFontSize;
    double simulate(double fontSize) => _estimateIndexListHeight(
          fontSize: fontSize,
          contentWidth: contentW,
          groups: groups,
          categoryMode: c.verbIndexSortByCategory,
          textScaler: scaler,
          measuredWidths: widths,
          measuredFont: fromFont,
        );
    final gap = _visualGap();
    if (gap == null) return null;
    final nowH = simulate(fromFont);
    final overflow = math.max(_scroll.position.maxScrollExtent, _fitOverflow);
    // Keep a cushion under the last letter so W / last chips never kiss
    // or clip under CUSTOM on short windows.
    const safety = 4.0;
    // A positive gap is empty space to grow into. Once the list scrolls,
    // it is too tall by [overflow]; ignoring that kept Fit from shrinking.
    final double fitBudget;
    if (budget != null) {
      fitBudget = budget;
    } else if (overflow > 1 && nowH > 1) {
      final real = viewport + overflow;
      fitBudget = viewport * nowH / real - safety;
    } else {
      fitBudget = nowH + gap - safety;
    }
    if (budgetOnly) return fitBudget;
    const min = CaptionV2Controller.verbIndexFontSizeMin;
    // Grow into spare room only modestly — never billboard-size type.
    const max = CaptionV2Controller.verbIndexFitFontSizeMax;
    final steps = ((max - min) * 10).round();
    for (var i = steps; i >= 0; i--) {
      final size = min + i / 10.0;
      if (simulate(size) <= fitBudget + 0.5) {
        // Grow into the empty space under the last letter so the box fills
        // instead of leaving a dead gap above CUSTOM. aA can still nudge.
        return size;
      }
    }
    return min;
  }

  /// Pixels between the last verb row and the bottom of the list.
  /// Negative when that row hangs past the box.
  double? _visualGap() {
    final listBox = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.hasSize) return null;
    final listBottom = listBox.localToGlobal(Offset(0, listBox.size.height)).dy;
    double? chipBottom;
    for (final verb in _allVerbs()) {
      final box =
          _keyFor(verb.key).currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      if (chipBottom == null || bottom > chipBottom) chipBottom = bottom;
    }
    if (chipBottom == null) return null;
    // Chip sits [pad] above the row's bottom edge.
    return listBottom -
        chipBottom -
        VerbIndexDensityMetrics.from(c.verbIndexFontSize).pad;
  }

  double _estimateIndexListHeight({
    required double fontSize,
    required double contentWidth,
    required List<(String, List<EffectiveVerb>)> groups,
    required bool categoryMode,
    required TextScaler textScaler,
    Map<String, double>? measuredWidths,
    double measuredFont = 0,
  }) {
    final dens = VerbIndexDensityMetrics.from(fontSize);
    final columns = verbLetterBandColumns(
      groups,
      columnCount: _columnsActive ? 2 : 1,
    );
    final colGap = columns.length > 1 ? _kColumnGap : 0.0;
    final colW = columns.length > 1
        ? (contentWidth - colGap) / columns.length
        : contentWidth;

    double columnHeight(List<(String, List<EffectiveVerb>)> col) {
      var h = 0.0;
      for (var i = 0; i < col.length; i++) {
        h += _estimateIndexGroupHeight(
          verbs: col[i].$2,
          fontSize: fontSize,
          dens: dens,
          columnWidth: colW,
          categoryMode: categoryMode,
          textScaler: textScaler,
          measuredWidths: measuredWidths,
          measuredFont: measuredFont,
        );
        if (i < col.length - 1) h += 1;
      }
      return h;
    }

    var h = 0.0;
    for (final col in columns) {
      h = math.max(h, columnHeight(col));
    }
    return h + _kListBottomPad; // ListView bottom padding
  }

  double _estimateIndexGroupHeight({
    required List<EffectiveVerb> verbs,
    required double fontSize,
    required VerbIndexDensityMetrics dens,
    required double columnWidth,
    required bool categoryMode,
    required TextScaler textScaler,
    Map<String, double>? measuredWidths,
    double measuredFont = 0,
  }) {
    final verticalPad = dens.pad * 2;
    // Match letter-row padding: 0 left + 8 right (category keeps 8).
    final compact = _columnsActive && !categoryMode;
    final sidePad = compact ? _kCompactRightPad : 8.0;
    var wrapW = columnWidth - sidePad;
    var headerH = 0.0;
    if (categoryMode) {
      headerH = 3 + _categoryHeadSize(fontSize) * 1.6;
    } else {
      wrapW -= (compact ? _kCompactLetterColW : _kLetterColW) + _kLetterColGap;
    }
    if (wrapW < 1) wrapW = 1;
    final lines = _estimateVerbWrapLines(
      verbs: verbs,
      fontSize: fontSize,
      dens: dens,
      wrapWidth: wrapW,
      textScaler: textScaler,
      measuredWidths: measuredWidths,
      measuredFont: measuredFont,
    );
    return verticalPad + headerH + lines * dens.lineHeight;
  }

  int _estimateVerbWrapLines({
    required List<EffectiveVerb> verbs,
    required double fontSize,
    required VerbIndexDensityMetrics dens,
    required double wrapWidth,
    required TextScaler textScaler,
    Map<String, double>? measuredWidths,
    double measuredFont = 0,
  }) {
    if (verbs.isEmpty) return 1;
    // Prefer live chip widths when Fit is iterating font sizes.
    if (measuredWidths == null || measuredFont <= 0) {
      return estimateVerbWrapLines(
        verbs: verbs,
        fontSize: fontSize,
        dens: dens,
        wrapWidth: wrapWidth,
        textScaler: textScaler,
      );
    }
    final style = _verbIndexTextStyle(
      fontSize: fontSize,
      color: _kVerbInk,
      thinFace: true,
    );
    var lines = 1;
    var x = 0.0;
    final chrome = dens.chipPad * 2 + 2;
    for (var i = 0; i < verbs.length; i++) {
      final measured = measuredWidths[verbs[i].key];
      final double chipW;
      if (measured != null) {
        final textW = math.max(0.0, measured - chrome);
        chipW = textW * (fontSize / measuredFont) + chrome;
      } else {
        final painter = TextPainter(
          text: TextSpan(text: verbs[i].label, style: style),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
          maxLines: 1,
        )..layout();
        chipW = painter.width + chrome;
      }
      if (i == 0) {
        x = chipW;
        continue;
      }
      final next = x + dens.wrapSpacing + chipW;
      if (next > wrapWidth + 0.5) {
        lines++;
        x = chipW;
      } else {
        x = next;
      }
    }
    return lines;
  }

  @override
  void didUpdateWidget(covariant VerbIndexPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterController != widget.filterController) {
      oldWidget.filterController.removeListener(_onFilterChanged);
      widget.filterController.addListener(_onFilterChanged);
    }
  }

  GlobalKey _keyFor(String id) => _verbKeys.putIfAbsent(id, GlobalKey.new);

  void _onFilterChanged() {
    _recomputeMatches();
    setState(() {});
  }

  void _recomputeMatches() {
    final q = widget.filterController.text.trim().toLowerCase();
    final scores = <String, VerbMatchScore>{};
    final matches = <(String, int)>[];
    for (final verb in _allVerbs()) {
      if (q.isEmpty) continue;
      final score = scoreVerbMatch(verb.label, q);
      if (score == null) continue;
      scores[verb.key] = score;
      matches.add((verb.key, score.rank));
    }
    matches.sort((a, b) {
      final byRank = a.$2.compareTo(b.$2);
      if (byRank != 0) return byRank;
      return a.$1.compareTo(b.$1);
    });
    _scores = scores;
    _matchKeys = [for (final m in matches) m.$1];
    widget.onMatchCountChanged?.call(q.isEmpty ? 0 : _matchKeys.length);

    if (q.isEmpty) {
      c.setVerbGhostPreview(null);
      if (_focusKey != null && !_keyboardMode) {
        // Keep selection highlight; clear ephemeral focus unless burst hold.
      }
    } else if (_matchKeys.isNotEmpty) {
      _setFocus(_matchKeys.first, keyboard: true);
    } else {
      _setFocus(null, keyboard: false);
      c.setVerbGhostPreview(null);
    }
  }

  Set<String> _timingBlockedNow() => {
        for (final list in c.verbDefinitionsByCategory.values)
          for (final verb in list)
            if (!c.verbFitsTiming(verb.key)) verb.key,
      };

  /// Where every laid-out chip and row letter sits now (global).
  Map<String, Rect> _chipRects() {
    final out = <String, Rect>{};
    for (final e in _verbKeys.entries) {
      final box = e.value.currentContext?.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        final tl = box.localToGlobal(Offset.zero);
        final br = box.localToGlobal(box.size.bottomRight(Offset.zero));
        out[e.key] = Rect.fromPoints(tl, br);
      }
    }
    return out;
  }

  EffectiveVerb? _verbByKey(String key) {
    for (final list in c.verbDefinitionsByCategory.values) {
      for (final verb in list) {
        if (verb.key == key) return verb;
      }
    }
    return null;
  }

  String? _focusPath;

  /// A new photo starts clean: the verb picked on the last photo must not
  /// stay lit here. A burst's remembered verb is the one exception.
  void _dropFocusOnNewPhoto() {
    final path = c.currentPath;
    if (path == _focusPath) return;
    _focusPath = path;
    final key = _focusKey;
    if (key == null || key == c.selectedVerb || key == c.burstMemoryVerb) {
      return;
    }
    if (widget.filterController.text.trim().isNotEmpty) return;
    setState(() {
      _focusKey = null;
      _keyboardMode = false;
      _pillVisible = false;
      _pillRect = null;
    });
  }

  /// Game timing changed: in one motion, verbs that don't fit dissolve where
  /// they stand while the rest glide (and resize) into the new order.
  void _onTimingMaybeChanged() {
    if (!mounted) return;
    _dropFocusOnNewPhoto();
    final blocked = _timingBlockedNow();
    if (blocked.length == _timingHidden.length &&
        blocked.containsAll(_timingHidden)) {
      return;
    }
    final leaving = blocked.difference(_timingHidden);
    final arriving = _timingHidden.difference(blocked);
    final before = _chipRects();
    final oldGroups = _shownGroupIds;
    final listBox = _listKey.currentContext?.findRenderObject();
    // Height the list has now, so the shorter / longer list fits it too.
    final budget = _fitSizeFromChips(budgetOnly: true);
    final pillKey = _hoveredKey ?? (_keyboardMode ? _focusKey : null);
    if (pillKey != null && leaving.contains(pillKey)) {
      if (_focusKey == pillKey) _focusKey = null;
      if (_hoveredKey == pillKey) _hoveredKey = null;
      _movePillTo(null);
    }
    _timingHidden = blocked;

    final verbs = _allVerbs();
    final newGroups = (c.verbIndexSortByCategory
            ? _categoryGroups(verbs)
            : _letterGroups(verbs))
        .map((g) => g.$1)
        .toSet();

    final ghosts = <_MorphGhost>[];
    if (listBox is RenderBox && listBox.attached) {
      final origin = listBox.localToGlobal(Offset.zero);
      final fs = c.verbIndexFontSize;
      final dens = VerbIndexDensityMetrics.from(fs);
      for (final key in leaving) {
        final r = before[key];
        final verb = _verbByKey(key);
        if (r == null || verb == null) continue;
        ghosts.add(_MorphGhost(
          rect: r.shift(-origin),
          label: verb.label,
          fs: fs,
          chipPad: dens.chipPad,
        ));
      }
      for (final id in oldGroups) {
        if (newGroups.contains(id)) continue;
        final r = before[_groupMorphId(id)];
        if (r == null) continue;
        ghosts.add(_MorphGhost(
          rect: r.shift(-origin),
          label: id,
          fs: fs,
          chipPad: 0,
          letter: !c.verbIndexSortByCategory,
          lineHeight: dens.lineHeight,
        ));
      }
    }

    // Pick the new Fit size now so the type changes size inside the same
    // motion (not as a snap after it).
    final fit = budget == null ? null : _fitSizeFromChips(budget: budget);
    _lastContentSig = null;

    final appearing = <String>{
      ...arriving,
      for (final id in newGroups)
        if (!oldGroups.contains(id)) _groupMorphId(id),
    };
    setState(() {
      _morphFrom = before;
      _timingAppearing = appearing;
      _morphEpoch++;
      _ghosts = ghosts;
    });
    _ghostTimer?.cancel();
    _ghostTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      setState(() => _ghosts = const []);
      final k = _hoveredKey ?? (_keyboardMode ? _focusKey : null);
      if (k != null) _movePillTo(k);
    });
    if (fit != null) {
      c.rememberVerbIndexFitFontSize(fit);
      VerbIndexPanelState.suppressMotion = true;
      c.setVerbIndexFontSize(fit);
      WidgetsBinding.instance.endOfFrame.then((_) {
        VerbIndexPanelState.suppressMotion = false;
      });
    }
  }

  List<EffectiveVerb> _allVerbs({bool applyHideOthers = true}) {
    final byKey = <String, EffectiveVerb>{};
    for (final entry in c.verbDefinitionsByCategory.entries) {
      if (entry.key == 'Favorites' || entry.key == 'All') continue;
      for (final verb in entry.value) {
        byKey.putIfAbsent(verb.key, () => verb);
      }
    }
    // Ensure All catalog members are present.
    for (final verb
        in c.verbDefinitionsByCategory['All'] ?? const <EffectiveVerb>[]) {
      byKey.putIfAbsent(verb.key, () => verb);
    }
    var list = [
      for (final verb in byKey.values)
        if (!_timingHidden.contains(verb.key)) verb,
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    // Faves (star): hide non-favorites entirely.
    if (applyHideOthers && c.verbIndexFilterMode == VerbIndexFilterMode.faves) {
      list = [
        for (final verb in list)
          if (_verbMatchesFilter(verb)) verb,
      ];
    }
    return list;
  }

  bool _verbMatchesFilter(EffectiveVerb verb) {
    switch (c.verbIndexFilterMode) {
      case VerbIndexFilterMode.faves:
        return verb.isFavorite;
      case VerbIndexFilterMode.mostUsed:
        return c.verbMostUsedTier(verb.key) > 0;
      case VerbIndexFilterMode.all:
        return true;
    }
  }

  List<(String, List<EffectiveVerb>)> _letterGroups(List<EffectiveVerb> verbs) {
    return verbLetterBands(verbs)
        .map((band) => (band.$1, band.$2))
        .toList(growable: false);
  }

  List<(String, List<EffectiveVerb>)> _categoryGroups(
    List<EffectiveVerb> verbs,
  ) {
    // Use the sport catalog's real categories (same order as the verb accordion).
    final out = <(String, List<EffectiveVerb>)>[];
    final byCat = <String, List<EffectiveVerb>>{};
    final other = <EffectiveVerb>[];
    final order = verbCategoriesForDisplay(c.verbCategories)
        .where((name) => name != 'Favorites' && name != 'All')
        .toList();
    for (final verb in verbs) {
      final cat = verb.category;
      if (verb.isCustom || cat.isEmpty || cat == 'Favorites' || cat == 'All') {
        other.add(verb);
        continue;
      }
      (byCat[cat] ??= <EffectiveVerb>[]).add(verb);
    }
    for (final name in order) {
      final list = byCat.remove(name);
      if (list == null || list.isEmpty) continue;
      list.sort(
        (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
      );
      out.add((name, list));
    }
    for (final entry in byCat.entries) {
      entry.value.sort(
        (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
      );
      out.add((entry.key, entry.value));
    }
    if (other.isNotEmpty) {
      other.sort(
        (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
      );
      out.add(('Other', other));
    }
    return out;
  }

  String _homeCode(int index) {
    final a = _kHomeRow[index ~/ _kHomeRow.length % _kHomeRow.length];
    final b = _kHomeRow[index % _kHomeRow.length];
    return '$a$b';
  }

  void _applyBurstPrefocus() {
    final key = c.burstMemoryVerb;
    if (key == null) return;
    if (c.selectedVerb != null && c.selectedVerb != key) return;
    final verb = c.verbDefinition(key);
    if (verb == null) return;
    _setFocus(key, keyboard: true);
    c.setVerbGhostPreview(verb.label);
  }

  void _setFocus(String? key, {required bool keyboard}) {
    setState(() {
      _focusKey = key;
      _keyboardMode = keyboard && key != null;
    });
    if (key != null && widget.filterController.text.trim().isNotEmpty) {
      final verb = c.verbDefinition(key);
      c.setVerbGhostPreview(verb?.label);
    } else if (widget.filterController.text.trim().isEmpty &&
        key != null &&
        key == c.burstMemoryVerb) {
      final verb = c.verbDefinition(key);
      c.setVerbGhostPreview(verb?.label);
    } else if (widget.filterController.text.trim().isEmpty) {
      // Don't clear burst ghost unless focus cleared.
      if (key == null && c.burstMemoryVerb == null) {
        c.setVerbGhostPreview(null);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _movePillTo(key);
      _ensureVisible(key);
    });
  }

  Size? _pillListSize;

  /// The window was resized and the verbs reflowed: put the highlight back
  /// on its verb at once, rather than leaving it where the verb used to be.
  void _pillFollowsResize(Size size) {
    final before = _pillListSize;
    _pillListSize = size;
    if (before == null || before == size || !_pillVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pillVisible) return;
      final key = _focusKey;
      if (key == null || _keyFor(key).currentContext == null) {
        _movePillTo(null);
        return;
      }
      _movePillTo(key);
      setState(() => _pillSnap = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _pillSnap = false);
      });
    });
  }

  void _movePillTo(String? key) {
    if (key == null) {
      if (_pillVisible) {
        setState(() {
          _pillVisible = false;
          _pillRect = null;
        });
      }
      return;
    }
    final ctx = _keyFor(key).currentContext;
    final listCtx = _listKey.currentContext;
    if (ctx == null || listCtx == null) return;
    final verbBox = ctx.findRenderObject() as RenderBox?;
    final listBox = listCtx.findRenderObject() as RenderBox?;
    if (verbBox == null || listBox == null || !verbBox.hasSize) return;
    // Through any scale-to-fit transform, so the pill matches what's drawn.
    final next = MatrixUtils.transformRect(
      verbBox.getTransformTo(listBox),
      Offset.zero & verbBox.size,
    );
    final fresh = !_pillVisible;
    setState(() {
      _pillSnap = fresh;
      _pillVisible = true;
      _pillRect = next;
    });
    if (fresh) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _pillSnap = false);
      });
    }
  }

  void _ensureVisible(String? key) {
    if (key == null || !_scroll.hasClients) return;
    final ctx = _keyFor(key).currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.15,
      duration: const Duration(milliseconds: 180),
      curve: _kEase,
    );
  }

  void _scheduleDots({bool force = false}) {
    final fs = c.verbIndexFontSize;
    final filter = c.verbIndexFilterMode;
    final hide = c.verbIndexHideOthers;
    final changed =
        _lastFs != fs || _lastFilterMode != filter || _lastHideOthers != hide;
    if (!force && !changed) return;
    _lastFs = fs;
    _lastFilterMode = filter;
    _lastHideOthers = hide;
    if (_dotsScheduled) return;
    _dotsScheduled = true;
    final snap = VerbIndexPanelState.suppressMotion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dotsScheduled = false;
      if (!mounted) return;
      setState(() => _dotsTick++);
      if (snap) return;
      Future<void>.delayed(_kUiMs, () {
        if (mounted) setState(() => _dotsTick++);
      });
    });
  }

  Future<void> _showVerbContextMenu(
    EffectiveVerb verb,
    Offset globalPosition,
  ) async {
    final action = await _showVerbIndexContextMenu(
      context: context,
      globalPosition: globalPosition,
      verbLabel: verb.label,
      isFavorite: verb.isFavorite,
      isPinned: c.isVerbPinned(verb.key),
      isQuick: c.isQuickVerb(verb.key),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'favorite':
        await widget.onToggleFavorite(verb.key);
        break;
      case 'quick':
        await c.toggleQuickVerb(verb.key);
        break;
      case 'pin':
        c.toggleVerbPin(verb.key, fromMenu: true);
        break;
      case 'edit':
        await showCaptionV2VerbEditor(context, c, verb.key);
        break;
    }
  }

  Future<void> _openQuickVerbPicker() async {
    final verbs = List<EffectiveVerb>.from(_allVerbs(applyHideOthers: false))
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final result = await showDialog<Object?>(
      context: context,
      builder: (dialogContext) {
        return _QuickVerbPickerDialog(
          verbs: verbs,
          isQuick: c.isQuickVerb,
          canAddMore: () =>
              c.quickVerbKeys.length < CaptionV2Controller.quickVerbLimit,
          onToggle: (key) => c.toggleQuickVerb(key),
        );
      },
    );
    if (!mounted) return;
    if (result == 'wheelCategories') {
      await _openWheelCategoriesEditor();
    }
    if (mounted) setState(() {});
  }

  Future<void> _openWheelCategoriesEditor() async {
    var cats = List<WheelCategory>.from(
      c.wheelCategories.isEmpty
          ? defaultWheelCategoriesForSport(
              c.sport,
              quickVerbKeys: c.quickVerbKeys,
            )
          : c.wheelCategories,
    );
    final saved = await showDialog<List<WheelCategory>>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              backgroundColor: FfTokens.nocturneSf,
              title: const Text('Wheel categories'),
              content: SizedBox(
                width: 360,
                height: 380,
                child: ReorderableListView.builder(
                  itemCount: cats.length,
                  onReorder: (from, to) {
                    setLocal(() {
                      var t = to;
                      if (from < t) t -= 1;
                      final item = cats.removeAt(from);
                      cats.insert(t, item);
                    });
                  },
                  itemBuilder: (context, i) {
                    final cat = cats[i];
                    return ListTile(
                      key: ValueKey(cat.id),
                      dense: true,
                      title: Text(cat.name),
                      subtitle: Text(
                        '${cat.verbKeys.length}/8 verbs · ${cat.situation.name}',
                      ),
                      trailing: const Icon(Icons.drag_handle, size: 16),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, cats),
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
    if (saved != null) {
      await c.saveWheelCategories(saved);
    }
  }

  void _writeSuggestedCaption(CaptionV2Controller c) {
    final before = c.writeSuggestedCaption();
    if (before == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showTopSnackBar(
      SnackBar(
        content: const Text('Caption written from suggestions'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => c.restoreCaptionUndoSnapshot(before),
        ),
      ),
    );
  }

  Future<void> _pick(EffectiveVerb verb, {Offset? origin}) async {
    // Header 📌 pin mode: this tap pins instead of picking.
    if (c.consumePinModeVerb(verb.key)) return;
    _undo = _UndoSnap(
      selectedVerb: c.selectedVerb,
      history: List<String>.from(c.verbIndexHistory),
      burstMemory: c.burstMemoryVerb,
      hadSelected: c.selectedVerb != null,
    );
    setState(() => _pressing.add(verb.key));
    Future<void>.delayed(_kUiMs, () {
      if (mounted) setState(() => _pressing.remove(verb.key));
    });

    // History updates on save/FTP only — selecting must not reorder History.
    c.selectVerb(verb.key);
    widget.onVerbArmed(verb);

    widget.filterController.clear();
    widget.filterFocusNode.unfocus();
    _recomputeMatches();
    _setFocus(verb.key, keyboard: false);
    _holdTimer?.cancel();
    _holdTimer = Timer(_kHoldMs, () {
      if (!mounted) return;
      if (_hoveredKey == null && !_keyboardMode) {
        _movePillTo(null);
      }
    });
  }

  void _undoPick() {
    final snap = _undo;
    if (snap == null) return;
    _undo = null;
    if (snap.selectedVerb != null) {
      c.selectVerb(snap.selectedVerb!);
    } else {
      c.clearSelectedVerbOnly();
    }
    c.restoreVerbIndexHistory(snap.history);
    c.burstMemoryVerb = snap.burstMemory;
    setState(() {});
  }

  bool _onHardwareKey(KeyEvent event) {
    final isDown = event is KeyDownEvent;
    final isUp = event is KeyUpEvent;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight ||
        key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight) {
      final held = HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed;
      if (held != _cmdHeld) setState(() => _cmdHeld = held);
    }
    if (key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight) {
      if (isDown) {
        setState(() {
          _altHints = true;
          _altBuf = '';
        });
      }
      if (isUp) {
        setState(() {
          _altHints = false;
          _altBuf = '';
        });
      }
    }

    if (!isDown) return false;

    // Custom verb (and any other text field) is not the verb search.
    if (captionV2FocusIsEditable() && !widget.filterFocusNode.hasFocus) {
      return false;
    }

    final meta = HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;
    final alt = HardwareKeyboard.instance.isAltPressed;

    if (meta && key == LogicalKeyboardKey.keyZ) {
      if (_undo != null) {
        _undoPick();
        return true;
      }
    }

    // F toggles All ↔ Faves (not while the search field is focused).
    if (!meta &&
        !alt &&
        !HardwareKeyboard.instance.isShiftPressed &&
        key == LogicalKeyboardKey.keyF &&
        !widget.filterFocusNode.hasFocus) {
      c.noteShortcutUsed(ShortcutTip.verbFaves);
      unawaited(c.cycleVerbIndexFilterMode());
      return true;
    }

    if (meta && !_altHints) {
      final digit = _digitFor(key);
      if (digit != null) {
        final favs = _favoriteVerbs();
        if (digit >= 1 && digit <= favs.length && digit <= 9) {
          unawaited(_pick(favs[digit - 1]));
          return true;
        }
      }
    }

    if (key == LogicalKeyboardKey.slash &&
        HardwareKeyboard.instance.isShiftPressed &&
        widget.filterController.text.isEmpty) {
      setState(() => _shortcutsOpen = !_shortcutsOpen);
      return true;
    }

    if (_shortcutsOpen && key == LogicalKeyboardKey.escape) {
      setState(() => _shortcutsOpen = false);
      return true;
    }

    if (alt) {
      final letter = _letterFromCode(event);
      if (letter != null) {
        _altBuf += letter;
        final verbs = _allVerbs();
        final codes = {
          for (var i = 0; i < verbs.length; i++) verbs[i].key: _homeCode(i),
        };
        final hit = codes.entries.where((e) => e.value == _altBuf);
        if (hit.isNotEmpty) {
          final verb = c.verbDefinition(hit.first.key);
          _altBuf = '';
          if (verb != null) unawaited(_pick(verb));
        } else if (_altBuf.length >= 2) {
          _altBuf = '';
        }
        setState(() {});
        return true;
      }
    }

    // Typing anywhere focuses search (letters only, no modifiers).
    if (!meta &&
        !alt &&
        widget.filterFocusNode.canRequestFocus &&
        !widget.filterFocusNode.hasFocus) {
      final ch = event.character;
      if (ch != null && RegExp(r'^[a-zA-Z]$').hasMatch(ch)) {
        widget.filterFocusNode.requestFocus();
      }
    }

    return false;
  }

  String? _letterFromCode(KeyEvent event) {
    // Prefer physical/logical Key* so Option doesn't produce special chars.
    final keyId = event.logicalKey.keyId;
    final map = <int, String>{
      LogicalKeyboardKey.keyA.keyId: 'a',
      LogicalKeyboardKey.keyS.keyId: 's',
      LogicalKeyboardKey.keyD.keyId: 'd',
      LogicalKeyboardKey.keyF.keyId: 'f',
      LogicalKeyboardKey.keyJ.keyId: 'j',
      LogicalKeyboardKey.keyK.keyId: 'k',
      LogicalKeyboardKey.keyL.keyId: 'l',
      LogicalKeyboardKey.keyG.keyId: 'g',
      LogicalKeyboardKey.keyH.keyId: 'h',
      LogicalKeyboardKey.keyQ.keyId: 'q',
      LogicalKeyboardKey.keyW.keyId: 'w',
      LogicalKeyboardKey.keyE.keyId: 'e',
      LogicalKeyboardKey.keyR.keyId: 'r',
      LogicalKeyboardKey.keyT.keyId: 't',
      LogicalKeyboardKey.keyY.keyId: 'y',
      LogicalKeyboardKey.keyU.keyId: 'u',
      LogicalKeyboardKey.keyI.keyId: 'i',
      LogicalKeyboardKey.keyO.keyId: 'o',
      LogicalKeyboardKey.keyP.keyId: 'p',
      LogicalKeyboardKey.keyZ.keyId: 'z',
      LogicalKeyboardKey.keyX.keyId: 'x',
      LogicalKeyboardKey.keyC.keyId: 'c',
      LogicalKeyboardKey.keyV.keyId: 'v',
      LogicalKeyboardKey.keyB.keyId: 'b',
      LogicalKeyboardKey.keyN.keyId: 'n',
      LogicalKeyboardKey.keyM.keyId: 'm',
    };
    return map[keyId];
  }

  int? _digitFor(LogicalKeyboardKey key) {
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
    final i = keys.indexOf(key);
    return i < 0 ? null : i + 1;
  }

  List<EffectiveVerb> _favoriteVerbs() {
    final favs = c.verbDefinitionsByCategory['Favorites'] ?? const [];
    return favs.toList(growable: false);
  }

  List<EffectiveVerb> _quickVerbs() {
    final out = <EffectiveVerb>[];
    for (final key in c.quickVerbKeys) {
      final verb = c.verbDefinition(key);
      if (verb == null) continue;
      out.add(verb);
      if (out.length >= CaptionV2Controller.quickVerbLimit) break;
    }
    out.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return out;
  }

  KeyEventResult onFilterKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final q = widget.filterController.text;
    final searching = q.trim().isNotEmpty;

    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.tab) {
      setState(() => _keyboardMode = true);
    }

    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSpatial(0, 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSpatial(0, -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight &&
        (q.isEmpty ||
            widget.filterController.selection.baseOffset >= q.length)) {
      _moveSpatial(1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft &&
        (q.isEmpty ||
            widget.filterController.selection.baseOffset >= q.length)) {
      _moveSpatial(-1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && _matchKeys.isNotEmpty) {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final i = _matchKeys.indexOf(_focusKey ?? '');
      final next = _matchKeys[
          ((i < 0 ? 0 : i) + (shift ? -1 : 1) + _matchKeys.length) %
              _matchKeys.length];
      _setFocus(next, keyboard: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        final k = _focusKey;
        if (k != null) unawaited(widget.onToggleFavorite(k));
        return KeyEventResult.handled;
      }
      if (_focusKey != null) {
        final verb = c.verbDefinition(_focusKey!);
        if (verb != null) unawaited(_pick(verb));
        return KeyEventResult.handled;
      }
      if (searching && _matchKeys.isEmpty) {
        final raw = q.trim();
        if (raw.isNotEmpty) widget.onAddCustom?.call(raw);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_shortcutsOpen) {
        setState(() => _shortcutsOpen = false);
        return KeyEventResult.handled;
      }
      if (q.isNotEmpty) {
        widget.filterController.clear();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _moveSpatial(int dx, int dy) {
    final poolKeys = widget.filterController.text.trim().isEmpty
        ? [for (final v in _allVerbs()) v.key]
        : List<String>.from(_matchKeys);
    if (poolKeys.isEmpty) return;
    if (_focusKey == null || !poolKeys.contains(_focusKey)) {
      final start = c.selectedVerb != null && poolKeys.contains(c.selectedVerb)
          ? c.selectedVerb!
          : poolKeys.first;
      _setFocus(start, keyboard: true);
      return;
    }
    final curCtx = _keyFor(_focusKey!).currentContext;
    final curBox = curCtx?.findRenderObject() as RenderBox?;
    if (curBox == null) return;
    final cur = curBox.localToGlobal(Offset.zero) & curBox.size;
    final cx = cur.center.dx;
    final cy = cur.center.dy;
    String? best;
    var bestDist = double.infinity;
    for (final key in poolKeys) {
      if (key == _focusKey) continue;
      final box = _keyFor(key).currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      final ddx = r.center.dx - cx;
      final ddy = r.center.dy - cy;
      if (dy != 0) {
        if (ddy.sign != dy || ddy.abs() < 4) continue;
        final d = ddy.abs() * 3 + ddx.abs();
        if (d < bestDist) {
          bestDist = d;
          best = key;
        }
      } else {
        if (ddy.abs() > 4 || ddx.sign != dx) continue;
        final d = ddx.abs();
        if (d < bestDist) {
          bestDist = d;
          best = key;
        }
      }
    }
    if (best == null && dx != 0) {
      final i = poolKeys.indexOf(_focusKey!);
      final ni = i + dx;
      if (ni >= 0 && ni < poolKeys.length) best = poolKeys[ni];
    }
    if (best != null) _setFocus(best, keyboard: true);
  }

  @override
  Widget build(BuildContext context) {
    return _VerbTimingScope(
      controller: c,
      appearing: _timingAppearing,
      morphFrom: _morphFrom,
      epoch: _morphEpoch,
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final fs = c.verbIndexFontSize;
          final dens = VerbIndexDensityMetrics.from(fs);
          final searching = widget.filterController.text.trim().isNotEmpty;
          final verbs = _allVerbs();
          final groups = c.verbIndexSortByCategory
              ? _categoryGroups(verbs)
              : _letterGroups(verbs);
          _shownGroupIds = [for (final g in groups) g.$1];
          final codes = {
            for (var i = 0; i < verbs.length; i++) verbs[i].key: _homeCode(i),
          };
          // Used-this-game dots only; no per-period suggestion row.
          final usage = c.verbUsageThisGame(c.liveTimingTag);
          // Admin "Suggest" mode (title bar) only, while being tested.
          final suggestions = searching || !c.showPhotoVerbSuggestions
              ? const <({EffectiveVerb verb, String reason})>[]
              : c.verbIndexSuggestions();
          final showSuggestions = !searching && c.showPhotoVerbSuggestions;
          final writePicks = showSuggestions ? c.suggestedCaptionPicks() : null;

          _scheduleDots();

          // Re-fit when the set of verbs or grouping changes, not just on resize.
          final sig = '${c.verbIndexSortByCategory}|${c.verbIndexArrange}|'
              '${c.verbIndexFilterMode}|'
              '$searching|${verbs.map((v) => v.label).join('\u0001')}';
          if (_lastContentSig != null && sig != _lastContentSig) {
            _scheduleFitToBox();
          }
          _lastContentSig = sig;

          return PinModeFrame(
            active: c.isPinModeFor(PinModeTarget.verb),
            radius: 10,
            child: Listener(
              onPointerMove: (_) {
                if (_keyboardMode) setState(() => _keyboardMode = false);
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(painter: _NoisePainter()),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showSuggestions)
                        _SuggestedStrip(
                          // Fixed, not [fs]: the list auto-fits to the space
                          // under this strip, so tying the strip to the fitted
                          // size made the two resize each other in a loop.
                          fontSize: _kSuggestedFontSize,
                          suggestions: suggestions,
                          emptyReason: suggestions.isEmpty
                              ? c.photoVerbEmptyReason()
                              : null,
                          writePicks: writePicks,
                          onWrite: () => _writeSuggestedCaption(c),
                          claude: (
                            pick: c.claudePick,
                            verb: c.claudePickVerb,
                            busy: c.claudePickBusy,
                            error: c.claudePickError,
                            sessionTokens: c.claudeSessionTokens,
                            sessionCost: c.claudeSessionCostUsd,
                            sessionCalls: c.claudeSessionCalls,
                          ),
                          onAskClaude: () => unawaited(c.askClaudeForVerb()),
                          onPick: _pick,
                          selectedKey: c.selectedVerb,
                        ),
                      Expanded(
                        child:
                            NotificationListener<SizeChangedLayoutNotification>(
                          onNotification: (_) {
                            _scheduleDots(force: true);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              _updateScrollFade();
                              final box = _listKey.currentContext
                                  ?.findRenderObject() as RenderBox?;
                              if (box != null && box.hasSize) {
                                _onListSizeMaybeChanged(box.size);
                              }
                            });
                            return false;
                          },
                          child: SizeChangedLayoutNotifier(
                            child: RepaintBoundary(
                              key: _listKey,
                              child: MouseRegion(
                                opaque: false,
                                hitTestBehavior: HitTestBehavior.translucent,
                                child: Stack(
                                  children: [
                                    for (final g in _ghosts)
                                      Positioned.fromRect(
                                        key: ObjectKey(g),
                                        rect: g.rect,
                                        child: IgnorePointer(
                                          child: _LeavingGhost(ghost: g),
                                        ),
                                      ),
                                    // Pill behind verbs — keyboard focus only.
                                    if (_pillRect != null && _keyboardMode)
                                      AnimatedPositioned(
                                        duration: _pillSnap
                                            ? Duration.zero
                                            : _kPillMs,
                                        curve: _kEase,
                                        left: _pillRect!.left,
                                        top: _pillRect!.top,
                                        width: _pillRect!.width,
                                        height: _pillRect!.height,
                                        child: IgnorePointer(
                                          child: AnimatedOpacity(
                                            duration: const Duration(
                                                milliseconds: 60),
                                            opacity: _pillVisible ? 1 : 0,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: _kPill,
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: ffAdapt(const Color(
                                                        0x1AE8EEF4)),
                                                    blurRadius: 0,
                                                    spreadRadius: 1,
                                                  ),
                                                  if (_keyboardMode)
                                                    BoxShadow(
                                                      color: FfTokens
                                                          .accentHover
                                                          .withValues(alpha: 1),
                                                      blurRadius: 0,
                                                      spreadRadius: 1.5,
                                                    ),
                                                  if (_keyboardMode)
                                                    BoxShadow(
                                                      color: FfTokens.nocturneAc
                                                          .withValues(
                                                              alpha: 0.20),
                                                      blurRadius: 0,
                                                      spreadRadius: 3,
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    Positioned.fill(
                                      child: LayoutBuilder(
                                        builder: (context, box) {
                                          _pillFollowsResize(box.biggest);
                                          return ScrollConfiguration(
                                            behavior:
                                                ScrollConfiguration.of(context)
                                                    .copyWith(
                                                        scrollbars: false),
                                            child: ListView(
                                              controller: _scroll,
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                _kListSidePad,
                                                8,
                                                _kListSidePad,
                                                _kListBottomPad,
                                              ),
                                              clipBehavior: Clip.none,
                                              children: [
                                                if (searching &&
                                                    _matchKeys.isEmpty)
                                                  _EmptyMatches(
                                                    query: widget
                                                        .filterController.text
                                                        .trim(),
                                                    onAdd: () {
                                                      final raw = widget
                                                          .filterController.text
                                                          .trim();
                                                      if (raw.isNotEmpty) {
                                                        widget.onAddCustom
                                                            ?.call(raw);
                                                      }
                                                    },
                                                  )
                                                else if (verbs.isEmpty &&
                                                    c.verbIndexFilterMode ==
                                                        VerbIndexFilterMode
                                                            .faves)
                                                  Padding(
                                                    padding:
                                                        EdgeInsets.fromLTRB(
                                                      12,
                                                      28,
                                                      12,
                                                      12,
                                                    ),
                                                    child: Text(
                                                      'No favorites yet — right-click a verb to add one',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: TextStyle(
                                                        fontFamily:
                                                            FfTokens.fontFamily,
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color:
                                                            FfTokens.nocturneT3,
                                                      ),
                                                    ),
                                                  )
                                                else if (verbs.isEmpty &&
                                                    c.verbIndexFilterMode ==
                                                        VerbIndexFilterMode
                                                            .mostUsed)
                                                  Padding(
                                                    padding:
                                                        EdgeInsets.fromLTRB(
                                                      12,
                                                      28,
                                                      12,
                                                      12,
                                                    ),
                                                    child: Text(
                                                      'No usage yet — save captions to rank verbs',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: TextStyle(
                                                        fontFamily:
                                                            FfTokens.fontFamily,
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color:
                                                            FfTokens.nocturneT3,
                                                      ),
                                                    ),
                                                  )
                                                else if (verbs.isNotEmpty ||
                                                    searching) ...[
                                                  _ScaleToFitHeight(
                                                    // Box minus ListView top/bottom pad.
                                                    maxHeight: box.maxHeight -
                                                        8 -
                                                        _kListBottomPad,
                                                    onReport: _onFitReport,
                                                    // Verbs top out at the
                                                    // 16px column-title size.
                                                    maxGrow:
                                                        _kVerbMaxShownSize /
                                                            c.verbIndexFontSize,
                                                    minWidth:
                                                        _minIndexWidth(dens),
                                                    child:
                                                        ValueListenableBuilder<
                                                            String?>(
                                                      valueListenable:
                                                          VerbExtrasCard
                                                              .dismissedFor,
                                                      builder:
                                                          (context, _, grid) =>
                                                              _SoftenOtherVerbs(
                                                        on: VerbExtrasCard
                                                            .isOpen(c),
                                                        extras: VerbExtrasCard
                                                                .hasExtras(c)
                                                            ? c
                                                            : null,
                                                        child: grid!,
                                                      ),
                                                      child:
                                                          _VerbIndexGroupGrid(
                                                        columns: _columnsActive,
                                                        groups: groups,
                                                        categoryMode: c
                                                            .verbIndexSortByCategory,
                                                        dens: dens,
                                                        fs: fs,
                                                        filterMode: searching
                                                            ? VerbIndexFilterMode
                                                                .all
                                                            : c.verbIndexFilterMode,
                                                        selectedKey:
                                                            c.selectedVerb,
                                                        pinnedKey: c.pinnedVerb,
                                                        focusKey: _focusKey,
                                                        hoveredKey: _hoveredKey,
                                                        hoveredGroup:
                                                            _hoveredGroup,
                                                        searching: searching,
                                                        scores: _scores,
                                                        // No gold ⌥ codes on the verbs (button shortcuts show on ⌘ hold).
                                                        altHints: false,
                                                        altBuf: _altBuf,
                                                        codes: codes,
                                                        pressing: _pressing,
                                                        keyFor: _keyFor,
                                                        dotsTick: _dotsTick,
                                                        tierFor:
                                                            c.verbMostUsedTier,
                                                        usedKeys: usage.used,
                                                        onHoverGroup: (g) =>
                                                            setState(
                                                          () =>
                                                              _hoveredGroup = g,
                                                        ),
                                                        onHoverVerb: (k) {
                                                          setState(() {
                                                            _hoveredKey = k;
                                                            _keyboardMode =
                                                                false;
                                                          });
                                                          _movePillTo(null);
                                                        },
                                                        onLeaveVerb: () {
                                                          setState(() =>
                                                              _hoveredKey =
                                                                  null);
                                                          if (!_keyboardMode) {
                                                            _movePillTo(null);
                                                          }
                                                        },
                                                        onPick: _pick,
                                                        onToggleFavorite: (v) =>
                                                            widget
                                                                .onToggleFavorite(
                                                                    v.key),
                                                        onTogglePin: (v) =>
                                                            c.toggleVerbPin(
                                                                v.key),
                                                        onContextMenu:
                                                            _showVerbContextMenu,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      height: 16,
                                      child: IgnorePointer(
                                        child: AnimatedOpacity(
                                          duration: _kUiMs,
                                          opacity: _canScrollDown ? 1 : 0,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  ffAdapt(
                                                      const Color(0x00181D22)),
                                                  ffAdapt(
                                                      const Color(0xFF161C25)),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_shortcutsOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: () => setState(() => _shortcutsOpen = false),
                        child:
                            ColoredBox(color: ffAdapt(const Color(0x66000000))),
                      ),
                    ),
                  if (_shortcutsOpen)
                    Positioned(
                      left: 8,
                      right: 8,
                      top: 8,
                      child: _ShortcutsCard(
                        onClose: () => setState(() => _shortcutsOpen = false),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ── Subwidgets ──────────────────────────────────────────────────────────────

/// Makes the index exactly fill its box: if the child is taller than
/// [maxHeight] it is laid out wider and scaled down so every letter shows;
/// if there is spare room it is laid out narrower and scaled up to fill it.
class _ScaleToFitHeight extends SingleChildRenderObjectWidget {
  const _ScaleToFitHeight({
    required this.maxHeight,
    required this.onReport,
    this.minWidth = 0,
    this.maxGrow = double.infinity,
    required Widget super.child,
  });

  final double maxHeight;

  /// Largest scale allowed (on top of the built-in grow limit), so the
  /// verbs never read bigger than the column titles.
  final double maxGrow;

  /// Narrowest unscaled width the index may be laid out at: the longest
  /// verb plus its letter lane, so no verb is ever cut off.
  final double minWidth;

  /// (unscaled overflow past [maxHeight], applied scale).
  final void Function(double overflow, double scale) onReport;

  @override
  _RenderScaleToFitHeight createRenderObject(BuildContext context) =>
      _RenderScaleToFitHeight(
        maxHeight: maxHeight,
        onReport: onReport,
        minWidth: minWidth,
        maxGrow: maxGrow,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderScaleToFitHeight renderObject,
  ) {
    renderObject
      ..maxHeight = maxHeight
      ..minWidth = minWidth
      ..maxGrow = maxGrow
      ..onReport = onReport;
  }
}

class _RenderScaleToFitHeight extends RenderProxyBox {
  _RenderScaleToFitHeight({
    required double maxHeight,
    required this.onReport,
    double minWidth = 0,
    double maxGrow = double.infinity,
  }) : _maxHeight = maxHeight {
    _minWidth = minWidth;
    _maxGrow = maxGrow;
  }

  double _maxGrow = double.infinity;
  set maxGrow(double v) {
    if ((v - _maxGrow).abs() < 0.001) return;
    _maxGrow = v;
    markNeedsLayout();
  }

  double _minWidth = 0;
  set minWidth(double v) {
    if ((v - _minWidth).abs() < 0.5) return;
    _minWidth = v;
    markNeedsLayout();
  }

  void Function(double overflow, double scale) onReport;

  double _maxHeight;
  set maxHeight(double v) {
    if (v == _maxHeight) return;
    _maxHeight = v;
    markNeedsLayout();
  }

  /// Most the index may be enlarged to fill spare room under the last row.
  /// Fit tops out at 20px type, so wide or tall panels lean on this to fill
  /// the box instead of leaving dead space under the last letter.
  static const double _kMaxGrow = 2.2;

  double _scale = 1;
  double _lastOverflow = -1;
  double _lastScale = -1;

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void performLayout() {
    final c = child;
    final w = constraints.maxWidth;
    if (c == null || !w.isFinite) {
      super.performLayout();
      return;
    }
    final maxH = _maxHeight;
    double layoutAt(double width) {
      c.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      return c.size.height;
    }

    final natural = layoutAt(w);
    var scale = 1.0;
    // Largest scale at which the longest verb still fits on one line.
    final grow = math.min(_kMaxGrow, _maxGrow);
    final cap = _minWidth > 0 ? math.min(grow, w / _minWidth) : grow;
    if (maxH > 1 && natural > 0) {
      // Too tall: lay out wider (fewer wraps) and shrink. Spare room: lay out
      // narrower and enlarge, up to [cap]. Either way a few passes find the
      // largest scale where both width and height fit the box.
      var best = -1.0;
      var bestW = w;
      var s = math.min(1.0, cap);
      for (var i = 0; i < 8; i++) {
        final lw = w / s;
        final h = layoutAt(lw);
        final valid = math.min(s, maxH / h);
        if (valid > best + 0.0005) {
          best = valid;
          bestW = lw;
        }
        final ns = (maxH / h).clamp(0.2, cap);
        if ((ns - s).abs() < 0.002) break;
        s = ns;
      }
      if ((c.size.width - bestW).abs() > 0.01) layoutAt(bestW);
      scale = math.min(best, maxH / c.size.height);
      // Re-lay out at the width that fills the box once scaled, so rows reach
      // the right edge instead of leaving a gap. Wider never wraps more, so
      // the height still fits at this scale.
      final fillW = w / scale;
      if ((c.size.width - fillW).abs() > 0.01) layoutAt(fillW);
    } else if (cap < 1) {
      layoutAt(w / cap);
      scale = cap;
    }
    _scale = scale;
    size = constraints.constrain(Size(w, c.size.height * scale));

    final overflow = math.max(0.0, natural - maxH);
    if ((overflow - _lastOverflow).abs() > 0.5 ||
        (scale - _lastScale).abs() > 0.005) {
      _lastOverflow = overflow;
      _lastScale = scale;
      final cb = onReport;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) cb(overflow, scale);
      });
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    if ((_scale - 1).abs() < 0.0001) {
      context.paintChild(c, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (ctx, o) => ctx.paintChild(c, o),
      oldLayer: layer is TransformLayer ? layer as TransformLayer : null,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transform);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (r, p) => c.hitTest(r, position: p),
    );
  }
}

/// Letter/category groups in a single column (never split on wide screens).
class _VerbIndexGroupGrid extends StatelessWidget {
  const _VerbIndexGroupGrid({
    this.columns = false,
    required this.groups,
    required this.categoryMode,
    required this.dens,
    required this.fs,
    required this.filterMode,
    required this.selectedKey,
    required this.pinnedKey,
    required this.focusKey,
    required this.hoveredKey,
    required this.hoveredGroup,
    required this.searching,
    required this.scores,
    required this.altHints,
    required this.altBuf,
    required this.codes,
    required this.pressing,
    required this.keyFor,
    required this.dotsTick,
    required this.tierFor,
    this.usedKeys = const {},
    required this.onHoverGroup,
    required this.onHoverVerb,
    required this.onLeaveVerb,
    required this.onPick,
    required this.onToggleFavorite,
    required this.onTogglePin,
    required this.onContextMenu,
    this.extras,
  });

  /// Shown under the group holding [selectedKey] (baseball follow-ups).
  final Widget? extras;

  final Set<String> usedKeys;

  /// Letter rows packed into two side-by-side columns.
  final bool columns;
  final List<(String, List<EffectiveVerb>)> groups;
  final bool categoryMode;
  final VerbIndexDensityMetrics dens;
  final double fs;
  final VerbIndexFilterMode filterMode;
  final String? selectedKey;
  final String? pinnedKey;
  final String? focusKey;
  final String? hoveredKey;
  final String? hoveredGroup;
  final bool searching;
  final Map<String, VerbMatchScore> scores;
  final bool altHints;
  final String altBuf;
  final Map<String, String> codes;
  final Set<String> pressing;
  final GlobalKey Function(String) keyFor;
  final int dotsTick;
  final int Function(String key) tierFor;
  final ValueChanged<String?> onHoverGroup;
  final ValueChanged<String?> onHoverVerb;
  final VoidCallback onLeaveVerb;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;
  final ValueChanged<EffectiveVerb> onToggleFavorite;
  final ValueChanged<EffectiveVerb> onTogglePin;
  final void Function(EffectiveVerb verb, Offset globalPosition) onContextMenu;

  Widget _row(
    (String, List<EffectiveVerb>) group, {
    required bool isLast,
    required bool shaded,
  }) {
    return _LetterRow(
      groupId: group.$1,
      letter: group.$1,
      verbs: group.$2,
      categoryMode: categoryMode,
      dens: dens,
      fs: fs,
      filterMode: filterMode,
      selectedKey: selectedKey,
      pinnedKey: pinnedKey,
      focusKey: focusKey,
      hoveredKey: hoveredKey,
      hoveredGroup: hoveredGroup,
      searching: searching,
      scores: scores,
      altHints: altHints,
      altBuf: altBuf,
      codes: codes,
      pressing: pressing,
      keyFor: keyFor,
      dotsTick: dotsTick,
      tierFor: tierFor,
      usedKeys: usedKeys,
      isLast: isLast,
      shaded: shaded,
      compact: columns && !categoryMode,
      onHoverGroup: onHoverGroup,
      onHoverVerb: onHoverVerb,
      onLeaveVerb: onLeaveVerb,
      onPick: onPick,
      onToggleFavorite: onToggleFavorite,
      onTogglePin: onTogglePin,
      onContextMenu: onContextMenu,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (columns && !categoryMode) {
      final cols = verbLetterBandColumns(groups);
      Widget col(List<(String, List<EffectiveVerb>)> gs) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < gs.length; i++) ...[
                _row(gs[i], isLast: i == gs.length - 1, shaded: i.isOdd),
                if (_holdsSelected(gs[i])) extras!,
              ],
            ],
          );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < cols.length; i++) ...[
            if (i > 0) const SizedBox(width: _kColumnGap),
            Expanded(child: col(cols[i])),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < groups.length; i++) ...[
          _row(
            groups[i],
            isLast: i == groups.length - 1,
            shaded: i.isOdd,
          ),
          if (_holdsSelected(groups[i])) extras!,
        ],
      ],
    );
  }

  /// The picked verb's follow-up card goes right under its own group.
  bool _holdsSelected((String, List<EffectiveVerb>) group) =>
      extras != null &&
      selectedKey != null &&
      group.$2.any((v) => v.key == selectedKey);
}

/// True under the index while the picked verb's follow-up card is showing.
class _SoftenOtherVerbs extends InheritedWidget {
  const _SoftenOtherVerbs({
    required this.on,
    required this.extras,
    required super.child,
  });

  final bool on;

  /// Set while the picked verb has follow-ups to float under its word.
  final CaptionV2Controller? extras;

  static CaptionV2Controller? extrasOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SoftenOtherVerbs>()?.extras;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SoftenOtherVerbs>()?.on ??
      false;

  @override
  bool updateShouldNotify(_SoftenOtherVerbs old) =>
      old.on != on || old.extras != extras;
}

/// Faves / Frequent filter track — shared by Index and A–Z layouts.
/// Pills stay content-sized; the pin chip / empty hint is centred in the bar.
/// One top row: 🔍 · Faves · pin | ⚙  (Header Fix).
class VerbIndexTopBar extends StatefulWidget {
  const VerbIndexTopBar({
    super.key,
    required this.controller,
    required this.filterController,
    required this.filterFocusNode,
    required this.tokens,
    this.onFilterKey,
    this.onFilterChanged,
  });

  final CaptionV2Controller controller;
  final TextEditingController filterController;
  final FocusNode filterFocusNode;
  final FfTokens tokens;
  final KeyEventResult Function(FocusNode, KeyEvent)? onFilterKey;
  final ValueChanged<String>? onFilterChanged;

  @override
  State<VerbIndexTopBar> createState() => _VerbIndexTopBarState();
}

class _VerbIndexTopBarState extends State<VerbIndexTopBar>
    with SingleTickerProviderStateMixin {
  static const _expandMs = Duration(milliseconds: 220);

  bool _searchOpen = false;
  bool _tabsTight = false;
  bool _searchHovered = false;
  late final AnimationController _expand;

  @override
  void initState() {
    super.initState();
    _expand = AnimationController(vsync: this, duration: _expandMs);
    widget.filterController.addListener(_onFilterText);
    widget.filterFocusNode.addListener(_onFilterFocus);
    if (widget.filterController.text.isNotEmpty ||
        widget.filterFocusNode.hasFocus) {
      _searchOpen = true;
      _expand.value = 1;
    }
  }

  @override
  void dispose() {
    widget.filterController.removeListener(_onFilterText);
    widget.filterFocusNode.removeListener(_onFilterFocus);
    _expand.dispose();
    super.dispose();
  }

  void _onFilterText() {
    widget.onFilterChanged?.call(widget.filterController.text);
    final hasText = widget.filterController.text.isNotEmpty;
    if (hasText && !_searchOpen) {
      _openSearch(requestFocus: false);
    }
    setState(() {});
  }

  void _onFilterFocus() {
    if (widget.filterFocusNode.hasFocus) {
      if (!_searchOpen) _openSearch(requestFocus: false);
    } else if (widget.filterController.text.isEmpty) {
      // Blur when empty → close (slight delay so × tap can win).
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        if (!widget.filterFocusNode.hasFocus &&
            widget.filterController.text.isEmpty) {
          _closeSearch();
        }
      });
    }
  }

  void _openSearch({bool requestFocus = true}) {
    if (_searchOpen && _expand.value == 1) {
      if (requestFocus) widget.filterFocusNode.requestFocus();
      return;
    }
    setState(() => _searchOpen = true);
    _expand.forward();
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.filterFocusNode.requestFocus();
      });
    }
  }

  void _closeSearch() {
    widget.filterController.clear();
    widget.filterFocusNode.unfocus();
    _expand.reverse().whenComplete(() {
      if (mounted) setState(() => _searchOpen = false);
    });
    setState(() {});
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeSearch();
      return KeyEventResult.handled;
    }
    return widget.onFilterKey?.call(node, event) ?? KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        // Frequent tab removed — migrate leftover mostUsed → all.
        if (c.verbIndexFilterMode == VerbIndexFilterMode.mostUsed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            c.setVerbIndexFilterMode(VerbIndexFilterMode.all);
          });
        }
        final mode = c.verbIndexFilterMode == VerbIndexFilterMode.mostUsed
            ? VerbIndexFilterMode.all
            : c.verbIndexFilterMode;
        final pinned = c.pinnedVerbDefinition;
        final customPhrase = c.customVerbPhrase.trim();
        final customPinned = c.customVerbPinned && customPhrase.isNotEmpty;
        final pinLabel = pinned?.label ?? (customPinned ? customPhrase : null);
        final searchVisible = _searchOpen || _expand.value > 0;
        final favesOn = mode == VerbIndexFilterMode.faves;

        return Container(
          height: _kTopBarH,
          padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
          decoration: BoxDecoration(
            color: ffAdapt(const Color(0x0A94B3DA)),
            border: Border(
              bottom: BorderSide(color: ffAdapt(const Color(0x12FFFFFF))),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fullW = math.max(28.0, constraints.maxWidth - 96);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        height: _kTopBarH,
                        child: Center(
                          // The action bolt (as on Visual's Verbs button)
                          // stands in for a VERBS title.
                          child: Tooltip(
                            message: 'Verbs',
                            waitDuration: Duration(milliseconds: 400),
                            child: Icon(
                              Icons.bolt_rounded,
                              size: 18,
                              color: ffAdapt(Colors.white),
                              semanticLabel: 'Verbs',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      IgnorePointer(
                        ignoring: searchVisible,
                        child: Opacity(
                          opacity: searchVisible ? 0 : 1,
                          child: _SearchIconButton(
                            hovered: _searchHovered,
                            onHover: (v) => setState(() => _searchHovered = v),
                            onTap: () => _openSearch(),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Opacity(
                          opacity: searchVisible ? 0 : 1,
                          child: IgnorePointer(
                            ignoring: searchVisible,
                            child: Center(
                              child: _PinnedSlot(
                                label: pinLabel,
                                pinModeActive:
                                    c.isPinModeFor(PinModeTarget.verb),
                                onPinMode: () =>
                                    c.togglePinMode(PinModeTarget.verb),
                                onSelect: () {
                                  if (pinned != null) {
                                    c.selectVerb(pinned.key);
                                  }
                                },
                                onUnpin: () {
                                  if (pinned != null) {
                                    c.unpinVerb();
                                  } else if (customPinned) {
                                    c.toggleCustomVerbPin();
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        ignoring: searchVisible,
                        child: Opacity(
                          opacity: searchVisible ? 0 : 1,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _FilterTabs(
                                mode: mode,
                                tight: _tabsTight,
                                onToggle: (next) {
                                  c.noteMouseAction(ShortcutTip.verbFaves);
                                  c.setVerbIndexFilterMode(
                                    favesOn ? VerbIndexFilterMode.all : next,
                                  );
                                },
                                onOverflow: (overflow) {
                                  if (overflow != _tabsTight) {
                                    setState(() => _tabsTight = overflow);
                                  }
                                },
                              ),
                              VerbMenuTools(
                                controller: c,
                                tokens: widget.tokens,
                                showInlineTextSize: false,
                                gearSize: 28,
                                textSizeHeight: 26,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (searchVisible)
                    Positioned(
                      left: 58, // beside VERBS label
                      right: 72,
                      top: (_kTopBarH - 26) / 2,
                      height: 26,
                      child: AnimatedBuilder(
                        animation: _expand,
                        builder: (context, child) {
                          final t = _kEase.transform(_expand.value);
                          final w = 28 + (fullW - 28) * t;
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: SizedBox(
                              width: w,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  maxWidth: fullW,
                                  minWidth: fullW,
                                  child: SizedBox(
                                    width: fullW,
                                    child: child,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                        child: _ExpandingSearchField(
                          controller: widget.filterController,
                          focusNode: widget.filterFocusNode,
                          onKeyEvent: _onSearchKey,
                          onClose: _closeSearch,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _SearchIconButton extends StatelessWidget {
  const _SearchIconButton({
    required this.hovered,
    required this.onHover,
    required this.onTap,
  });

  final bool hovered;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: hovered ? FfTokens.nocturneHv : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: PhosphorIcon(
            PhosphorIconsRegular.magnifyingGlass,
            size: 15,
            color: hovered ? FfTokens.nocturneTx : FfTokens.nocturneT2,
          ),
        ),
      ),
    );
  }
}

class _ExpandingSearchField extends StatelessWidget {
  const _ExpandingSearchField({
    required this.controller,
    required this.focusNode,
    required this.onKeyEvent,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    // Border (not spread shadow) so the focus ring follows the radius —
    // spreadRadius paints square corners that peek past the rounded fill.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: FfTokens.flatFill,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: ffAdapt(const Color(0x594A7A96)), // rgba(74,122,150,.35)
          width: 1.5,
        ),
      ),
      child: SizedBox(
        height: 24,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.magnifyingGlass,
                size: 14,
                color: FfTokens.nocturneT2,
              ),
              // Vertical rule after 🔍 inside the open field.
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  width: 1,
                  height: 12,
                  child: ColoredBox(color: ffAdapt(const Color(0x38E8EEF4))),
                ),
              ),
              Expanded(
                child: Focus(
                  onKeyEvent: onKeyEvent,
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: FfTokens.nocturneTx,
                      height: 1,
                    ),
                    cursorColor: FfTokens.nocturneAc,
                    cursorHeight: 13,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      // User-requested placeholder for expanding search.
                      hintText: 'Search verbs',
                      hintStyle: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: FfTokens.nocturneT3,
                      ),
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: 'Close (Esc)',
                waitDuration: const Duration(milliseconds: 400),
                child: _IconHit(
                  size: 18,
                  iconSize: 11,
                  icon: PhosphorIconsRegular.x,
                  onTap: onClose,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterTabs extends StatefulWidget {
  const _FilterTabs({
    super.key,
    required this.mode,
    required this.tight,
    required this.onToggle,
    required this.onOverflow,
  });

  final VerbIndexFilterMode mode;
  final bool tight;
  final ValueChanged<VerbIndexFilterMode> onToggle;
  final ValueChanged<bool> onOverflow;

  @override
  State<_FilterTabs> createState() => _FilterTabsState();
}

class _FilterTabsState extends State<_FilterTabs> {
  final _probeKey = GlobalKey();

  @override
  void didUpdateWidget(covariant _FilterTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkOverflow());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkOverflow());
  }

  void _checkOverflow() {
    final box = context.findRenderObject() as RenderBox?;
    final probe = _probeKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || probe == null || !probe.hasSize) {
      return;
    }
    final overflow = probe.size.width > box.size.width + 1;
    widget.onOverflow(overflow);
  }

  @override
  Widget build(BuildContext context) {
    final tight = widget.tight;
    final selected = widget.mode == VerbIndexFilterMode.faves;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Opacity(
          opacity: 0,
          child: IgnorePointer(
            child: Row(
              key: _probeKey,
              mainAxisSize: MainAxisSize.min,
              children: [
                _TabButton(
                  icon: PhosphorIconsFill.star,
                  selected: true,
                  tight: false,
                  fave: true,
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
        Row(
          children: [
            _TabButton(
              icon:
                  selected ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
              selected: selected,
              tight: tight,
              fave: true,
              onTap: () => widget.onToggle(VerbIndexFilterMode.faves),
            ),
          ],
        ),
      ],
    );
  }
}

class _TabButton extends StatefulWidget {
  const _TabButton({
    required this.icon,
    required this.selected,
    required this.tight,
    required this.fave,
    required this.onTap,
  });

  final IconData icon;
  final bool selected;
  final bool tight;
  final bool fave;
  final VoidCallback onTap;

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final Color ink;
    if (selected) {
      ink = ffAdapt(Colors.white);
    } else if (_hovered) {
      ink = FfTokens.nocturneTx;
    } else {
      ink = FfTokens.nocturneT3;
    }
    // Gold underline marks Faves when active.
    final underline = selected
        ? (widget.fave ? _kGold : FfTokens.nocturneAc)
        : Colors.transparent;

    return Tooltip(
      message: 'Faves',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            height: 28,
            width: 28,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PhosphorIcon(widget.icon, size: 15, color: ink),
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 2,
                  height: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: underline,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinnedSlot extends StatefulWidget {
  const _PinnedSlot({
    this.label,
    this.onSelect,
    this.onUnpin,
    this.pinModeActive = false,
    this.onPinMode,
  });

  final String? label;
  final VoidCallback? onSelect;
  final VoidCallback? onUnpin;
  final bool pinModeActive;
  final VoidCallback? onPinMode;

  @override
  State<_PinnedSlot> createState() => _PinnedSlotState();
}

class _PinnedSlotState extends State<_PinnedSlot> {
  bool _closeHovered = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final hasPin = label != null && label.isNotEmpty;

    if (!hasPin) {
      final onPinMode = widget.onPinMode;
      if (onPinMode == null) return const SizedBox.shrink();
      return PinModeButton(
        noun: 'verb',
        active: widget.pinModeActive,
        onTap: onPinMode,
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 160),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ffAdapt(const Color(0xFF20313C)),
          borderRadius: BorderRadius.circular(7),
          boxShadow: [
            BoxShadow(
              color: ffAdapt(const Color(0xFF3A6076)),
              blurRadius: 0,
              spreadRadius: 1,
            ),
          ],
        ),
        child: SizedBox(
          height: 24,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  PhosphorIconsFill.pushPin,
                  size: 11,
                  color: ffAdapt(const Color(0xFF7FB4CF)),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Tooltip(
                    message:
                        'Pinned: on every photo.\nTo override on one photo, just pick another '
                        'verb.',
                    waitDuration: const Duration(milliseconds: 500),
                    child: GestureDetector(
                      onTap: widget.onSelect,
                      behavior: HitTestBehavior.opaque,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1,
                          color: ffAdapt(const Color(0xFFCFE7F3)),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Unpin',
                  waitDuration: const Duration(milliseconds: 400),
                  child: MouseRegion(
                    onEnter: (_) => setState(() => _closeHovered = true),
                    onExit: (_) => setState(() => _closeHovered = false),
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: widget.onUnpin,
                      behavior: HitTestBehavior.opaque,
                      child: Text(
                        '✕',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 10,
                          height: 1,
                          color: _closeHovered
                              ? FfTokens.nocturneTx
                              : ffAdapt(const Color(0xFF7FB4CF)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IconHit extends StatefulWidget {
  const _IconHit({
    required this.size,
    required this.iconSize,
    required this.icon,
    required this.onTap,
  });

  final double size;
  final double iconSize;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_IconHit> createState() => _IconHitState();
}

class _IconHitState extends State<_IconHit> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          width: widget.size,
          height: widget.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hovered
                ? ffAdapt(const Color(0x14E8EEF4))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: PhosphorIcon(
            widget.icon,
            size: widget.iconSize,
            color: _hovered ? FfTokens.nocturneTx : FfTokens.nocturneT3,
          ),
        ),
      ),
    );
  }
}

class _QuickVerbsBlock extends StatelessWidget {
  const _QuickVerbsBlock({
    required this.verbs,
    required this.dens,
    required this.fs,
    required this.selectedKey,
    required this.pinnedKey,
    required this.focusKey,
    required this.dotsTick,
    required this.onEdit,
    required this.onPick,
    required this.onContextMenu,
    required this.onToggleFavorite,
    required this.onTogglePin,
  });

  final List<EffectiveVerb> verbs;
  final VerbIndexDensityMetrics dens;
  final double fs;
  final String? selectedKey;
  final String? pinnedKey;
  final String? focusKey;
  final int dotsTick;
  final VoidCallback onEdit;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;
  final void Function(EffectiveVerb verb, Offset globalPosition) onContextMenu;
  final ValueChanged<EffectiveVerb> onToggleFavorite;
  final ValueChanged<EffectiveVerb> onTogglePin;

  static const _editW = 22.0;

  @override
  Widget build(BuildContext context) {
    // 2px smaller than the index; shrink further if needed to fit three lines.
    final preferredFs = math.max(
      CaptionV2Controller.verbIndexFontSizeMin,
      fs - 2,
    );
    final scaler = MediaQuery.textScalerOf(context);
    // Soft teal row aligned to the letter grid (Header Fix).
    // No top pad — flush under the 36px header so roster range rules line up.
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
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
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Padding(
              padding: const EdgeInsets.only(left: _kRowSidePad),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wrapW = math.max(
                    1.0,
                    constraints.maxWidth - _editW,
                  );
                  // Match A–Z density (gap 10 / pad 4). chipPad must stay
                  // ≤ gap/2 − 1 or wrapSpacing floors and stars drift.
                  const faveGap = 10.0;
                  const faveChipPad = 4.0;
                  final histFs = verbs.isEmpty
                      ? preferredFs
                      : historyFontToFit(
                          verbs: verbs,
                          preferredFs: preferredFs,
                          wrapWidth: wrapW,
                          textScaler: scaler,
                          gap: faveGap,
                          chipPad: faveChipPad,
                        );
                  final histBase = VerbIndexDensityMetrics.from(histFs);
                  final histDens = VerbIndexDensityMetrics(
                    lineHeight: histBase.lineHeight,
                    pad: histBase.pad,
                    gap: faveGap,
                    chipPad: faveChipPad,
                  );
                  // Size to the Wrap itself — a guessed line count was short
                  // and let chips paint over the A–Z list under the teal strip.
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: _editW),
                        child: verbs.isEmpty
                            ? SizedBox(
                                height: histDens.lineHeight,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '—',
                                    style: TextStyle(
                                      fontFamily: FfTokens.fontFamily,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w400,
                                      color: FfTokens.nocturneT3,
                                      height: 1,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                              )
                            : _DottedVerbWrap(
                                verbs: verbs,
                                dens: histDens,
                                fs: histFs,
                                color: FfTokens.nocturneT2,
                                newestFirst: false,
                                selectedKey: selectedKey,
                                pinnedKey: pinnedKey,
                                focusKey: focusKey,
                                dotsTick: dotsTick,
                                onPick: onPick,
                                onContextMenu: onContextMenu,
                                onToggleFavorite: onToggleFavorite,
                                onTogglePin: onTogglePin,
                              ),
                      ),
                      Positioned(
                        top: 0,
                        right: 2,
                        child: Tooltip(
                          message: 'Edit quick verbs',
                          waitDuration: const Duration(milliseconds: 400),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: onEdit,
                              borderRadius: BorderRadius.circular(7),
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: Icon(
                                  PhosphorIconsBold.pencilSimple,
                                  size: 13,
                                  color: FfTokens.accentHover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wrap of verbs with 3px inter-verb dots that hide on line starts.
class _DottedVerbWrap extends StatefulWidget {
  const _DottedVerbWrap({
    required this.verbs,
    required this.dens,
    required this.fs,
    required this.color,
    required this.selectedKey,
    required this.pinnedKey,
    required this.focusKey,
    required this.onPick,
    required this.onContextMenu,
    required this.onToggleFavorite,
    required this.onTogglePin,
    this.dotsTick = 0,
    this.newestFirst = false,
    this.singleLine = false,
  });

  final List<EffectiveVerb> verbs;
  final VerbIndexDensityMetrics dens;
  final double fs;
  final Color color;
  final bool newestFirst;

  /// History: keep verbs on one row; scale down if the strip is tight.
  final bool singleLine;
  final String? selectedKey;
  final String? pinnedKey;
  final String? focusKey;
  final int dotsTick;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;
  final void Function(EffectiveVerb verb, Offset globalPosition) onContextMenu;
  final ValueChanged<EffectiveVerb> onToggleFavorite;
  final ValueChanged<EffectiveVerb> onTogglePin;

  @override
  State<_DottedVerbWrap> createState() => _DottedVerbWrapState();
}

class _DottedVerbWrapState extends State<_DottedVerbWrap> {
  final _keys = <String, GlobalKey>{};
  Set<String> _lineStarts = {};

  GlobalKey _keyFor(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  Set<String> _seedStarts() => widget.verbs.isEmpty
      ? const <String>{}
      : <String>{widget.verbs.first.key};

  bool _showSepAt(int i, {required bool forceSep}) {
    if (i <= 0) return false;
    if (forceSep) return true;
    // No leading dot on a wrapped line (trailing is automatic — the next
    // line's first verb has no sep either).
    return !_lineStarts.contains(widget.verbs[i].key);
  }

  @override
  void initState() {
    super.initState();
    _lineStarts = _seedStarts();
    if (!widget.singleLine) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  @override
  void didUpdateWidget(covariant _DottedVerbWrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.singleLine) return;
    if (oldWidget.dotsTick != widget.dotsTick ||
        oldWidget.dens.gap != widget.dens.gap ||
        oldWidget.dens.lineHeight != widget.dens.lineHeight ||
        oldWidget.fs != widget.fs ||
        oldWidget.verbs.length != widget.verbs.length) {
      _lineStarts = _seedStarts();
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  void _measure() {
    if (!mounted || widget.singleLine) return;
    int? prevTop;
    final starts = <String>{};
    for (var i = 0; i < widget.verbs.length; i++) {
      final verb = widget.verbs[i];
      final box =
          _keyFor(verb.key).currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy.round();
      final h = box.size.height;
      if (prevTop == null || top - prevTop > h / 2) {
        starts.add(verb.key);
      }
      prevTop = top;
    }
    if (starts.isEmpty) starts.addAll(_seedStarts());
    if (starts.length != _lineStarts.length ||
        !starts.containsAll(_lineStarts) ||
        !_lineStarts.containsAll(starts)) {
      setState(() => _lineStarts = starts);
    }
  }

  List<Widget> _chips({required bool forceSep}) {
    return [
      for (var i = 0; i < widget.verbs.length; i++) ...[
        if (i > 0 && forceSep) SizedBox(width: widget.dens.wrapSpacing),
        _VerbChip(
          key: _keyFor(widget.verbs[i].key),
          verb: widget.verbs[i],
          fs: widget.fs,
          lh: widget.dens.lineHeight,
          color: widget.newestFirst && i == 0
              ? ffAdapt(Colors.white)
              : widget.color,
          selected: widget.verbs[i].key == widget.selectedKey,
          pinned: widget.verbs[i].key == widget.pinnedKey,
          focused: widget.verbs[i].key == widget.focusKey,
          showSep: _showSepAt(i, forceSep: forceSep),
          starSep: true,
          chipPad: widget.dens.chipPad,
          sepDotLeft: widget.dens.sepDotLeft(sepSize: _kSepStarSize),
          onTap: () => widget.onPick(widget.verbs[i]),
          onSecondary: (pos) => widget.onContextMenu(widget.verbs[i], pos),
          onAltClick: () => widget.onToggleFavorite(widget.verbs[i]),
          onCmdClick: () => widget.onTogglePin(widget.verbs[i]),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.singleLine) {
      return SizedBox(
        height: widget.dens.lineHeight,
        width: double.infinity,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: _chips(forceSep: true),
          ),
        ),
      );
    }
    return Wrap(
      spacing: widget.dens.wrapSpacing,
      runSpacing: 0,
      children: _chips(forceSep: false),
    );
  }
}

class _LetterRow extends StatefulWidget {
  const _LetterRow({
    required this.groupId,
    required this.letter,
    required this.verbs,
    required this.categoryMode,
    required this.dens,
    required this.fs,
    required this.filterMode,
    required this.selectedKey,
    required this.pinnedKey,
    required this.focusKey,
    required this.hoveredKey,
    required this.hoveredGroup,
    required this.searching,
    required this.scores,
    required this.altHints,
    required this.altBuf,
    required this.codes,
    required this.pressing,
    required this.keyFor,
    required this.dotsTick,
    required this.tierFor,
    required this.isLast,
    this.shaded = false,
    this.compact = false,
    this.usedKeys = const {},
    required this.onHoverGroup,
    required this.onHoverVerb,
    required this.onLeaveVerb,
    required this.onPick,
    required this.onToggleFavorite,
    required this.onTogglePin,
    required this.onContextMenu,
  });

  final String groupId;
  final String letter;
  final List<EffectiveVerb> verbs;
  final bool categoryMode;
  final VerbIndexDensityMetrics dens;
  final double fs;
  final VerbIndexFilterMode filterMode;
  final String? selectedKey;
  final String? pinnedKey;
  final String? focusKey;
  final String? hoveredKey;
  final String? hoveredGroup;
  final bool searching;
  final Map<String, VerbMatchScore> scores;
  final bool altHints;
  final String altBuf;
  final Map<String, String> codes;
  final Set<String> pressing;
  final GlobalKey Function(String) keyFor;
  final int dotsTick;
  final int Function(String key) tierFor;
  final bool isLast;
  final bool shaded;

  /// 2-column arrangement: narrower letter lane and right pad.
  final bool compact;

  /// Verbs used in a caption this game (fire dot).
  final Set<String> usedKeys;
  final ValueChanged<String?> onHoverGroup;
  final ValueChanged<String?> onHoverVerb;
  final VoidCallback onLeaveVerb;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;
  final ValueChanged<EffectiveVerb> onToggleFavorite;
  final ValueChanged<EffectiveVerb> onTogglePin;
  final void Function(EffectiveVerb verb, Offset globalPosition) onContextMenu;

  @override
  State<_LetterRow> createState() => _LetterRowState();
}

class _LetterRowState extends State<_LetterRow> {
  final _wrapKey = GlobalKey();
  Set<String> _lineStarts = {};

  Set<String> _seedStarts() => widget.verbs.isEmpty
      ? const <String>{}
      : <String>{widget.verbs.first.key};

  @override
  void didUpdateWidget(covariant _LetterRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dotsTick != widget.dotsTick ||
        oldWidget.dens.gap != widget.dens.gap ||
        oldWidget.dens.lineHeight != widget.dens.lineHeight ||
        oldWidget.fs != widget.fs ||
        oldWidget.verbs.length != widget.verbs.length) {
      _lineStarts = _seedStarts();
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureDots());
    }
  }

  @override
  void initState() {
    super.initState();
    _lineStarts = _seedStarts();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureDots());
  }

  void _measureDots() {
    if (!mounted) return;
    int? prevTop;
    final starts = <String>{};
    for (var i = 0; i < widget.verbs.length; i++) {
      final verb = widget.verbs[i];
      final box = widget.keyFor(verb.key).currentContext?.findRenderObject()
          as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy.round();
      final h = box.size.height;
      if (prevTop == null || top - prevTop > h / 2) {
        starts.add(verb.key);
      }
      prevTop = top;
    }
    if (starts.isEmpty) starts.addAll(_seedStarts());
    if (starts.length != _lineStarts.length ||
        !starts.containsAll(_lineStarts) ||
        !_lineStarts.containsAll(starts)) {
      setState(() => _lineStarts = starts);
    }
  }

  Color _letterColor({
    required bool hasMatch,
  }) =>
      _groupLetterColor(
        verbs: widget.verbs,
        searching: widget.searching,
        hasMatch: hasMatch,
        filterMode: widget.filterMode,
        tierFor: widget.tierFor,
      );

  List<Shadow>? _letterShadows({
    required Color letterColor,
    required bool emphasized,
  }) {
    // Dim / empty letters stay flat.
    if (letterColor == _kDimLetter || letterColor == _kDot) return null;
    return _letterGlow(
      gold: widget.filterMode == VerbIndexFilterMode.faves,
      emphasized: emphasized,
    );
  }

  Color _verbColor(EffectiveVerb verb) => _indexVerbColor(
        verb,
        searching: widget.searching,
        scores: widget.scores,
        filterMode: widget.filterMode,
        tierFor: widget.tierFor,
      );

  @override
  Widget build(BuildContext context) {
    final hasMatch = !widget.searching ||
        widget.verbs.any((v) => widget.scores.containsKey(v.key));
    // Teal letter only for the row that contains the selected or pinned verb.
    final letterTeal = (widget.pinnedKey != null &&
            widget.verbs.any((v) => v.key == widget.pinnedKey)) ||
        (widget.selectedKey != null &&
            widget.verbs.any((v) => v.key == widget.selectedKey));
    final letterColor = _letterColor(hasMatch: hasMatch);
    final letterShadows = _letterShadows(
      letterColor: letterColor,
      emphasized: letterTeal,
    );

    return MouseRegion(
      onEnter: (_) => widget.onHoverGroup(widget.groupId),
      onExit: (_) => widget.onHoverGroup(null),
      child: _BandFade(
        shaded: widget.shaded,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            widget.categoryMode ? 8 : 0,
            widget.dens.pad,
            widget.compact ? _kCompactRightPad : 8,
            widget.dens.pad,
          ),
          child: widget.categoryMode
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _softened(
                      _SoftenOtherVerbs.of(context),
                      Padding(
                        padding: const EdgeInsets.only(top: 3, bottom: 0),
                        child: Text(
                          widget.letter.toUpperCase(),
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            // Tracks the verb size, so headings keep the same
                            // proportion whatever size the phase's list fits.
                            fontSize:
                                _categoryHeadSize(widget.dens.lineHeight - 5),
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8,
                            height: 1.6,
                            color: letterColor,
                            shadows: letterShadows,
                          ),
                        ),
                      ),
                    ),
                    _verbWrap(),
                  ],
                )
              : Row(
                  // align-items:start — letter lh matches verb lh so it
                  // doesn't inflate the row.
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      key: widget.keyFor(_groupMorphId(widget.groupId)),
                      width:
                          widget.compact ? _kCompactLetterColW : _kLetterColW,
                      height: widget.dens.lineHeight,
                      child: _Morph(
                        id: _groupMorphId(widget.groupId),
                        child: Center(
                          child: LetterKeycap(
                            hot: widget.hoveredGroup == widget.groupId,
                            pressed: widget.verbs
                                .any((v) => widget.pressing.contains(v.key)),
                            letter: widget.letter,
                            size: math.min(22.0, widget.dens.lineHeight - 3),
                            ink: letterColor,
                            lit: letterTeal,
                            dim: letterColor == _kDimLetter ||
                                letterColor == _kDot,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: _kLetterColGap),
                    Expanded(child: _verbWrap()),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _verbWrap() {
    return Wrap(
      key: _wrapKey,
      spacing: widget.dens.wrapSpacing,
      runSpacing: 0,
      children: [
        for (var i = 0; i < widget.verbs.length; i++) _chipAt(i),
      ],
    );
  }

  Widget _chipAt(int i) {
    final verb = widget.verbs[i];
    // While the picked verb's follow-up card is open, every other verb goes
    // soft so the eye stays on the verb being finished. Still clickable.
    final extras = _SoftenOtherVerbs.extrasOf(context);
    if (verb.key == widget.selectedKey && extras != null) {
      // The picked verb's follow-ups float just under the word.
      return VerbExtrasAnchor(controller: extras, child: _plainChipAt(i));
    }
    return _softened(
      _SoftenOtherVerbs.of(context) && verb.key != widget.selectedKey,
      _plainChipAt(i),
    );
  }

  Widget _softened(bool soften, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: soften ? 1 : 0),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: child,
      builder: (context, t, child) => t <= 0.01
          ? child!
          : Opacity(
              opacity: 1 - 0.5 * t,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 3.4 * t,
                  sigmaY: 3.4 * t,
                  tileMode: TileMode.decal,
                ),
                child: child,
              ),
            ),
    );
  }

  Widget _plainChipAt(int i) {
    final verb = widget.verbs[i];
    return _VerbChip(
      key: widget.keyFor(verb.key),
      verb: verb,
      fs: widget.fs,
      lh: widget.dens.lineHeight,
      color: _verbColor(verb),
      selected: verb.key == widget.selectedKey,
      pinned: verb.key == widget.pinnedKey,
      focused: verb.key == widget.focusKey,
      score: widget.scores[verb.key],
      // No leading dot on a wrapped line (i==0 / line-starts stay bare).
      showSep: i > 0 && !_lineStarts.contains(verb.key),
      starSep: false,
      chipPad: widget.dens.chipPad,
      sepDotLeft: widget.dens.sepDotLeft(),
      homeCode: widget.codes[verb.key],
      showHomeCode: widget.altHints,
      homeHighlight: widget.altBuf.isNotEmpty &&
          (widget.codes[verb.key] ?? '').startsWith(widget.altBuf),
      homeDim: widget.altBuf.isNotEmpty &&
          !(widget.codes[verb.key] ?? '').startsWith(widget.altBuf),
      pressing: widget.pressing.contains(verb.key),
      used: widget.usedKeys.contains(verb.key),
      onTap: () {
        final box = widget.keyFor(verb.key).currentContext?.findRenderObject()
            as RenderBox?;
        final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
        onPickWithOrigin(verb, origin);
      },
      onHover: () => widget.onHoverVerb(verb.key),
      onLeave: widget.onLeaveVerb,
      onSecondary: (pos) => widget.onContextMenu(verb, pos),
      onAltClick: () => widget.onToggleFavorite(verb),
      onCmdClick: () => widget.onTogglePin(verb),
    );
  }

  void onPickWithOrigin(EffectiveVerb verb, Offset origin) {
    widget.onPick(verb, origin: origin);
  }
}

Color _groupLetterColor({
  required List<EffectiveVerb> verbs,
  required bool searching,
  required bool hasMatch,
  required VerbIndexFilterMode filterMode,
  required int Function(String key) tierFor,
}) {
  if (!hasMatch && searching) return _kDimLetter;
  switch (filterMode) {
    case VerbIndexFilterMode.faves:
      return verbs.any((v) => v.isFavorite) ? _kGold : _kDot;
    case VerbIndexFilterMode.mostUsed:
      return verbs.any((v) => tierFor(v.key) > 0) ? _kLetterInk : _kDot;
    case VerbIndexFilterMode.all:
      return _kLetterInk;
  }
}

Color _indexVerbColor(
  EffectiveVerb verb, {
  required bool searching,
  required Map<String, VerbMatchScore> scores,
  required VerbIndexFilterMode filterMode,
  required int Function(String key) tierFor,
}) {
  if (searching) {
    return scores.containsKey(verb.key) ? FfTokens.nocturneTx : _kDimVerb;
  }
  switch (filterMode) {
    case VerbIndexFilterMode.faves:
      // Non-faves are hidden; keep remaining verbs at normal ink.
      return _kVerbInk;
    case VerbIndexFilterMode.mostUsed:
      return tierFor(verb.key) > 0 ? ffAdapt(Colors.white) : _kFilterDim;
    case VerbIndexFilterMode.all:
      return _kVerbInk;
  }
}

/// Frosted-glass tones for Suggest mode: white at different strengths, so
/// the strip reads as glass over the panel rather than another grey band.
Color _glassInk(double a) => ffLightMode.value
    ? const Color(0xFF14202B).withValues(alpha: a)
    : Colors.white.withValues(alpha: a);

/// Blue glass tint for Suggest mode: the app's own steel-blue accent.
Color _glassBlue(double a) => FfTokens.accentHover.withValues(alpha: a);

/// Suggest mode strip at the top of the Verb Index: frosted glass bar with a
/// "SUGGESTED" heading and a glass "Write caption" button, then the
/// suggested verbs with their probability.
class _SuggestedStrip extends StatelessWidget {
  const _SuggestedStrip({
    required this.claude,
    required this.onAskClaude,
    required this.fontSize,
    required this.suggestions,
    required this.emptyReason,
    required this.writePicks,
    required this.onWrite,
    required this.onPick,
    required this.selectedKey,
  });

  /// Admin test: Claude's pick for this photo and the tokens spent.
  final _ClaudeState claude;
  final VoidCallback onAskClaude;

  /// The Verb Index's verb size, so suggestions read like the list.
  final double fontSize;
  final List<({EffectiveVerb verb, String reason})> suggestions;
  final String? emptyReason;
  final ({List<JerseyOcrSuggestion> players, EffectiveVerb? verb})? writePicks;
  final VoidCallback onWrite;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;
  final String? selectedKey;

  static int? _percent(String reason) {
    final m = RegExp(r'looks like it \((\d+)%\)').firstMatch(reason);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static const _radius = 12.0;

  @override
  Widget build(BuildContext context) {
    final picks = writePicks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_kListSidePad, 8, _kListSidePad, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: _glassBlue(0.22),
              blurRadius: 16,
              spreadRadius: -2,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: CustomPaint(
              painter: const FfGlassSheen(radius: _radius, strength: 1.2),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [_glassBlue(0.26), _glassBlue(0.10)],
                  ),
                  borderRadius: BorderRadius.circular(_radius),
                  border: Border.all(color: _glassBlue(0.55)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 11,
                          color: _glassBlue(1),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'SUGGESTED',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: _categoryHeadSize(fontSize),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            height: 1.4,
                            color: _glassInk(0.78),
                          ),
                        ),
                        const Spacer(),
                        if (picks != null)
                          _WriteCaptionLink(picks: picks, onWrite: onWrite),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (suggestions.isEmpty)
                      Text(
                        emptyReason ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _verbIndexTextStyle(
                          fontSize: 12.5,
                          color: _glassInk(0.55),
                          height: 1.35,
                        ),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final s in suggestions)
                            _SuggestedWord(
                              fontSize: fontSize,
                              verb: s.verb,
                              reason: s.reason,
                              percent: _percent(s.reason),
                              selected: s.verb.key == selectedKey,
                              onPick: onPick,
                            ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    Container(height: 1, color: _glassBlue(0.25)),
                    const SizedBox(height: 7),
                    _ClaudeRow(
                      state: claude,
                      fontSize: fontSize,
                      selectedKey: selectedKey,
                      onAsk: onAskClaude,
                      onPick: onPick,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _ClaudeState = ({
  ClaudeVerbPick? pick,
  EffectiveVerb? verb,
  bool busy,
  String? error,
  int sessionTokens,
  double sessionCost,
  int sessionCalls,
});

String _fmtTokens(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _fmtUsd(double v) =>
    v < 0.01 ? '\$${v.toStringAsFixed(4)}' : '\$${v.toStringAsFixed(3)}';

/// Admin test row: ask Claude for the verb, then show its pick with the
/// tokens and cost of that call.
class _ClaudeRow extends StatelessWidget {
  const _ClaudeRow({
    required this.state,
    required this.fontSize,
    required this.selectedKey,
    required this.onAsk,
    required this.onPick,
  });

  final _ClaudeState state;
  final double fontSize;
  final String? selectedKey;
  final VoidCallback onAsk;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;

  TextStyle get _meta => TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.3,
        color: _glassInk(0.6),
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  @override
  Widget build(BuildContext context) {
    final pick = state.pick;
    final verb = state.verb;
    final session = state.sessionCalls == 0
        ? 'No Claude calls yet this session.'
        : 'This session: ${state.sessionCalls} '
            '${state.sessionCalls == 1 ? 'call' : 'calls'} · '
            '${_fmtTokens(state.sessionTokens)} tokens · '
            '${_fmtUsd(state.sessionCost)}';
    final children = <Widget>[];
    if (state.busy) {
      children.add(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: _glassInk(0.8),
            ),
          ),
          const SizedBox(width: 7),
          Text('Asking Claude…', style: _meta),
        ],
      ));
    } else if (pick != null) {
      if (verb != null) {
        children.add(_SuggestedWord(
          fontSize: fontSize,
          verb: verb,
          reason: 'Claude: ${pick.why}',
          percent: (pick.confidence * 100).round(),
          selected: verb.key == selectedKey,
          onPick: onPick,
        ));
      } else {
        children.add(Text(
          pick.why.isEmpty ? 'Claude couldn\'t tell.' : pick.why,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _meta.copyWith(color: _glassInk(0.75)),
        ));
      }
      children.add(Text(
        '${_fmtTokens(pick.inputTokens)} in · '
        '${_fmtTokens(pick.outputTokens)} out · '
        '${_fmtUsd(pick.costUsd)} · '
        '${(pick.ms / 1000).toStringAsFixed(1)}s',
        style: _meta,
      ));
    } else if (state.error != null) {
      children.add(Text(
        state.error!,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _meta.copyWith(color: ffAdapt(const Color(0xFFE59A9A))),
      ));
    }
    return Tooltip(
      message: '${ClaudeVerbPicker.model} · admin test\n$session',
      waitDuration: const Duration(milliseconds: 400),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'CLAUDE',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: _categoryHeadSize(fontSize) - 1,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
              height: 1.4,
              color: _glassInk(0.6),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: children,
            ),
          ),
          if (!state.busy)
            _GlassTextButton(
              icon: Icons.auto_awesome_rounded,
              label: pick == null ? 'Ask Claude' : 'Ask again',
              onTap: onAsk,
            ),
        ],
      ),
    );
  }
}

/// Small blue glass text button (same look as Write caption).
class _GlassTextButton extends StatefulWidget {
  const _GlassTextButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_GlassTextButton> createState() => _GlassTextButtonState();
}

class _GlassTextButtonState extends State<_GlassTextButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
          decoration: BoxDecoration(
            color: _glassBlue(_hover ? 0.48 : 0.32),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _glassBlue(_hover ? 0.95 : 0.7)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 12, color: _glassInk(0.95)),
              const SizedBox(width: 4),
              Text(
                widget.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: _glassInk(0.95),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One suggested verb as a small glass chip: name, then its probability.
class _SuggestedWord extends StatefulWidget {
  const _SuggestedWord({
    required this.fontSize,
    required this.verb,
    required this.reason,
    required this.percent,
    required this.selected,
    required this.onPick,
  });

  final double fontSize;
  final EffectiveVerb verb;
  final String reason;
  final int? percent;
  final bool selected;
  final Future<void> Function(EffectiveVerb verb, {Offset? origin}) onPick;

  @override
  State<_SuggestedWord> createState() => _SuggestedWordState();
}

class _SuggestedWordState extends State<_SuggestedWord> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final pct = widget.percent;
    return Tooltip(
      message:
          pct == null ? widget.reason : 'Probability $pct%\n${widget.reason}',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: () {
            final box = context.findRenderObject() as RenderBox?;
            widget.onPick(widget.verb, origin: box?.localToGlobal(Offset.zero));
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
            decoration: BoxDecoration(
              color: selected
                  ? FfGlassSheen.tint(Colors.white, selected: true)
                  : _glassBlue(_hover ? 0.32 : 0.18),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected
                    ? FfGlassSheen.accent.withValues(alpha: 0.9)
                    : _glassBlue(_hover ? 0.75 : 0.45),
              ),
              boxShadow: [
                FfGlassSheen.chipShadow(hovered: _hover, selected: selected),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.verb.label,
                  softWrap: false,
                  style: _verbIndexTextStyle(
                    fontSize: widget.fontSize,
                    thinFace: true,
                    color: _hover || selected ? _glassInk(1) : _kVerbInk,
                    height: 1.2,
                  ),
                ),
                if (pct != null) ...[
                  const SizedBox(width: 7),
                  Container(
                    padding: const EdgeInsets.fromLTRB(5, 2, 5, 2),
                    decoration: BoxDecoration(
                      color: _glassBlue(0.30),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '$pct%',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: (widget.fontSize * 0.68).clamp(9.0, 13.0),
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        color: _glassInk(0.85),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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

/// Glass button: fill in the jersey-reader players and top verb.
class _WriteCaptionLink extends StatefulWidget {
  const _WriteCaptionLink({required this.picks, required this.onWrite});

  final ({List<JerseyOcrSuggestion> players, EffectiveVerb? verb}) picks;
  final VoidCallback onWrite;

  @override
  State<_WriteCaptionLink> createState() => _WriteCaptionLinkState();
}

class _WriteCaptionLinkState extends State<_WriteCaptionLink> {
  bool _hover = false;

  String get _tip {
    final lines = <String>[];
    for (final p in widget.picks.players) {
      final number = p.jersey.isEmpty ? '' : '#${p.jersey} ';
      final how = p.confirmed
          ? 'number and name read'
          : p.matchKind == JerseyOcrMatchKind.jersey
              ? 'jersey number read'
              : 'name read';
      final side = p.isHome ? 'home' : 'away';
      lines.add('Player: $number${p.player.fullName} · $side ($how, '
          '${(p.confidence * 100).round()}%)');
    }
    final v = widget.picks.verb;
    if (v != null) lines.add('Verb: ${v.label}');
    lines.add('Only fills what is empty. Undo is in the toast.');
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: _tip,
      waitDuration: const Duration(milliseconds: 300),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onWrite,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
            decoration: BoxDecoration(
              color: _glassBlue(_hover ? 0.48 : 0.32),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _glassBlue(_hover ? 0.95 : 0.7)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.edit_note_rounded, size: 14, color: _glassInk(0.95)),
                const SizedBox(width: 4),
                Text(
                  'Write caption',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: _glassInk(0.95),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _groupMorphId(String groupId) => '§$groupId';

/// Whole timing morph, start to finish.
const _kMorphMs = Duration(milliseconds: 620);

/// Glide lands with a hint of settle.
const _kGlideCurve = Cubic(0.22, 1.12, 0.36, 1);

/// A verb (or row letter) that just left the list, drawn where it stood
/// while it dissolves.
class _MorphGhost {
  _MorphGhost({
    required this.rect,
    required this.label,
    required this.fs,
    required this.chipPad,
    this.letter = false,
    this.lineHeight = 0,
  });

  final Rect rect;
  final String label;
  final double fs;
  final double chipPad;
  final bool letter;
  final double lineHeight;
}

class _LeavingGhost extends StatelessWidget {
  const _LeavingGhost({required this.ghost});

  final _MorphGhost ghost;

  @override
  Widget build(BuildContext context) {
    final g = ghost;
    final Widget face = g.letter
        ? Center(
            child: LetterKeycap(
              letter: g.label,
              size: math.min(22.0, g.lineHeight - 3),
              ink: _kLetterInk,
              lit: false,
              dim: false,
            ),
          )
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: g.chipPad),
            child: Center(
              widthFactor: 1,
              child: Transform.translate(
                offset: const Offset(0, -0.5),
                child: Text(
                  g.label,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: _verbIndexTextStyle(
                    fontSize: g.fs,
                    height: 1,
                    color: _kVerbInk,
                    thinFace: true,
                  ),
                ),
              ),
            ),
          );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        maxWidth: double.infinity,
        child: face,
      ),
      builder: (context, t, child) {
        final blur = 6 * t;
        return Opacity(
          opacity: (1 - t * 1.15).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, -5 * t),
            child: Transform.scale(
              scale: 1 - 0.18 * t,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// FLIP: after a reflow, paints its child from where it was (position and
/// size) and glides it home. New arrivals fade and grow in. The offset is
/// applied in paint, so the first frame already starts at the old spot.
class _Morph extends StatefulWidget {
  const _Morph({required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  State<_Morph> createState() => _MorphState();
}

class _MorphState extends State<_Morph> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: _kMorphMs,
    value: 1,
  );
  int _seen = -1;
  Rect? _from;
  bool _enter = false;
  bool _pending = false;

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _sync(_VerbTimingScope? scope) {
    if (scope == null || scope.epoch == _seen) return;
    final first = _seen == -1;
    _seen = scope.epoch;
    if (scope.epoch == 0) return;
    final from = first ? null : scope.morphFrom[widget.id];
    final enter = scope.appearing.contains(widget.id);
    if (from == null && !enter) return;
    _from = from;
    _enter = from == null;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pending = false;
      _t.forward(from: 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    _sync(_VerbTimingScope.of(context));
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) => _MorphPaint(
        epoch: _seen,
        from: _from,
        enter: _enter,
        t: _pending ? 0 : _t.value,
        child: child,
      ),
    );
  }
}

class _MorphPaint extends SingleChildRenderObjectWidget {
  const _MorphPaint({
    required this.epoch,
    required this.from,
    required this.enter,
    required this.t,
    super.child,
  });

  final int epoch;
  final Rect? from;
  final bool enter;
  final double t;

  @override
  _RenderMorph createRenderObject(BuildContext context) => _RenderMorph()
    ..epoch = epoch
    ..from = from
    ..enter = enter
    ..t = t;

  @override
  void updateRenderObject(BuildContext context, _RenderMorph r) => r
    ..epoch = epoch
    ..from = from
    ..enter = enter
    ..t = t;
}

class _RenderMorph extends RenderProxyBox {
  int epoch = -1;
  Rect? from;
  bool enter = false;
  double _t = 1;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsPaint();
  }

  int _measured = -2;
  Offset _delta = Offset.zero;
  double _scale = 1;
  double _delay = 0;

  void _measure() {
    _measured = epoch;
    _delta = Offset.zero;
    _scale = 1;
    _delay = 0;
    final root = owner?.rootNode;
    final screenH = root == null ? 900.0 : root.paintBounds.height;
    final here = localToGlobal(Offset.zero);
    // Ripple from the top: rows lower down start a touch later.
    _delay = 0.16 * (here.dy / screenH).clamp(0.0, 1.0);
    final f = from;
    if (f == null || !hasSize || size.width <= 0) return;
    final local = globalToLocal(f.topLeft);
    final ppx = (localToGlobal(Offset(size.width, 0)) - here).dx / size.width;
    _delta = local;
    _scale = ppx > 0 ? (f.width / (size.width * ppx)).clamp(0.4, 2.5) : 1;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_t >= 1) {
      context.paintChild(child!, offset);
      return;
    }
    if (_measured != epoch) _measure();
    final p = ((_t - _delay) / (1 - _delay)).clamp(0.0, 1.0);
    if (enter) {
      final e =
          const Interval(0.35, 1, curve: Curves.easeOutCubic).transform(p);
      final s = 0.82 + 0.18 * e;
      final m = Matrix4.identity()
        ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
        ..scaleByDouble(s, s, 1, 1)
        ..translateByDouble(-size.width / 2, -size.height / 2, 0, 1);
      context.pushOpacity(offset, (e * 255).round(), (c, o) {
        c.pushTransform(needsCompositing, o, m, (c2, o2) {
          c2.paintChild(child!, o2);
        });
      });
      return;
    }
    final move = _kGlideCurve.transform(p);
    final grow = Curves.easeOutCubic.transform(p);
    final d = _delta * (1 - move);
    final s = _scale + (1 - _scale) * grow;
    final m = Matrix4.identity()
      ..translateByDouble(d.dx, d.dy, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
    context.pushTransform(needsCompositing, offset, m, (c, o) {
      c.paintChild(child!, o);
    });
  }
}

/// Row band (white @ 3.5%). After a timing reflow the bands fade back in
/// behind the gliding words instead of jumping ahead of them.
class _BandFade extends StatefulWidget {
  const _BandFade({required this.shaded, required this.child});

  final bool shaded;
  final Widget child;

  @override
  State<_BandFade> createState() => _BandFadeState();
}

class _BandFadeState extends State<_BandFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: _kMorphMs,
    value: 1,
  );
  int _seen = -1;

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final epoch = _VerbTimingScope.of(context)?.epoch ?? 0;
    if (epoch != _seen) {
      final first = _seen == -1;
      _seen = epoch;
      if (!first && epoch > 0) _t.value = 0;
      if (!first && epoch > 0) _t.forward();
    }
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) {
        final a =
            const Interval(0.45, 1, curve: Curves.easeOut).transform(_t.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: widget.shaded
                ? ffAdapt(const Color(0xFF94B3DA)).withValues(alpha: 0.05 * a)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: child,
        );
      },
    );
  }
}

/// Lets verb chips dim the verbs that don't fit the game timing.
class _VerbTimingScope extends InheritedWidget {
  const _VerbTimingScope({
    required this.controller,
    required this.appearing,
    required this.morphFrom,
    required this.epoch,
    required super.child,
  });

  final CaptionV2Controller controller;

  /// Just back in the list: fade in.
  final Set<String> appearing;

  /// Chip rects before the last reflow (global), keyed by verb / group.
  final Map<String, Rect> morphFrom;
  final int epoch;

  static _VerbTimingScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_VerbTimingScope>();

  @override
  bool updateShouldNotify(_VerbTimingScope old) =>
      old.controller != controller || old.epoch != epoch;
}

class _VerbChip extends StatefulWidget {
  const _VerbChip({
    super.key,
    required this.verb,
    required this.fs,
    required this.lh,
    required this.color,
    required this.selected,
    required this.focused,
    this.pinned = false,
    this.score,
    this.showSep = false,
    this.starSep = false,
    this.chipPad = VerbIndexDensityMetrics.defaultChipPad,
    this.sepDotLeft = -5.5,
    this.homeCode,
    this.showHomeCode = false,
    this.homeHighlight = false,
    this.homeDim = false,
    this.pressing = false,
    this.badge,
    this.showBadge = false,
    this.used = false,
    required this.onTap,
    this.onHover,
    this.onLeave,
    this.onSecondary,
    this.onAltClick,
    this.onCmdClick,
  });

  final EffectiveVerb verb;
  final double fs;
  final double lh;
  final Color color;
  final bool selected;
  final bool focused;
  final bool pinned;
  final VerbMatchScore? score;
  final bool showSep;

  /// Quick strip uses stars; A–Z letter rows use small dots.
  final bool starSep;
  final double chipPad;
  final double sepDotLeft;
  final String? homeCode;
  final bool showHomeCode;
  final bool homeHighlight;
  final bool homeDim;
  final bool pressing;
  final String? badge;
  final bool showBadge;

  /// Used in a caption this game: small fire dot.
  final bool used;
  final VoidCallback onTap;
  final VoidCallback? onHover;
  final VoidCallback? onLeave;
  final void Function(Offset globalPosition)? onSecondary;
  final VoidCallback? onAltClick;
  final VoidCallback? onCmdClick;

  @override
  State<_VerbChip> createState() => _VerbChipState();
}

class _VerbChipState extends State<_VerbChip> {
  bool _hot = false;

  // Read modifiers on pointer-down — by tap-up ⌥ is often already released.
  bool _handledByAlt = false;

  @override
  Widget build(BuildContext context) {
    final pinned = widget.pinned;
    // Selection highlight only when selected; pin is an outline (no badge).
    final ink = widget.selected || _hot || widget.focused
        ? ffAdapt(Colors.white)
        : widget.color;
    final Color fill;
    final Color edge;
    var hoverGlass = false;
    // Selected: teal fill + accentBright. Pinned: #3A6076 outline.
    if (widget.selected) {
      fill = _kSelectedFill;
      edge = FfTokens.accentHover;
    } else if (pinned) {
      fill = Colors.transparent;
      edge = _kSelectedEdge;
    } else if (_hot || widget.pressing) {
      fill = _kHoverWash;
      edge = Colors.transparent;
      hoverGlass = true;
    } else {
      fill = Colors.transparent;
      edge = Colors.transparent;
    }
    final chip = MouseRegion(
      onEnter: (_) {
        setState(() => _hot = true);
        widget.onHover?.call();
      },
      onExit: (_) {
        setState(() => _hot = false);
        widget.onLeave?.call();
      },
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTapDown: (_) {
          final kb = HardwareKeyboard.instance;
          _handledByAlt = kb.isAltPressed && widget.onAltClick != null;
        },
        onTapCancel: () {
          _handledByAlt = false;
        },
        onTap: () {
          if (_handledByAlt) {
            _handledByAlt = false;
            widget.onAltClick?.call();
            return;
          }
          widget.onTap();
        },
        // Long press pins.
        onLongPress: widget.onCmdClick,
        onSecondaryTapDown: widget.onSecondary == null
            ? null
            : (details) => widget.onSecondary!(details.globalPosition),
        child: Transform.scale(
          scale: widget.pressing ? 0.94 : 1,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (widget.showSep)
                Positioned(
                  // Match the text's -0.5 optical nudge so sep + label share
                  // the same vertical center in the chip row.
                  left: widget.sepDotLeft,
                  top: 0,
                  bottom: 0,
                  width: widget.starSep ? _kSepStarSize : _kSepDotSize,
                  child: Center(
                    child: Transform.translate(
                      offset: const Offset(0, -0.5),
                      child: widget.starSep
                          ? PhosphorIcon(
                              PhosphorIconsFill.star,
                              size: _kSepStarSize,
                              color: _kSepStarInk,
                            )
                          : SizedBox(
                              width: _kSepDotSize,
                              height: _kSepDotSize,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: _kDot,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              // Do not set [alignment] — Container expands to max width when
              // alignment is non-null, which forces Wrap to one verb per line.
              // Plain box so Fit changes size in one frame, with no tween.
              Container(
                height: widget.lh,
                padding: EdgeInsets.symmetric(horizontal: widget.chipPad),
                // Always paint a 1px border so selected/hover don't change
                // chip size and overflow the wrap row.
                decoration: BoxDecoration(
                  color: hoverGlass ? null : fill,
                  gradient: hoverGlass
                      ? LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            ffAdapt(const Color(0x1FB4CCE6)),
                            ffAdapt(const Color(0x0AB4CCE6))
                          ],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: hoverGlass ? ffAdapt(const Color(0x14E8EEF4)) : edge,
                    width: 1,
                  ),
                ),
                // height:1 text + Center so glyphs sit mid-pill (not bottom).
                child: Center(
                  widthFactor: 1,
                  child: Transform.translate(
                    offset: const Offset(0, -0.5),
                    child: _label(ink),
                  ),
                ),
              ),
              if (widget.showHomeCode && widget.homeCode != null)
                Positioned(
                  left: -2,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Opacity(
                      opacity: widget.homeDim ? 0.25 : 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.homeHighlight
                              ? ffAdapt(Colors.white)
                              : _kGold,
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: [
                            BoxShadow(
                              color: ffAdapt(const Color(0x66000000)),
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 3,
                          ),
                          child: Text(
                            widget.homeCode!,
                            style: TextStyle(
                              fontFamily: 'SF Mono',
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              height: 1,
                              color: _kGoldInk,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.badge != null)
                Positioned(
                  left: -4,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: widget.showBadge ? 1 : 0,
                      duration: const Duration(milliseconds: 120),
                      child: AnimatedScale(
                        scale: widget.showBadge ? 1 : 0.8,
                        duration: const Duration(milliseconds: 180),
                        curve: _kEase,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: _kGold,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 3,
                            ),
                            child: Text(
                              widget.badge!,
                              style: TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                height: 1,
                                color: _kGoldInk,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // Can't be used at this game timing: dimmed; a click explains why.
    final c = _VerbTimingScope.of(context)?.controller;
    final key = widget.verb.key;
    final blocked = c != null && !c.verbFitsTiming(key);
    return _Morph(
      id: key,
      child: AnimatedOpacity(
        opacity: blocked ? 0.3 : 1,
        duration: const Duration(milliseconds: 200),
        child: Tooltip(
          message: blocked ? c.verbTimingBlockedMessage(key) : '',
          child: chip,
        ),
      ),
    );
  }

  Widget _label(Color ink) {
    final score = widget.score;
    final text = widget.verb.label;
    // Tight line box; chip Center places glyphs mid-pill.
    const styleHeight = 1.0;
    final style = _verbIndexTextStyle(
      fontSize: widget.fs,
      height: styleHeight,
      color: ink,
      thinFace: true,
    );
    if (score == null || score.ranges.isEmpty) {
      return Text(
        text,
        softWrap: false,
        textHeightBehavior: const TextHeightBehavior(
          applyHeightToFirstAscent: false,
          applyHeightToLastDescent: false,
        ),
        style: style,
      );
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final (start, len) in score.ranges) {
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start)));
      }
      spans.add(TextSpan(
        text: text.substring(start, math.min(start + len, text.length)),
        style: TextStyle(color: _kMatch),
      ));
      cursor = start + len;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      softWrap: false,
      textHeightBehavior: const TextHeightBehavior(
        applyHeightToFirstAscent: false,
        applyHeightToLastDescent: false,
      ),
    );
  }
}

class _EmptyMatches extends StatelessWidget {
  const _EmptyMatches({required this.query, required this.onAdd});

  final String query;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 12),
      child: Column(
        children: [
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: FfTokens.nocturneT3,
              ),
              children: [
                const TextSpan(text: 'No verb matches '),
                TextSpan(
                  text: '"$query"',
                  style: TextStyle(
                    color: FfTokens.nocturneTx,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: onAdd,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    ffAdapt(const Color(0xFF243848)),
                    ffAdapt(const Color(0xFF15242E)),
                    ffAdapt(const Color(0xFF0E181F)),
                  ],
                  stops: [0, 0.6, 1],
                ),
                boxShadow: [
                  BoxShadow(
                    color: FfTokens.nocturneAc.withValues(alpha: 0.95),
                    blurRadius: 0,
                    spreadRadius: 1,
                  ),
                  BoxShadow(
                    color: FfTokens.nocturneAc.withValues(alpha: 0.25),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsRegular.plus,
                      size: 14,
                      color: ffAdapt(Colors.white),
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Add as custom verb',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ffAdapt(Colors.white),
                      ),
                    ),
                    SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: ffAdapt(const Color(0x40000000)),
                        borderRadius: BorderRadius.all(Radius.circular(4)),
                        border: Border.fromBorderSide(
                          BorderSide(color: ffAdapt(const Color(0x2EE8EEF4))),
                        ),
                      ),
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        child: Text(
                          '↵',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: FfTokens.nocturneTx,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortcutsCard extends StatelessWidget {
  const _ShortcutsCard({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    const rows = [
      ('Type', 'Filter verbs'),
      ('F', 'All · Faves'),
      ('↑ ↓ ← →', 'Move'),
      ('Tab', 'Next match'),
      ('↵', 'Pick focused verb'),
      ('⇧ ↵', 'Add / remove favorite'),
      ('Long press', 'Pin / unpin verb'),
      ('⌘ 1–9', 'Pick favorite'),
      ('Hold ⌥', 'Show two-key codes'),
      ('⌘ Z', 'Undo'),
      ('Esc', 'Clear / close'),
    ];
    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        onTap: () {},
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: ffAdapt(const Color(0xF71E242A)),
            borderRadius: BorderRadius.circular(11),
            boxShadow: [
              BoxShadow(
                color: FfTokens.nocturneLn2,
                blurRadius: 0,
                spreadRadius: 1,
              ),
              BoxShadow(
                color: ffAdapt(const Color(0x80000000)),
                blurRadius: 40,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(6, 2, 6, 6),
                  child: Text(
                    'SHORTCUTS',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.88,
                      color: FfTokens.nocturneT3,
                    ),
                  ),
                ),
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Text(
                          row.$1,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: FfTokens.nocturneTx,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          row.$2,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12.5,
                            color: FfTokens.nocturneT2,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Verb Index right-click menu, on the shared frosted-glass surface.
Future<String?> _showVerbIndexContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required String verbLabel,
  required bool isFavorite,
  required bool isPinned,
  required bool isQuick,
}) {
  return showFfPopover<String>(
    context: context,
    globalPosition: globalPosition,
    width: 208,
    builder: (context, close) => Padding(
      padding: const EdgeInsets.all(5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FfMenuHeader(verbLabel),
          FfMenuActionRow(
            icon:
                isFavorite ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
            label: isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
            shortcut: '⇧↵',
            onTap: () => close('favorite'),
          ),
          FfMenuActionRow(
            icon: isQuick ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
            label: isQuick ? 'Remove from Quick verbs' : 'Add to Quick verbs',
            onTap: () => close('quick'),
          ),
          FfMenuActionRow(
            icon: isPinned
                ? PhosphorIconsFill.pushPin
                : PhosphorIconsRegular.pushPin,
            label: isPinned ? 'Unpin Verb' : 'Pin Verb',
            onTap: () => close('pin'),
          ),
          FfMenuActionRow(
            icon: PhosphorIconsRegular.pencilSimple,
            label: 'Edit verb…',
            onTap: () => close('edit'),
          ),
        ],
      ),
    ),
  );
}

class _QuickVerbPickerDialog extends StatefulWidget {
  const _QuickVerbPickerDialog({
    required this.verbs,
    required this.isQuick,
    required this.canAddMore,
    required this.onToggle,
  });

  final List<EffectiveVerb> verbs;
  final bool Function(String key) isQuick;
  final bool Function() canAddMore;
  final Future<void> Function(String key) onToggle;

  @override
  State<_QuickVerbPickerDialog> createState() => _QuickVerbPickerDialogState();
}

class _QuickVerbPickerDialogState extends State<_QuickVerbPickerDialog> {
  static Color get _starInk => ffAdapt(const Color(0xFF7FB4CF));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: FfTokens.nocturneSf,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: FfTokens.nocturneLn),
      ),
      titlePadding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      title: Row(
        children: [
          PhosphorIcon(
            PhosphorIconsFill.star,
            size: 16,
            color: _starInk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Quick verbs',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: FfTokens.nocturneTx,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'Done',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontWeight: FontWeight.w600,
                color: FfTokens.accentHover,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 340,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  // Close this dialog; categories are edited from the remote
                  // wheel pencil / Big Picture remote hold-still edit.
                  Navigator.of(context).pop('wheelCategories');
                },
                child: Text(
                  'Wheel categories…',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.accentHover,
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.verbs.length,
                itemBuilder: (context, i) {
                  final v = widget.verbs[i];
                  final on = widget.isQuick(v.key);
                  final lockedOut = !on && !widget.canAddMore();
                  return ListTile(
                    dense: true,
                    enabled: on || !lockedOut,
                    onTap: lockedOut
                        ? null
                        : () async {
                            await widget.onToggle(v.key);
                            if (mounted) setState(() {});
                          },
                    leading: PhosphorIcon(
                      on ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
                      size: 16,
                      color: on ? _starInk : FfTokens.nocturneT3,
                    ),
                    title: Text(
                      v.label,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: lockedOut
                            ? FfTokens.nocturneT3
                            : FfTokens.nocturneTx,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoisePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ffAdapt(const Color(0x0AE8EEF4));
    final rng = math.Random(7);
    final count = (size.width * size.height / 90).clamp(40, 900).toInt();
    for (var i = 0; i < count; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      canvas.drawRect(Rect.fromLTWH(x, y, 1, 1), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
