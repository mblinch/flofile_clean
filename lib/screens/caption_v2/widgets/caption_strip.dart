import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../caption_style/getty_editors_note.dart';
import '../../../services/mac_spell_check_service.dart';
import '../../../services/preferences_service.dart';
import '../../../caption_style/caption_frame.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/ff_menu.dart';
import '../data/caption_v2_controller.dart' show CaptionProvenanceSpan;
import '../layout/caption_v2_search.dart' show kFirebarTapGroup;
import 'aa_text_size_control.dart';
import 'freeform_pill.dart';

/// One editable value chip inside [CaptionStrip].
class CaptionChipData {
  const CaptionChipData({
    required this.id,
    this.label,
    this.placeholder = '…',
  });

  final String id;

  /// Filled chip text. Null/empty → dashed empty chip with [placeholder].
  final String? label;
  final String placeholder;

  bool get isEmpty => label == null || label!.trim().isEmpty;
}

/// The open photo's caption states a game timing its neighbours rule out
/// (a 3rd-period caption among 2nd-period shots). The period strip flags
/// it: a dashed amber ring on [expected] and a badge that picks it.
class TimingCheck {
  const TimingCheck({
    required this.said,
    required this.expected,
    required this.saidWords,
    required this.expectedWords,
    this.onFix,
  });

  /// Timing tags (PRE, 2ND, Q3, 1H, OT…).
  final String said;
  final String expected;

  /// The same, in words ("3rd period").
  final String saidWords;
  final String expectedWords;

  /// Picks [expected] on the period buttons.
  final VoidCallback? onFix;
}

/// The Info layout's game-time picker — Pre-game / Game / Post-game tabs,
/// the period buttons in a notched pill under Game, and the timing check —
/// for the other layouts (Firebar, Visual, the phone remote, mobile).
class GameTimePicker extends StatelessWidget {
  const GameTimePicker({
    super.key,
    required this.inning,
    required this.regulationCount,
    required this.extraLabel,
    required this.preSelected,
    required this.postSelected,
    required this.onInningSelected,
    this.maxInning,
    this.segmentPrefix,
    this.selectedHalf,
    this.quarterMode = false,
    this.onQuarterModeChanged,
    this.onHalfSelected,
    this.onPreTap,
    this.onPostTap,
    this.timingCheck,
    this.spreadPeriods = false,
    this.compactRow = false,
    this.unitLabel = '',
  });

  /// The sport's word for a period (Inning, Period, Quarter, Half), shown
  /// before the buttons.
  final String unitLabel;

  /// Space the period buttons evenly across the whole pill (Visual).
  final bool spreadPeriods;

  /// Phone: one row, Pre · periods spread across · Post.
  final bool compactRow;

  final int inning;
  final int regulationCount;
  final int? maxInning;
  final String extraLabel;

  /// 'Q' for sports played in halves or quarters.
  final String? segmentPrefix;
  final String? selectedHalf;
  final bool quarterMode;
  final ValueChanged<bool>? onQuarterModeChanged;
  final ValueChanged<String>? onHalfSelected;
  final ValueChanged<int> onInningSelected;
  final bool preSelected;
  final bool postSelected;

  /// Toggle pre / post game (tap again to go back to the game).
  final VoidCallback? onPreTap;
  final VoidCallback? onPostTap;
  final TimingCheck? timingCheck;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return _InningCard(
      inningLabel: '$inning',
      timingUnitLabel: unitLabel,
      inning: inning,
      regulationCount: regulationCount,
      maxInning: maxInning ?? regulationCount + 1,
      extraLabel: extraLabel,
      segmentPrefix: segmentPrefix,
      selectedHalf: selectedHalf,
      quarterMode: quarterMode,
      onQuarterModeChanged: onQuarterModeChanged,
      onHalfSelected: onHalfSelected,
      onInningSelected: onInningSelected,
      onInningDecrement: null,
      onInningIncrement: null,
      inningDisabled: preSelected || postSelected,
      onInningActivate: null,
      preSelected: preSelected,
      postSelected: postSelected,
      onPreTap: onPreTap,
      onPostTap: onPostTap,
      mlbTimestampVisible: false,
      mlbTimestampEnabled: false,
      mlbTimestampLoading: false,
      mlbTimestampMatched: false,
      onMlbTimestampTap: null,
      timingCheck: timingCheck,
      tokens: t,
      showLabel: false,
      spreadPeriods: spreadPeriods,
      compactRow: compactRow,
    );
  }
}

// Was amber; now a quiet steel so the inning row carries no yellow.
Color get _kTimingAmber => ffAdapt(const Color(0xFF9DB4CC));

/// Caption sentence with player / verb / RBI / inning as inline editable chips.
///
/// A dashed outlined chip means that value is still empty.
class CaptionStrip extends StatelessWidget {
  const CaptionStrip({
    super.key,
    required this.leading,
    required this.chips,
    required this.trailing,
    this.fullCaption,
    this.captionFrame,
    this.highlightPhrases = const [],
    this.verbHighlightPhrases = const [],
    this.pinnedVerbPhrase,
    this.provenanceSpans = const [],
    this.unmatchedTip,
    this.onChipTap,
    this.inningLabel,
    this.timingUnitLabel = 'Inning',
    this.inning,
    this.regulationCount = 9,
    this.maxInning,
    this.extraLabel = 'X',
    this.segmentPrefix,
    this.selectedHalf,
    this.quarterMode = false,
    this.onQuarterModeChanged,
    this.onHalfSelected,
    this.onInningSelected,
    this.onInningDecrement,
    this.onInningIncrement,
    this.inningDisabled = false,
    this.onInningActivate,
    this.preSelected = false,
    this.postSelected = false,
    this.onPreTap,
    this.onPostTap,
    this.inningStepperOnly = false,
    this.mlbTimestampVisible = false,
    this.mlbTimestampEnabled = false,
    this.mlbTimestampLoading = false,
    this.mlbTimestampMatched = false,
    this.onMlbTimestampTap,
    this.showGettyEditorsNotes = false,
    this.selectedGettyEditorsNote,
    this.gettyEditorsNoteCustomText = '',
    this.onGettyEditorsNoteChanged,
    this.personality,
    this.onPersonalityChanged,
    this.headline,
    this.onHeadlineChanged,
    this.keywords,
    this.onKeywordsChanged,
    this.onCaptionChanged,
    this.onCaptionEditingComplete,
    this.captionHint =
        'Caption will appear here as you add players and a verb.',
    this.onEditTap,
    this.headerActions,
    this.footer,
    this.periodElsewhere = false,
    this.timingCheck,
    this.firebarActive = false,
    this.firebarShellKey,
    this.fillHeight = false,
    this.resizeGrip,
    this.multiWriteCount = 0,
    this.compact = false,
    this.collapsedLines = 3,
    this.captionExpanded = false,
    this.onCaptionExpandedChanged,
    this.onClear,
    this.onFreeformToggle,
    this.freeformOn = false,
    this.fileCaptionLabel,
    this.onRevertFileCaption,
    this.subjectName = '',
    this.captionFocusRequest = 0,
    this.captionIdentity,
    this.captionFromFile = false,
  });

  /// The caption shown is the one already saved in the photo. It appears at
  /// once: only words the user just picked type in.
  final bool captionFromFile;

  /// Which photo the caption belongs to. When it changes the new caption
  /// appears at once instead of typing in.
  final Object? captionIdentity;

  /// Static text before the first chip (e.g. "Toronto Blue Jays ").
  final String leading;

  /// Ordered editable chips (player, verb, RBI, …).
  final List<CaptionChipData> chips;

  /// Static text after the chips (e.g. " in the … against …").
  final String trailing;

  /// When set (complete selection + caption style), show the full rendered
  /// caption instead of the chip sentence.
  final String? fullCaption;

  /// Phrases within [fullCaption] drawn in Firebar orange (players).
  /// Template frame used to dim the dateline / venue / credit.
  final CaptionFrame? captionFrame;
  final List<String> highlightPhrases;

  /// Verb / action phrases drawn in a warmer amber orange.
  final List<String> verbHighlightPhrases;

  /// When set, matching verb highlights show a pin icon before the text.
  final String? pinnedVerbPhrase;

  /// Phrases with hover tips explaining where caption pieces came from.
  final List<CaptionProvenanceSpan> provenanceSpans;

  /// Hover tip for caption text that is not covered by [provenanceSpans].
  final String? unmatchedTip;

  final ValueChanged<String>? onChipTap;

  /// When set, [fullCaption] is shown in an editable field (mouse + keyboard).
  final ValueChanged<String>? onCaptionChanged;

  /// Called when the caption field loses focus after typing.
  final VoidCallback? onCaptionEditingComplete;
  final String captionHint;

  /// Current inning display (e.g. "2nd"). Null hides the inning controls.
  final String? inningLabel;

  /// Left label for the timing bar ("Inning", "Half/Quarter", …).
  final String timingUnitLabel;
  final int? inning;
  final int regulationCount;

  /// Highest selectable inning. When greater than [regulationCount] + 1
  /// (baseball), squares page by nines with arrow controls up to this value.
  final int? maxInning;
  final String extraLabel;

  /// When set (e.g. `Q`), regulation squares show `Q1`… instead of `1`….
  final String? segmentPrefix;

  /// Basketball/WNBA half selection (`1H` / `2H`).
  final String? selectedHalf;

  /// When true, basketball shows quarters. When false, it shows halves.
  final bool quarterMode;
  final ValueChanged<bool>? onQuarterModeChanged;
  final ValueChanged<String>? onHalfSelected;
  final ValueChanged<int>? onInningSelected;
  final VoidCallback? onInningDecrement;
  final VoidCallback? onInningIncrement;
  final bool inningDisabled;
  final VoidCallback? onInningActivate;

  /// When false, the timing bar controls are greyed out (Time of Game off).

  final bool preSelected;
  final bool postSelected;
  final VoidCallback? onPreTap;
  final VoidCallback? onPostTap;

  /// Mobile compact mode: only the +/- stepper (no Pre/Post, squares, or clock).
  final bool inningStepperOnly;
  final bool mlbTimestampVisible;
  final bool mlbTimestampEnabled;
  final bool mlbTimestampLoading;
  final bool mlbTimestampMatched;
  final VoidCallback? onMlbTimestampTap;

  /// Getty-only "Add Editors Note" dropdown on the right of the period bar.
  final bool showGettyEditorsNotes;
  final GettyEditorsNote? selectedGettyEditorsNote;
  final String gettyEditorsNoteCustomText;
  final void Function(GettyEditorsNote? note, {String? customText})?
      onGettyEditorsNoteChanged;

  final String? personality;
  final ValueChanged<String>? onPersonalityChanged;
  final String? headline;
  final ValueChanged<String>? onHeadlineChanged;
  final String? keywords;
  final ValueChanged<String>? onKeywordsChanged;
  final VoidCallback? onEditTap;

  /// Right-side header actions (account, settings, new session, …).
  final Widget? headerActions;
  final Widget? footer;

  /// The game-time row lives elsewhere (under the Verbs header, via
  /// [periodRow]); the card drops its bottom bar and the editor's note
  /// moves into the header beside Freeform.
  final bool periodElsewhere;

  /// Timing-order warning shown in the period strip, if any.
  final TimingCheck? timingCheck;

  /// When true, period + Firebar share one orange shell border.
  final bool firebarActive;

  /// Optional key on that shared shell (dim overlay hole while Firebar is open).
  final GlobalKey? firebarShellKey;

  /// Stretch the caption area to the parent's height. The text scrolls when
  /// it is taller than the box.
  final bool fillHeight;

  /// Optional resize grip drawn inside the caption box (bottom centre).
  final Widget? resizeGrip;

  /// When ≥ 2, the caption panel alerts that Save writes to this many photos.
  final int multiWriteCount;

  /// Mobile stack: personality + Clear, caption clamped to [collapsedLines],
  /// tap/caret expands. Same caption/period controls as desktop.
  final bool compact;
  final int collapsedLines;
  final bool captionExpanded;
  final ValueChanged<bool>? onCaptionExpandedChanged;
  final VoidCallback? onClear;

  /// Freeform pill toggle (right of the subject name).
  final VoidCallback? onFreeformToggle;
  final bool freeformOn;
  final String? fileCaptionLabel;
  final VoidCallback? onRevertFileCaption;
  final String subjectName;

  final int captionFocusRequest;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    if (compact) {
      return _CompactCaptionStrip(strip: this, tokens: t);
    }

    final period = periodElsewhere ? null : _periodBar(t);
    final notes = periodElsewhere &&
            showGettyEditorsNotes &&
            onGettyEditorsNoteChanged != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "EDITOR'S NOTE",
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontWeight: FontWeight.w700,
                  fontSize: 10.5,
                  letterSpacing: 1.47,
                  height: 1,
                  color: ffAdapt(const Color(0xFF6A6E73)),
                ),
              ),
              const SizedBox(width: 6),
              _GettyEditorsNoteDropdown(
                selected: selectedGettyEditorsNote,
                customText: gettyEditorsNoteCustomText,
                tokens: t,
                onChanged: onGettyEditorsNoteChanged!,
              ),
            ],
          )
        : null;
    final panel = _CaptionPanel(
      tokens: t,
      onTap: onEditTap,
      fillHeight: fillHeight,
      multiWriteCount: multiWriteCount,
      resizeGrip: resizeGrip,
      characterCount: (fullCaption ?? '').trim().length,
      headerTrailing: onPersonalityChanged == null
          ? null
          : _PersonalityBar(
              value: personality ?? '',
              tokens: t,
              onChanged: onPersonalityChanged!,
            ),
      headerActions: notes == null
          ? headerActions
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (headerActions != null) ...[
                  headerActions!,
                  const SizedBox(width: 12),
                ],
                notes,
              ],
            ),
      periodFooter: period,
      childBuilder: (captionSize) => _captionText(
        t,
        captionSize,
        fill: fillHeight,
      ),
    );

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (fillHeight) Expanded(child: panel) else panel,
          if (footer != null) ...[
            const SizedBox(height: 4),
            _FirebarPeriodShell(
              active: firebarActive,
              shellKey: firebarShellKey,
              child: footer!,
            ),
          ],
          if (onHeadlineChanged != null) ...[
            const SizedBox(height: 4),
            _MetadataBar(
              label: 'HEADLINE',
              hintText: 'Enter headline',
              value: headline ?? '',
              tokens: t,
              onChanged: onHeadlineChanged!,
            ),
          ],
          if (onKeywordsChanged != null) ...[
            const SizedBox(height: 4),
            _MetadataBar(
              label: 'KEYWORDS',
              hintText: 'Comma-separated keywords',
              value: keywords ?? '',
              tokens: t,
              onChanged: onKeywordsChanged!,
            ),
          ],
        ],
      ),
    );
  }

  /// Lines reserved for the live caption so wrapping never shoves Save /
  /// roster / verb UI under the cursor. Longer text scrolls inside.
  static const int fixedCaptionLines = 4;

  Widget _captionText(
    FfTokens t,
    double captionSize, {
    bool fill = false,
  }) {
    final captionStyle = t.captionStyle.copyWith(
      fontSize: captionSize,
      fontWeight: FontWeight.w400,
      color: ffAdapt(const Color(0xFFE2E7EC)),
      height: 1.45,
    );
    final lineHeight = captionSize * 1.45;
    final textChild = onCaptionChanged != null
        ? _CaptionEditor(
            value: fullCaption ?? '',
            hintText: captionHint,
            tokens: t,
            fontSize: captionSize,
            freeform: freeformOn,
            highlightPhrases: highlightPhrases,
            verbHighlightPhrases: verbHighlightPhrases,
            pinnedVerbPhrase: pinnedVerbPhrase,
            provenanceSpans: provenanceSpans,
            unmatchedTip: unmatchedTip,
            frame: captionFrame,
            onChanged: onCaptionChanged!,
            onEditingComplete: onCaptionEditingComplete,
            captionFocusRequest: captionFocusRequest,
            identity: captionIdentity,
            fromFile: captionFromFile,
          )
        : fullCaption != null && fullCaption!.trim().isNotEmpty
            ? Text.rich(
                _captionAnnotatedSpan(
                  fullCaption!,
                  firebarPhrases: highlightPhrases,
                  verbPhrases: verbHighlightPhrases,
                  pinnedVerbPhrase: pinnedVerbPhrase,
                  provenance: provenanceSpans,
                  base: captionStyle,
                  firebarColor: FfTokens.firebar,
                  verbColor: FfTokens.captionVerb,
                  provenanceColor: t.accent,
                  tokens: t,
                  interactiveTips: true,
                  unmatchedTip: unmatchedTip,
                ),
              )
            : Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 4,
                children: [
                  Text(leading, style: captionStyle),
                  for (final chip in chips.where((chip) => !chip.isEmpty))
                    _CaptionChip(
                      data: chip,
                      tokens: t,
                      onTap:
                          onChipTap == null ? null : () => onChipTap!(chip.id),
                    ),
                  if (trailing.isNotEmpty) Text(trailing, style: captionStyle),
                ],
              );
    // Fixed-height box (empty hint and full Getty sentence share the same
    // space) so nothing below the caption jumps when lines wrap.
    if (fill) {
      return SingleChildScrollView(child: textChild);
    }
    return SizedBox(
      height: lineHeight * fixedCaptionLines,
      child: SingleChildScrollView(child: textChild),
    );
  }

  /// Just the game-time row (no editor's note), for placing outside the
  /// caption card — under the Verbs header. Null when there is nothing to
  /// pick.
  Widget? periodRow(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return _periodBar(t, notes: false, footer: false);
  }

  /// Period strip for the caption card footer — same chrome as Big Picture.
  Widget? _periodBar(FfTokens t, {bool notes = true, bool footer = true}) {
    final withNotes = notes && showGettyEditorsNotes;
    if (inningLabel == null &&
        onPreTap == null &&
        onPostTap == null &&
        !withNotes) {
      return null;
    }
    return _InningCard(
      inningLabel: inningLabel,
      timingUnitLabel: timingUnitLabel,
      inning: inning,
      regulationCount: regulationCount,
      extraLabel: extraLabel,
      maxInning: maxInning,
      segmentPrefix: segmentPrefix,
      selectedHalf: selectedHalf,
      quarterMode: quarterMode,
      onQuarterModeChanged: inningStepperOnly ? null : onQuarterModeChanged,
      onHalfSelected: inningStepperOnly ? null : onHalfSelected,
      onInningSelected: onInningSelected,
      onInningDecrement: onInningDecrement,
      onInningIncrement: onInningIncrement,
      inningDisabled: inningDisabled,
      onInningActivate: onInningActivate,
      preSelected: preSelected,
      postSelected: postSelected,
      onPreTap: inningStepperOnly ? null : onPreTap,
      onPostTap: inningStepperOnly ? null : onPostTap,
      mlbTimestampVisible: inningStepperOnly ? false : mlbTimestampVisible,
      mlbTimestampEnabled: mlbTimestampEnabled,
      mlbTimestampLoading: mlbTimestampLoading,
      mlbTimestampMatched: mlbTimestampMatched,
      onMlbTimestampTap: onMlbTimestampTap,
      showGettyEditorsNotes: withNotes,
      selectedGettyEditorsNote: selectedGettyEditorsNote,
      gettyEditorsNoteCustomText: gettyEditorsNoteCustomText,
      onGettyEditorsNoteChanged: onGettyEditorsNoteChanged,
      stepperOnly: inningStepperOnly,
      timingCheck: timingCheck,
      tokens: t,
      flat: footer,
      cardFooter: footer,
      showLabel: footer,
    );
  }
}

/// Orange outline around period + Firebar while Firebar is active.
class _FirebarPeriodShell extends StatelessWidget {
  const _FirebarPeriodShell({
    required this.active,
    required this.child,
    this.shellKey,
  });

  final bool active;
  final Widget child;
  final GlobalKey? shellKey;

  @override
  Widget build(BuildContext context) {
    // Overlay the orange ring so activating Firebar does not grow past the
    // idle two-box footprint (period + Firebar).
    final shell = AnimatedContainer(
      key: shellKey,
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: active ? ffAdapt(const Color(0xFF1A232D)) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        children: [
          child,
          if (active)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: FfTokens.firebar.withValues(alpha: 0.7),
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (!active) return shell;
    return TapRegion(
      groupId: kFirebarTapGroup,
      child: shell,
    );
  }
}

/// Mobile arrangement of the same [CaptionStrip] fields — not a fork.
class _CompactCaptionStrip extends StatelessWidget {
  const _CompactCaptionStrip({
    required this.strip,
    required this.tokens,
  });

  final CaptionStrip strip;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    final expanded = strip.captionExpanded;
    final text = (strip.fullCaption ?? '').trim();
    final pers = (strip.personality ?? '').trim();
    final captionStyle = tokens.captionStyle.copyWith(
      fontSize: 13,
      height: 19 / 13,
      color: tokens.textSecondary,
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                strip.freeformOn
                    ? 'Freeform'
                    : (strip.subjectName.trim().isNotEmpty
                        ? strip.subjectName
                        : (pers.isEmpty ? '—' : pers)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: strip.freeformOn ? tokens.textSecondary : tokens.text,
                  height: 1,
                ),
              ),
            ),
            if (strip.onFreeformToggle != null) ...[
              const SizedBox(width: 6),
              FreeformPill(
                on: strip.freeformOn,
                onTap: strip.onFreeformToggle!,
              ),
            ],
            if (strip.onClear != null)
              TextButton(
                onPressed: strip.onClear,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  foregroundColor: tokens.textTertiary,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsRegular.xCircle,
                      size: 15,
                      color: tokens.textTertiary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Clear',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: tokens.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            IconButton(
              tooltip: expanded ? 'Collapse' : 'Expand',
              visualDensity: VisualDensity.compact,
              onPressed: strip.onCaptionExpandedChanged == null
                  ? null
                  : () => strip.onCaptionExpandedChanged!(!expanded),
              icon: PhosphorIcon(
                expanded
                    ? PhosphorIconsRegular.caretUp
                    : PhosphorIconsRegular.caretDown,
                size: 16,
                color: tokens.textTertiary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: strip.onCaptionExpandedChanged == null
              ? null
              : () => strip.onCaptionExpandedChanged!(!expanded),
          child: expanded
              ? ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: strip.onCaptionChanged != null
                        ? _CaptionEditor(
                            value: strip.fullCaption ?? '',
                            hintText: strip.captionHint,
                            tokens: tokens,
                            fontSize: 13,
                            freeform: strip.freeformOn,
                            highlightPhrases: strip.highlightPhrases,
                            verbHighlightPhrases: strip.verbHighlightPhrases,
                            pinnedVerbPhrase: strip.pinnedVerbPhrase,
                            provenanceSpans: strip.provenanceSpans,
                            unmatchedTip: strip.unmatchedTip,
                            onChanged: strip.onCaptionChanged!,
                            onEditingComplete: strip.onCaptionEditingComplete,
                            captionFocusRequest: strip.captionFocusRequest,
                            identity: strip.captionIdentity,
                            fromFile: strip.captionFromFile,
                          )
                        : Text(
                            text.isEmpty ? strip.captionHint : text,
                            style: captionStyle,
                          ),
                  ),
                )
              : Text(
                  text.isEmpty ? strip.captionHint : text,
                  maxLines: strip.collapsedLines,
                  overflow: TextOverflow.ellipsis,
                  style: captionStyle,
                ),
        ),
        if (strip.inningLabel != null ||
            strip.onPreTap != null ||
            strip.onPostTap != null ||
            strip.showGettyEditorsNotes) ...[
          const SizedBox(height: 8),
          _InningCard(
            inningLabel: strip.inningLabel,
            timingUnitLabel: strip.timingUnitLabel,
            inning: strip.inning,
            regulationCount: strip.regulationCount,
            extraLabel: strip.extraLabel,
            maxInning: strip.maxInning,
            segmentPrefix: strip.segmentPrefix,
            selectedHalf: strip.selectedHalf,
            quarterMode: strip.quarterMode,
            onQuarterModeChanged: strip.onQuarterModeChanged,
            onHalfSelected: strip.onHalfSelected,
            onInningSelected: strip.onInningSelected,
            onInningDecrement: strip.onInningDecrement,
            onInningIncrement: strip.onInningIncrement,
            inningDisabled: strip.inningDisabled,
            onInningActivate: strip.onInningActivate,
            preSelected: strip.preSelected,
            postSelected: strip.postSelected,
            onPreTap: strip.onPreTap,
            onPostTap: strip.onPostTap,
            mlbTimestampVisible: strip.mlbTimestampVisible,
            mlbTimestampEnabled: strip.mlbTimestampEnabled,
            mlbTimestampLoading: strip.mlbTimestampLoading,
            mlbTimestampMatched: strip.mlbTimestampMatched,
            onMlbTimestampTap: strip.onMlbTimestampTap,
            showGettyEditorsNotes: strip.showGettyEditorsNotes,
            selectedGettyEditorsNote: strip.selectedGettyEditorsNote,
            gettyEditorsNoteCustomText: strip.gettyEditorsNoteCustomText,
            onGettyEditorsNoteChanged: strip.onGettyEditorsNoteChanged,
            stepperOnly: strip.inningStepperOnly,
            timingCheck: strip.timingCheck,
            tokens: tokens,
          ),
        ],
      ],
    );
    return Container(
      width: double.infinity,
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: body,
    );
  }
}

class _CaptionEditor extends StatefulWidget {
  const _CaptionEditor({
    required this.value,
    required this.hintText,
    required this.tokens,
    required this.onChanged,
    this.onEditingComplete,
    this.fontSize = 17,
    this.freeform = false,
    this.frame,
    this.highlightPhrases = const [],
    this.verbHighlightPhrases = const [],
    this.pinnedVerbPhrase,
    this.provenanceSpans = const [],
    this.unmatchedTip,
    this.captionFocusRequest = 0,
    this.identity,
    this.fromFile = false,
  });

  final String value;
  final Object? identity;

  /// [value] is the caption already in the photo: show it without typing.
  final bool fromFile;
  final String hintText;
  final FfTokens tokens;
  final double fontSize;
  final bool freeform;
  final ValueChanged<String> onChanged;
  final VoidCallback? onEditingComplete;

  /// The template's fixed text, drawn quieter than the live sentence.
  final CaptionFrame? frame;
  final List<String> highlightPhrases;
  final List<String> verbHighlightPhrases;
  final String? pinnedVerbPhrase;
  final List<CaptionProvenanceSpan> provenanceSpans;
  final String? unmatchedTip;
  final int captionFocusRequest;

  @override
  State<_CaptionEditor> createState() => _CaptionEditorState();
}

class _CaptionEditorState extends State<_CaptionEditor>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _controller;

  /// Characters added by the last outside edit, revealed one by one.
  ({int start, int end})? _typing;
  late final AnimationController _typeCtrl = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _typing = null);
      }
    });
  final _focusNode = FocusNode(debugLabel: 'Caption editor');

  /// Words that changed on the last outside edit (player/verb pick), and a
  /// serial that restarts the fade each time.
  ({int start, int end})? _flash;
  int _flashSerial = 0;

  /// The flash marks typed-in text (white glow) rather than changed words.
  bool _flashTyped = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      widget.onEditingComplete?.call();
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _CaptionEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_focusNode.hasFocus) {
      // A caption that is already in the photo just appears.
      final fresh = oldWidget.identity == widget.identity && !widget.fromFile;
      final inserted =
          fresh ? _captionInsertedRange(oldWidget.value, widget.value) : null;
      _flash = inserted;
      if (inserted != null) _flashSerial++;
      _startTyping(
        fresh ? _captionTypedRange(oldWidget.value, widget.value) : null,
      );
      // Typed-in text needs no glow or highlight: the typewriter shows it.
      _flashTyped = false;
      if (_typing != null) _flash = null;
    } else if (oldWidget.value != widget.value) {
      _startTyping(null);
    }
    if (oldWidget.value != widget.value && _controller.text != widget.value) {
      // Keep the caret where the user left it while editing. Jumping to the
      // end on every external rewrite (freeform matchup sync, etc.) is jarring.
      final previous = _controller.selection;
      final max = widget.value.length;
      final TextSelection nextSelection;
      if (_focusNode.hasFocus && previous.isValid) {
        nextSelection = TextSelection(
          baseOffset: previous.baseOffset.clamp(0, max),
          extentOffset: previous.extentOffset.clamp(0, max),
          affinity: previous.affinity,
        );
      } else {
        nextSelection = TextSelection.collapsed(offset: max);
      }
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: nextSelection,
      );
    }
    if (oldWidget.captionFocusRequest != widget.captionFocusRequest &&
        !_focusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusNode.requestFocus();
      });
    }
  }

  /// How long the letters take to type in; the cursor then lingers for
  /// [_cursorTailMs] and fades away.
  int _typeMs = 0;
  static const _cursorTailMs = 700;

  void _startTyping(({int start, int end})? range) {
    _typeCtrl.stop();
    // Preferences → Appearance → Typewriter effect.
    _typing = ffCaptionTypewriter.value ? range : null;
    if (_typing == null) return;
    range = _typing!;
    final chars = range.end - range.start;
    _typeMs = (chars * 26).clamp(180, 1000);
    _typeCtrl
      ..duration = Duration(milliseconds: _typeMs + _cursorTailMs)
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _typeCtrl.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _hasAnnotations =>
      widget.highlightPhrases.isNotEmpty ||
      widget.verbHighlightPhrases.isNotEmpty ||
      widget.provenanceSpans.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final baseStyle = t.captionStyle.copyWith(
      fontSize: widget.fontSize,
      fontWeight: FontWeight.w400,
      color: ffAdapt(const Color(0xFFE2E7EC)),
      height: 1.45,
    );
    final text = _controller.text;

    // Typing stays plain text. Colours and source tips return when focus leaves.
    if (_focusNode.hasFocus) {
      return _plainField(baseStyle, t);
    }

    final hasBoilerplate =
        _captionBoilerplateRanges(text, widget.frame).isNotEmpty;
    final showRich = text.trim().isNotEmpty &&
        (_hasAnnotations ||
            hasBoilerplate ||
            _flash != null ||
            _typing != null ||
            (widget.unmatchedTip?.trim().isNotEmpty ?? false));

    // Unfocused: show tip-able highlights. Tap/focus switches to the editor.
    if (showRich) {
      return Focus(
        focusNode: _focusNode,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => _focusNode.requestFocus(),
          child: TweenAnimationBuilder<double>(
            key: ValueKey(_flashSerial),
            tween: Tween(begin: _flash == null ? 0 : 1, end: 0),
            // Typed-in glow holds bright, then settles; word flash is quick.
            duration: Duration(milliseconds: _flashTyped ? 3000 : 1400),
            curve: _flashTyped ? Curves.easeInCubic : Curves.easeOutCubic,
            builder: (context, strength, _) => AnimatedBuilder(
              animation: _typeCtrl,
              builder: (context, _) {
                final fx = _typingFx(text);
                return _TypewriterMask(
                  fx: fx,
                  cursorHeight: (baseStyle.fontSize ?? 14) * 1.2,
                  child: Text.rich(
                    _captionAnnotatedSpan(
                      text,
                      firebarPhrases: widget.highlightPhrases,
                      verbPhrases: widget.verbHighlightPhrases,
                      pinnedVerbPhrase: widget.pinnedVerbPhrase,
                      provenance: widget.provenanceSpans,
                      base: baseStyle,
                      firebarColor: FfTokens.firebar,
                      verbColor: FfTokens.captionVerb,
                      provenanceColor: t.accent,
                      tokens: t,
                      interactiveTips: true,
                      unmatchedTip: widget.unmatchedTip,
                      frame: widget.frame,
                      flash: _flash,
                      flashStrength: strength,
                      flashColor: _flashTyped
                          ? ffAdapt(const Color(0xFFFFFFFF))
                          : FfTokens.firebar,
                      flashGlow: _flashTyped,
                      typing: fx,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    return _plainField(baseStyle, t);
  }

  /// Where the typewriter is: letters before [at] are typed (the newest few
  /// still fading in), the rest not yet. The cursor sits at the front while
  /// typing, then rests after the last letter and fades out.
  _TypingFx? _typingFx(String text) {
    final typing = _typing;
    if (typing == null ||
        typing.end > text.length ||
        _typeMs <= 0 ||
        text.contains('\n')) {
      return null;
    }
    final total = _typeMs + _cursorTailMs;
    final elapsed = _typeCtrl.value * total;
    final chars = typing.end - typing.start;
    // A steady typewriter beat: the same time for every letter. [at] keeps
    // moving after the last letter so the final ones finish fading in.
    final perChar = _typeMs / chars;
    final at = typing.start + elapsed / perChar;
    final fade = (_fadeMs / perChar).clamp(1.0, 12.0);
    final reveal = (elapsed / _typeMs).clamp(0.0, 1.0);
    double cursorOpacity = 1;
    if (elapsed > _typeMs) {
      final tail = (elapsed - _typeMs) / _cursorTailMs;
      cursorOpacity =
          tail < 0.3 ? 1 : 1 - Curves.easeOut.transform((tail - 0.3) / 0.7);
    }
    final cursorAt = reveal >= 1 ? typing.end : at.ceil().clamp(0, typing.end);
    return (
      start: typing.start,
      end: typing.end,
      at: at,
      fade: fade,
      cursorAt: cursorAt,
      cursorOpacity: cursorOpacity.clamp(0.0, 1.0),
    );
  }

  Widget _plainField(TextStyle baseStyle, FfTokens t) {
    return TextField(
      controller: _controller,
      focusNode: _focusNode,
      maxLines: null,
      minLines: CaptionStrip.fixedCaptionLines,
      keyboardType: TextInputType.multiline,
      textCapitalization: widget.freeform
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      textAlignVertical: TextAlignVertical.top,
      style: baseStyle,
      cursorColor: widget.highlightPhrases.isNotEmpty ||
              widget.verbHighlightPhrases.isNotEmpty
          ? FfTokens.firebar
          : t.accent,
      mouseCursor: SystemMouseCursors.text,
      spellCheckConfiguration: floSpellCheckConfiguration(),
      contextMenuBuilder: floSpellCheckContextMenuBuilder,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
        hintText: widget.hintText,
        hintStyle: baseStyle.copyWith(color: t.textSecondary),
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _CaptionAnnoRange {
  const _CaptionAnnoRange({
    required this.start,
    required this.end,
    this.firebar = false,
    this.verb = false,
    this.tip,
    this.fill,
    this.dim = false,
    this.flash = false,
  });

  final int start;
  final int end;
  final bool firebar;
  final bool verb;
  final String? tip;
  final Color? fill;

  /// Boilerplate (dateline, photo credit) drawn quieter than the live sentence.
  final bool dim;

  /// Words that just changed, drawn with a fading highlight.
  final bool flash;
}

/// Ranges of [text] that are the caption template's fixed text (dateline,
/// venue, credit) rather than the live sentence. Empty when [frame] is null
/// or doesn't match [text] exactly.
List<_CaptionAnnoRange> _captionBoilerplateRanges(
  String text,
  CaptionFrame? frame,
) {
  if (frame == null || text.isEmpty) return const [];
  final at = frame.locate(text);
  return [
    if (at.beforeEnd > 0)
      _CaptionAnnoRange(start: 0, end: at.beforeEnd, dim: true),
    if (at.afterStart < text.length)
      _CaptionAnnoRange(start: at.afterStart, end: text.length, dim: true),
  ];
}

final _captionWordChar = RegExp(r"[A-Za-z0-9#'’\-]");

/// The words that changed between [before] and [after], widened to whole
/// words. Null when nothing was added or the caption was mostly replaced
/// (a new frame), so only edits like picking a player flash.
({int start, int end})? _captionInsertedRange(String before, String after) {
  if (before.isEmpty || after.isEmpty || before == after) return null;
  var prefix = 0;
  final maxPrefix = before.length < after.length ? before.length : after.length;
  while (prefix < maxPrefix && before[prefix] == after[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < before.length - prefix &&
      suffix < after.length - prefix &&
      before[before.length - 1 - suffix] == after[after.length - 1 - suffix]) {
    suffix++;
  }
  var start = prefix;
  var end = after.length - suffix;
  if (end <= start) return null;
  if (end - start > after.length * 0.6) return null;
  while (start > 0 && _captionWordChar.hasMatch(after[start - 1])) {
    start--;
  }
  while (end < after.length && _captionWordChar.hasMatch(after[end])) {
    end++;
  }
  while (start < end && after[start] == ' ') {
    start++;
  }
  while (end > start && after[end - 1] == ' ') {
    end--;
  }
  if (end <= start) return null;
  return (start: start, end: end);
}

/// The exact characters added between [before] and [after] (no word
/// widening), for the typewriter reveal. Null when nothing was added.
/// The words a pick typed into the caption (for the phone's typewriter).
({int start, int end})? captionTypedRange(String before, String after) =>
    _captionTypedRange(before, after);

({int start, int end})? _captionTypedRange(String before, String after) {
  if (after.isEmpty || before == after) return null;
  var prefix = 0;
  final maxPrefix = before.length < after.length ? before.length : after.length;
  while (prefix < maxPrefix && before[prefix] == after[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < before.length - prefix &&
      suffix < after.length - prefix &&
      before[before.length - 1 - suffix] == after[after.length - 1 - suffix]) {
    suffix++;
  }
  var start = prefix;
  var end = after.length - suffix;
  if (end <= start) return null;
  // The same insert can sit one letter earlier when it ends with the letter
  // just before it ("#34 [and #16 ]of" == "#34[ and #16] of"). Slide it back
  // so typing never runs past a word into the gap before the next one.
  while (start > 0 && after[start - 1] == after[end - 1]) {
    start--;
    end--;
  }
  return (start: start, end: end);
}

/// Dateline and credit colour — quieter than the live sentence.
Color get _captionBoilerplateColor => ffAdapt(const Color(0xFF8D959D));

/// Spaces and list glue between player-name, jersey, and team chips.
final _captionHighlightGlue = RegExp(r'^\s*((of the|and|,)\s*)*$');

_CaptionAnnoRange _mergeCaptionAnno(
  _CaptionAnnoRange prev,
  _CaptionAnnoRange range,
) {
  final tip = <String>{
    if (prev.tip != null && prev.tip!.isNotEmpty) prev.tip!,
    if (range.tip != null && range.tip!.isNotEmpty) range.tip!,
  }.join('\n');
  return _CaptionAnnoRange(
    start: prev.start < range.start ? prev.start : range.start,
    end: prev.end > range.end ? prev.end : range.end,
    firebar: prev.firebar || range.firebar,
    verb: prev.verb || range.verb,
    tip: tip.isEmpty ? null : tip,
    fill: prev.fill ?? range.fill,
    dim: prev.dim || range.dim,
    flash: prev.flash || range.flash,
  );
}

TextSpan _captionAnnotatedSpan(
  String text, {
  required List<String> firebarPhrases,
  List<String> verbPhrases = const [],
  String? pinnedVerbPhrase,
  required List<CaptionProvenanceSpan> provenance,
  required TextStyle base,
  required Color firebarColor,
  Color? verbColor,
  required Color provenanceColor,
  required FfTokens tokens,
  required bool interactiveTips,
  String? unmatchedTip,
  CaptionFrame? frame,
  ({int start, int end})? flash,
  double flashStrength = 0,
  Color? flashColor,
  bool flashGlow = false,
  _TypingFx? typing,
}) {
  verbColor ??= FfTokens.captionVerb;
  flashColor ??= FfTokens.firebar;
  final hiding = typing != null && typing.end <= text.length;
  if (hiding) interactiveTips = false;
  final ranges = <_CaptionAnnoRange>[];
  ranges.addAll(_captionBoilerplateRanges(text, frame));
  // The flash is laid over the other ranges (not merged into them), so the
  // dateline and credit keep their quiet colour while they type in.
  final flashOn =
      flash != null && flashStrength > 0 && flash.end <= text.length;
  for (final phrase in firebarPhrases) {
    if (phrase.isEmpty) continue;
    var from = 0;
    while (from < text.length) {
      final index = text.indexOf(phrase, from);
      if (index < 0) break;
      ranges.add(_CaptionAnnoRange(
        start: index,
        end: index + phrase.length,
        firebar: true,
      ));
      from = index + phrase.length;
    }
  }
  for (final phrase in verbPhrases) {
    if (phrase.isEmpty) continue;
    var from = 0;
    while (from < text.length) {
      final index = text.indexOf(phrase, from);
      if (index < 0) break;
      ranges.add(_CaptionAnnoRange(
        start: index,
        end: index + phrase.length,
        verb: true,
      ));
      from = index + phrase.length;
    }
  }
  for (final span in provenance) {
    final phrase = span.phrase;
    if (phrase.isEmpty) continue;
    var from = 0;
    while (from < text.length) {
      final index = text.indexOf(phrase, from);
      if (index < 0) break;
      ranges.add(_CaptionAnnoRange(
        start: index,
        end: index + phrase.length,
        tip: span.tip,
        fill: span.background,
      ));
      from = index + phrase.length;
    }
  }
  if (ranges.isEmpty && !hiding && !flashOn) {
    final tip = unmatchedTip?.trim() ?? '';
    if (!interactiveTips || tip.isEmpty || text.isEmpty) {
      return TextSpan(text: _captionWithoutDisplayGaps(text), style: base);
    }
    return TextSpan(
      style: base,
      children: _captionFlowingPieces(
        _captionWithoutDisplayGaps(text),
        base: base,
        tip: tip,
        tokens: tokens,
      ),
    );
  }

  ranges.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    return b.end.compareTo(a.end);
  });

  // Merge overlapping ranges; firebar color wins, tips concatenate.
  final merged = <_CaptionAnnoRange>[];
  for (final range in ranges) {
    if (merged.isEmpty || range.start >= merged.last.end) {
      merged.add(range);
      continue;
    }
    merged.add(_mergeCaptionAnno(merged.removeLast(), range));
  }

  // Same player fill on "Name", "#29", and "Team" is one highlight. Pull the
  // glue (" ", "of the", "and") into that span so it does not drop back to
  // the caption background between chips.
  final glued = <_CaptionAnnoRange>[];
  for (final range in merged) {
    if (glued.isEmpty) {
      glued.add(range);
      continue;
    }
    final prev = glued.last;
    final canBridge = !prev.firebar &&
        !range.firebar &&
        !prev.verb &&
        !range.verb &&
        prev.fill != null &&
        prev.fill == range.fill &&
        range.start >= prev.end;
    final gap = canBridge ? text.substring(prev.end, range.start) : '';
    if (canBridge && _captionHighlightGlue.hasMatch(gap)) {
      glued
        ..removeLast()
        ..add(_mergeCaptionAnno(
          prev,
          _CaptionAnnoRange(
            start: prev.end,
            end: range.end,
            tip: range.tip,
            fill: range.fill,
          ),
        ));
      continue;
    }
    glued.add(range);
  }
  merged
    ..clear()
    ..addAll(glued);

  List<InlineSpan> piece(
    String phrase, {
    String? tip,
    TextStyle? style,
    bool underlineOnHover = false,
    Color? underlineColor,
  }) {
    return _captionFlowingPieces(
      phrase,
      base: style ?? base,
      tip: interactiveTips ? tip : null,
      tokens: tokens,
      underlineOnHover: underlineOnHover,
      underlineColor: underlineColor,
    );
  }

  final children = <InlineSpan>[];

  /// Adds text[from, to). While typing, tips are off so the text is plain
  /// runs whose offsets match the caption, for [_TypewriterMask].
  void emit(
    int from,
    int to, {
    String? tip,
    TextStyle? style,
    bool underlineOnHover = false,
    Color? underlineColor,
  }) {
    children.addAll(piece(
      text.substring(from, to),
      tip: tip,
      style: style,
      underlineOnHover: hiding ? false : underlineOnHover,
      underlineColor: underlineColor,
    ));
  }

  TextStyle flashed(TextStyle style, {required bool dim}) {
    if (flashGlow) {
      // Typed-in text: quiet text stays quiet; the live sentence gets a
      // soft white glow that settles away.
      if (dim) return style;
      return style.copyWith(
        color: Color.lerp(style.color, flashColor, 0.35 * flashStrength),
        shadows: [
          Shadow(
            color: flashColor!.withValues(alpha: 0.35 * flashStrength),
            blurRadius: 10,
          ),
          Shadow(
            color: flashColor.withValues(alpha: 0.18 * flashStrength),
            blurRadius: 3,
          ),
        ],
      );
    }
    return style.copyWith(
      color: dim ? base.color : style.color,
      backgroundColor: flashColor!.withValues(alpha: 0.34 * flashStrength),
    );
  }

  /// [emit], with the part inside the flash range drawn flashed.
  void emitFlashed(
    int from,
    int to, {
    String? tip,
    TextStyle? style,
    bool dim = false,
    bool underlineOnHover = false,
    Color? underlineColor,
  }) {
    void part(int a, int b, bool lit) {
      if (b <= a) return;
      emit(
        a,
        b,
        tip: tip,
        style: lit ? flashed(style ?? base, dim: dim) : style,
        underlineOnHover: underlineOnHover,
        underlineColor: underlineColor,
      );
    }

    if (!flashOn || to <= flash.start || from >= flash.end) {
      part(from, to, false);
      return;
    }
    final a = from > flash.start ? from : flash.start;
    final b = to < flash.end ? to : flash.end;
    part(from, a, false);
    part(a, b, true);
    part(b, to, false);
  }

  var cursor = 0;
  for (final range in merged) {
    if (range.start < cursor) continue;
    if (range.start > cursor) {
      emitFlashed(cursor, range.start, tip: unmatchedTip);
    }
    TextStyle style;
    if (range.verb) {
      style = base.copyWith(color: verbColor);
    } else if (range.firebar) {
      style = base.copyWith(color: firebarColor);
    } else if (range.fill != null) {
      style = base.copyWith(
        backgroundColor: range.fill!.withValues(alpha: 0.32),
      );
    } else {
      // Match underlines/tints only while hovering (see [_ProvenanceTip]).
      style = range.dim ? base.copyWith(color: _captionBoilerplateColor) : base;
    }
    emitFlashed(
      range.start,
      range.end,
      tip: range.tip,
      style: style,
      dim: range.dim && !range.verb && !range.firebar && range.fill == null,
      underlineOnHover: range.tip != null &&
          !range.verb &&
          !range.firebar &&
          range.fill == null,
      underlineColor: provenanceColor,
    );
    cursor = range.end;
  }
  if (cursor < text.length) {
    emitFlashed(cursor, text.length, tip: unmatchedTip);
  }
  if (children.isEmpty) {
    return TextSpan(text: text, style: base);
  }
  return TextSpan(style: base, children: children);
}

/// Reveals typed-in caption text without touching its layout: the caption
/// is laid out once, in full, and letters not typed yet are wiped out at
/// paint time (the newest fading in), with a slim white cursor drawn on top.
/// Nothing reflows or reshapes from frame to frame, so the motion is smooth.
class _TypewriterMask extends SingleChildRenderObjectWidget {
  const _TypewriterMask({
    required this.fx,
    required this.cursorHeight,
    required super.child,
  });

  final _TypingFx? fx;
  final double cursorHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTypewriterMask(fx, cursorHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTypewriterMask renderObject,
  ) {
    renderObject
      ..fx = fx
      ..cursorHeight = cursorHeight;
  }
}

class _RenderTypewriterMask extends RenderProxyBox {
  _RenderTypewriterMask(this._fx, this._cursorHeight);

  _TypingFx? _fx;
  set fx(_TypingFx? value) {
    if (value == _fx) return;
    _fx = value;
    markNeedsPaint();
  }

  double _cursorHeight;
  set cursorHeight(double value) {
    if (value == _cursorHeight) return;
    _cursorHeight = value;
    markNeedsPaint();
  }

  RenderParagraph? _paragraph() {
    RenderObject? node = child;
    while (node != null) {
      if (node is RenderParagraph) return node;
      if (node is RenderObjectWithChildMixin<RenderBox>) {
        node = node.child;
      } else {
        return null;
      }
    }
    return null;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final fx = _fx;
    final kid = child;
    final para = _paragraph();
    if (fx == null || kid == null || para == null) {
      super.paint(context, offset);
      return;
    }
    final plain = para.text.toPlainText(includeSemanticsLabels: false);
    if (fx.end > plain.length) {
      super.paint(context, offset);
      return;
    }
    final toHere = para.getTransformTo(this);
    Rect local(Rect r) => MatrixUtils.transformRect(toHere, r).shift(offset);
    List<Rect> boxes(int start, int end) => [
          for (final box in para.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: end),
            boxHeightStyle: ui.BoxHeightStyle.max,
          ))
            local(() {
              final r = box.toRect();
              return Rect.fromLTRB(r.left, r.top - 1, r.right, r.bottom + 1);
            }()),
        ];

    final canvas = context.canvas;
    canvas.saveLayer((offset & size).inflate(24), Paint());
    context.paintChild(kid, offset);
    final erase = Paint()..blendMode = BlendMode.dstOut;
    final hiddenFrom = fx.at.ceil().clamp(fx.start, fx.end);
    if (hiddenFrom < fx.end) {
      erase.color = const Color(0xFF000000);
      for (final r in boxes(hiddenFrom, fx.end)) {
        canvas.drawRect(r, erase);
      }
    }
    // The newest letters fade up over [_TypingFx.fade] letters.
    final fadeFrom = (fx.at - fx.fade).floor().clamp(fx.start, fx.end);
    for (var i = fadeFrom; i < hiddenFrom; i++) {
      final o = ((fx.at - i) / fx.fade).clamp(0.0, 1.0);
      if (o >= 1) continue;
      erase.color = Color.fromRGBO(0, 0, 0, 1 - o);
      for (final r in boxes(i, i + 1)) {
        canvas.drawRect(r, erase);
      }
    }
    canvas.restore();

    if (fx.cursorOpacity <= 0) return;
    final caret = para.getOffsetForCaret(
      TextPosition(offset: fx.cursorAt.clamp(0, plain.length)),
      Rect.zero,
    );
    final lineH =
        para.getFullHeightForCaret(TextPosition(offset: fx.cursorAt)) ??
            _cursorHeight;
    final h = _cursorHeight < lineH ? _cursorHeight : lineH;
    final top = caret.dy + (lineH - h) / 2;
    final bar = local(Rect.fromLTWH(caret.dx - 0.75, top, 1.5, h));
    final rrect = RRect.fromRectAndRadius(bar, const Radius.circular(1));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, 0.3 * fx.cursorOpacity)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = Color.fromRGBO(255, 255, 255, fx.cursorOpacity),
    );
  }
}

/// Typewriter state for one frame: the typed range, how far it has got
/// ([at], fractional), and where the cursor sits and how visible it is.
typedef _TypingFx = ({
  int start,
  int end,
  double at,
  double fade,
  int cursorAt,
  double cursorOpacity,
});

/// How long each new letter takes to fade up once it's typed.
const _fadeMs = 120.0;

/// Newlines and blank lines in a caption become a single space on screen.
String _captionWithoutDisplayGaps(String text) {
  return text.replaceAll(RegExp(r'[ \t]*\r?\n+[ \t]*'), ' ');
}

/// Hoverable caption words that stay on one line each, so a long phrase
/// wraps between words instead of opening a blank band in the paragraph.
List<InlineSpan> _captionFlowingPieces(
  String phrase, {
  required TextStyle base,
  required FfTokens tokens,
  String? tip,
  bool underlineOnHover = false,
  Color? underlineColor,
}) {
  final shown = _captionWithoutDisplayGaps(phrase);
  final hover = tip?.trim() ?? '';
  if ((hover.isEmpty && !underlineOnHover) || shown.isEmpty) {
    return [TextSpan(text: shown, style: base)];
  }
  final spans = <InlineSpan>[];
  for (final match in RegExp(r'\s+|\S+').allMatches(shown)) {
    final part = match.group(0)!;
    if (RegExp(r'^\s+$').hasMatch(part)) {
      spans.add(TextSpan(text: part, style: base));
      continue;
    }
    spans.add(WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _ProvenanceTip(
        tip: hover,
        tokens: tokens,
        underlineOnHover: underlineOnHover,
        underlineColor: underlineColor,
        child: Text(
          part,
          softWrap: false,
          style: base,
        ),
      ),
    ));
  }
  return spans;
}

/// Dark, compact hover card for caption field provenance.
class _ProvenanceTip extends StatefulWidget {
  const _ProvenanceTip({
    required this.tip,
    required this.tokens,
    required this.child,
    this.underlineOnHover = false,
    this.underlineColor,
  });

  final String tip;
  final FfTokens tokens;
  final Widget child;
  final bool underlineOnHover;
  final Color? underlineColor;

  @override
  State<_ProvenanceTip> createState() => _ProvenanceTipState();
}

class _ProvenanceTipState extends State<_ProvenanceTip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tip = widget.tip.trim();
    final lines = tip
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    Widget body = widget.child;
    if (widget.underlineOnHover && widget.child is Text) {
      final text = widget.child as Text;
      final base = text.style;
      body = Text(
        text.data ?? '',
        softWrap: text.softWrap,
        style: (base ?? const TextStyle()).copyWith(
          decoration: _hovered ? TextDecoration.underline : TextDecoration.none,
          decorationColor: (widget.underlineColor ?? widget.tokens.accent)
              .withValues(alpha: 0.55),
          decorationThickness: 1,
          color: _hovered && widget.underlineColor != null
              ? Color.lerp(
                  base?.color ?? ffAdapt(const Color(0xFFE2E7EC)),
                  widget.underlineColor,
                  0.35,
                )
              : base?.color,
        ),
      );
    }

    body = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: body,
    );

    if (lines.isEmpty) return body;

    return Tooltip(
      waitDuration: const Duration(milliseconds: 280),
      showDuration: const Duration(seconds: 6),
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(top: 6),
      decoration: const BoxDecoration(color: Colors.transparent),
      richMessage: WidgetSpan(
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: widget.tokens.elevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: widget.tokens.divider),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  lines.length > 1 ? 'SOURCES' : 'SOURCE',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                    color: widget.tokens.textTertiary,
                  ),
                ),
                const SizedBox(height: 5),
                for (var i = 0; i < lines.length; i++) ...[
                  if (i > 0) const SizedBox(height: 3),
                  _ProvenanceTipLine(line: lines[i], tokens: widget.tokens),
                ],
              ],
            ),
          ),
        ),
      ),
      child: body,
    );
  }
}

class _ProvenanceTipLine extends StatelessWidget {
  const _ProvenanceTipLine({
    required this.line,
    required this.tokens,
  });

  final String line;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    final parts = line.split(' · ');
    final source = parts.first.trim();
    final detail = parts.length > 1 ? parts.sublist(1).join(' · ').trim() : '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: tokens.accent,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: detail.isEmpty
              ? Text(
                  source,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                    color: tokens.text,
                  ),
                )
              : Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      height: 1.25,
                      color: tokens.text,
                    ),
                    children: [
                      TextSpan(
                        text: source,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(
                        text: '  $detail',
                        style: TextStyle(
                          fontWeight: FontWeight.w400,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _CaptionPanel extends StatefulWidget {
  const _CaptionPanel({
    required this.tokens,
    required this.childBuilder,
    this.headerTrailing,
    this.headerActions,
    this.periodFooter,
    this.onTap,
    this.fillHeight = false,
    this.multiWriteCount = 0,
    this.resizeGrip,
    this.characterCount = 0,
  });

  /// Caption length, shown quietly in the header.
  final int characterCount;
  final FfTokens tokens;
  final Widget Function(double captionSize) childBuilder;
  final Widget? headerTrailing;
  final Widget? headerActions;

  /// Period strip flush under the caption body (Big Picture layout).
  final Widget? periodFooter;
  final VoidCallback? onTap;
  final bool fillHeight;
  final int multiWriteCount;
  final Widget? resizeGrip;

  @override
  State<_CaptionPanel> createState() => _CaptionPanelState();
}

class _CaptionPanelState extends State<_CaptionPanel> {
  bool _styleHovered = false;
  double _captionSize = PreferencesService.captionTextSizeDefault;
  PreferencesService? _prefs;

  static Color get _chip => ffAdapt(const Color(0xFF1A232D));
  static Color get _hairline =>
      ffAdapt(const Color(0x12FFFFFF)); // rgba(255,255,255,.07)
  static Color get _barWash =>
      ffAdapt(const Color(0x0A94B3DA)); // panel-header blue wash
  static Color get _multiAlert => ffAdapt(const Color(0xFFF5D000));

  /// Match Big Picture / remote caption card.
  static const _radius = 14.0;

  @override
  void initState() {
    super.initState();
    _loadCaptionSize();
  }

  Future<void> _loadCaptionSize() async {
    final prefs = await PreferencesService.getInstance();
    final size = await prefs.getCaptionTextSize();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _captionSize = size;
    });
  }

  Future<void> _stepCaptionSize(double delta) async {
    final next = (_captionSize + delta).clamp(
      PreferencesService.captionTextSizeMin,
      PreferencesService.captionTextSizeMax,
    );
    if (next == _captionSize) return;
    setState(() => _captionSize = next);
    final prefs = _prefs ?? await PreferencesService.getInstance();
    _prefs = prefs;
    await prefs.saveCaptionTextSize(next);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    // Multi-select (after Apply to these photos) → yellow alert.
    final multi = widget.multiWriteCount >= 2;
    final n = widget.multiWriteCount;
    final multiLabel =
        (n == 1 ? 'Applying to this photo' : 'Applying to these $n photos')
            .toUpperCase();
    final sizeStepper = AaTextSizeControl(
      height: 22,
      segmentWidth: 24,
      radius: 7,
      fillColor: _chip,
      canSmaller: _captionSize > PreferencesService.captionTextSizeMin,
      canLarger: _captionSize < PreferencesService.captionTextSizeMax,
      onSmaller: () => _stepCaptionSize(-1),
      onLarger: () => _stepCaptionSize(1),
    );

    // Title matches Firebar idle text: accent pencil + muted sentence-case label.
    // The pencil opens caption style (same action as the old right-side chip).
    final title = multi
        ? Text(
            multiLabel,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.84,
              height: 1,
              color: _multiAlert,
            ),
          )
        : MouseRegion(
            cursor: widget.onTap == null
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            onEnter: (_) => setState(() => _styleHovered = true),
            onExit: (_) => setState(() => _styleHovered = false),
            child: Tooltip(
              message: 'Edit caption structure',
              waitDuration: const Duration(milliseconds: 280),
              child: GestureDetector(
                onTap: widget.onTap,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsRegular.pencilSimple,
                      size: 15,
                      color: _styleHovered
                          ? ffAdapt(const Color(0xFFE8EEF4))
                          : FfTokens.accentHover,
                    ),
                    const SizedBox(width: 8),
                    // Same label style as the VERBS / team panel headers.
                    Text(
                      'CAPTION',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.56,
                        height: 1,
                        color: ffAdapt(Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.headerTrailing != null) ...[
            SizedBox(
              height: 20,
              child: Row(
                children: [
                  Text(
                    'PERSONALITY',
                    softWrap: false,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.47,
                      height: 1,
                      color: ffAdapt(const Color(0xFF6A6E73)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: widget.headerTrailing!),
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
          if (widget.fillHeight)
            Expanded(child: widget.childBuilder(_captionSize))
          else
            widget.childBuilder(_captionSize),
        ],
      ),
    );

    // 36px like the VERBS / team panel headers.
    final headerBar = Container(
      height: 36,
      padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
      decoration: BoxDecoration(
        color: multi ? _multiAlert.withValues(alpha: 0.07) : _barWash,
        border: Border(
          bottom: BorderSide(
            color: multi ? _multiAlert.withValues(alpha: 0.25) : _hairline,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Left group takes all spare width so header actions sit flush
          // right (a bare Flexible + Spacer splits the space 50/50).
          Expanded(
            child: Row(
              children: [
                Flexible(child: title),
                const SizedBox(width: 12),
                sizeStepper,
              ],
            ),
          ),
          if (widget.headerActions != null) widget.headerActions!,
        ],
      ),
    );

    final textStack = widget.fillHeight
        ? Expanded(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: body),
                if (widget.resizeGrip != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: widget.resizeGrip!,
                  ),
              ],
            ),
          )
        : Stack(
            clipBehavior: Clip.none,
            children: [
              body,
              if (widget.resizeGrip != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: widget.resizeGrip!,
                ),
            ],
          );

    return FfPanel(
      color: multi
          ? Color.alphaBlend(_multiAlert.withValues(alpha: 0.10), t.surface)
          : t.surface,
      radius: _radius,
      rimColor: multi ? _multiAlert.withValues(alpha: 0.85) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: widget.fillHeight ? MainAxisSize.max : MainAxisSize.min,
        children: [
          headerBar,
          textStack,
          if (widget.periodFooter != null) widget.periodFooter!,
        ],
      ),
    );
  }
}

class _InningCard extends StatefulWidget {
  const _InningCard({
    required this.inningLabel,
    required this.timingUnitLabel,
    required this.inning,
    required this.regulationCount,
    required this.maxInning,
    required this.extraLabel,
    required this.segmentPrefix,
    required this.selectedHalf,
    required this.quarterMode,
    required this.onQuarterModeChanged,
    required this.onHalfSelected,
    required this.onInningSelected,
    required this.onInningDecrement,
    required this.onInningIncrement,
    required this.inningDisabled,
    required this.onInningActivate,
    required this.preSelected,
    required this.postSelected,
    required this.onPreTap,
    required this.onPostTap,
    required this.mlbTimestampVisible,
    required this.mlbTimestampEnabled,
    required this.mlbTimestampLoading,
    required this.mlbTimestampMatched,
    required this.onMlbTimestampTap,
    this.showGettyEditorsNotes = false,
    this.selectedGettyEditorsNote,
    this.gettyEditorsNoteCustomText = '',
    this.onGettyEditorsNoteChanged,
    this.stepperOnly = false,
    this.flat = false,
    this.cardFooter = false,
    this.showLabel = true,
    this.timingCheck,
    this.spreadPeriods = false,
    this.compactRow = false,
    required this.tokens,
  });

  final TimingCheck? timingCheck;

  final String? inningLabel;
  final String timingUnitLabel;
  final int? inning;
  final int regulationCount;
  final int? maxInning;
  final String extraLabel;
  final String? segmentPrefix;
  final String? selectedHalf;
  final bool quarterMode;
  final ValueChanged<bool>? onQuarterModeChanged;
  final ValueChanged<String>? onHalfSelected;
  final ValueChanged<int>? onInningSelected;
  final VoidCallback? onInningDecrement;
  final VoidCallback? onInningIncrement;
  final bool inningDisabled;
  final VoidCallback? onInningActivate;
  final bool preSelected;
  final bool postSelected;
  final VoidCallback? onPreTap;
  final VoidCallback? onPostTap;
  final bool mlbTimestampVisible;
  final bool mlbTimestampEnabled;
  final bool mlbTimestampLoading;
  final bool mlbTimestampMatched;
  final VoidCallback? onMlbTimestampTap;
  final bool showGettyEditorsNotes;
  final GettyEditorsNote? selectedGettyEditorsNote;
  final String gettyEditorsNoteCustomText;
  final void Function(GettyEditorsNote? note, {String? customText})?
      onGettyEditorsNoteChanged;
  final bool stepperOnly;

  /// Inside the active Firebar shell — drop the inner card fill.
  final bool flat;

  /// Flush footer of the caption card (Big Picture / remote chrome).
  final bool cardFooter;

  /// "GAME TIME" label (and its on/off tap). Off under the Verbs header,
  /// where the column is too narrow for it and the buttons.
  final bool showLabel;

  /// Under the phase tabs: space the period buttons across the pill.
  final bool spreadPeriods;

  /// One row: Pre · periods · Post (phone).
  final bool compactRow;
  final FfTokens tokens;

  @override
  State<_InningCard> createState() => _InningCardState();
}

class _InningCardState extends State<_InningCard> {
  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final canSquares = !widget.stepperOnly &&
        widget.inningLabel != null &&
        widget.onInningSelected != null;
    final showQuarters =
        widget.onQuarterModeChanged == null || widget.quarterMode;
    final halfChips =
        canSquares && !showQuarters && widget.onHalfSelected != null;
    // Where the timing check says this photo belongs, as a button.
    final want = widget.timingCheck?.expected;
    final suggestPre = want == 'PRE';
    final suggestPost = want == 'POST';
    String? suggestHalf;
    int? suggestInning;
    if (want != null && !suggestPre && !suggestPost) {
      if (want == '1H' || want == '2H') {
        if (halfChips) {
          suggestHalf = want;
        } else if (widget.segmentPrefix == null) {
          suggestInning = want == '1H' ? 1 : 2;
        }
      } else if (want == 'OT' || want == 'ET') {
        suggestInning = widget.regulationCount + 1;
      } else {
        suggestInning = int.tryParse(want.replaceAll(RegExp(r'[^0-9]'), ''));
      }
      if (halfChips && suggestInning != null) {
        if (suggestInning > widget.regulationCount) {
          suggestHalf = null;
        } else {
          suggestHalf =
              suggestInning <= widget.regulationCount ~/ 2 ? '1H' : '2H';
          suggestInning = null;
        }
      }
    }
    final periodButtons = <Widget>[
      if (widget.onPreTap != null && widget.showLabel) ...[
        SizedBox(
          width: 44,
          height: 24,
          child: _ToggleChip(
            label: 'Pre',
            selected: widget.preSelected,
            suggested: suggestPre,
            tokens: t,
            onTap: widget.onPreTap,
          ),
        ),
        if (canSquares || widget.inningLabel != null) const SizedBox(width: 4),
      ],
      if (canSquares && showQuarters)
        _InningSquares(
          selected: widget.inning ?? 1,
          regulationCount: widget.regulationCount,
          maxInning: widget.maxInning ?? (widget.regulationCount + 1),
          extraLabel: widget.extraLabel,
          segmentPrefix: widget.segmentPrefix,
          quarterSelected: widget.selectedHalf == null,
          suggested: suggestInning,
          tokens: t,
          disabled: widget.inningDisabled,
          onActivate: widget.onInningActivate,
          onSelected: widget.onInningSelected!,
          spread: widget.spreadPeriods || widget.compactRow,
          tall: widget.spreadPeriods,
        )
      else if (widget.onHalfSelected != null && canSquares) ...[
        SizedBox(
          width: 40,
          height: 24,
          child: _ToggleChip(
            label: '1H',
            selected: !widget.inningDisabled && widget.selectedHalf == '1H',
            suggested: suggestHalf == '1H',
            tokens: t,
            onTap: () => widget.onHalfSelected!('1H'),
          ),
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 40,
          height: 24,
          child: _ToggleChip(
            label: '2H',
            selected: !widget.inningDisabled && widget.selectedHalf == '2H',
            suggested: suggestHalf == '2H',
            tokens: t,
            onTap: () => widget.onHalfSelected!('2H'),
          ),
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 40,
          height: 24,
          child: _ToggleChip(
            label: widget.extraLabel,
            selected: !widget.inningDisabled &&
                widget.selectedHalf == null &&
                (widget.inning ?? 1) > widget.regulationCount,
            suggested:
                suggestInning != null && suggestInning > widget.regulationCount,
            tokens: t,
            onTap: () => widget.onInningSelected!(widget.regulationCount + 1),
          ),
        ),
      ] else if (widget.inningLabel != null)
        SizedBox(
          height: 24,
          child: _InningStepper(
            label: widget.inningLabel!,
            tokens: t,
            onDecrement: widget.onInningDecrement,
            onIncrement: widget.onInningIncrement,
            disabled: widget.stepperOnly ? false : widget.inningDisabled,
            onActivate: widget.onInningActivate,
          ),
        ),
      if (widget.onPostTap != null && widget.showLabel) ...[
        if (canSquares || widget.inningLabel != null) const SizedBox(width: 4),
        SizedBox(
          width: 48,
          height: 24,
          child: _ToggleChip(
            label: 'Post',
            selected: widget.postSelected,
            suggested: suggestPost,
            tokens: t,
            onTap: widget.onPostTap,
          ),
        ),
      ],
    ];

    if (widget.compactRow) {
      return _compactRow(t, periodButtons);
    }
    if (!widget.showLabel) {
      return widget.spreadPeriods
          ? _timelineRow(t, periodButtons)
          : _phaseTabs(t, periodButtons);
    }

    final footer = widget.cardFooter;
    return Container(
      height: 32,
      padding: footer
          ? const EdgeInsets.fromLTRB(16, 0, 10, 0)
          : const EdgeInsets.fromLTRB(2, 0, 2, 0),
      decoration: BoxDecoration(
        color: footer
            ? ffAdapt(const Color(0x08FFFFFF))
            : widget.flat
                ? Colors.transparent
                : ffAdapt(const Color(0xFF1A232D)),
        borderRadius: footer ? null : BorderRadius.circular(10),
        border: footer
            ? Border(
                top: BorderSide(color: ffAdapt(const Color(0x12FFFFFF))),
              )
            : null,
      ),
      child: Row(
        children: [
          if (widget.showLabel)
            Padding(
              padding:
                  EdgeInsets.only(left: footer ? 0 : 8, right: footer ? 8 : 6),
              child: SizedBox(
                child: SizedBox(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      // Names the game phase the chips have picked.
                      widget.preSelected
                          ? 'PRE GAME'
                          : widget.postSelected
                              ? 'POST GAME'
                              : 'GAME TIME',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: footer ? 10.5 : 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: footer ? 1.47 : 0.8,
                        height: 1,
                        color: ffAdapt(const Color(0xFF6A6E73)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: Opacity(
              opacity: 1,
              child: IgnorePointer(
                ignoring: false,
                child: Align(
                  // Centred when there is no label (under the Verbs header).
                  alignment: widget.showLabel
                      ? Alignment.centerLeft
                      : Alignment.center,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: periodButtons,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.timingCheck != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: _TimingCheckBadge(check: widget.timingCheck!),
            ),
          if (widget.showGettyEditorsNotes &&
              widget.onGettyEditorsNoteChanged != null) ...[
            const SizedBox(width: 10),
            Text(
              footer ? "EDITOR'S NOTE" : 'ADD EDITORS NOTE',
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontWeight: FontWeight.w700,
                fontSize: footer ? 10.5 : 10,
                letterSpacing: footer ? 1.47 : 0.15,
                height: 1,
                color: ffAdapt(const Color(0xFF6A6E73)),
              ),
            ),
            const SizedBox(width: 6),
            Padding(
              padding: EdgeInsets.only(
                right: widget.onQuarterModeChanged == null ? 6 : 0,
              ),
              child: _GettyEditorsNoteDropdown(
                selected: widget.selectedGettyEditorsNote,
                customText: widget.gettyEditorsNoteCustomText,
                tokens: t,
                onChanged: widget.onGettyEditorsNoteChanged!,
              ),
            ),
          ],
          if (widget.onQuarterModeChanged != null)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 6),
              child: _PeriodModeToggle(
                quarterMode: widget.quarterMode,
                tokens: t,
                onChanged: widget.onQuarterModeChanged!,
              ),
            ),
        ],
      ),
    );
  }

  /// "Period:" / "Inning:" / "Quarter:" / "Half:" before the buttons.
  Widget? _unitLabel(FfTokens t) {
    var word = widget.timingUnitLabel.trim();
    if (widget.onQuarterModeChanged != null) {
      word = widget.quarterMode ? 'Quarter' : 'Half';
    } else if (word.toUpperCase() == 'QTR') {
      word = 'Quarter';
    }
    if (word.isEmpty) return null;
    // Short form keeps room for all nine squares in a narrow window.
    if (word.toLowerCase() == 'inning') word = 'Inn';
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Text(
        '${word[0].toUpperCase()}${word.substring(1)}:',
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1,
          color: t.textSecondary,
        ),
      ),
    );
  }

  /// Phone: Pre-game and Post-game chips at the ends of one row, with the
  /// periods spread across the middle, then the timing check.
  Widget _compactRow(FfTokens t, List<Widget> periods) {
    final unit = _unitLabel(t);
    final pre = widget.preSelected;
    final post = widget.postSelected;
    final squares = periods.whereType<_InningSquares>().firstOrNull;
    Widget phase(String label, bool on, VoidCallback? tap) => SizedBox(
          width: 44,
          height: 22,
          child: _ToggleChip(label: label, selected: on, tokens: t, onTap: tap),
        );
    final check = widget.timingCheck;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          // Info's glass bar: cool blue wash, hairline beneath.
          decoration: BoxDecoration(
            color: FfTokens.glassBar,
            border: Border(bottom: BorderSide(color: FfTokens.glassLine)),
          ),
          child: Row(
            children: [
              if (widget.onPreTap != null) phase('Pre', pre, widget.onPreTap),
              const SizedBox(width: 6),
              if (unit != null) unit,
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  // Pre / Post picked: periods dim but stay tappable.
                  opacity: pre || post ? 0.55 : 1,
                  child: IgnorePointer(
                    ignoring: false,
                    child: SizedBox(
                      height: 22,
                      child: squares ??
                          Center(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: periods,
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (widget.onPostTap != null)
                phase('Post', post, widget.onPostTap),
            ],
          ),
        ),
        if (check != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
            child: _TimingCheckLine(check: check),
          ),
      ],
    );
  }

  /// Visual: game time as one left-to-right timeline — Pre-game, the
  /// periods, Post-game — in a single row with one selection. Deliberately
  /// not a second tab bar, so it never reads as part of Home · Verbs · Away.
  Widget _timelineRow(FfTokens t, List<Widget> periods) {
    final unit = _unitLabel(t);
    final pre = widget.preSelected;
    final post = widget.postSelected;
    final squares = periods.whereType<_InningSquares>().firstOrNull;
    final check = widget.timingCheck;
    final light = ffLightMode.value;
    Widget phase(String label, bool on, VoidCallback? tap) => SizedBox(
          width: 92,
          height: 26,
          child: _ToggleChip(label: label, selected: on, tokens: t, onTap: tap),
        );
    Widget rule() => Container(
          width: 1,
          height: 16,
          margin: const EdgeInsets.symmetric(horizontal: 10),
          color: FfTokens.glassLine,
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // A recessed band: darker than the tab row above, shaded at the
          // top edge like an inset, with a whisper of the selection blue.
          // Tone only — blue, gold and amber already carry meaning here.
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: light
                  ? const [Color(0x1A18212B), Color(0x0D18212B)]
                  : [
                      Color.alphaBlend(
                        const Color(0x0A94B3DA),
                        const Color(0x57000000),
                      ),
                      Color.alphaBlend(
                        const Color(0x0A94B3DA),
                        const Color(0x33000000),
                      ),
                    ],
            ),
            border: Border(
              top: BorderSide(
                color:
                    light ? const Color(0x1F18212B) : const Color(0x73000000),
              ),
              bottom: BorderSide(color: FfTokens.glassLine),
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 240 + (squares == null ? 220 : squares.count * 56.0),
              ),
              child: Row(
                children: [
                  if (widget.onPreTap != null) ...[
                    phase('Pre-game', pre, widget.onPreTap),
                    rule(),
                  ],
                  if (unit != null) unit,
                  Expanded(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      // Pre / Post picked: periods dim but stay clickable.
                      opacity: pre || post ? 0.55 : 1,
                      child: squares ??
                          Center(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: periods,
                              ),
                            ),
                          ),
                    ),
                  ),
                  if (widget.onPostTap != null) ...[
                    rule(),
                    phase('Post-game', post, widget.onPostTap),
                  ],
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: check == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: _TimingCheckLine(check: check),
                ),
        ),
      ],
    );
  }

  /// Under the Verbs header: Pre-game / Game / Post-game tabs that always
  /// work (sorting the shoot does not depend on game time being in the
  /// caption) and the period buttons under the Game tab. Whether game time
  /// goes into the caption is a caption-style setting.
  Widget _phaseTabs(FfTokens t, List<Widget> periods) {
    final unit = _unitLabel(t);
    final pre = widget.preSelected;
    final post = widget.postSelected;
    final game = !pre && !post;
    void goPre() {
      if (!pre) widget.onPreTap?.call();
    }

    void goPost() {
      if (!post) widget.onPostTap?.call();
    }

    void goGame() {
      if (pre) widget.onPreTap?.call();
      if (post) widget.onPostTap?.call();
    }

    final tabs = _PhaseTabBar(
      tokens: t,
      selected: pre ? 0 : (post ? 2 : 1),
      tabs: [
        ('Pre-game', widget.onPreTap == null ? null : goPre),
        ('Game', goGame),
        ('Post-game', widget.onPostTap == null ? null : goPost),
      ],
    );
    final showPeriods = game && periods.isNotEmpty;
    final check = widget.timingCheck;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tabs,
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !showPeriods
              ? const SizedBox(width: double.infinity)
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(
                      offset: Offset(0, -4 * (1 - v)),
                      child: child,
                    ),
                  ),
                  // Periods in a full-width pill whose notch points up at
                  // the Game tab, so they read as Game's own options.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: CustomPaint(
                      painter: const _NotchedPillPainter(),
                      child: Container(
                        height: 26,
                        margin: const EdgeInsets.only(top: 5),
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Center(
                          // Shrinks to fit instead of scrolling, so every
                          // inning stays on show in a narrow window.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              height: 20,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (unit != null) unit,
                                  ...periods,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: check == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: _TimingCheckLine(check: check),
                ),
        ),
      ],
    );
  }
}

/// Pre-game / Game / Post-game: a recessed track with a raised thumb that
/// glides to the picked phase.
class _PhaseTabBar extends StatefulWidget {
  const _PhaseTabBar({
    required this.tokens,
    required this.selected,
    required this.tabs,
  });

  final FfTokens tokens;
  final int selected;
  final List<(String, VoidCallback?)> tabs;

  @override
  State<_PhaseTabBar> createState() => _PhaseTabBarState();
}

class _PhaseTabBarState extends State<_PhaseTabBar> {
  int _hover = -1;

  static const _glide = Cubic(0.22, 1.12, 0.36, 1);

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final n = widget.tabs.length;
    final x = n <= 1 ? 0.0 : -1 + 2 * widget.selected / (n - 1);
    // A frosted full-width track, square-cornered like the thumb.
    return Container(
      height: 28,
      decoration: BoxDecoration(
        color: ffAdapt(const Color(0xFF151B21)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(ffAdapt(const Color(0x0894B3DA)),
                ffAdapt(const Color(0xFF151B21))),
            Color.alphaBlend(ffAdapt(const Color(0x1494B3DA)),
                ffAdapt(const Color(0xFF151B21))),
          ],
        ),
        border: Border(
          bottom: BorderSide(color: ffAdapt(const Color(0x1F94B3DA))),
        ),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 320),
            curve: _glide,
            alignment: Alignment(x, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / n,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.zero,
                  // Glass slab with a cool blue tint (the panel wash, not
                  // the saturated accent).
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      ffAdapt(const Color(0x4D94B3DA)),
                      ffAdapt(const Color(0x2494B3DA)),
                    ],
                  ),
                  border: Border.all(color: ffAdapt(const Color(0x61A9C8EE))),
                  boxShadow: [
                    BoxShadow(
                      color: ffAdapt(const Color(0x2E94B3DA)),
                      blurRadius: 10,
                    ),
                    BoxShadow(
                      color: ffAdapt(const Color(0x66000000)),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                // Specular highlight along the top edge.
                position: DecorationPosition.background,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Container(
                    height: 1,
                    margin: const EdgeInsets.fromLTRB(1, 1, 1, 0),
                    color: ffAdapt(const Color(0x73CFE2FF)),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < n; i++)
                Expanded(
                  child: MouseRegion(
                    cursor: widget.tabs[i].$2 == null
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.click,
                    onEnter: (_) => setState(() => _hover = i),
                    onExit: (_) => setState(() {
                      if (_hover == i) _hover = -1;
                    }),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.tabs[i].$2,
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 160),
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12,
                            height: 1,
                            letterSpacing: 0.1,
                            fontWeight: i == widget.selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: i == widget.selected
                                ? t.text
                                : i == _hover
                                    ? t.textSecondary
                                    : t.textTertiary,
                          ),
                          child: Text(
                            widget.tabs[i].$1,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Full-width rounded pill with a small notch on top pointing up at the
/// centre (Game) tab.
class _NotchedPillPainter extends CustomPainter {
  const _NotchedPillPainter();

  static const _notchW = 10.0;
  static const _notchH = 5.0;

  @override
  void paint(Canvas canvas, Size size) {
    const top = _notchH;
    final r = (size.height - top) / 2;
    final rect =
        Rect.fromLTRB(0.5, top + 0.5, size.width - 0.5, size.height - 0.5);
    final cx = size.width / 2;
    final path = Path()
      ..moveTo(rect.left + r, rect.top)
      ..lineTo(cx - _notchW / 2, rect.top)
      ..lineTo(cx, rect.top - _notchH + 0.5)
      ..lineTo(cx + _notchW / 2, rect.top)
      ..lineTo(rect.right - r, rect.top)
      ..arcToPoint(Offset(rect.right - r, rect.bottom),
          radius: Radius.circular(r))
      ..lineTo(rect.left + r, rect.bottom)
      ..arcToPoint(Offset(rect.left + r, rect.top), radius: Radius.circular(r))
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ffAdapt(const Color(0x1A94B3DA)),
            ffAdapt(const Color(0x0A94B3DA))
          ],
        ).createShader(rect),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeJoin = StrokeJoin.round
        ..color = ffAdapt(const Color(0x1CFFFFFF)),
    );
  }

  @override
  bool shouldRepaint(_NotchedPillPainter oldDelegate) => false;
}

class _MetadataBar extends StatefulWidget {
  const _MetadataBar({
    required this.label,
    required this.hintText,
    required this.value,
    required this.tokens,
    required this.onChanged,
  });

  final String label;
  final String hintText;
  final String value;
  final FfTokens tokens;
  final ValueChanged<String> onChanged;

  @override
  State<_MetadataBar> createState() => _MetadataBarState();
}

class _MetadataBarState extends State<_MetadataBar> {
  late final TextEditingController _controller;
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(covariant _MetadataBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _controller.text != widget.value) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    return SizedBox(
      height: 24,
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        maxLines: 1,
        style: t.metaStyle.copyWith(color: t.text, fontSize: 12, height: 1.1),
        cursorColor: t.accent,
        spellCheckConfiguration: floSpellCheckConfiguration(),
        contextMenuBuilder: floSpellCheckContextMenuBuilder,
        decoration: InputDecoration(
          isDense: true,
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 7, right: 7),
            child: Text(widget.label, style: t.microStyle),
          ),
          prefixIconConstraints: const BoxConstraints(),
          hintText: widget.hintText,
          hintStyle: t.metaStyle.copyWith(fontSize: 12),
          filled: true,
          fillColor: t.sunken,
          contentPadding: const EdgeInsets.symmetric(horizontal: 7),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: t.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: t.divider),
          ),
        ),
        onChanged: widget.onChanged,
      ),
    );
  }
}

class _PersonalityBar extends StatefulWidget {
  const _PersonalityBar({
    required this.value,
    required this.tokens,
    required this.onChanged,
  });

  final String value;
  final FfTokens tokens;
  final ValueChanged<String> onChanged;

  @override
  State<_PersonalityBar> createState() => _PersonalityBarState();
}

class _PersonalityBarState extends State<_PersonalityBar> {
  late final TextEditingController _controller;
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _PersonalityBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && widget.value != _controller.text) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final editing = _focusNode.hasFocus;
    final nameStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      color: ffAdapt(const Color(0xFFE8EEF4)),
      height: 1,
    );
    // EditableText, not TextField — plain name at rest; chip field while editing.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focusNode.requestFocus(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        height: editing ? 24 : 20,
        padding: EdgeInsets.symmetric(horizontal: editing ? 6 : 0),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color:
              editing ? ffAdapt(const Color(0xFF222C39)) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border:
              editing ? Border.all(color: FfTokens.nocturneAccentEdge) : null,
        ),
        child: Stack(
          alignment: Alignment.centerLeft,
          clipBehavior: Clip.hardEdge,
          children: [
            if (_controller.text.isEmpty)
              IgnorePointer(
                child: Text(
                  '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: nameStyle.copyWith(color: t.textTertiary),
                ),
              ),
            EditableText(
              controller: _controller,
              focusNode: _focusNode,
              style: nameStyle,
              cursorColor: FfTokens.accentHover,
              backgroundCursorColor: t.surface,
              cursorWidth: 1.2,
              maxLines: 1,
              selectionColor: FfTokens.accentHover.withValues(alpha: 0.35),
              spellCheckConfiguration: floSpellCheckConfiguration(),
              contextMenuBuilder: floSpellCheckContextMenuBuilder,
              onChanged: widget.onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptionChip extends StatelessWidget {
  const _CaptionChip({
    required this.data,
    required this.tokens,
    this.onTap,
  });

  final CaptionChipData data;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final empty = data.isEmpty;
    final child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(
        empty ? data.placeholder : data.label!,
        style: tokens.chipStyle.copyWith(
          color: empty ? tokens.textSecondary : tokens.text,
          fontWeight: empty ? FfTokens.weightRegular : FfTokens.weightMedium,
        ),
      ),
    );

    if (empty) {
      return GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: _DashedRRectPainter(
            color: tokens.accent.withValues(alpha: 0.55),
            radius: FfTokens.radiusChip,
          ),
          child: child,
        ),
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.badgeFill,
          borderRadius: BorderRadius.circular(FfTokens.radiusChip),
          border: Border.all(color: tokens.divider),
        ),
        child: child,
      ),
    );
  }
}

class _InningSquares extends StatefulWidget {
  const _InningSquares({
    required this.selected,
    required this.regulationCount,
    required this.maxInning,
    required this.extraLabel,
    required this.segmentPrefix,
    required this.quarterSelected,
    this.suggested,
    required this.tokens,
    required this.disabled,
    required this.onActivate,
    required this.onSelected,
    this.spread = false,
    this.tall = false,
  });

  /// Fill the width given, each square centred in an equal share.
  final bool spread;

  /// Taller squares (Visual's tray).
  final bool tall;

  /// Squares shown (regulation periods plus the extra slot), for sharing
  /// width with the buttons beside it.
  int get count => pagesExtras ? regulationCount + 2 : regulationCount + 1;

  final int selected;
  final int regulationCount;
  final int maxInning;
  final String extraLabel;
  final String? segmentPrefix;
  final bool quarterSelected;

  /// Period the timing check points at (dashed amber ring).
  final int? suggested;
  final FfTokens tokens;
  final bool disabled;
  final VoidCallback? onActivate;
  final ValueChanged<int> onSelected;

  bool get pagesExtras => maxInning > regulationCount + 1;

  @override
  State<_InningSquares> createState() => _InningSquaresState();
}

class _InningSquaresState extends State<_InningSquares> {
  late int _page;

  int get _pageSize => widget.regulationCount;

  int get _lastPage =>
      ((_pageSize <= 0 ? 1 : widget.maxInning) - 1) ~/
      (_pageSize <= 0 ? 1 : _pageSize);

  int _pageForInning(int inning) =>
      ((inning - 1) ~/ _pageSize).clamp(0, _lastPage);

  @override
  void initState() {
    super.initState();
    _page = widget.pagesExtras ? _pageForInning(widget.selected) : 0;
  }

  @override
  void didUpdateWidget(covariant _InningSquares oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.pagesExtras) {
      _page = 0;
      return;
    }
    if (oldWidget.selected != widget.selected ||
        oldWidget.maxInning != widget.maxInning ||
        oldWidget.regulationCount != widget.regulationCount) {
      final needed = _pageForInning(widget.selected);
      if (needed != _page) _page = needed;
    }
  }

  void _setPage(int page) {
    final next = page.clamp(0, _lastPage);
    if (next == _page) return;
    setState(() => _page = next);
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.pagesExtras ? _page.clamp(0, _lastPage) : 0;
    final startInning = page * _pageSize + 1;
    final innings = <int>[
      for (var i = 0; i < _pageSize; i++)
        if (startInning + i <= widget.maxInning) startInning + i,
    ];
    final showBack = widget.pagesExtras && page > 0;
    final showForward = widget.pagesExtras && page < _lastPage;
    final showExtraSlot = !widget.pagesExtras;

    // Pre / Post: the numbers stay readable and clickable (a click picks
    // that period); only the highlight is off.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: 1,
        child: IgnorePointer(
          ignoring: false,
          child: _row([
            if (showBack) ...[
              SizedBox(
                width: _w,
                height: _h,
                child: _InningNavSquare(
                  icon: PhosphorIconsRegular.arrowLeft,
                  tokens: widget.tokens,
                  onTap: () => _setPage(page - 1),
                ),
              ),
              const SizedBox(width: 4),
            ],
            for (var i = 0; i < innings.length; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              SizedBox(
                width: _w,
                height: _h,
                child: _InningSquare(
                  label: widget.segmentPrefix == null
                      ? '${innings[i]}'
                      : '${widget.segmentPrefix}${innings[i]}',
                  selected: widget.quarterSelected &&
                      !widget.disabled &&
                      widget.selected == innings[i],
                  suggested: widget.suggested == innings[i],
                  tokens: widget.tokens,
                  onTap: () => widget.onSelected(innings[i]),
                ),
              ),
            ],
            if (showForward) ...[
              const SizedBox(width: 4),
              SizedBox(
                width: _w,
                height: _h,
                child: _InningNavSquare(
                  icon: PhosphorIconsRegular.arrowRight,
                  tokens: widget.tokens,
                  onTap: () => _setPage(page + 1),
                ),
              ),
            ],
            if (showExtraSlot) ...[
              const SizedBox(width: 4),
              SizedBox(
                width: _w,
                height: _h,
                child: _InningSquare(
                  label: widget.extraLabel,
                  selected: widget.quarterSelected &&
                      !widget.disabled &&
                      widget.selected == widget.regulationCount + 1,
                  suggested: widget.suggested != null &&
                      widget.suggested! > widget.regulationCount,
                  tokens: widget.tokens,
                  onTap: () => widget.onSelected(widget.regulationCount + 1),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  /// Taller squares when spread across Visual's wider pill.
  double get _h => widget.tall ? 28 : (widget.spread ? 22 : 24);

  /// Spread: the square fills its share (capped in [_row]).
  double? get _w => widget.spread ? null : 34;

  /// Spread: each square centred in an equal share (gaps dropped).
  Widget _row(List<Widget> children) {
    if (!widget.spread) {
      return Row(mainAxisSize: MainAxisSize.min, children: children);
    }
    return Row(
      children: [
        for (final w in children)
          if (w is! SizedBox || w.child != null)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 40),
                    child: w,
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

class _InningSquare extends StatefulWidget {
  const _InningSquare({
    required this.label,
    required this.selected,
    this.suggested = false,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool suggested;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  State<_InningSquare> createState() => _InningSquareState();
}

class _InningSquareState extends State<_InningSquare> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: _SuggestedRing(
            on: widget.suggested && !widget.selected,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              // Not easeOutBack: its overshoot drives the glow's blur radius
              // below zero as a square is deselected, which asserts.
              curve: Curves.easeOutCubic,
              height: 32,
              width: double.infinity,
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              decoration: BoxDecoration(
                // Picked period: clear glass chip, bright edge, soft lift.
                color: widget.selected
                    ? ffAdapt(const Color(0x3894B3DA))
                    : (_hovered
                        ? ffAdapt(const Color(0xFFE8EEF4))
                            .withValues(alpha: 0.06)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(7),
                border: widget.selected
                    ? Border.all(color: ffAdapt(const Color(0x80A9C8EE)))
                    : null,
                boxShadow: widget.selected
                    ? [
                        BoxShadow(
                          color: ffAdapt(const Color(0x3394B3DA)),
                          blurRadius: 8,
                        ),
                        BoxShadow(
                          color: ffAdapt(const Color(0x59000000)),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: widget.label.length > 2 ? 11 : 13,
                  fontWeight:
                      widget.selected ? FontWeight.w700 : FontWeight.w400,
                  letterSpacing: 0,
                  color: widget.selected
                      ? ffAdapt(const Color(0xFFE8EEF4))
                      : widget.suggested
                          ? _kTimingAmber
                          : (_hovered
                              ? ffAdapt(const Color(0xFFE8EEF4))
                              : ffAdapt(const Color(0xFF959AA0))),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InningNavSquare extends StatefulWidget {
  const _InningNavSquare({
    required this.icon,
    required this.tokens,
    required this.onTap,
  });

  final IconData icon;
  final FfTokens tokens;
  final VoidCallback onTap;

  @override
  State<_InningNavSquare> createState() => _InningNavSquareState();
}

class _InningNavSquareState extends State<_InningNavSquare> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final previous = widget.icon == PhosphorIconsRegular.arrowLeft;
    return Semantics(
      button: true,
      label: previous ? 'Earlier periods' : 'Later periods',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered ? t.hover : t.bg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: t.divider),
            ),
            child: PhosphorIcon(
              widget.icon,
              size: 16,
              color: t.text.withValues(alpha: 0.75),
            ),
          ),
        ),
      ),
    );
  }
}

class _InningStepper extends StatelessWidget {
  const _InningStepper({
    required this.label,
    required this.tokens,
    this.onDecrement,
    this.onIncrement,
    this.disabled = false,
    this.onActivate,
  });

  final String label;
  final FfTokens tokens;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;
  final bool disabled;
  final VoidCallback? onActivate;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? onActivate : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: disabled ? 0.20 : 1,
        child: IgnorePointer(
          ignoring: disabled,
          child: Container(
            height: 24,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: tokens.elevated,
              borderRadius: BorderRadius.circular(FfTokens.radiusChip),
              border: Border.all(color: tokens.divider),
            ),
            child: Row(
              children: [
                _StepButton(
                    icon: PhosphorIconsRegular.minus,
                    onTap: onDecrement,
                    tokens: tokens),
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: FfTokens.inningValue.copyWith(color: tokens.text),
                  ),
                ),
                _StepButton(
                    icon: PhosphorIconsRegular.plus,
                    onTap: onIncrement,
                    tokens: tokens),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.tokens,
    this.onTap,
  });

  final IconData icon;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final decrease = icon == PhosphorIconsRegular.minus;
    return Semantics(
      button: true,
      label: decrease ? 'Previous period' : 'Next period',
      child: SizedBox(
        width: 24,
        height: 24,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: PhosphorIcon(
            icon,
            size: 15,
            color: tokens.text.withValues(alpha: 0.65),
          ),
        ),
      ),
    );
  }
}

class _MlbTimestampChip extends StatelessWidget {
  const _MlbTimestampChip({
    required this.enabled,
    required this.loading,
    required this.matched,
    required this.tokens,
    this.onTap,
  });

  final bool enabled;
  final bool loading;
  final bool matched;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final on = enabled;
    final labelColor = on ? tokens.accent : tokens.textSecondary;
    return Tooltip(
      message: on
          ? (matched
              ? 'MLB time is on. Inning matched from this photo. Tap to turn off.'
              : 'MLB time is on. Tap to turn off.')
          : 'MLB time is off. Tap to turn on.',
      child: Material(
        color: on ? tokens.selectedFill : tokens.badgeFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: on ? tokens.accent : tokens.divider,
          ),
        ),
        child: InkWell(
          onTap: loading ? null : onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (loading)
                  PhosphorIcon(PhosphorIconsRegular.arrowsClockwise,
                      size: 13, color: labelColor)
                else
                  Icon(
                    on
                        ? PhosphorIconsRegular.clock
                        : PhosphorIconsRegular.clock,
                    size: 13,
                    color: labelColor,
                  ),
                const SizedBox(width: 5),
                Text(
                  'MLB',
                  style: FfTokens.railLabel.copyWith(
                    letterSpacing: 0.4,
                    color: labelColor,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  on ? 'ON' : 'OFF',
                  style: FfTokens.railLabel.copyWith(
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: labelColor,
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

class _GettyEditorsNoteDropdown extends StatelessWidget {
  const _GettyEditorsNoteDropdown({
    required this.selected,
    required this.customText,
    required this.tokens,
    required this.onChanged,
  });

  final GettyEditorsNote? selected;
  final String customText;
  final FfTokens tokens;
  final void Function(GettyEditorsNote? note, {String? customText}) onChanged;

  static const _clearToken = '__none__';

  Future<void> _handleSelected(
    BuildContext context,
    String token,
  ) async {
    // PopupMenuButton ignores null item values (treats them as dismiss), so
    // "None" uses a non-null token instead.
    if (token == _clearToken) {
      onChanged(null);
      return;
    }

    final value = GettyEditorsNote.values.firstWhere(
      (note) => note.name == token,
    );

    // Presets: clicking the active option again clears it.
    // Custom always reopens the editor dialog.
    if (value == selected && value != GettyEditorsNote.custom) {
      onChanged(null);
      return;
    }
    if (value == GettyEditorsNote.custom) {
      final result = await showGettyCustomEditorsNoteDialog(
        context: context,
        initialText: customText,
      );
      if (result == null) return;
      if (result.isEmpty) {
        onChanged(null);
        return;
      }
      onChanged(GettyEditorsNote.custom, customText: result);
      return;
    }
    onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final hasSelection = selected != null;
    final label = selected?.chipLabel;
    final tooltip = selected == null
        ? 'Add Editors Note'
        : selected!.captionTextFor(customText);
    TextStyle itemStyle({
      required bool active,
      Color? color,
    }) =>
        TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          height: 1.1,
          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          color: color,
        );

    // Measure the widest label (bold + text scale) so the menu never clips.
    final menuLabels = <String>[
      if (hasSelection) 'None',
      for (final note in GettyEditorsNote.values) note.menuLabel,
    ];
    var labelWidth = 0.0;
    final scaler = MediaQuery.textScalerOf(context);
    for (final labelText in menuLabels) {
      final painter = TextPainter(
        text: TextSpan(text: labelText, style: itemStyle(active: true)),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      if (painter.width > labelWidth) labelWidth = painter.width;
    }
    const itemPadding = EdgeInsets.symmetric(horizontal: 12);
    // Extra slack covers PopupMenuItem ink/padding chrome.
    final menuWidth = labelWidth + itemPadding.horizontal + 8;

    PopupMenuItem<String> item({
      required String value,
      required String label,
      required bool active,
      Color? color,
    }) {
      return PopupMenuItem<String>(
        value: value,
        height: 28,
        padding: itemPadding,
        child: Align(
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            overflow: TextOverflow.visible,
            style: itemStyle(active: active, color: color),
          ),
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: tooltip.isEmpty ? 'Add Editors Note' : tooltip,
      padding: EdgeInsets.zero,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      offset: const Offset(0, 28),
      color: tokens.elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shadowColor: FfTokens.sessionMenuShadow,
      shape: FfMenuSurface.shape,
      constraints: BoxConstraints(
        minWidth: menuWidth,
        maxWidth: menuWidth,
      ),
      onSelected: (value) => _handleSelected(context, value),
      itemBuilder: (context) => [
        if (hasSelection)
          item(
            value: _clearToken,
            label: 'None',
            active: false,
            color: tokens.textSecondary,
          ),
        for (final note in GettyEditorsNote.values)
          item(
            value: note.name,
            label: note.menuLabel,
            active: selected == note,
            color: selected == note ? tokens.accent : tokens.text,
          ),
      ],
      child: Container(
        height: 24,
        padding: const EdgeInsets.only(left: 8, right: 6),
        decoration: BoxDecoration(
          color: hasSelection ? tokens.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: tokens.inputBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label ?? 'Select',
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                fontWeight: hasSelection ? FontWeight.w600 : FontWeight.w400,
                color: hasSelection ? tokens.text : tokens.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            PhosphorIcon(
              PhosphorIconsRegular.caretDown,
              size: 12,
              color: tokens.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodModeToggle extends StatelessWidget {
  const _PeriodModeToggle({
    required this.quarterMode,
    required this.tokens,
    required this.onChanged,
  });

  final bool quarterMode;
  final FfTokens tokens;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: tokens.inputBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment('Half', !quarterMode, () => onChanged(false)),
          _segment('Quarter', quarterMode, () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _segment(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 20,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? tokens.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? tokens.text : tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ToggleChip extends StatefulWidget {
  const _ToggleChip({
    required this.label,
    required this.selected,
    this.suggested = false,
    required this.tokens,
    this.onTap,
  });

  final String label;
  final bool selected;

  /// The timing check points here (dashed amber ring).
  final bool suggested;
  final FfTokens tokens;
  final VoidCallback? onTap;

  @override
  State<_ToggleChip> createState() => _ToggleChipState();
}

class _ToggleChipState extends State<_ToggleChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: _SuggestedRing(
            on: widget.suggested && !selected,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: double.infinity,
              height: double.infinity,
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              decoration: BoxDecoration(
                color: selected
                    ? ffAdapt(const Color(0x3894B3DA))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                border: selected
                    ? Border.all(color: ffAdapt(const Color(0x80A9C8EE)))
                    : null,
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: ffAdapt(const Color(0x3394B3DA)),
                          blurRadius: 8,
                        ),
                        BoxShadow(
                          color: ffAdapt(const Color(0x59000000)),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  letterSpacing: 0,
                  color: selected
                      ? tokens.text
                      : widget.suggested
                          ? _kTimingAmber
                          : tokens.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({
    required this.color,
    required this.radius,
  });

  final Color color;
  final double radius;
  static const double _strokeWidth = 1;
  static const double _dash = 4;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth;

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = distance + _dash;
        canvas.drawPath(
          metric.extractPath(distance, next.clamp(0, metric.length)),
          paint,
        );
        distance = next + _gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}

/// Dashed amber ring on the period the timing check points at: "it goes
/// here", without the weight of a selection.
class _SuggestedRing extends StatelessWidget {
  const _SuggestedRing({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, v, child) {
        if (v == 0) return child!;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: _kTimingAmber.withValues(alpha: 0.08 * v),
            borderRadius: BorderRadius.circular(7),
          ),
          child: CustomPaint(
            foregroundPainter: _DashedRRectPainter(
              color: _kTimingAmber.withValues(alpha: 0.85 * v),
              radius: 7,
            ),
            child: child,
          ),
        );
      },
    );
  }
}

String _timingCheckTooltip(TimingCheck c) =>
    'Caption says ${c.saidWords}, but the photos shot around it are '
    '${c.expectedWords}. Games don\'t go back a period.'
    '${c.onFix == null ? '' : '\nClick to switch to ${c.expectedWords}.'}';

/// Amber "3RD → 2ND" badge in the period strip: what the caption says, where
/// the shoot puts it. Click picks the right period.
class _TimingCheckBadge extends StatefulWidget {
  const _TimingCheckBadge({required this.check});

  final TimingCheck check;

  @override
  State<_TimingCheckBadge> createState() => _TimingCheckBadgeState();
}

class _TimingCheckBadgeState extends State<_TimingCheckBadge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.check;
    final canFix = c.onFix != null;
    const tagStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
      height: 1,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return _TimingCheckEntrance(
      child: Tooltip(
        message: _timingCheckTooltip(c),
        waitDuration: const Duration(milliseconds: 300),
        child: Semantics(
          button: canFix,
          label: 'Timing check: caption says ${c.saidWords}, '
              'photos around it are ${c.expectedWords}',
          child: MouseRegion(
            cursor: canFix ? SystemMouseCursors.click : MouseCursor.defer,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: c.onFix,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: 22,
                padding: const EdgeInsets.fromLTRB(6, 0, 8, 0),
                decoration: BoxDecoration(
                  color: _kTimingAmber.withValues(
                    alpha: _hovered && canFix ? 0.22 : 0.12,
                  ),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: _kTimingAmber.withValues(
                      alpha: _hovered && canFix ? 0.8 : 0.45,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsFill.warning,
                      size: 12,
                      color: _kTimingAmber,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      c.said,
                      style: tagStyle.copyWith(
                        color: _kTimingAmber.withValues(alpha: 0.6),
                        decoration: TextDecoration.lineThrough,
                        decorationColor: _kTimingAmber.withValues(alpha: 0.6),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: PhosphorIcon(
                        PhosphorIconsBold.arrowRight,
                        size: 10,
                        color: _kTimingAmber.withValues(alpha: 0.75),
                      ),
                    ),
                    Text(
                      c.expected,
                      style: tagStyle.copyWith(color: _kTimingAmber),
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

/// The narrow-column version (under the Verbs header): a sentence with the
/// badge's fix as a trailing action.
class _TimingCheckLine extends StatelessWidget {
  const _TimingCheckLine({required this.check});

  final TimingCheck check;

  @override
  Widget build(BuildContext context) {
    final c = check;
    return _TimingCheckEntrance(
      child: Tooltip(
        message: _timingCheckTooltip(c),
        waitDuration: const Duration(milliseconds: 300),
        child: Container(
          height: 26,
          padding: const EdgeInsets.fromLTRB(8, 0, 3, 0),
          decoration: BoxDecoration(
            color: _kTimingAmber.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _kTimingAmber.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsFill.warning,
                size: 12,
                color: _kTimingAmber,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Caption says '),
                      TextSpan(
                        text: c.saidWords,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const TextSpan(text: ' · shot in '),
                      TextSpan(
                        text: c.expectedWords,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    height: 1,
                    color: _kTimingAmber.withValues(alpha: 0.9),
                  ),
                ),
              ),
              if (c.onFix != null) ...[
                const SizedBox(width: 6),
                _TimingFixButton(label: 'Use ${c.expected}', onTap: c.onFix!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TimingFixButton extends StatefulWidget {
  const _TimingFixButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_TimingFixButton> createState() => _TimingFixButtonState();
}

class _TimingFixButtonState extends State<_TimingFixButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _kTimingAmber.withValues(alpha: _hovered ? 0.28 : 0.16),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                height: 1,
                color: _kTimingAmber,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades and settles the timing warning in, so it arrives rather than pops.
class _TimingCheckEntrance extends StatelessWidget {
  const _TimingCheckEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.scale(scale: 0.94 + 0.06 * v, child: child),
      ),
    );
  }
}
