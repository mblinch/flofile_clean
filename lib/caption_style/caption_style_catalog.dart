import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'caption_formula_renderer.dart';
import 'caption_template.dart';
import 'game_info.dart';
import '../services/app_defaults_firestore_service.dart';
import '../services/preferences_service.dart';

/// One entry in the caption-style picker (built-in wire or saved library row).
class CaptionStyleOption {
  const CaptionStyleOption({required this.token, required this.label});

  final String token;
  final String label;
}

/// Loads caption-style menu options and resolves a menu token to a template.
class CaptionStyleCatalog {
  CaptionStyleCatalog._({
    required this.options,
    required this.activeToken,
    required this.sport,
    required this.gameIdByWire,
    required this.gettyWireDefault,
    required this.imagnWireDefault,
    required this.apWireDefault,
    required this.cpWireDefault,
    required this.gettyIntlWireDefault,
    required this.library,
    required this.wireLabelGetty,
    required this.wireLabelImagn,
    required this.wireLabelAp,
    required this.wireLabelCp,
    required this.wireLabelGettyIntl,
  });

  static const String tokGetty = 'wire:getty';
  /// Getty structure with the NBAE copyright line on the note to user.
  static const String tokNbae = 'wire:nbae';
  static const String tokImagn = 'wire:imagn';
  static const String tokAp = 'wire:ap';
  static const String tokCp = 'wire:cp';
  static const String tokGettyIntl = 'wire:getty_international';
  static const String tokCustom = 'wire:custom';

  /// Test-only catalog with Getty USA / International wire masters.
  @visibleForTesting
  factory CaptionStyleCatalog.forTerritoryTest({
    CaptionTemplate? gettyWireDefault,
    CaptionTemplate? gettyIntlWireDefault,
  }) {
    return CaptionStyleCatalog._(
      options: const [
        CaptionStyleOption(token: tokGetty, label: 'Getty'),
      ],
      activeToken: tokGetty,
      sport: 'hockey',
      gameIdByWire: const {},
      gettyWireDefault: gettyWireDefault,
      imagnWireDefault: null,
      apWireDefault: null,
      cpWireDefault: null,
      gettyIntlWireDefault: gettyIntlWireDefault,
      library: const [],
      wireLabelGetty: null,
      wireLabelImagn: null,
      wireLabelAp: null,
      wireLabelCp: null,
      wireLabelGettyIntl: null,
    );
  }

  final List<CaptionStyleOption> options;
  final String activeToken;
  final String sport;
  final Map<WireStyle, String> gameIdByWire;
  final CaptionTemplate? gettyWireDefault;
  final CaptionTemplate? imagnWireDefault;
  final CaptionTemplate? apWireDefault;
  final CaptionTemplate? cpWireDefault;
  final CaptionTemplate? gettyIntlWireDefault;
  final List<CaptionStyleLibraryEntry> library;
  final String? wireLabelGetty;
  final String? wireLabelImagn;
  final String? wireLabelAp;
  final String? wireLabelCp;
  final String? wireLabelGettyIntl;

  String labelFor(String token) {
    for (final o in options) {
      if (o.token == token) return o.label;
    }
    return token;
  }

  /// Built-in wire presets shown above the custom section (Getty / Imagn / AP / CP).
  static bool isCoreWireToken(String token) =>
      token == tokGetty ||
      token == tokImagn ||
      token == tokAp ||
      token == tokCp ||
      token == tokGettyIntl;

  /// Custom working copy or a saved library style (below the menu divider).
  static bool isCustomMenuToken(String token) =>
      token == tokCustom || token.startsWith('saved:');

  /// Index of the first custom/saved token in [tokens], or `-1`.
  static int firstCustomTokenIndex(List<String> tokens) {
    for (var i = 0; i < tokens.length; i++) {
      if (isCustomMenuToken(tokens[i])) return i;
    }
    return -1;
  }

  static Future<CaptionStyleCatalog> load(
    PreferencesService prefs, {
    String? sport,
  }) async {
    final resolvedSport =
        (sport ?? await prefs.getCurrentSport()).toLowerCase().trim();
    if (resolvedSport.isNotEmpty) {
      final current = (await prefs.getCurrentSport()).toLowerCase().trim();
      // Only persist when the sport actually changes — saveCurrentSport used
      // to rewrite the active caption template on every catalog load.
      if (resolvedSport != current) {
        await prefs.saveCurrentSport(resolvedSport);
      }
    }

    final sportKey = resolvedSport.isEmpty ? 'baseball' : resolvedSport;
    final adminWires = AppDefaultsFirestoreService.mergedCaptionWireDefaults(
      sport: sportKey,
    );
    final gettyDef = adminWires[WireStyle.getty];
    final imagnDef = adminWires[WireStyle.imagn];
    final apDef = adminWires[WireStyle.ap];
    final cpDef = adminWires[WireStyle.cp];
    final gettyIntlDef = adminWires[WireStyle.gettyInternational];
    final lib = await prefs.getCaptionStyleLibrary();
    final active = await prefs.getCaptionTemplate();

    final gettyLabel = await prefs.getCaptionWireLabel(WireStyle.getty);
    final imagnLabel = await prefs.getCaptionWireLabel(WireStyle.imagn);
    final apLabel = await prefs.getCaptionWireLabel(WireStyle.ap);
    final cpLabel = await prefs.getCaptionWireLabel(WireStyle.cp);
    final gettyIntlLabel =
        await prefs.getCaptionWireLabel(WireStyle.gettyInternational);

    final gameIdByWire = <WireStyle, String>{};
    for (final wire in [
      WireStyle.getty,
      WireStyle.imagn,
      WireStyle.ap,
      WireStyle.cp,
      WireStyle.gettyInternational,
    ]) {
      gameIdByWire[wire] =
          await prefs.resolveGameIdentifierText(wire, resolvedSport);
    }

    final catalog = CaptionStyleCatalog._(
      options: const [],
      activeToken: tokGetty,
      sport: resolvedSport.isEmpty ? 'baseball' : resolvedSport,
      gameIdByWire: gameIdByWire,
      gettyWireDefault: gettyDef,
      imagnWireDefault: imagnDef,
      apWireDefault: apDef,
      cpWireDefault: cpDef,
      gettyIntlWireDefault: gettyIntlDef,
      library: lib,
      wireLabelGetty: gettyLabel,
      wireLabelImagn: imagnLabel,
      wireLabelAp: apLabel,
      wireLabelCp: cpLabel,
      wireLabelGettyIntl: gettyIntlLabel,
    );

    final coreTokens = <String>[
      tokGetty,
      tokImagn,
      tokAp,
      tokCp,
    ];
    final coreOptions = coreTokens
        .map((t) => CaptionStyleOption(token: t, label: catalog._menuLabel(t)))
        .toList();
    final savedOptions = lib
        .map(
          (e) => CaptionStyleOption(
            token: 'saved:${e.id}',
            label: catalog._menuLabel('saved:${e.id}'),
          ),
        )
        .toList()
      ..sort(
        (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
      );
    final options = <CaptionStyleOption>[
      ...coreOptions,
      CaptionStyleOption(token: tokCustom, label: catalog._menuLabel(tokCustom)),
      ...savedOptions,
    ];
    final activeToken = catalog._tokenForTemplate(active, lib);

    return CaptionStyleCatalog._(
      options: options,
      activeToken: activeToken,
      sport: catalog.sport,
      gameIdByWire: gameIdByWire,
      gettyWireDefault: gettyDef,
      imagnWireDefault: imagnDef,
      apWireDefault: apDef,
      cpWireDefault: cpDef,
      gettyIntlWireDefault: gettyIntlDef,
      library: lib,
      wireLabelGetty: gettyLabel,
      wireLabelImagn: imagnLabel,
      wireLabelAp: apLabel,
      wireLabelCp: cpLabel,
      wireLabelGettyIntl: gettyIntlLabel,
    );
  }

  /// True when the menu pick is the built-in Getty family (not a saved style).
  static bool isGettyMenuToken(String token) =>
      token == tokGetty || token == tokGettyIntl || token == tokNbae;

  /// When the user picked Getty, choose USA vs International structure from
  /// [game] territory. Saved / custom styles are left unchanged.
  CaptionTemplate resolveGettyForGame({
    required CaptionTemplate active,
    required GameInfo game,
    required String activeToken,
  }) {
    if (!isGettyMenuToken(activeToken)) return active;
    if (active.isUserAuthoredCaptionStyle) return active;

    final us = CaptionFormulaRenderer.isUnitedStatesGame(game);
    final want = us ? WireStyle.getty : WireStyle.gettyInternational;
    if (active.wireStyle == want) return active;

    final token = us ? tokGetty : tokGettyIntl;
    final resolved = resolve(token, refForCustom: active);
    // Keep the session's game-identifier / free text from the active Getty pick.
    return resolved.copyWith(
      gameIdentifierText: active.gameIdentifierText,
      freeTextSnippets: active.freeTextSnippets != null
          ? List<String>.from(active.freeTextSnippets!)
          : null,
      freeTextSuffixes: active.freeTextSuffixes != null
          ? List<String>.from(active.freeTextSuffixes!)
          : null,
    );
  }

  /// Resolves [token] to a full template (sport game-identifier defaults applied).
  CaptionTemplate resolve(
    String token, {
    CaptionTemplate? refForCustom,
  }) {
    if (token.startsWith('saved:')) {
      final id = token.substring(6);
      for (final e in library) {
        if (e.id == id) {
          // Named styles keep their authored game-identifier / custom text.
          // Wire presets still get the per-sport overlay via [_withSport].
          return CaptionTemplate.withSportGameIdentifierDefault(
            _deepCopy(e.template),
            sport,
            replaceKnownDefaults: false,
          );
        }
      }
      return _withSport(CaptionTemplate.getty());
    }

    final wire = _wireFromToken(token);
    switch (wire) {
      case WireStyle.getty:
      case WireStyle.gettyInternational:
      case WireStyle.imagn:
      case WireStyle.ap:
      case WireStyle.cp:
        return _withSport(_wiredBaseline(wire));
      case WireStyle.custom:
        final ref = refForCustom ?? CaptionTemplate.getty();
        return CaptionTemplate.withSportGameIdentifierDefault(
          CaptionTemplate.custom(
            dateFormat: ref.dateFormat,
            dateExpression: ref.dateExpression,
            dateFormula: ref.dateFormula?.clone(),
            dateFormulasByOccurrence:
                ref.dateFormulasByOccurrence?.map((e) => e.clone()).toList(),
            monthTokensByOccurrence:
                ref.monthTokensByOccurrence?.map((e) => e.copy()).toList(),
            dayTokensByOccurrence:
                ref.dayTokensByOccurrence?.map((e) => e.copy()).toList(),
            yearTokensByOccurrence:
                ref.yearTokensByOccurrence?.map((e) => e.copy()).toList(),
            weekdayTokensByOccurrence:
                ref.weekdayTokensByOccurrence?.map((e) => e.copy()).toList(),
            locationOptions: ref.locationOptions,
            locationOptionsByOccurrence: ref.locationOptionsByOccurrence
                ?.map((e) => e.clone())
                .toList(),
            numberFormat: ref.numberFormat,
            captionTeamOrder: ref.captionTeamOrder,
            includePlayerPosition: ref.includePlayerPosition,
            americanEnglish: ref.americanEnglish,
            removeDiacritics: ref.removeDiacritics,
            showPersonalityField: ref.showPersonalityField,
            showKeywordsField: ref.showKeywordsField,
            timingPhraseCaps: ref.timingPhraseCaps,
            includeTimingPhrase: ref.includeTimingPhrase,
            separator: ref.separator,
            creditFormat: ref.creditFormat,
            bylineOptions: ref.bylineOptions,
            segmentOrder: List<CaptionSegment>.from(ref.segmentOrder),
            customSeparators: List<String>.from(
              CaptionFormulaRenderer.defaultCustomGaps(ref),
            ),
            separatorSnippets: ref.separatorSnippets != null
                ? List<String>.from(ref.separatorSnippets!)
                : null,
            punctuationSnippets: ref.punctuationSnippets != null
                ? List<String>.from(ref.punctuationSnippets!)
                : null,
            freeTextSnippets: ref.freeTextSnippets != null
                ? List<String>.from(ref.freeTextSnippets!)
                : null,
            freeTextSuffixes: ref.freeTextSuffixes != null
                ? List<String>.from(ref.freeTextSuffixes!)
                : null,
            gameIdentifierText: ref.gameIdentifierText,
          ),
          sport,
          replaceKnownDefaults: false,
        );
    }
  }

  CaptionTemplate _withSport(CaptionTemplate t) {
    // Wire masters stay Structure-only — no hidden league-phrase overlay.
    return t.stripGameIdentifierForWireMaster();
  }

  CaptionTemplate _wiredBaseline(WireStyle wire) {
    CaptionTemplate apply(CaptionTemplate? saved, CaptionTemplate factory) {
      var base = saved == null
          ? factory
          : (!_hasSnippetLayout(saved)
              ? _migrateSnippetLayout(saved, factory)
              : saved);
      if (wire == WireStyle.getty || wire == WireStyle.gettyInternational) {
        base = CaptionTemplate.migrateGettyClosingFormulaIfNeeded(base);
      }
      return _withSport(base);
    }

    switch (wire) {
      case WireStyle.getty:
        return apply(gettyWireDefault, CaptionTemplate.getty())
            .copyWith(includePlayerPosition: false);
      case WireStyle.imagn:
        return apply(imagnWireDefault, CaptionTemplate.imagn());
      case WireStyle.ap:
        return apply(apWireDefault, CaptionTemplate.ap());
      case WireStyle.cp:
        return apply(cpWireDefault, CaptionTemplate.cp());
      case WireStyle.gettyInternational:
        return apply(gettyIntlWireDefault, CaptionTemplate.gettyInternational())
            .copyWith(includePlayerPosition: false);
      case WireStyle.custom:
        return apply(gettyWireDefault, CaptionTemplate.getty());
    }
  }

  static bool _hasSnippetLayout(CaptionTemplate t) =>
      t.segmentOrder.contains(CaptionSegment.punctuation) ||
      t.segmentOrder.contains(CaptionSegment.separator);

  static CaptionTemplate _migrateSnippetLayout(
    CaptionTemplate saved,
    CaptionTemplate factory,
  ) {
    return saved
        .copyWith(
          segmentOrder: List<CaptionSegment>.from(factory.segmentOrder),
          customSeparators: factory.customSeparators != null
              ? List<String>.from(factory.customSeparators!)
              : null,
          separatorSnippets: factory.separatorSnippets != null
              ? List<String>.from(factory.separatorSnippets!)
              : null,
          punctuationSnippets: factory.punctuationSnippets != null
              ? List<String>.from(factory.punctuationSnippets!)
              : null,
          freeTextSnippets: factory.freeTextSnippets != null
              ? List<String>.from(factory.freeTextSnippets!)
              : null,
          freeTextSuffixes: factory.freeTextSuffixes != null
              ? List<String>.from(factory.freeTextSuffixes!)
              : null,
        )
        .normalizePerOccurrenceLists();
  }

  static CaptionTemplate _deepCopy(CaptionTemplate t) {
    final raw = json.decode(json.encode(t.toJson())) as Map<String, dynamic>;
    return CaptionTemplate.fromJson(raw);
  }

  String _menuLabel(String token) {
    if (token.startsWith('saved:')) {
      final id = token.substring(6);
      for (final e in library) {
        if (e.id == id) return e.displayName;
      }
      return 'Saved style';
    }
    switch (token) {
      case tokGetty:
      case tokNbae:
        return _wireLabel(WireStyle.getty, 'Getty');
      case tokImagn:
        return _wireLabel(WireStyle.imagn, 'Imagn');
      case tokAp:
        return _wireLabel(WireStyle.ap, 'AP');
      case tokCp:
        return _wireLabel(WireStyle.cp, 'CP');
      case tokGettyIntl:
        return _wireLabel(WireStyle.gettyInternational, 'Getty');
      case tokCustom:
        return 'Custom';
      default:
        return token;
    }
  }

  String _wireLabel(WireStyle wire, String factoryName) {
    String? override;
    switch (wire) {
      case WireStyle.getty:
        override = wireLabelGetty;
        break;
      case WireStyle.imagn:
        override = wireLabelImagn;
        break;
      case WireStyle.ap:
        override = wireLabelAp;
        break;
      case WireStyle.cp:
        override = wireLabelCp;
        break;
      case WireStyle.gettyInternational:
        // Merged into a single Getty menu entry.
        override = wireLabelGettyIntl ?? wireLabelGetty;
        break;
      case WireStyle.custom:
        override = null;
        break;
    }
    if (override != null && override.trim().isNotEmpty) {
      final t = override.trim();
      // Stale prefs from before Getty USA / International were unified.
      final lower = t.toLowerCase();
      if (lower == 'getty usa' ||
          lower == 'getty international' ||
          lower == 'getty images') {
        return factoryName;
      }
      return t;
    }
    return factoryName;
  }

  String _tokenForTemplate(
    CaptionTemplate template,
    List<CaptionStyleLibraryEntry> lib,
  ) {
    // Only match a library row when the active template's own id is that
    // row's id. Matching nested template.id (e.g. preset_getty) or full JSON
    // equality falsely tagged built-ins as saved styles and blocked Done →
    // Custom promotion.
    for (final e in lib) {
      if (e.id == template.id) return 'saved:${e.id}';
    }
    return _wireToken(template.wireStyle);
  }

  static String _wireToken(WireStyle w) {
    switch (w) {
      case WireStyle.getty:
      case WireStyle.gettyInternational:
        // One menu entry; International uses the same Getty auto location.
        return tokGetty;
      case WireStyle.imagn:
        return tokImagn;
      case WireStyle.ap:
        return tokAp;
      case WireStyle.cp:
        return tokCp;
      case WireStyle.custom:
        return tokCustom;
    }
  }

  static WireStyle _wireFromToken(String token) {
    switch (token) {
      case tokImagn:
        return WireStyle.imagn;
      case tokAp:
        return WireStyle.ap;
      case tokCp:
        return WireStyle.cp;
      case tokGettyIntl:
        // Menu still shows one "Getty" entry ([_wireToken]), but territory
        // resolve ([resolveGettyForGame]) must load the International master.
        return WireStyle.gettyInternational;
      case tokCustom:
        return WireStyle.custom;
      case tokGetty:
      case tokNbae:
      default:
        return WireStyle.getty;
    }
  }
}
