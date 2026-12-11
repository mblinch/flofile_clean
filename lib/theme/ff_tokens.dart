import 'package:flutter/material.dart';

/// FloFile caption V2 design tokens — **Nocturne**.
///
/// Soft cool slate ground (light blue cast), teal accent, warm orange labels.
/// Admin badge stays gold.
/// Source: design-system styles.css `:root` (FloFile Captions palette).
/// Access via `Theme.of(context).extension<FfTokens>()!`.
/// App-wide light/dark switch. Palette getters below read it; the app
/// root rebuilds every widget when it changes.
final ValueNotifier<bool> ffLightMode = ValueNotifier<bool>(false);

/// Appearance choice from Preferences. The app root turns it (plus the
/// system setting for [FfThemeMode.system]) into [ffLightMode].
enum FfThemeMode {
  dark,
  light,
  system;

  static FfThemeMode fromName(String? name) {
    // Until Light mode ships, any saved Light / System choice resolves to Dark.
    if (!kLightModeAvailable) return FfThemeMode.dark;
    return FfThemeMode.values
        .firstWhere((m) => m.name == name, orElse: () => FfThemeMode.dark);
  }
}

/// Light mode is still being converted screen by screen. While false the app
/// is always dark and Preferences → Appearance shows Light as "coming soon".
const bool kLightModeAvailable = false;

/// Loading animation shown in Light mode (Preferences → Appearance).
enum FfLightLoader {
  caption,
  floodlight;

  static FfLightLoader fromName(String? name) => FfLightLoader.values
      .firstWhere((m) => m.name == name, orElse: () => FfLightLoader.caption);

  String get label => switch (this) {
        FfLightLoader.caption => 'Rocket launch',
        FfLightLoader.floodlight => 'Floodlights',
      };
}

final ValueNotifier<FfLightLoader> ffLightLoader =
    ValueNotifier<FfLightLoader>(FfLightLoader.caption);

/// Appearance: new caption text types in letter by letter. Off shows it at
/// once. Set by PreferencesService.
final ValueNotifier<bool> ffCaptionTypewriter = ValueNotifier<bool>(true);

final ValueNotifier<FfThemeMode> ffThemeMode =
    ValueNotifier<FfThemeMode>(FfThemeMode.dark);

bool get _l => ffLightMode.value;

/// Maps a colour written for the dark theme to its Light-mode partner, so
/// hard-coded dark-theme colours keep working while screens are converted.
/// Greys (text, fills, hairlines, white washes) flip their lightness; pale
/// tints are darkened so they read on white; saturated accents and black
/// shadows are left alone. In Dark mode it returns [c] unchanged.
Color ffAdapt(Color c) {
  if (!ffLightMode.value) return c;
  final r = c.r, g = c.g, b = c.b;
  if (r == 0 && g == 0 && b == 0) return c; // shadows and scrims
  final hsl = HSLColor.fromColor(c);
  final l = hsl.lightness;
  final s = hsl.saturation;
  double nl;
  if (s < 0.3 || l > 0.9) {
    nl = 1 - l;
    // Keep body text from going pure black, and dark fills from pure white.
    nl = 0.08 + nl * 0.88;
  } else if (l > 0.66) {
    nl = (1 - l) + 0.12;
  } else {
    return c;
  }
  return hsl.withLightness(nl.clamp(0.0, 1.0)).toColor();
}

@immutable
class FfTokens extends ThemeExtension<FfTokens> {
  // ---------------------------------------------------------------------------
  // Nocturne palette (teal)
  // ---------------------------------------------------------------------------

  /// Firebar orange (--firebar). Sparingly: Firebar label + flame only.
  /// The Superbar layout repaints it in the Voice Bar's violet
  /// ([superbarAccent], set while that layout is on screen).
  static Color get firebar => superbarAccent ?? const Color(0xFFFF5A1F);

  /// Set while the Superbar layout is showing: the Firebar's accent there.
  static Color? superbarAccent;

  /// Voice Bar violet, the Superbar's accent.
  static const Color superbarViolet = Color(0xFFB08CFF);

  /// Firebar's soft peach (verb chips and verb names); lavender in the
  /// Superbar.
  static Color get firebarSoft => superbarAccent == null
      ? const Color(0xFFFFB08F)
      : const Color(0xFFD9CBFF);

  /// Lighter peach for verb names in lists; lavender in the Superbar.
  static Color get firebarSoftLight => superbarAccent == null
      ? const Color(0xFFFFC2A8)
      : const Color(0xFFE2D7FF);

  /// Jersey numerals in suggestion rows.
  static Color get firebarNumber => superbarAccent == null
      ? const Color(0xFFFF8A5C)
      : const Color(0xFFC4A8FF);

  /// Verb / action text in the caption — soft teal, distinct from [firebar].
  static Color get captionVerb =>
      _l ? const Color(0xFF1F6F84) : const Color(0xFF7EC8D8);

  /// Surfaces — soft cool slate (same values as Big Picture / remote).
  /// Near-black ground behind grey cards (Big Picture stage / remote panel).
  static Color get nocturneDeep =>
      _l ? const Color(0xFFEEF2F6) : const Color(0xFF0B0E10);

  /// Photo stage surround (Big Picture preview well).
  static Color get nocturneStage => const Color(0xFF0B0D0F);
  static Color get nocturneBg => nocturneDeep;
  static Color get nocturneEl =>
      _l ? const Color(0xFFFFFFFF) : const Color(0xFF161C25);

  /// Header / footer bar inside a glass panel: a faint white sheen, so the
  /// panel's frosted surface shows through.
  static Color get glassBar => _l
      ? const Color(0x0D18212B)
      : const Color(0x1094B3DA); // cool blue-white wash

  /// Hairline between a glass bar and the panel body.
  static Color get glassLine =>
      _l ? const Color(0x1A18212B) : const Color(0x1694B3DA);

  /// Flat fields and buttons: the same cool-blue wash as the roster tiles.
  static Color get flatFill =>
      _l ? const Color(0x0A18212B) : const Color(0x1294B3DA); // ~7%
  static Color get flatEdge =>
      _l ? const Color(0x1A18212B) : const Color(0x1A94B3DA); // ~10%

  /// Selected / hovered segment inside a [flatFill] control.
  static Color get flatHover =>
      _l ? const Color(0x1418212B) : const Color(0x2694B3DA); // ~15%
  static Color get nocturneSf =>
      _l ? const Color(0xFFF3F6F9) : const Color(0xFF1A232D);
  static Color get nocturneHv =>
      _l ? const Color(0xFFE8EEF4) : const Color(0xFF26313D);

  /// Input / control fills — lighter than [nocturneEl] so fields read on panels
  /// instead of sinking into near-black wells.
  static Color get nocturneSunken =>
      _l ? const Color(0xFFF1F4F7) : const Color(0xFF222C39);

  /// Picture-preview chrome (headers + photo surround).
  static Color get photoHeader => nocturneStage;

  /// Selected / soft accent fills
  static Color get nocturneAccentSoft =>
      _l ? const Color(0xFFE3EFF5) : const Color(0xFF20313C);
  static Color get nocturneAccentRow =>
      _l ? const Color(0xFFEDF4F8) : const Color(0xFF1D2832);
  static Color get nocturneAccentEdge =>
      _l ? const Color(0xFF9CC2D6) : const Color(0xFF3A6076);
  static Color get nocturneAccentDeep =>
      _l ? const Color(0xFFC5DDE9) : const Color(0xFF2A4858);

  /// Lines — rgba(232,238,244,…) / Big Picture hairline white@.07
  static Color get nocturneHairline =>
      _l ? const Color(0x1418212B) : const Color(0x12FFFFFF);
  static Color get nocturneLn =>
      _l ? const Color(0x1F18212B) : const Color(0x1EE8EEF4); // .12
  static Color get nocturneLn2 =>
      _l ? const Color(0x3318212B) : const Color(0x2EE8EEF4); // .18

  /// Text
  static Color get nocturneTx =>
      _l ? const Color(0xFF18212B) : const Color(0xFFE8EEF4);
  static Color get nocturneT2 => _l
      ? const Color(0xFF4A5561)
      : const Color(0xFF959AA0); // text @ ~0.62 on bg
  static Color get nocturneT3 => _l
      ? const Color(0xFF6B7580)
      : const Color(0xFF6A6E73); // text @ ~0.42 on bg

  /// Accents
  static Color get nocturneAc =>
      _l ? const Color(0xFF2F6C8A) : const Color(0xFF4A7A96);
  static Color get accentHover =>
      _l ? const Color(0xFF24566F) : const Color(0xFF5A8EAB);
  static Color get accent2 => _l
      ? const Color(0xFFC2551B)
      : const Color(0xFFE8763A); // warm orange — labels, emphasis
  static Color get gold => _l
      ? const Color(0xFFC99A0E)
      : const Color(0xFFE8C547); // admin / status badge / date colour-code
  /// Byline (Name / Credit) colour-code in Structure preview.
  static Color get bylinePreview =>
      _l ? const Color(0xFF3B7FA3) : const Color(0xFF9CC3DA);
  static Color get inkOnGold => const Color(0xFF1A1606);

  /// New Session screen — same Nocturne surfaces/accents as the rest of the app.
  static Color get sessionBg => nocturneBg;
  static Color get sessionPanel => nocturneEl;
  static Color get sessionEl => nocturneSunken;
  static Color get sessionHv => nocturneHv;
  static Color get sessionLn => nocturneLn;
  static Color get sessionLn2 => nocturneLn2;
  static Color get sessionTx => nocturneTx;
  static Color get sessionT2 => nocturneT2;
  static Color get sessionT3 => nocturneT3;
  static Color get sessionAc => nocturneT2;
  static Color get sessionOn => nocturneAc;
  static Color get sessionOk =>
      _l ? const Color(0xFF2E8B57) : const Color(0xFF7FD6A0);
  static Color get sessionOkSoft => _l
      ? const Color(0x242E8B57)
      : const Color(0x247FD6A0); // rgba(127,214,160,.14)
  static Color get sessionOkIcon => _l
      ? const Color(0x1F2E8B57)
      : const Color(0x1F7FD6A0); // rgba(127,214,160,.12)
  static Color get sessionHot => _l
      ? const Color(0x332F6C8A)
      : const Color(0x334A7A96); // nocturneAc @ ~20%
  static Color get sessionGoHover => accentHover;
  static Color get sessionOnSoft => _l
      ? const Color(0x1F2F6C8A)
      : const Color(0x1F4A7A96); // nocturneAc @ ~12%
  static Color get sessionOnRing => _l
      ? const Color(0x592F6C8A)
      : const Color(0x594A7A96); // nocturneAc @ ~35%
  static Color get sessionWarn => gold;
  static Color get sessionWarnSoft =>
      _l ? const Color(0x14C99A0E) : const Color(0x14E8C547); // gold @ ~8%
  static Color get sessionWarnRing =>
      _l ? const Color(0x4DC99A0E) : const Color(0x4DE8C547); // gold @ ~30%
  static Color get sessionKbd => _l
      ? const Color(0x1418212B)
      : const Color(0x26101315); // nocturneBg @ ~15%
  static Color get sessionMenuShadow =>
      _l ? const Color(0x33000000) : const Color(0x8C000000); // rgba(0,0,0,.55)

  /// Soft heading spotlight (accent @ 0.18).
  static Color get glow =>
      _l ? const Color(0x2E2F6C8A) : const Color(0x2E4A7A96);

  /// Soft rim for player / caption panels — Big Picture hairline, not grey chrome.
  static Color get panelOutline => nocturneHairline;

  /// Soft rim glow for outlined panels (players, caption). Kept subtle so
  /// Captioning cards sit on the near-black ground like Big Picture remote cards.
  static List<BoxShadow> panelGlow([Color? color]) => [
        BoxShadow(
          color: Colors.black.withValues(alpha: _l ? 0.08 : 0.35),
          blurRadius: 10,
          spreadRadius: 0,
          offset: const Offset(0, 1),
        ),
      ];

  /// Soft teal rim glow for action buttons.
  static List<BoxShadow> accentButtonGlow([Color? color]) {
    if (_l) return const [];
    final c = color ?? nocturneAc;
    return [
      BoxShadow(
        color: c.withValues(alpha: 0.24),
        blurRadius: 8,
        spreadRadius: 0,
      ),
      BoxShadow(
        color: c.withValues(alpha: 0.12),
        blurRadius: 14,
        spreadRadius: 0,
      ),
    ];
  }

  /// Soft selection glow for selected verbs / open categories.
  static List<BoxShadow> selectionGlow([Color? color]) {
    if (_l) return const [];
    final c = color ?? nocturneAc;
    return [
      BoxShadow(
        color: c.withValues(alpha: 0.38),
        blurRadius: 12,
        spreadRadius: 0.5,
      ),
      BoxShadow(
        color: c.withValues(alpha: 0.20),
        blurRadius: 22,
        spreadRadius: 0,
      ),
    ];
  }

  /// Soft glow behind a jersey number (mobile tiles + desktop roster polish).
  static List<Shadow> jerseyGlow({
    required Color color,
    bool selected = false,
    bool favourite = false,
  }) =>
      _l
          ? const []
          : [
              Shadow(
                color: favourite
                    ? const Color(0x8CE8C547)
                    : color.withValues(alpha: selected ? 0.55 : 0.42),
                blurRadius: favourite ? 10 : (selected ? 14 : 10),
              ),
              if (!favourite)
                Shadow(
                  color: color.withValues(alpha: 0.18),
                  blurRadius: selected ? 22 : 16,
                ),
            ];

  @Deprecated('Use panelGlow')
  static List<BoxShadow> accentPanelGlow([Color? color]) => panelGlow(color);

  /// Destructive
  static Color get danger =>
      _l ? const Color(0xFFC8382D) : const Color(0xFFF07167);
  static Color get dangerBg =>
      _l ? const Color(0x1AC8382D) : const Color(0x1AF07167); // .10
  static Color get dangerBorder =>
      _l ? const Color(0x59C8382D) : const Color(0x59F07167); // .35

  /// Pinned header icon / label (--t3).
  static Color get pinned => nocturneT3;

  /// Empty pinned-slot hint text (--t3).
  static Color get pinnedHint => nocturneT3;

  /// Divider under a filled pinned slot (--ln).
  static Color get pinnedDivider => nocturneLn;

  /// Favorites gold (stars, Admin badge) (--badge / --gold).
  static Color get favorites => gold;

  /// Favorites category label and star. Softer than [gold].
  static Color get favoritesLight =>
      _l ? const Color(0xFF7A5D08) : const Color(0xFFE4D4A0);

  /// Favorite-category verb text.
  static Color get favoritesVerb =>
      _l ? const Color(0xFF6B5208) : const Color(0xFFD2C090);

  /// Favorites header fill.
  static Color get favoritesFill => _l
      ? const Color(0x2EE8C547)
      : const Color(0x24D2C090); // rgba(210,192,144,0.14)

  /// Favorites header bottom border.
  static Color get favoritesBorder => _l
      ? const Color(0x66D8B84A)
      : const Color(0x47D2C090); // rgba(210,192,144,0.28)

  /// Saved check on viewer / thumbnails (cool status, not warm).
  static Color get statusSaved =>
      _l ? const Color(0xFF2E8B57) : const Color(0xFF7FB88A);

  /// Overlay chrome behind viewer toolbar / counter / thumb status.
  static Color get viewerChrome =>
      const Color(0xBF101315); // rgba(16,19,21,.75)
  static Color get thumbStatusChrome =>
      const Color(0xCC101315); // rgba(16,19,21,.8)

  /// Focus ring (--focus).
  static Color get focus =>
      _l ? const Color(0xFF2F6C8A) : const Color(0xFF7EB0CC);

  const FfTokens({
    required this.bg,
    required this.surface,
    required this.sunken,
    required this.hover,
    required this.selected,
    required this.text,
    required this.accent,
    required this.accentEdge,
    required this.inkOnAccent,
    required this.textSizeCaption,
    required this.textSizeBody,
    required this.textSizeLabel,
    required this.textSizeMeta,
    required this.textSizeMicro,
    required this.textSizeKeyHint,
    required this.textSizeJersey,
    required this.textSizeChip,
  });

  // ---------------------------------------------------------------------------
  // Colors (base)
  // ---------------------------------------------------------------------------

  final Color bg;

  /// Elevated panel fill (--el).
  final Color surface;
  final Color sunken;

  /// Row / control hover fill (--hv).
  final Color hover;

  /// Selected row / raised card fill (--accent-soft).
  final Color selected;

  final Color text;

  /// Teal accent (--accent): focus bar, toggles on, selection.
  final Color accent;

  /// Border on soft-filled controls (--accent-edge).
  final Color accentEdge;

  /// Text on filled accent (ac) surfaces.
  final Color inkOnAccent;

  // ---------------------------------------------------------------------------
  // Colors (derived — never hard-coded at call sites)
  // ---------------------------------------------------------------------------

  Color get elevated => surface;

  Color get divider => nocturneLn;

  /// Input / button border (--divider-ish / ln2).
  Color get inputBorder => nocturneLn2;

  /// Soft teal wash behind preference panels and the app ground.
  /// Top is accent blended toward [bg]; the bottom is [bg].
  LinearGradient get groundWash => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(accent, bg, 0.88)!,
          bg,
        ],
      );

  /// Selected row/tile fill (--accent-soft).
  Color get selectedFill => selected;

  /// Selection accent bar / focus border (--accent).
  Color get selectedBorder => accent;

  /// Number badge / inert chip fill: text @ 8%.
  Color get badgeFill => text.withValues(alpha: 0.08);

  /// Secondary label text (--t2).
  Color get textSecondary => nocturneT2;

  /// Tertiary / muted text (--t3).
  Color get textTertiary => nocturneT3;

  /// Neutral filled status (saved-but-not-sent).
  Color get statusNeutral => text.withValues(alpha: 0.45);

  /// Selected row: --accent-soft fill + 2px --accent left bar.
  BoxDecoration selectedRowDecoration({BorderRadius? borderRadius}) {
    return BoxDecoration(
      color: selected,
      borderRadius: borderRadius,
      border: Border(left: BorderSide(color: accent, width: 2)),
    );
  }

  // ---------------------------------------------------------------------------
  // Text sizes
  // ---------------------------------------------------------------------------

  final double textSizeCaption;
  final double textSizeBody;
  final double textSizeLabel;
  final double textSizeMeta;
  final double textSizeMicro;
  final double textSizeKeyHint;
  final double textSizeJersey;
  final double textSizeChip;

  // ---------------------------------------------------------------------------
  // Radii (shared constants — identical in light/dark)
  // ---------------------------------------------------------------------------

  static const double radiusChip = 8;
  static const double radiusRow = 5;
  static const double radiusTile = 11;

  /// Panel / card corner radius (caption, viewer, roster, verbs, thumbs).
  static const double radiusCard = 12;
  static const double radiusWindow = 14;

  // ---------------------------------------------------------------------------
  // Typography families / weights
  // ---------------------------------------------------------------------------

  static const String fontFamily = 'Inter';
  static const String labelFamily = 'Inter';
  static const String monoFamily = 'JetBrainsMono';
  static const FontWeight weightRegular = FontWeight.w400;
  static const FontWeight weightMedium = FontWeight.w500;
  static const FontWeight weightSemibold = FontWeight.w600;

  /// Thumbnail card fill inside elevated panels (--sf).
  static Color get card => nocturneSf;

  /// Panel titles + secondary chrome labels (CAPTION, PERIOD, SORT…).
  static TextStyle panelLabel({required Color color}) => TextStyle(
        fontFamily: fontFamily,
        fontWeight: weightSemibold,
        fontSize: 11,
        letterSpacing: 1.43, // .13em at 11px
        height: 1,
        color: color,
      );

  /// Team abbreviations in roster / drum column headers (TOR, NYR…).
  static TextStyle teamAbbrLabel({required Color color}) => TextStyle(
        fontFamily: fontFamily,
        fontWeight: weightSemibold,
        fontSize: 14,
        letterSpacing: 0.8,
        height: 1,
        color: color,
        shadows: [
          Shadow(
            color: color.withValues(alpha: 0.55),
            blurRadius: 7,
          ),
          Shadow(
            color: color.withValues(alpha: 0.25),
            blurRadius: 12,
          ),
        ],
      );

  /// Verb category rows share the small-label style.
  static TextStyle categoryLabel({required Color color}) =>
      panelLabel(color: color);

  static const TextStyle captionTitle = TextStyle(
    fontFamily: labelFamily,
    fontWeight: FontWeight.w700,
    fontSize: 26,
    letterSpacing: 0,
    height: 1,
  );

  static const TextStyle railLabel = TextStyle(
    fontFamily: labelFamily,
    fontWeight: FontWeight.w600,
    fontSize: 11,
    letterSpacing: 1.43,
    height: 1,
  );

  static const TextStyle inningValue = TextStyle(
    fontFamily: labelFamily,
    fontWeight: FontWeight.w600,
    fontSize: 13,
    letterSpacing: 0,
    height: 1,
  );

  /// Player / verb list name.
  static TextStyle rosterName({
    required Color color,
    required bool selected,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: 13.5,
        fontWeight: selected ? weightSemibold : weightRegular,
        letterSpacing: 0,
        height: 1.2,
        color: color,
      );

  /// Jersey number column.
  static TextStyle rosterJersey({required Color color}) => TextStyle(
        fontFamily: fontFamily,
        fontSize: 11.5,
        fontWeight: weightRegular,
        letterSpacing: 0,
        height: 1.1,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  // ---------------------------------------------------------------------------
  // Hit targets (mobile minimums)
  // ---------------------------------------------------------------------------

  static const double hitRowMobile = 54;
  static const double hitVerbTileMobile = 58;
  static const double hitDockButtonMobile = 44;

  // ---------------------------------------------------------------------------
  // Focus ring
  // ---------------------------------------------------------------------------

  static const double focusOutlineWidth = 2;
  static const double focusOutlineOffset = 2;

  // ---------------------------------------------------------------------------
  // Text style helpers
  // ---------------------------------------------------------------------------

  TextStyle get captionStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeCaption,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: text,
        height: 1.5,
      );

  TextStyle get bodyStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeBody,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: text,
        height: 1.35,
      );

  TextStyle get labelStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeLabel,
        fontWeight: weightMedium,
        letterSpacing: 0,
        color: text,
        height: 1.3,
      );

  TextStyle get secondaryLabelStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeLabel,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: textSecondary,
        height: 1.3,
      );

  TextStyle get metaStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeMeta,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: textSecondary,
        height: 1.3,
      );

  TextStyle get microStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeMicro,
        fontWeight: weightMedium,
        color: textSecondary,
        letterSpacing: 0,
        height: 1.2,
      );

  TextStyle get chipStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeChip,
        fontWeight: weightMedium,
        letterSpacing: 0,
        color: text,
        height: 1.2,
      );

  TextStyle get jerseyStyle => rosterJersey(color: textTertiary);

  TextStyle get keyHintStyle => TextStyle(
        fontFamily: fontFamily,
        fontSize: textSizeKeyHint,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: textSecondary,
        height: 1.1,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  TextStyle get monoMetaStyle => TextStyle(
        fontFamily: monoFamily,
        fontSize: textSizeMeta,
        fontWeight: weightRegular,
        letterSpacing: 0,
        color: textSecondary,
        height: 1.2,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  // ---------------------------------------------------------------------------
  // Presets — Nocturne
  // ---------------------------------------------------------------------------

  static const FfTokens dark = FfTokens(
    bg: Color(0xFF0B0E10), // --color-bg
    surface: Color(0xFF161C25), // --color-elevated
    sunken: Color(0xFF222C39), // --color-sunken
    hover: Color(0xFF26313D), // --color-hover
    selected: Color(0xFF20313C), // --color-accent-soft
    text: Color(0xFFE8EEF4), // --color-text
    accent: Color(0xFF4A7A96), // --color-accent
    accentEdge: Color(0xFF3A6076), // --color-accent-edge
    inkOnAccent: Color(0xFF0B0E10), // --color-on-accent
    textSizeCaption: 15,
    textSizeBody: 14,
    textSizeLabel: 13,
    textSizeMeta: 12,
    textSizeMicro: 11,
    textSizeKeyHint: 11,
    textSizeJersey: 12,
    textSizeChip: 13,
  );

  /// Light companion; mirrors design-system `[data-theme="light"]`.
  /// Preset for the current [ffLightMode].
  static FfTokens get current => _l ? light : dark;

  static const FfTokens light = FfTokens(
    bg: Color(0xFFEEF2F6),
    surface: Color(0xFFFFFFFF),
    sunken: Color(0xFFF1F4F7),
    hover: Color(0xFFE8EEF4),
    selected: Color(0xFFE3EFF5),
    text: Color(0xFF18212B),
    accent: Color(0xFF2F6C8A),
    accentEdge: Color(0xFF9CC2D6),
    inkOnAccent: Color(0xFFFFFFFF),
    textSizeCaption: 15,
    textSizeBody: 14,
    textSizeLabel: 13,
    textSizeMeta: 12,
    textSizeMicro: 11,
    textSizeKeyHint: 11,
    textSizeJersey: 12,
    textSizeChip: 13,
  );

  // ---------------------------------------------------------------------------
  // ThemeExtension
  // ---------------------------------------------------------------------------

  @override
  FfTokens copyWith({
    Color? bg,
    Color? surface,
    Color? sunken,
    Color? hover,
    Color? selected,
    Color? text,
    Color? accent,
    Color? accentEdge,
    Color? inkOnAccent,
    double? textSizeCaption,
    double? textSizeBody,
    double? textSizeLabel,
    double? textSizeMeta,
    double? textSizeMicro,
    double? textSizeKeyHint,
    double? textSizeJersey,
    double? textSizeChip,
  }) {
    return FfTokens(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      sunken: sunken ?? this.sunken,
      hover: hover ?? this.hover,
      selected: selected ?? this.selected,
      text: text ?? this.text,
      accent: accent ?? this.accent,
      accentEdge: accentEdge ?? this.accentEdge,
      inkOnAccent: inkOnAccent ?? this.inkOnAccent,
      textSizeCaption: textSizeCaption ?? this.textSizeCaption,
      textSizeBody: textSizeBody ?? this.textSizeBody,
      textSizeLabel: textSizeLabel ?? this.textSizeLabel,
      textSizeMeta: textSizeMeta ?? this.textSizeMeta,
      textSizeMicro: textSizeMicro ?? this.textSizeMicro,
      textSizeKeyHint: textSizeKeyHint ?? this.textSizeKeyHint,
      textSizeJersey: textSizeJersey ?? this.textSizeJersey,
      textSizeChip: textSizeChip ?? this.textSizeChip,
    );
  }

  @override
  FfTokens lerp(ThemeExtension<FfTokens>? other, double t) {
    if (other is! FfTokens) return this;
    return FfTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      sunken: Color.lerp(sunken, other.sunken, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      selected: Color.lerp(selected, other.selected, t)!,
      text: Color.lerp(text, other.text, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentEdge: Color.lerp(accentEdge, other.accentEdge, t)!,
      inkOnAccent: Color.lerp(inkOnAccent, other.inkOnAccent, t)!,
      textSizeCaption: _lerpDouble(textSizeCaption, other.textSizeCaption, t),
      textSizeBody: _lerpDouble(textSizeBody, other.textSizeBody, t),
      textSizeLabel: _lerpDouble(textSizeLabel, other.textSizeLabel, t),
      textSizeMeta: _lerpDouble(textSizeMeta, other.textSizeMeta, t),
      textSizeMicro: _lerpDouble(textSizeMicro, other.textSizeMicro, t),
      textSizeKeyHint: _lerpDouble(textSizeKeyHint, other.textSizeKeyHint, t),
      textSizeJersey: _lerpDouble(textSizeJersey, other.textSizeJersey, t),
      textSizeChip: _lerpDouble(textSizeChip, other.textSizeChip, t),
    );
  }

  static double _lerpDouble(double a, double b, double t) => a + (b - a) * t;
}
