import 'dart:convert';

import 'package:flutter/material.dart';

import '../caption_style/verb_caption_wording.dart';
import '../caption_style/verb_sub_options.dart';
import '../flo_layout_constants.dart';
import '../theme/ff_tokens.dart';
import '../utils/default_verb_keywords.dart';
import 'app_compact_checkbox.dart';
import 'app_styled_dialogs.dart';
import 'new_verb_dialog.dart';
import 'verb_edit_plural_field.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'top_toast.dart';

/// Edit Verb dialog: category/verb browser + editor.
class FullVerbEditDialog extends StatefulWidget {
  const FullVerbEditDialog({
    super.key,
    required this.initialVerb,
    required this.sport,
    required this.categories,
    required this.verbsByCategory,
    required this.favoriteVerbs,
    required this.loadInitialData,
    required this.onSave,
    required this.onReset,
    required this.onFavoriteChanged,
    required this.hasSavedDefault,
    required this.isAdmin,
    required this.homeTeamName,
    required this.awayTeamName,
    this.homePlayer1Name,
    this.homePlayer1Jersey,
    this.homePlayer2Name,
    this.homePlayer2Jersey,
    this.awaySampleName,
    this.awaySampleJersey,
    this.selectedAwayPlayerLabel,
    this.onCategoryOrderChanged,
    this.onVerbOrderChanged,
    this.isCustomVerb,
    this.onCreateCustomVerb,
    this.onUpdateCustomVerb,
    this.createOnOpen = false,
    this.useFfTokens = false,
  });

  final String initialVerb;
  final String sport;
  final List<String> categories;
  final Map<String, List<String>> verbsByCategory;
  final Set<String> favoriteVerbs;
  final Map<String, dynamic> Function(String verb) loadInitialData;
  final Future<void> Function({
    required String overrideKey,
    required String newLabel,
    required String newSingular,
    required String pluralText,
    required String ingText,
    required bool usePluralPhrase,
    required List<String> keywords,
    required bool wantsOpponent,
    required bool omitAgainst,
    required String opponentJoiner,
    required bool withTeammates,
    required String teammateJoiner,
    required String selectedCategory,
    required VerbSubOptions subOptions,
    required bool asDefault,
    required bool asAppDefault,
  }) onSave;
  final Future<void> Function(String verb) onReset;
  final Future<void> Function(String verb, bool isFavorite) onFavoriteChanged;
  final Future<void> Function(List<String> categoryOrder)?
      onCategoryOrderChanged;
  final Future<void> Function(Map<String, List<String>> verbsByCategory)?
      onVerbOrderChanged;
  final bool Function(String verb)? isCustomVerb;
  final Future<void> Function({
    required String label,
    required String singular,
    required String pluralText,
    required String ingText,
    required bool usePluralPhrase,
    required List<String> keywords,
    required bool wantsOpponent,
    required bool omitAgainst,
    required String opponentJoiner,
    required bool withTeammates,
    required String teammateJoiner,
    required String selectedCategory,
    required VerbSubOptions subOptions,
  })? onCreateCustomVerb;
  final Future<void> Function({
    required String previousLabel,
    required String label,
    required String singular,
    required String pluralText,
    required String ingText,
    required bool usePluralPhrase,
    required List<String> keywords,
    required bool wantsOpponent,
    required bool omitAgainst,
    required String opponentJoiner,
    required bool withTeammates,
    required String teammateJoiner,
    required String selectedCategory,
    required VerbSubOptions subOptions,
  })? onUpdateCustomVerb;
  final bool createOnOpen;
  final bool Function(String verb) hasSavedDefault;
  final bool isAdmin;
  final String homeTeamName;
  final String awayTeamName;
  final String? homePlayer1Name;
  final String? homePlayer1Jersey;
  final String? homePlayer2Name;
  final String? homePlayer2Jersey;
  final String? awaySampleName;
  final String? awaySampleJersey;
  final String? selectedAwayPlayerLabel;

  /// When true, use Caption V2 dark [FfTokens] chrome instead of classic teal/white.
  final bool useFfTokens;

  @override
  State<FullVerbEditDialog> createState() => _FullVerbEditDialogState();
}

class _FullVerbEditDialogState extends State<FullVerbEditDialog> {
  late String _currentVerb;
  late String _browseCategory;
  late final TextEditingController _label;
  late final TextEditingController _singular;
  late final TextEditingController _plural;
  late final TextEditingController _ing;
  late final TextEditingController _keywords;
  late final TextEditingController _celebrationPhrase;
  late final TextEditingController _celebrationTypes;
  late final TextEditingController _grandSlamPhrase;
  late final TextEditingController _reactionPhraseDraft;
  late final TextEditingController _opponentJoiner;
  late final TextEditingController _teammateJoiner;
  late bool _wantsOpponent;
  late bool _omitAgainst;
  late bool _withTeammates;

  /// Preview-only: starts off when the dialog opens; toggling syncs [_wantsOpponent].
  bool _previewIncludeOpponent = false;
  late bool _usePluralPhrase;
  late String _assignedCategory;
  late bool _isFavorite;
  late VerbSubOptions _subOptions;
  late Set<String> _favorites;

  /// Categories currently expanded in the cascaded browser.
  late Set<String> _expandedCategories;

  /// Mutable browser order (matches app; Favorites excluded).
  late List<String> _categories;
  late Map<String, List<String>> _verbsByCategory;
  String _snapshot = '';
  bool _busy = false;
  String _previewVariantId = 'no_opp';
  bool _isCreating = false;
  bool _editingCustom = false;

  /// Last auto-generated ing phrase — keep the field synced until the user edits it.
  String _lastAutoIng = '';
  bool _addingReactionPhrase = false;

  bool get _isCustomContext =>
      _isCreating ||
      _editingCustom ||
      (widget.isCustomVerb?.call(_currentVerb) ?? false);

  /// V2 tokens when [FullVerbEditDialog.useFfTokens] is set.
  ///
  /// Do not use [appDialogTokens] with [State.context] here — that context sits
  /// *above* any [AppDialogFfStyle] wrapped inside [build], so lookups miss it
  /// and fall back to the classic white/teal chrome.
  FfTokens? get _v2 {
    if (!widget.useFfTokens) return null;
    return Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
  }

  @override
  void initState() {
    super.initState();
    _categories = List<String>.from(widget.categories);
    _verbsByCategory = {
      for (final e in widget.verbsByCategory.entries)
        e.key: List<String>.from(e.value),
    };
    _favorites = Set<String>.from(widget.favoriteVerbs);
    _label = TextEditingController();
    _singular = TextEditingController();
    _plural = TextEditingController();
    _ing = TextEditingController();
    _keywords = TextEditingController();
    _opponentJoiner = TextEditingController();
    _teammateJoiner = TextEditingController(text: 'with');
    _celebrationPhrase = TextEditingController();
    _celebrationTypes = TextEditingController();
    _grandSlamPhrase = TextEditingController();
    _reactionPhraseDraft = TextEditingController();
    _currentVerb = widget.initialVerb;
    _browseCategory = _resolveBrowseCategory(widget.initialVerb);
    _expandedCategories = {_browseCategory};
    _loadVerb(widget.initialVerb, markClean: true);
    if (widget.createOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startCreateVerb();
      });
    }
  }

  @override
  void dispose() {
    _label.dispose();
    _singular.dispose();
    _plural.dispose();
    _ing.dispose();
    _keywords.dispose();
    _opponentJoiner.dispose();
    _teammateJoiner.dispose();
    _celebrationPhrase.dispose();
    _celebrationTypes.dispose();
    _grandSlamPhrase.dispose();
    _reactionPhraseDraft.dispose();
    super.dispose();
  }

  List<String> get _reactionPhrases => _celebrationPhrase.text
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  void _setReactionPhrases(List<String> phrases) {
    _setText(_celebrationPhrase, phrases.join(', '));
    setState(() {});
  }

  void _removeReactionPhrase(String phrase) {
    final next = _reactionPhrases.where((p) => p != phrase).toList();
    _setReactionPhrases(next);
  }

  void _commitReactionPhraseDraft() {
    final draft = _reactionPhraseDraft.text.trim();
    if (draft.isEmpty) {
      setState(() => _addingReactionPhrase = false);
      return;
    }
    final next = [..._reactionPhrases];
    final exists = next.any((p) => p.toLowerCase() == draft.toLowerCase());
    if (!exists) next.add(draft);
    _reactionPhraseDraft.clear();
    _addingReactionPhrase = false;
    _setReactionPhrases(next);
  }

  void _startAddingReactionPhrase() {
    if (!(_subOptions.celebrationEnabled)) return;
    _reactionPhraseDraft.clear();
    setState(() => _addingReactionPhrase = true);
  }

  Widget _buildReactionPhraseChips({required bool enabled}) {
    final phrases = _reactionPhrases;
    final t = _v2;
    final radius = t != null ? FfTokens.radiusChip : 6.0;
    return AppDialogLabeledField(
      label: 'Reaction phrases',
      bottomGap: 0,
      child: Material(
        color: t != null
            ? (enabled ? t.sunken : t.badgeFill)
            : (enabled ? Colors.white : const Color(0xFFF5F5F5)),
        elevation: t != null ? 0 : (enabled ? 2 : 0),
        shadowColor: const Color(0x33000000),
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          width: double.infinity,
          height: kAppDialogControlHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: t != null
                  ? t.divider
                  : (enabled
                      ? const Color(0xFFE4E4E4)
                      : Colors.grey.shade300),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final phrase in phrases) ...[
                  _reactionPhraseChip(
                    phrase: phrase,
                    enabled: enabled,
                    onDelete:
                        enabled ? () => _removeReactionPhrase(phrase) : null,
                  ),
                  const SizedBox(width: 4),
                ],
                if (enabled && _addingReactionPhrase)
                  SizedBox(
                    width: 88,
                    height: 18,
                    child: TextField(
                      controller: _reactionPhraseDraft,
                      autofocus: true,
                      style: appDialogFieldTextStyleOf(context)
                          .copyWith(fontSize: 9),
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _commitReactionPhraseDraft(),
                      onEditingComplete: _commitReactionPhraseDraft,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'add',
                        hintStyle: appDialogHintStyleOf(context).copyWith(
                          fontSize: 9,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: BorderSide(
                            color: (t?.accent ?? kFloTealLight)
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: BorderSide(
                            color: (t?.accent ?? kFloTealLight)
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: BorderSide(
                            color: t?.accent ?? kFloTealLight,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  )
                else if (enabled)
                  Tooltip(
                    message: 'Add reaction phrase',
                    child: Material(
                      color: t?.surface ?? Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                        side: BorderSide(
                          color: (t?.accent ?? kFloTealLight)
                              .withValues(alpha: 0.55),
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(9),
                        onTap: _startAddingReactionPhrase,
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: PhosphorIcon(PhosphorIconsRegular.plus,
                            size: 12,
                            color: t?.accent ?? kFloTealDark,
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

  Widget _reactionPhraseChip({
    required String phrase,
    required bool enabled,
    VoidCallback? onDelete,
  }) {
    final t = _v2;
    return Container(
      height: 18,
      padding: EdgeInsets.only(left: 5, right: onDelete != null ? 1 : 5),
      decoration: BoxDecoration(
        color: enabled
            ? (t?.selectedFill ?? kFloTealSelectedFill)
            : (t?.badgeFill ?? const Color(0xFFF0F0F0)),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: enabled
              ? (t?.selectedBorder ??
                  kFloTealLight.withValues(alpha: 0.45))
              : (t?.divider ?? Colors.grey.shade300),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            phrase,
            style: appDialogFieldTextStyleOf(context).copyWith(
              fontSize: 9,
              height: 1.0,
              color: enabled
                  ? (t?.accent ?? kFloTealDark)
                  : (t?.textSecondary ?? const Color(0xFFB0B0B0)),
            ),
          ),
          if (onDelete != null)
            InkWell(
              onTap: onDelete,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: PhosphorIcon(PhosphorIconsRegular.x,
                  size: 11,
                  color: enabled
                      ? (t?.accent ?? kFloTealMid)
                      : (t?.textSecondary ?? const Color(0xFFB0B0B0)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _resolveBrowseCategory(String verb) {
    for (final cat in _categories) {
      final verbs = _verbsByCategory[cat] ?? const <String>[];
      if (verbs.contains(verb)) return cat;
    }
    return _categories.isNotEmpty ? _categories.first : '';
  }

  void _setText(TextEditingController controller, String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _loadVerb(
    String verb, {
    required bool markClean,
    bool keepBrowseCategory = false,
  }) {
    final initial = widget.loadInitialData(verb);
    final label = initial['label'] as String? ?? verb;
    final singular = initial['verbPhrase'] as String? ?? verb;
    final plural = initial['pluralPhrase'] as String? ?? singular;
    final ing = initial['ingPhrase'] as String? ??
        VerbCaptionWording.defaultIngWording(verb, singular);
    _currentVerb = verb;
    _setText(_label, label);
    _setText(_singular, singular);
    _setText(_plural, plural);
    _setText(_ing, ing);
    _lastAutoIng = VerbCaptionWording.defaultIngWording(verb, singular);
    _wantsOpponent = initial['wantsOpponent'] as bool? ?? true;
    _omitAgainst = initial['omitAgainst'] as bool? ?? false;
    _withTeammates = initial['withTeammates'] as bool? ??
        (verb == 'Celebrates a Goal');
    final mateJoiner = (initial['teammateJoiner'] ?? '').toString().trim();
    _setText(_teammateJoiner, mateJoiner.isEmpty ? 'with' : mateJoiner);
    _setText(
      _opponentJoiner,
      (initial['opponentJoiner'] ?? '').toString(),
    );
    _previewIncludeOpponent = false;
    _usePluralPhrase = initial['usePluralPhrase'] as bool? ?? true;
    final rawKw = initial['keywords'];
    final kwList = rawKw is List
        ? rawKw
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList()
        : <String>[];
    _setText(_keywords, kwList.join(', '));
    var cat = initial['category'] as String? ?? '';
    if (cat == 'Favorites' || !_categories.contains(cat)) {
      cat = _resolveBrowseCategory(verb);
    }
    if (!_categories.contains(cat) && _categories.isNotEmpty) {
      cat = _categories.first;
    }
    _assignedCategory = cat;
    _isFavorite = _favorites.contains(verb);
    _isCreating = false;
    _editingCustom = initial['isCustom'] as bool? ??
        (widget.isCustomVerb?.call(verb) ?? false);
    _subOptions = initial['subOptions'] as VerbSubOptions? ??
        VerbSubOptions.defaultsFor(verb, sport: widget.sport);
    // Customs never use RBI.
    if (_editingCustom && _subOptions.rbiEnabled) {
      _subOptions = _subOptions.copyWith(rbiEnabled: false);
    }
    _setText(_celebrationPhrase, _subOptions.celebrationPhrase);
    _setText(_celebrationTypes, _subOptions.celebrationTypes);
    _setText(_grandSlamPhrase, _subOptions.grandSlamPhrase);
    _reactionPhraseDraft.clear();
    _addingReactionPhrase = false;

    final inCurrentBrowse =
        (_verbsByCategory[_browseCategory] ?? const <String>[]).contains(verb);
    if (!keepBrowseCategory || !inCurrentBrowse) {
      _browseCategory = _resolveBrowseCategory(verb);
    }
    if (_browseCategory.isNotEmpty) {
      _expandedCategories
        ..clear()
        ..add(_browseCategory);
    }
    _previewVariantId = 'no_opp';

    if (markClean) {
      _snapshot = _formFingerprint();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _snapshot = _formFingerprint();
      });
    }
  }

  String _formFingerprint() {
    return jsonEncode({
      'label': _label.text.trim(),
      'singular': _singular.text.trim(),
      'plural': _plural.text.trim(),
      'ing': _ing.text.trim(),
      'keywords': _keywords.text.trim(),
      'wantsOpponent': _wantsOpponent,
      'omitAgainst': _omitAgainst,
      'opponentJoiner': _opponentJoiner.text.trim(),
      'withTeammates': _withTeammates,
      'teammateJoiner': _teammateJoiner.text.trim().isEmpty
          ? 'with'
          : _teammateJoiner.text.trim(),
      'usePluralPhrase': _usePluralPhrase,
      'category': _assignedCategory,
      'subOptions': _liveSubOptions.toJson(),
    });
  }

  bool get _isDirty => _formFingerprint() != _snapshot;

  VerbSubOptions get _liveSubOptions => _subOptions.copyWith(
        celebrationPhrase: _celebrationPhrase.text,
        celebrationTypes: _celebrationTypes.text,
        grandSlamPhrase: _grandSlamPhrase.text,
      );

  String get _singularPhrase {
    final t = _singular.text.trim();
    return t.isEmpty ? _currentVerb : t;
  }

  String get _pluralPhrase {
    if (!_usePluralPhrase) return _singularPhrase;
    final t = _plural.text.trim();
    return t.isEmpty ? _singularPhrase : t;
  }

  String get _ingPhrase {
    final t = _ing.text.trim();
    if (t.isNotEmpty) return t;
    return VerbCaptionWording.defaultIngWording(
      _verbLabelForMods.isEmpty ? _currentVerb : _verbLabelForMods,
      _singularPhrase,
    );
  }

  String get _verbLabelForMods {
    final t = _label.text.trim();
    return t.isEmpty ? _currentVerb : t;
  }

  String get _hitNoun {
    switch (_currentVerb) {
      case 'Single':
        return 'single';
      case 'Double':
        return 'double';
      case 'Triple':
        return 'triple';
      case 'Home Run':
        return 'home run';
      case 'Sacrifice Fly':
        return 'sacrifice fly';
      case 'Bunt':
      case 'Bunts':
        return 'bunt';
      case 'Hit by Pitch':
        return 'hit by pitch';
      case 'Grand Slam':
        return 'grand slam';
      default:
        return _singularPhrase;
    }
  }

  List<_CaptionVariant> _previewVariants() {
    final variants = <_CaptionVariant>[
      const _CaptionVariant(id: 'no_opp', label: 'No opposing player'),
      const _CaptionVariant(id: 'singular', label: '1 player'),
    ];
    if (_usePluralPhrase) {
      variants.add(const _CaptionVariant(id: 'plural', label: '2+ players'));
    }

    final showRbi = VerbSubOptions.showRbiEditor(
      sport: widget.sport,
      verbLabel: _verbLabelForMods,
      value: _liveSubOptions,
    );
    final showCele = VerbSubOptions.showCelebrationEditor(
      verbLabel: _verbLabelForMods,
      value: _liveSubOptions,
      isCustom: _isCustomContext,
      sport: widget.sport,
    );
    final isHit = !_isCustomContext &&
        (VerbSubOptions.isHitVerb(_currentVerb) ||
            VerbSubOptions.isHitVerb(_verbLabelForMods));
    final isHomeRun = !_isCustomContext &&
        (_currentVerb == 'Home Run' || _verbLabelForMods == 'Home Run');

    if (showRbi && _liveSubOptions.rbiEnabled) {
      if (isHomeRun) {
        variants.add(const _CaptionVariant(id: 'two_run', label: 'Two-Run'));
      } else {
        variants.add(const _CaptionVariant(id: 'rbi', label: 'RBI'));
      }
    }
    if (isHomeRun) {
      variants
          .add(const _CaptionVariant(id: 'grand_slam', label: 'Grand Slam'));
    }
    if (showCele && _liveSubOptions.celebrationEnabled) {
      if (isHit) {
        variants.add(const _CaptionVariant(id: 'cele', label: 'Celebration'));
        if (_liveSubOptions.rbiEnabled) {
          variants.add(
            _CaptionVariant(
              id: isHomeRun ? 'cele_two_run' : 'cele_rbi',
              label: isHomeRun ? 'Celebration · Two-Run' : 'Celebration · RBI',
            ),
          );
        }
        if (isHomeRun) {
          variants.add(
            const _CaptionVariant(
              id: 'cele_grand_slam',
              label: 'Celebration · Grand Slam',
            ),
          );
        }
      } else if (_isCustomContext ||
          VerbSubOptions.isCelebrationVerb(_verbLabelForMods)) {
        variants.add(const _CaptionVariant(id: 'cele', label: 'Celebration'));
      }
    }
    return variants;
  }

  String get _resolvedPreviewVariantId {
    final variants = _previewVariants();
    if (variants.any((v) => v.id == _previewVariantId)) {
      return _previewVariantId;
    }
    return variants.first.id;
  }

  String _subjectForPlayers(int playerCount) {
    final p1Name = widget.homePlayer1Name ?? 'Player One';
    final p1Jersey = widget.homePlayer1Jersey ?? '00';
    final p2Name = widget.homePlayer2Name ?? 'Player Two';
    final p2Jersey = widget.homePlayer2Jersey ?? '00';
    if (playerCount <= 1) {
      return '$p1Name #$p1Jersey of the ${widget.homeTeamName}';
    }
    return '$p1Name #$p1Jersey and $p2Name #$p2Jersey of the ${widget.homeTeamName}';
  }

  String _opponentConnector() {
    final joiner = _omitAgainst && _opponentJoiner.text.trim().isEmpty
        ? ''
        : (_opponentJoiner.text.trim().isEmpty
            ? 'against'
            : _opponentJoiner.text.trim());
    if (joiner.isEmpty) return '';
    return ' $joiner';
  }

  String _withOpponent(String base) {
    if (!_previewIncludeOpponent) return base;
    final connector = _opponentConnector();
    final selectedOpp = widget.selectedAwayPlayerLabel?.trim();
    if (selectedOpp != null && selectedOpp.isNotEmpty) {
      return '$base$connector $selectedOpp of the ${widget.awayTeamName}';
    }
    if (widget.awaySampleName != null) {
      return '$base$connector ${widget.awaySampleName} '
          '#${widget.awaySampleJersey ?? '00'} of the ${widget.awayTeamName}';
    }
    return '$base$connector the ${widget.awayTeamName}';
  }

  /// Team only — no opposing player name (e.g. "… against the Yankees").
  String _withOpposingTeamOnly(String base) {
    return '$base${_opponentConnector()} the ${widget.awayTeamName}';
  }

  String _actionPhraseForVariant(String id) {
    final live = _liveSubOptions;
    final cele = live.primaryReactionPhrase;
    switch (id) {
      case 'plural':
        return _pluralPhrase;
      case 'rbi':
        return live.hitClauseWithRbi(
          leadIn: 'hits a',
          hitNoun: _hitNoun,
          count: 2,
        );
      case 'two_run':
        return live.hitClauseWithHomeRun(
          leadIn: 'hits a',
          hitNoun: _hitNoun,
          count: 2,
        );
      case 'grand_slam':
        return live.hitClauseWithGrandSlam(
          leadIn: 'hits a',
          hitNoun: _hitNoun,
        );
      case 'cele':
        if (_isCustomContext ||
            (!VerbSubOptions.isHitVerb(_currentVerb) &&
                !VerbSubOptions.isHitVerb(_verbLabelForMods))) {
          final parts = VerbSubOptions.reactionAfterPartsFor(
            _currentVerb,
            singularPhrase: _singularPhrase,
            ingPhrase: _ingPhrase,
          );
          if (parts.appendNoun) {
            return '$cele ${parts.afterText} $_hitNoun';
          }
          return '$cele ${parts.afterText}';
        }
        final parts = VerbSubOptions.reactionAfterPartsFor(_currentVerb);
        return '$cele ${parts.afterText} $_hitNoun';
      case 'cele_rbi':
        final celeParts = VerbSubOptions.reactionAfterPartsFor(_currentVerb);
        return live.hitClauseWithRbi(
          leadIn: '$cele ${celeParts.afterText}',
          hitNoun: _hitNoun,
          count: 2,
        );
      case 'cele_two_run':
        final celePartsHr = VerbSubOptions.reactionAfterPartsFor(_currentVerb);
        return live.hitClauseWithHomeRun(
          leadIn: '$cele ${celePartsHr.afterText}',
          hitNoun: _hitNoun,
          count: 2,
        );
      case 'cele_grand_slam':
        final celeParts = VerbSubOptions.reactionAfterPartsFor(_currentVerb);
        return live.hitClauseWithGrandSlam(
          leadIn: '$cele ${celeParts.afterText}',
          hitNoun: _hitNoun,
        );
      case 'cele_chip':
        final chips = live.celebrationTypeList(sport: widget.sport);
        final chip = chips.isNotEmpty ? chips.first : 'Scoring';
        return '$cele $chip';
      case 'no_opp':
      case 'singular':
      default:
        return _singularPhrase;
    }
  }

  String _buildSelectedCaption() {
    final id = _resolvedPreviewVariantId;
    final players = id == 'plural' ? 2 : 1;
    final base =
        '${_subjectForPlayers(players)} ${_actionPhraseForVariant(id)}';
    if (id == 'no_opp') return _withOpposingTeamOnly(base);
    return _withOpponent(base);
  }

  Widget _buildCaptionPreview() {
    final variants = _previewVariants();
    final selectedId = _resolvedPreviewVariantId;
    final t = _v2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: t?.sunken ?? const Color(0xFFFAFAFA),
            borderRadius: BorderRadius.circular(
              t != null ? FfTokens.radiusChip : 6,
            ),
            border: Border.all(color: t?.divider ?? const Color(0xFFE4E4E4)),
          ),
          alignment: Alignment.topLeft,
          child: Text(
            _buildSelectedCaption(),
            style: t != null
                ? t.bodyStyle
                : const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11,
                    color: Color(0xFF444444),
                    height: 1.35,
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Preview example options:',
              style: t != null
                  ? t.metaStyle
                  : kAppDialogFieldTextStyle.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF666666),
                    ),
            ),
            for (final v in variants)
              _variantChip(
                label: v.label,
                selected: v.id == selectedId,
                onTap: () => setState(() => _previewVariantId = v.id),
              ),
          ],
        ),
      ],
    );
  }

  Widget _variantChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final t = _v2;
    final radius = t != null ? FfTokens.radiusChip : 6.0;
    return Material(
      color: selected
          ? (t?.selectedFill ?? kFloTealSelectedFill)
          : (t?.badgeFill ?? Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: selected
              ? (t?.selectedBorder ?? kFloTealDark)
              : (t?.divider ?? const Color(0xFFE0E0E0)),
          width: selected ? 1.2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: t != null
                ? t.chipStyle.copyWith(
                    color: selected ? t.text : t.textSecondary,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  )
                : kAppDialogFieldTextStyle.copyWith(
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? kFloTealDark : const Color(0xFF555555),
                  ),
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmLeaveIfDirty() async {
    if (!_isDirty) return true;
    final result = await showAppConfirmDialog(
      context: context,
      title: 'Unsaved changes',
      message: _isCreating
          ? 'You have an unsaved new verb. Discard it and continue?'
          : 'You have unsaved changes for "$_currentVerb". Discard them and switch verbs?',
      cancelLabel: 'Stay',
      confirmLabel: 'Discard',
    );
    return result == true;
  }

  Future<void> _selectBrowseCategory(String category) async {
    setState(() {
      if (_expandedCategories.contains(category)) {
        _expandedCategories.remove(category);
      } else {
        _expandedCategories
          ..clear()
          ..add(category);
        _browseCategory = category;
      }
    });
  }

  Future<void> _selectVerb(String verb) async {
    if (verb == _currentVerb) return;
    if (!await _confirmLeaveIfDirty()) return;
    if (!mounted) return;
    setState(() {
      _loadVerb(verb, markClean: true, keepBrowseCategory: true);
    });
  }

  Future<void> _toggleFavorite() => _toggleFavoriteFor(_currentVerb);

  Future<void> _toggleFavoriteFor(String verb) async {
    final next = !_favorites.contains(verb);
    setState(() {
      if (next) {
        _favorites.add(verb);
      } else {
        _favorites.remove(verb);
      }
      if (verb == _currentVerb) {
        _isFavorite = next;
      }
    });
    await widget.onFavoriteChanged(verb, next);
  }

  Future<void> _startCreateVerb() async {
    if (!await _confirmLeaveIfDirty()) return;
    if (!mounted) return;
    final names = {
      for (final list in _verbsByCategory.values)
        for (final verb in list) verb.toLowerCase(),
    };
    final result = await showNewVerbDialog(
      context: context,
      tokens: _v2 ?? FfTokens.dark,
      categories: [
        for (final category in _categories)
          if (category != 'Favorites' && category != 'All') category,
      ],
      existingVerbNames: names,
    );
    if (!mounted || result == null) return;
    if (result.createdCategory && !_categories.contains(result.category)) {
      setState(() => _categories.add(result.category));
      await _persistCategoryOrder();
      if (!mounted) return;
    }
    final cat = result.category;
    setState(() {
      _isCreating = true;
      _editingCustom = true;
      _currentVerb = '';
      _assignedCategory = cat;
      _browseCategory = cat;
      _expandedCategories
        ..clear()
        ..add(cat);
      _isFavorite = false;
      _wantsOpponent = true;
      _omitAgainst = false;
      _withTeammates = false;
      _setText(_opponentJoiner, '');
      _setText(_teammateJoiner, 'with');
      _previewIncludeOpponent = false;
      _usePluralPhrase = true;
      _subOptions = const VerbSubOptions(
        celebrationEnabled: false,
        celebrationPhrase: VerbSubOptions.defaultReactionPhrases,
      );
      _setText(_label, result.title);
      _setText(_singular, result.title);
      _setText(_plural, '');
      _setText(_ing, '');
      _lastAutoIng = '';
      _setText(_keywords, '');
      _setText(_celebrationPhrase, VerbSubOptions.defaultReactionPhrases);
      _setText(_celebrationTypes, '');
      _setText(_grandSlamPhrase, '');
      _reactionPhraseDraft.clear();
      _addingReactionPhrase = false;
      _previewVariantId = 'no_opp';
      _snapshot = _formFingerprint();
    });
  }

  Future<void> _save({
    required bool asDefault,
    bool asAppDefault = false,
    bool closeAfter = false,
  }) async {
    final newLabel = _label.text.trim();
    final newSingular = _singular.text.trim();
    if (newLabel.isEmpty || newSingular.isEmpty || _busy) return;

    // Customs: Celebration only — strip RBI if somehow set.
    final sub = _isCustomContext
        ? _liveSubOptions.copyWith(rbiEnabled: false)
        : _liveSubOptions;
    final mateJoiner = _teammateJoiner.text.trim().isEmpty
        ? 'with'
        : _teammateJoiner.text.trim();
    final teammateTarget =
        _withTeammates && mateJoiner.toLowerCase() != 'with';
    final saveWantsOpponent = teammateTarget ? false : _wantsOpponent;
    final saveOmitAgainst =
        teammateTarget ? true : _omitAgainst;
    final saveOpponentJoiner = teammateTarget
        ? ''
        : (_omitAgainst ? _opponentJoiner.text.trim() : '');

    if (asAppDefault) {
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'Set as app default?',
        message:
            'Publishes "$newLabel" wording into Firebase app originals for '
            '${widget.sport}. Other users keep their personal defaults until '
            'they restore app originals or first seed. Continue?',
        confirmLabel: 'Publish',
      );
      if (ok != true || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      if (_isCreating) {
        final create = widget.onCreateCustomVerb;
        if (create == null) return;
        // Prevent duplicate labels against existing browser verbs.
        final exists =
            _verbsByCategory.values.any((list) => list.contains(newLabel));
        if (exists) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showTopSnackBar(
            SnackBar(
              content: Text(
                'A verb named "$newLabel" already exists',
                style: const TextStyle(fontSize: 11),
              ),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        await create(
          label: newLabel,
          singular: newSingular,
          pluralText: _plural.text.trim(),
          ingText: _ing.text.trim(),
          usePluralPhrase: _usePluralPhrase,
          keywords: parseVerbKeywordsField(_keywords.text),
          wantsOpponent: saveWantsOpponent,
          omitAgainst: saveOmitAgainst,
          opponentJoiner: saveOpponentJoiner,
          withTeammates: _withTeammates,
          teammateJoiner: mateJoiner,
          selectedCategory: _assignedCategory,
          subOptions: sub,
        );
        if (!mounted) return;
        setState(() {
          final dest =
              _verbsByCategory.putIfAbsent(_assignedCategory, () => <String>[]);
          if (!dest.contains(newLabel)) dest.add(newLabel);
          _isCreating = false;
          _editingCustom = true;
          _currentVerb = newLabel;
          _browseCategory = _assignedCategory;
          _expandedCategories
            ..clear()
            ..add(_assignedCategory);
          _snapshot = _formFingerprint();
        });
      } else if (_isCustomContext) {
        final update = widget.onUpdateCustomVerb;
        if (update == null) return;
        final previous = _currentVerb;
        await update(
          previousLabel: previous,
          label: newLabel,
          singular: newSingular,
          pluralText: _plural.text.trim(),
          ingText: _ing.text.trim(),
          usePluralPhrase: _usePluralPhrase,
          keywords: parseVerbKeywordsField(_keywords.text),
          wantsOpponent: saveWantsOpponent,
          omitAgainst: saveOmitAgainst,
          opponentJoiner: saveOpponentJoiner,
          withTeammates: _withTeammates,
          teammateJoiner: mateJoiner,
          selectedCategory: _assignedCategory,
          subOptions: sub,
        );
        if (!mounted) return;
        setState(() {
          if (previous != newLabel) {
            for (final list in _verbsByCategory.values) {
              list.remove(previous);
            }
            final dest = _verbsByCategory.putIfAbsent(
                _assignedCategory, () => <String>[]);
            if (!dest.contains(newLabel)) dest.add(newLabel);
            _favorites.remove(previous);
            if (_isFavorite) _favorites.add(newLabel);
          }
          _currentVerb = newLabel;
          _editingCustom = true;
          _snapshot = _formFingerprint();
        });
        await _persistVerbOrder();
      } else {
        await widget.onSave(
          overrideKey: _currentVerb,
          newLabel: newLabel,
          newSingular: newSingular,
          pluralText: _plural.text.trim(),
          ingText: _ing.text.trim(),
          usePluralPhrase: _usePluralPhrase,
          keywords: parseVerbKeywordsField(_keywords.text),
          wantsOpponent: saveWantsOpponent,
          omitAgainst: saveOmitAgainst,
          opponentJoiner: saveOpponentJoiner,
          withTeammates: _withTeammates,
          teammateJoiner: mateJoiner,
          selectedCategory: _assignedCategory,
          subOptions: sub,
          asDefault: asDefault || asAppDefault,
          asAppDefault: asAppDefault,
        );
        if (!mounted) return;
        _snapshot = _formFingerprint();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text(
            _isCustomContext
                ? 'Saved custom verb "$newLabel"'
                : (asAppDefault
                    ? 'Published "$newLabel" as app default for ${widget.sport}'
                    : (asDefault
                        ? 'Saved "$newLabel" as your Reset default '
                            '(only for your account)'
                        : 'Saved "$newLabel"')),
            style: const TextStyle(fontSize: 11),
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      if (closeAfter) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text(
            'Save failed: $e',
            style: const TextStyle(fontSize: 11),
          ),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final hadSaved = widget.hasSavedDefault(_currentVerb);
      await widget.onReset(_currentVerb);
      if (!mounted) return;
      setState(() => _loadVerb(_currentVerb, markClean: true));
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text(
            hadSaved
                ? 'Reset "$_currentVerb" to your saved default'
                : 'Reset "$_currentVerb" to factory default',
            style: const TextStyle(fontSize: 11),
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onCancel() async {
    if (_isDirty) {
      final ok = await showAppConfirmDialog(
        context: context,
        title: 'Discard changes?',
        message: 'Close without saving changes to "$_currentVerb"?',
        cancelLabel: 'Stay',
        confirmLabel: 'Discard',
      );
      if (ok != true || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // Leave room for title + action row inside the classic AlertDialog.
    final contentH = (screen.height * 0.92) - 96;
    final hasSavedDefault = widget.hasSavedDefault(_currentVerb);
    final useV2 = widget.useFfTokens;
    final t = useV2
        ? (Theme.of(context).extension<FfTokens>() ?? FfTokens.dark)
        : null;
    final title = _isCreating
        ? 'Create Verb'
        : (_isCustomContext ? 'Edit Custom Verb' : 'Edit Verb');

    Widget editorBody({required bool expand}) {
      final row = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildBrowser(),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(
                _isCreating
                    ? 'verb-editor-new'
                    : 'verb-editor-$_currentVerb',
              ),
              clipBehavior: Clip.hardEdge,
              child: _buildEditor(),
            ),
          ),
        ],
      );
      if (expand) return row;
      return SizedBox(
        width: kVerbEditDialogWidth - 32,
        height: contentH,
        child: row,
      );
    }

    final actions = useV2
        ? Row(
            children: [
              if (!_isCustomContext)
                Tooltip(
                  message: hasSavedDefault
                      ? 'Restore this verb to your saved default for ${widget.sport}'
                      : 'Restore this verb to the built-in factory wording',
                  child: TextButton(
                    onPressed: _busy ? null : _reset,
                    child: Text(
                      'Reset to Default',
                      style: t!.metaStyle.copyWith(color: t.textSecondary),
                    ),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: _busy ? null : _onCancel,
                child: Text(
                  'Cancel',
                  style: t!.metaStyle.copyWith(color: t.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _save(asDefault: false, closeAfter: false),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF15242E),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      const Color(0xFF15242E).withValues(alpha: 0.45),
                  disabledForegroundColor: Colors.white.withValues(alpha: 0.4),
                  side: BorderSide(
                    color: FfTokens.nocturneAc.withValues(alpha: 0.95),
                  ),
                ),
                child: Text(_isCreating ? 'Create' : 'Save'),
              ),
              if (widget.isAdmin && !_isCustomContext) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      'Admin: publish this wording into app originals for '
                      '${widget.sport}. Other users keep personal defaults '
                      'until restore / first seed.',
                  child: FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _save(
                              asDefault: false,
                              asAppDefault: true,
                              closeAfter: false,
                            ),
                    style: FilledButton.styleFrom(
                      backgroundColor: FfTokens.gold,
                      foregroundColor: FfTokens.inkOnGold,
                      disabledBackgroundColor:
                          FfTokens.gold.withValues(alpha: 0.4),
                      disabledForegroundColor:
                          FfTokens.inkOnGold.withValues(alpha: 0.4),
                    ),
                    child: const Text('Set as App Default · Admin'),
                  ),
                ),
              ],
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_isCustomContext)
                Tooltip(
                  message: hasSavedDefault
                      ? 'Restore this verb to your saved default for ${widget.sport}'
                      : 'Restore this verb to the built-in factory wording',
                  child: ElevatedGreyButton(
                    label: 'Reset to Default',
                    fontSize: 11,
                    onPressed: _busy ? null : _reset,
                  ),
                ),
              if (!_isCustomContext) const SizedBox(width: 8),
              ElevatedGreyButton(
                label: 'Cancel',
                fontSize: 11,
                onPressed: _busy ? null : _onCancel,
              ),
              const SizedBox(width: 8),
              ElevatedGreyButton(
                label: _isCreating ? 'Create' : 'Save',
                fontSize: 11,
                isPrimary: true,
                onPressed: _busy
                    ? null
                    : () => _save(asDefault: false, closeAfter: false),
              ),
              if (widget.isAdmin && !_isCustomContext) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      'Admin: publish this wording into app originals for '
                      '${widget.sport}. Other users keep personal defaults '
                      'until restore / first seed.',
                  child: ElevatedGreyButton(
                    label: 'Set as App Default · Admin',
                    fontSize: 11,
                    isAdmin: true,
                    onPressed: _busy
                        ? null
                        : () => _save(
                              asDefault: false,
                              asAppDefault: true,
                              closeAfter: false,
                            ),
                  ),
                ),
              ],
            ],
          );

    // insetPadding vertical 28*2 — keep dialog inside the window.
    final maxDialogH = (screen.height - 56).clamp(420.0, 900.0);

    final dialogChild = useV2
        ? SizedBox(
            width: kVerbEditDialogWidth,
            height: maxDialogH,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: t!.labelStyle.copyWith(fontSize: 16),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: _busy ? null : _onCancel,
                        icon: PhosphorIcon(PhosphorIconsRegular.x, color: t.textSecondary),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                    child: editorBody(expand: true),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 18, 14),
                  child: actions,
                ),
              ],
            ),
          )
        : null;

    final dialog = useV2
        ? Dialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
            backgroundColor: t!.surface,
            surfaceTintColor: Colors.transparent,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
              side: BorderSide(color: t.divider),
            ),
            child: Theme(
              data: Theme.of(context).copyWith(
                textButtonTheme: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    foregroundColor: t.textSecondary,
                    textStyle: t.metaStyle,
                  ),
                ),
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: t.text,
                    side: BorderSide(color: t.divider),
                    textStyle: t.metaStyle,
                  ),
                ),
                filledButtonTheme: FilledButtonThemeData(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF15242E),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor:
                        const Color(0xFF15242E).withValues(alpha: 0.45),
                    disabledForegroundColor:
                        Colors.white.withValues(alpha: 0.4),
                    textStyle: t.metaStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              child: dialogChild!,
            ),
          )
        : AlertDialog(
            shape: kAppDialogShape,
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.18),
            clipBehavior: Clip.antiAlias,
            titlePadding: EdgeInsets.zero,
            contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            title: AppDialogTealTitleBar(
              title: title,
              trailing: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _busy ? null : _onCancel,
                  borderRadius: BorderRadius.circular(4),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: PhosphorIcon(PhosphorIconsRegular.x, size: 16, color: Colors.white70),
                  ),
                ),
              ),
            ),
            content: editorBody(expand: false),
            actionsAlignment: MainAxisAlignment.end,
            actionsOverflowAlignment: OverflowBarAlignment.end,
            actionsOverflowButtonSpacing: 8,
            actions: [actions],
          );

    return AppDialogFfStyle(
      enabled: useV2,
      child: dialog,
    );
  }

  Future<void> _persistCategoryOrder() async {
    final cb = widget.onCategoryOrderChanged;
    if (cb == null) return;
    await cb(List<String>.from(_categories));
  }

  Future<void> _persistVerbOrder() async {
    final cb = widget.onVerbOrderChanged;
    if (cb == null) return;
    await cb({
      for (final e in _verbsByCategory.entries)
        e.key: List<String>.from(e.value),
    });
  }

  Future<void> _reorderCategories(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex == newIndex) return;
    setState(() {
      final cat = _categories.removeAt(oldIndex);
      _categories.insert(newIndex, cat);
    });
    await _persistCategoryOrder();
  }

  Future<void> _reorderVerbsInCategory(
    String category,
    int oldIndex,
    int newIndex,
  ) async {
    final list = _verbsByCategory[category];
    if (list == null) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex < 0 || newIndex > list.length) return;
    if (oldIndex == newIndex) return;
    setState(() {
      final verb = list.removeAt(oldIndex);
      list.insert(newIndex, verb);
    });
    await _persistVerbOrder();
  }

  Future<void> _moveVerbToCategory(
    String verb,
    String toCategory, {
    bool selectAfter = true,
  }) async {
    if (verb.isEmpty || !_categories.contains(toCategory)) return;
    String? fromCategory;
    for (final e in _verbsByCategory.entries) {
      if (e.value.contains(verb)) {
        fromCategory = e.key;
        break;
      }
    }
    if (fromCategory == toCategory) {
      setState(() => _assignedCategory = toCategory);
      return;
    }
    setState(() {
      if (fromCategory != null) {
        _verbsByCategory[fromCategory]?.remove(verb);
      }
      final dest = _verbsByCategory.putIfAbsent(toCategory, () => <String>[]);
      if (!dest.contains(verb)) dest.add(verb);
      _assignedCategory = toCategory;
      _browseCategory = toCategory;
      _expandedCategories
        ..clear()
        ..add(toCategory);
    });
    await _persistVerbOrder();
    if (selectAfter && mounted && verb == _currentVerb) {
      setState(() {});
    }
  }

  Widget _buildBrowser() {
    final t = _v2;
    return SizedBox(
      width: kVerbEditDialogBrowserWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t?.sunken ?? const Color(0xFFF7F8F9),
          borderRadius: BorderRadius.circular(
            t != null ? FfTokens.radiusCard : 6,
          ),
          border: Border.all(color: t?.divider ?? const Color(0xFFE4E4E4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: _sectionHeader('Verbs'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 30,
                    child: t != null
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _busy ? null : _startCreateVerb,
                              icon: PhosphorIcon(PhosphorIconsRegular.plus,
                                size: 15,
                                color: t.text,
                              ),
                              label: Text(
                                'Create verb',
                                style: t.metaStyle.copyWith(
                                  color: t.text,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: TextButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                foregroundColor: t.text,
                              ),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: _busy ? null : _startCreateVerb,
                            icon: const PhosphorIcon(PhosphorIconsRegular.plus, size: 14),
                            label: const Text(
                              'Create verb',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: kFloTealDark,
                              side: const BorderSide(color: kFloTealLight),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      'Drag ≡ to reorder. Change Category to move a verb.',
                      style: t != null
                          ? t.microStyle
                          : kAppDialogFieldTextStyle.copyWith(
                              fontSize: 9.5,
                              color: const Color(0xFF888888),
                              height: 1.25,
                            ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: _categories.length,
                // ignore: deprecated_member_use
                onReorder: (oldIndex, newIndex) {
                  _reorderCategories(oldIndex, newIndex);
                },
                itemBuilder: (context, index) {
                  final cat = _categories[index];
                  return _buildCascadedCategory(cat, index);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCascadedCategory(String cat, int categoryIndex) {
    final expanded = _expandedCategories.contains(cat);
    final verbs = (_verbsByCategory[cat] ?? const <String>[])
        .where((v) => v.trim().isNotEmpty)
        .toList();
    final categorySelected = cat == _browseCategory;
    final t = _v2;
    final selectedFill = t?.selectedFill ?? kFloTealSelectedFill;
    final accent = t?.accent ?? kFloTealDark;
    final text = t?.text ?? const Color(0xFF333333);
    final muted = t?.textSecondary ?? const Color(0xFF666666);
    final dim = t?.textSecondary ?? const Color(0xFF888888);
    final drag = t?.textSecondary ?? const Color(0xFFAAAAAA);
    return Material(
      key: ValueKey('verb-edit-cat-$cat'),
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: categorySelected && expanded
                ? selectedFill
                : Colors.transparent,
            child: InkWell(
              onTap: () => _selectBrowseCategory(cat),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color:
                          categorySelected ? accent : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: categoryIndex,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: PhosphorIcon(PhosphorIconsRegular.dotsSixVertical,
                          size: 16,
                          color: drag,
                        ),
                      ),
                    ),
                    Icon(
                      expanded ? PhosphorIconsRegular.caretDown : PhosphorIconsRegular.caretRight,
                      size: 16,
                      color: categorySelected ? accent : muted,
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Text(
                        cat,
                        style: appDialogFieldTextStyleOf(context).copyWith(
                          fontWeight: FontWeight.w600,
                          color: categorySelected ? accent : text,
                        ),
                      ),
                    ),
                    Text(
                      '${verbs.length}',
                      style: appDialogFieldTextStyleOf(context).copyWith(
                        fontSize: 10,
                        color: dim,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: verbs.length,
              // ignore: deprecated_member_use
              onReorder: (oldIndex, newIndex) {
                _reorderVerbsInCategory(cat, oldIndex, newIndex);
              },
              itemBuilder: (context, index) {
                final verb = verbs[index];
                return _buildCascadedVerbRow(verb, index);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildCascadedVerbRow(String verb, int verbIndex) {
    final selected = verb == _currentVerb;
    final fav = _favorites.contains(verb);
    final t = _v2;
    final selectedFill = t?.selectedFill ?? kFloTealSelectedFill;
    final accent = t?.accent ?? kFloTealDark;
    final text = t?.text ?? const Color(0xFF333333);
    final drag = t?.textSecondary ?? const Color(0xFFBBBBBB);
    final starOff = t?.textSecondary ?? const Color(0xFFAAAAAA);
    return Material(
      key: ValueKey('verb-edit-verb-$verb'),
      color: selected ? selectedFill : Colors.transparent,
      child: InkWell(
        onTap: () {
          _selectVerb(verb);
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 5, 6, 5),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: selected ? accent : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: verbIndex,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: PhosphorIcon(PhosphorIconsRegular.dotsSixVertical,
                    size: 14,
                    color: drag,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  verb,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appDialogFieldTextStyleOf(context).copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? accent : text,
                  ),
                ),
              ),
              Tooltip(
                message: fav ? 'Remove from favorites' : 'Add to favorites',
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => _toggleFavoriteFor(verb),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      fav ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
                      size: 14,
                      color: fav ? FfTokens.firebar : starOff,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditor() {
    final showRbi = VerbSubOptions.showRbiEditor(
      sport: widget.sport,
      verbLabel: _verbLabelForMods,
      value: _subOptions,
    );
    final showCele = VerbSubOptions.showCelebrationEditor(
      verbLabel: _verbLabelForMods,
      value: _subOptions,
      isCustom: _isCustomContext,
      sport: widget.sport,
    );
    final showCeleTypes = showCele &&
        !_isCustomContext &&
        VerbSubOptions.isCelebrationVerb(_verbLabelForMods);
    final chipsHint =
        VerbSubOptions.defaultCelebrationTypesForSport(widget.sport);
    final reactionsOn = _subOptions.celebrationEnabled;
    final isHomeRun =
        _currentVerb == 'Home Run' || _verbLabelForMods == 'Home Run';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader('Verb'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppDialogLabeledTextField(
                label: 'Name',
                controller: _label,
                hintText: 'e.g., Single',
                bottomGap: 0,
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppDialogLabeledDropdown<String>(
                      label: 'Category',
                      value: _categories.contains(_assignedCategory)
                          ? _assignedCategory
                          : (_categories.isNotEmpty
                              ? _categories.first
                              : _assignedCategory),
                      items: _categories
                          .map((cat) => DropdownMenuItem(
                                value: cat,
                                child: Text(cat),
                              ))
                          .toList(),
                      onChanged: (value) async {
                        if (value == null) return;
                        await _moveVerbToCategory(_currentVerb, value);
                      },
                      bottomGap: 0,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                      top: kAppDialogLabelRowHeight + 5,
                      left: 4,
                    ),
                    child: SizedBox(
                      width: kAppDialogControlHeight,
                      height: kAppDialogControlHeight,
                      child: Tooltip(
                        message: _isFavorite
                            ? 'Remove from favorites'
                            : 'Include in favorites',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: _toggleFavorite,
                          child: Icon(
                            _isFavorite ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
                            size: 20,
                            color: _isFavorite
                                ? FfTokens.firebar
                                : (_v2?.textSecondary ??
                                    const Color(0xFF888888)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        _sectionDivider(),
        _sectionHeader('Caption wording'),
        const SizedBox(height: 8),
        AppDialogLabeledTextField(
          label: 'Wording',
          controller: _singular,
          hintText: 'e.g., hits a single',
          onChanged: (_) {
            final label = _label.text.trim().isEmpty
                ? (_currentVerb.isEmpty ? 'Custom' : _currentVerb)
                : _label.text.trim();
            final singular = _singular.text.trim().isEmpty
                ? _currentVerb
                : _singular.text.trim();
            final autoIng = VerbCaptionWording.defaultIngWording(
              label,
              singular,
            );
            if (_ing.text.trim().isEmpty ||
                _ing.text.trim() == _lastAutoIng) {
              _setText(_ing, autoIng);
            }
            _lastAutoIng = autoIng;
            setState(() {});
          },
          bottomGap: 10,
        ),
        VerbEditPluralPhraseField(
          pluralController: _plural,
          usePluralPhrase: _usePluralPhrase,
          onUsePluralChanged: (v) => setState(() => _usePluralPhrase = v),
          onPluralChanged: (_) => setState(() {}),
          bottomGap: 10,
        ),
        AppDialogLabeledTextField(
          label: 'Wording for reactions',
          controller: _ing,
          maxLines: 1,
          bottomGap: 0,
          onChanged: (_) => setState(() {}),
        ),
        if (isHomeRun) ...[
          const SizedBox(height: 10),
          AppDialogLabeledTextField(
            label: 'Grand Slam phrase',
            controller: _grandSlamPhrase,
            hintText: 'e.g., grand slam home run',
            onChanged: (_) => setState(() {}),
            bottomGap: 0,
          ),
        ],
        _sectionDivider(),
        _sectionHeader(
          'Preview',
          trailing: Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _optionCheckbox(
                value: _previewIncludeOpponent,
                label: 'Include opponent',
                onChanged: (v) => setState(() {
                  _previewIncludeOpponent = v;
                  _wantsOpponent = v;
                  if (!v) _omitAgainst = false;
                }),
                compact: true,
                textColor: _v2?.textSecondary ?? Colors.white,
              ),
              if (_previewIncludeOpponent)
                _optionCheckbox(
                  value: _omitAgainst,
                  label: 'Custom joiner',
                  onChanged: (v) => setState(() => _omitAgainst = v),
                  compact: true,
                  textColor: _v2?.textSecondary ?? Colors.white,
                ),
            ],
          ),
        ),
        if (_previewIncludeOpponent && _omitAgainst) ...[
          const SizedBox(height: 8),
          AppDialogLabeledTextField(
            label: 'Opponent joiner',
            controller: _opponentJoiner,
            hintText: 'e.g., after defeating  (blank = none)',
            bottomGap: 0,
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        _optionCheckbox(
          value: _withTeammates,
          label:
              'Teammate recipient — second same-team pick joins with the joiner below (e.g. “with” or “to”)',
          onChanged: (v) => setState(() => _withTeammates = v),
          compact: true,
          textColor: _v2?.textSecondary ?? Colors.white,
        ),
        if (_withTeammates) ...[
          const SizedBox(height: 8),
          AppDialogLabeledTextField(
            label: 'Teammate joiner',
            controller: _teammateJoiner,
            bottomGap: 0,
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        _buildCaptionPreview(),
        _sectionDivider(),
        Theme(
          data: Theme.of(context).copyWith(
            dividerColor: _v2?.divider ?? const Color(0xFFE8E8E8),
          ),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 4),
            title: Text(
              'Advanced',
              style: appDialogFieldTextStyleOf(context).copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _v2?.textSecondary ?? const Color(0xFF888888),
              ),
            ),
            subtitle: Text(
              'Keywords, RBI, reactions',
              style: appDialogFieldTextStyleOf(context).copyWith(
                fontSize: 10.5,
                color: _v2?.textSecondary ?? const Color(0xFF888888),
              ),
            ),
            children: [
              AppDialogLabeledTextField(
                label: 'Keywords',
                controller: _keywords,
                hintText: 'comma-separated',
                maxLines: 2,
                bottomGap: 8,
                onChanged: (_) => setState(() {}),
              ),
              Text(
                'Only written into keywords, not captions.',
                style: appDialogFieldTextStyleOf(context).copyWith(
                  fontSize: 9.5,
                  color: _v2?.textSecondary ?? const Color(0xFF888888),
                  height: 1.3,
                ),
              ),
              if (showRbi) ...[
                const SizedBox(height: 12),
                _sectionHeader(
                  isHomeRun ? 'Home run' : 'RBI',
                  trailing: _optionCheckbox(
                    value: _subOptions.rbiEnabled,
                    label: 'On',
                    compact: true,
                    checkboxOnRight: true,
                    textColor: _v2?.textSecondary ?? Colors.white,
                    onChanged: (v) => setState(
                      () => _subOptions =
                          _subOptions.copyWith(rbiEnabled: v),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (isHomeRun)
                  AppDialogLabeledDropdown<HomeRunCaptionStyle>(
                    label: 'Style',
                    value: _subOptions.homeRunStyle,
                    items: HomeRunCaptionStyle.values
                        .map(
                          (s) => DropdownMenuItem<HomeRunCaptionStyle>(
                            value: s,
                            child: Text(s.menuLabel),
                          ),
                        )
                        .toList(),
                    onChanged: _subOptions.rbiEnabled
                        ? (v) {
                            if (v != null) {
                              setState(
                                () => _subOptions =
                                    _subOptions.copyWith(homeRunStyle: v),
                              );
                            }
                          }
                        : null,
                    bottomGap: 0,
                  )
                else
                  AppDialogLabeledDropdown<RbiCaptionStyle>(
                    label: 'RBI style',
                    value: _subOptions.rbiStyle,
                    items: RbiCaptionStyle.values
                        .map(
                          (s) => DropdownMenuItem<RbiCaptionStyle>(
                            value: s,
                            child: Text(s.menuLabel),
                          ),
                        )
                        .toList(),
                    onChanged: _subOptions.rbiEnabled
                        ? (v) {
                            if (v != null) {
                              setState(
                                () => _subOptions =
                                    _subOptions.copyWith(rbiStyle: v),
                              );
                            }
                          }
                        : null,
                    bottomGap: 0,
                  ),
              ],
              if (showCele) ...[
                const SizedBox(height: 12),
                _sectionHeader(
                  'Reactions',
                  trailing: _optionCheckbox(
                    value: reactionsOn,
                    label: 'On',
                    compact: true,
                    checkboxOnRight: true,
                    textColor: _v2?.textSecondary ?? Colors.white,
                    onChanged: (v) => setState(() {
                      _subOptions = _subOptions.copyWith(
                        celebrationEnabled: v,
                      );
                      if (!v) {
                        _addingReactionPhrase = false;
                        _reactionPhraseDraft.clear();
                      }
                    }),
                  ),
                ),
                const SizedBox(height: 8),
                _buildReactionPhraseChips(enabled: reactionsOn),
                if (showCeleTypes && reactionsOn) ...[
                  const SizedBox(height: 10),
                  AppDialogLabeledTextField(
                    label: 'Celebration chips (comma-separated)',
                    controller: _celebrationTypes,
                    hintText: chipsHint,
                    maxLines: 2,
                    bottomGap: 0,
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionDivider() {
    final t = _v2;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t != null ? 12 : 14),
      child: Divider(
        height: 1,
        thickness: 1,
        color: t?.divider ?? const Color(0xFFE8E8E8),
      ),
    );
  }

  Widget _sectionHeader(String title, {Widget? trailing}) {
    final t = _v2;
    if (t != null) {
      return SizedBox(
        height: 26,
        child: Row(
          children: [
            Text(
              title.toUpperCase(),
              style: t.microStyle.copyWith(
                fontWeight: FontWeight.w600,
                letterSpacing: 0.7,
              ),
            ),
            if (trailing != null) ...[
              const Spacer(),
              trailing,
            ],
          ],
        ),
      );
    }
    return Container(
      height: 28,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        gradient: kFloTealGradientHorizontal,
        borderRadius: BorderRadius.circular(5),
      ),
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: kAppDialogFieldLabelStyle.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: Colors.white,
            ),
          ),
          if (trailing != null) ...[
            const Spacer(),
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _optionCheckbox({
    required bool value,
    required String label,
    required ValueChanged<bool> onChanged,
    bool compact = false,
    bool checkboxOnRight = false,
    Color? textColor,
  }) {
    final t = _v2;
    final text = Text(
      label,
      style: appDialogFieldTextStyleOf(context).copyWith(
        color: textColor,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final box = AppCompactCheckbox(
      value: value,
      accentColor: t?.accent ?? kFloTealDark,
      onChanged: onChanged,
    );
    final children = checkboxOnRight
        ? <Widget>[
            if (compact) text else Expanded(child: text),
            const SizedBox(width: 6),
            box,
          ]
        : <Widget>[
            box,
            const SizedBox(width: 6),
            if (compact) text else Expanded(child: text),
          ];
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: children,
    );
  }
}

class _CaptionVariant {
  const _CaptionVariant({required this.id, required this.label});

  final String id;
  final String label;
}
