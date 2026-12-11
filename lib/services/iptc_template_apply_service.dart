import '../caption_style/caption_formula_renderer.dart';
import '../caption_style/caption_template.dart';
import '../caption_style/game_info.dart';
import '../caption_style/wire_iptc_specs.dart';
import '../helpers.dart';
import '../metadata/jpeg/dart_jpeg_caption_writer.dart';
import '../utils/exiftool_helper.dart';
import 'flo_caption_mark.dart';
import 'flofile_storage_service.dart';
import 'iptc_template_import_service.dart';

/// Fields to write when applying a preset to one image (skip-unchanged path).
class _IptcWritePlan {
  const _IptcWritePlan({
    required this.presetFields,
    this.keywords,
    this.objectName,
    this.fieldsToClear = const {},
    required this.skipEntirely,
  });

  final Map<String, String> presetFields;
  final String? keywords;
  final String? objectName;

  /// Preset keys where template is blank but the file has a value — clear these.
  final Set<String> fieldsToClear;
  final bool skipEntirely;
}

/// Result of applying IPTC template values to one image file.
class IptcApplyToImageResult {
  const IptcApplyToImageResult({
    required this.success,
    this.skipped = false,
  });

  final bool success;

  /// True when every template field already matched file metadata (no ExifTool write).
  final bool skipped;
}

/// When (if ever) the startup IPTC template is written to image files.
///
/// UI: “Apply on load” → [onImport]. When load is off, [onSave] / [onFtp] /
/// [onSaveAndFtp] can be chosen independently via checkboxes.
enum IptcApplyMode {
  none,
  onImport,
  onSave,
  onFtp,
  onSaveAndFtp;

  static IptcApplyMode fromStorage(String? value) {
    switch (value) {
      case 'on_import':
        return IptcApplyMode.onImport;
      case 'on_save':
        return IptcApplyMode.onSave;
      case 'on_ftp':
        return IptcApplyMode.onFtp;
      case 'on_save_and_ftp':
        return IptcApplyMode.onSaveAndFtp;
      default:
        return IptcApplyMode.none;
    }
  }

  String get storageValue {
    switch (this) {
      case IptcApplyMode.onImport:
        return 'on_import';
      case IptcApplyMode.onSave:
        return 'on_save';
      case IptcApplyMode.onFtp:
        return 'on_ftp';
      case IptcApplyMode.onSaveAndFtp:
        return 'on_save_and_ftp';
      case IptcApplyMode.none:
        return 'none';
    }
  }

  bool get appliesOnLoad => this == IptcApplyMode.onImport;

  bool get appliesOnSave =>
      this == IptcApplyMode.onSave || this == IptcApplyMode.onSaveAndFtp;

  bool get appliesOnFtp =>
      this == IptcApplyMode.onFtp || this == IptcApplyMode.onSaveAndFtp;

  bool get isEnabled => this != IptcApplyMode.none;

  /// Builds a mode from the apply-on-load / save / FTP checkboxes.
  static IptcApplyMode fromFlags({
    required bool onLoad,
    required bool onSave,
    required bool onFtp,
  }) {
    if (onLoad) return IptcApplyMode.onImport;
    if (onSave && onFtp) return IptcApplyMode.onSaveAndFtp;
    if (onSave) return IptcApplyMode.onSave;
    if (onFtp) return IptcApplyMode.onFtp;
    return IptcApplyMode.none;
  }
}

/// How Personality / Keywords from the template interact with values already on
/// photos when applying on session load.
enum IptcOnLoadListMode {
  merge,
  overwrite;

  static IptcOnLoadListMode fromStorage(String? value) {
    switch (value) {
      case 'overwrite':
        return IptcOnLoadListMode.overwrite;
      case 'merge':
      default:
        return IptcOnLoadListMode.merge;
    }
  }

  String get storageValue {
    switch (this) {
      case IptcOnLoadListMode.overwrite:
        return 'overwrite';
      case IptcOnLoadListMode.merge:
        return 'merge';
    }
  }

  bool get overwrites => this == IptcOnLoadListMode.overwrite;
}

/// Applies startup / metadata-preset IPTC values to image files (Photo Mechanic style).
class IptcTemplateApplyService {
  IptcTemplateApplyService._();

  /// Panel order for urgency dropdown (Photo Mechanic).
  static const List<String> urgencyValues = [
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '0',
  ];

  /// Fields generated in-app; not written when applying a template on ingest.
  /// Personality is a normal template field (replace / fill-empty) — only Caption
  /// is produced later by the caption writer.
  static const Set<String> inAppGeneratedPresetKeys = {
    'Caption',
  };

  /// Always left alone on session load (never cleared or rewritten).
  static const Set<String> preserveOnLoadCaptionKeys = {
    'Caption',
  };

  /// Preset keys that stay on the file during a session-load replace wipe.
  /// Caption only — Keywords / Personality follow Apply (replace) or Fill
  /// (leave-if-present) rules like every other field.
  static const Set<String> preserveOnLoadPresetKeys = {
    'Caption',
  };

  /// Shown in the startup IPTC panel when caption/personality exist in files.
  /// Display-only — never persisted or written to IPTC.
  static const String inAppGeneratedPlaceholder = 'To be generated in app';

  static bool isInAppGeneratedPlaceholder(String? value) {
    return value?.trim().toLowerCase() ==
        inAppGeneratedPlaceholder.toLowerCase();
  }

  static bool isInAppGeneratedFieldKey(String key) {
    final presetKey = toPresetKey(key);
    return inAppGeneratedPresetKeys.contains(key) ||
        inAppGeneratedPresetKeys.contains(presetKey);
  }

  static String urgencyMenuLabel(String value) {
    switch (value) {
      case '1':
        return 'High';
      case '5':
        return 'Normal';
      case '8':
        return 'Low';
      case '0':
        return 'Undefined';
      default:
        return value;
    }
  }

  static String normalizeUrgencyValue(String? raw) {
    final v = raw?.trim() ?? '';
    if (v.isEmpty) return '0';
    if (urgencyValues.contains(v)) return v;
    final lower = v.toLowerCase();
    if (lower == 'high') return '1';
    if (lower == 'normal') return '5';
    if (lower == 'low') return '8';
    if (lower == 'undefined') return '0';
    return '5';
  }

  /// Maps panel / storage keys to metadata-preset JSON keys.
  static String toPresetKey(String key) {
    switch (key) {
      case 'Job Title':
        return 'Creator\'s Job Title';
      case 'Location':
        return 'Stadium';
      case 'ObjectName':
        return 'Object Name';
      case 'SpecialInstructions':
        return 'Special Instructions';
      case 'Creators Identity':
        return 'Creator\'s Identity';
      default:
        return key;
    }
  }

  /// Maps metadata-preset keys to panel storage keys.
  static String toPanelKey(String presetKey) {
    switch (presetKey) {
      case 'Creator\'s Job Title':
        return 'Job Title';
      default:
        return presetKey;
    }
  }

  static Map<String, String> normalizeForPreset(
    Map<String, String> raw, {
    bool includeInAppGenerated = false,
  }) {
    final out = <String, String>{};
    for (final e in raw.entries) {
      final v = e.value.trim();
      if (v.isEmpty || isInAppGeneratedPlaceholder(v)) continue;
      final presetKey = toPresetKey(e.key);
      if (!includeInAppGenerated &&
          inAppGeneratedPresetKeys.contains(presetKey)) {
        continue;
      }
      if (presetKey == 'Urgency') {
        out[presetKey] = normalizeUrgencyValue(v);
        continue;
      }
      // Venue is stored as Stadium; the panel also mirrors Location. A Fill
      // display can hold Stadium=<edited> and Location=<old file>. Prefer the
      // explicit Stadium key so Location does not clobber a Venue edit.
      if (presetKey == 'Stadium') {
        if (e.key == 'Location' && out.containsKey('Stadium')) continue;
        out['Stadium'] = v;
        continue;
      }
      out[presetKey] = v;
    }
    return out;
  }

  /// Maps startup panel values to ExifTool tag keys for in-app metadata state.
  static Map<String, dynamic> exiftoolMapFromPanelValues(
    Map<String, String> panelValues, {
    Map<String, dynamic>? mergeInto,
  }) {
    final outgoing = mergeInto != null
        ? Map<String, dynamic>.from(mergeInto)
        : <String, dynamic>{};
    final tagValues = <String, String>{};

    panelValues.forEach((key, value) {
      final v = value.trim();
      if (v.isEmpty || isInAppGeneratedPlaceholder(v)) return;
      if (key.startsWith('Supp Cat ')) {
        final slot = key.substring('Supp Cat '.length);
        tagValues['SupplementalCategories$slot'] = v;
        return;
      }
      addExiftoolTagsForPresetKey(tagValues, toPresetKey(key), v);
    });

    outgoing.addAll(tagValues);

    final keywords = panelValues['Keywords']?.trim();
    if (keywords != null && keywords.isNotEmpty) {
      outgoing['IPTC:Keywords'] = keywords;
      outgoing['Subject'] = keywords;
    }

    return outgoing;
  }

  static Map<String, String> denormalizeForPanel(Map<String, String> preset) {
    final out = <String, String>{};
    for (final e in preset.entries) {
      final v = e.value.trim();
      if (v.isEmpty) continue;
      out[toPanelKey(e.key)] =
          e.key == 'Urgency' ? normalizeUrgencyValue(v) : v;
    }
    return out;
  }

  /// Replaces the startup panel with [imported] values only — fields missing or
  /// blank in the new template are cleared (no carry-over from a prior template).
  static Map<String, String> panelValuesFromImportedTemplate(
    Map<String, String> imported,
    WireStyle wire,
  ) {
    final out = <String, String>{};
    for (final spec in WireIptcSpecs.fieldsForPanel(wire)) {
      final v = lookupValue(imported, spec.storageKey);
      if (v == null || v.trim().isEmpty) continue;
      if (isInAppGeneratedPlaceholder(v)) continue;
      out[spec.storageKey] = v.trim();
    }
    return out;
  }

  static String? lookupValue(Map<String, String> values, String storageKey) {
    final presetKey = toPresetKey(storageKey);
    final v = values[storageKey] ??
        values[presetKey] ??
        values[toPanelKey(presetKey)];
    if (v == null || v.trim().isEmpty) return null;
    return v;
  }

  /// Wire-required panel labels that are blank in [values].
  ///
  /// Skips in-app generated fields (Caption / Personality) — those are filled
  /// when saving captions, not from the startup template.
  static List<String> missingRequiredLabels(
    WireStyle wire,
    Map<String, String> values,
  ) {
    final out = <String>[];
    for (final spec in WireIptcSpecs.fieldsForPanel(wire)) {
      if (spec.level != IptcFieldLevel.required) continue;
      if (isInAppGeneratedFieldKey(spec.storageKey)) continue;
      if (spec.storageKey == 'Caption' || spec.label == 'Caption') continue;
      final v = lookupValue(values, spec.storageKey);
      if (v == null || v.trim().isEmpty) out.add(spec.label);
    }
    return out;
  }

  /// Builds a [GameInfo] from IPTC panel / preset values for caption checks.
  static GameInfo gameInfoFromPanelValues(Map<String, String> values) {
    final location = lookupValue(values, 'Location') ??
        lookupValue(values, 'Stadium') ??
        '';
    return GameInfo(
      city: lookupValue(values, 'City') ?? '',
      region: lookupValue(values, 'Province/State') ?? '',
      country: lookupValue(values, 'Country') ?? '',
      countryCode: lookupValue(values, 'Country Code') ?? '',
      venue: location,
      photographerName: lookupValue(values, 'Creator') ?? '',
      agencyName: lookupValue(values, 'Credit') ?? '',
      iptcMetadata: CaptionFormulaRenderer.iptcLocationMetadata(location),
    );
  }

  /// ExifTool CLI: hyphenated bare tags (e.g. [Sub-location]) must use `--Tag=value`
  /// or they are parsed as invalid options.
  static String exiftoolWriteArg(String tag, String value) {
    final needsDoubleDash = !tag.contains(':') && tag.contains('-');
    final prefix = needsDoubleDash ? '--' : '-';
    return '$prefix$tag=$value';
  }

  /// Registers every ExifTool tag alias the Edit IPTC dialog writes for [presetKey].
  ///
  /// Photo Mechanic / JPEG files often only update when both the short tag
  /// (e.g. [Headline], [CaptionWriter]) and the IPTC: form are set — same as
  /// [MetadataPopupDialog._buildOutgoingMetadataFromState].
  static void addExiftoolTagsForPresetKey(
    Map<String, String> into,
    String presetKey,
    String value,
  ) {
    final v = value.trim();
    if (v.isEmpty) return;

    void tag(String name) => into[name] = v;

    switch (presetKey) {
      case 'Creator':
        // Write each store once. Bare Creator / XMP:Creator alias XMP-dc:Creator
        // and append duplicate rdf:li entries when combined in one invocation.
        // Do not write EXIF:Artist — camera Artist must not be overwritten on
        // fill, and must not be required for Photographer to show in PM.
        tag('IPTC:By-line');
        tag('XMP-dc:Creator');
        break;
      case 'MEID':
        tag('TransmissionReference');
        tag('OriginalTransmissionReference');
        tag('IPTC:OriginalTransmissionReference');
        break;
      case 'Description Writers':
        // CaptionWriter also maps to IPTC Writer-Editor — writing both the bare
        // and IPTC forms duplicates the IPTC value.
        tag('IPTC:Writer-Editor');
        tag('XMP-photoshop:CaptionWriter');
        break;
      case 'Creator\'s Job Title':
        tag('AuthorsPosition');
        tag('By-lineTitle');
        tag('IPTC:By-lineTitle');
        break;
      case 'Copyright':
        // Write each store once. Bare -Copyright clashes with ExifTool's
        // -copyright switch and only fills IFD0; XMP:Rights aliases
        // XMP-dc:Rights and can leave PM's IPTC/XMP fields empty.
        tag('IPTC:CopyrightNotice');
        tag('XMP-dc:Rights');
        break;
      case 'Credit':
        tag('Credit');
        tag('IPTC:Credit');
        break;
      case 'Source':
        tag('Source');
        tag('IPTC:Source');
        tag('XMP:Source');
        break;
      case 'Headline':
        tag('Headline');
        tag('IPTC:Headline');
        break;
      case 'Category':
        tag('Category');
        tag('IPTC:Category');
        break;
      case 'Object Name':
      case 'ObjectName':
        // Written in [applyObjectName]; include PM / iptcExt "Title" alias.
        _tagObjectNameAliases(into, v);
        break;
      case 'Stadium':
      case 'Location':
        tag('Sub-location');
        tag('SubLocation');
        tag('IPTC:Sub-location');
        tag('IPTC:SubLocation');
        tag('Location');
        tag('XMP:Location');
        tag('XMP-iptcCore:Location');
        tag('LocationShownSublocation');
        tag('LocationCreatedSublocation');
        break;
      case 'City':
        tag('City');
        tag('IPTC:City');
        break;
      case 'Province/State':
        tag('Province-State');
        tag('ProvinceState');
        tag('IPTC:Province-State');
        tag('IPTC:ProvinceState');
        tag('State');
        tag('XMP:State');
        tag('XMP-photoshop:State');
        break;
      case 'Country':
        tag('Country');
        tag('CountryPrimaryLocationName');
        tag('Country-PrimaryLocationName');
        tag('IPTC:CountryPrimaryLocationName');
        tag('IPTC:Country-PrimaryLocationName');
        tag('XMP:Country');
        tag('XMP-photoshop:Country');
        break;
      case 'Country Code':
        // Written via [buildCountryCodeArgs] (clear then single IPTC + XMP).
        // Probe tags here only so [clearArgsForPresetKey] can wipe aliases.
        tag('CountryCode');
        tag('Country-PrimaryLocationCode');
        tag('IPTC:Country-PrimaryLocationCode');
        tag('XMP:CountryCode');
        tag('XMP-iptcCore:CountryCode');
        break;
      case 'Special Instructions':
        tag('SpecialInstructions');
        tag('IPTC:SpecialInstructions');
        // Photo Mechanic often displays the XMP Instructions field.
        tag('XMP:Instructions');
        tag('XMP-photoshop:Instructions');
        break;
      case 'Personality':
        // One Getty tag only — Personality / XMP:Personality alias the same
        // bag and would create duplicate rdf:li entries.
        tag('XMP-getty:Personality');
        break;
      case 'Caption':
        tag('IPTC:Description');
        tag('Description');
        tag('XMP:Description');
        tag('XMP-dc:Description');
        tag('Caption-Abstract');
        tag('IPTC:Caption-Abstract');
        // Photo Mechanic's caption field: it shows this when IPTC is empty.
        tag('EXIF:ImageDescription');
        break;
      case 'Urgency':
        tag('Urgency');
        tag('IPTC:Urgency');
        break;
      case 'Creator\'s Identity':
      case 'Creators Identity':
        // PM stores this in the PhotoMechanic XMP namespace (not dc/XMP core).
        tag('XMP-photomech:CreatorIdentity');
        tag('XMP:CreatorIdentity');
        tag('CreatorIdentity');
        break;
      case 'Date':
      case 'Time':
      case 'Time and Date':
      case 'Keywords':
      case 'Supp Cat 1':
      case 'Supp Cat 2':
      case 'Supp Cat 3':
        break;
      default:
        break;
    }
  }

  /// Historical aliases cleared even when write targets a smaller set (avoids
  /// leaving duplicate bag entries from older builds).
  static const Map<String, List<String>> _clearAliasExtras = {
    // EXIF ImageDescription is in the Caption tags; clear its XMP twin too.
    'Caption': ['XMP-tiff:ImageDescription'],
    'Creator': [
      'Creator',
      'By-line',
      'IPTC:By-line',
      'XMP-dc:Creator',
      'XMP:Creator',
      'Artist',
      'EXIF:Artist',
      'XMP-tiff:Artist',
    ],
    'Description Writers': [
      'CaptionWriter',
      'XMP-photoshop:CaptionWriter',
      'Writer-Editor',
      'IPTC:Writer-Editor',
    ],
    'Copyright': [
      // Use IFD0:Copyright — bare -Copyright= is ExifTool's copyright switch.
      'IFD0:Copyright',
      'CopyrightNotice',
      'IPTC:CopyrightNotice',
      'Rights',
      'XMP:Rights',
      'XMP-dc:Rights',
    ],
  };

  /// Returns ExifTool clear arguments (`-Tag=`) for all tags mapped to [presetKey].
  ///
  /// Uses [addExiftoolTagsForPresetKey] with a probe value to discover the tag
  /// names, then generates clear args. Returns an empty list for fields handled
  /// separately (supp cats, keywords, object name).
  static List<String> clearArgsForPresetKey(String presetKey) {
    final key = toPresetKey(presetKey);
    final probe = <String, String>{};
    addExiftoolTagsForPresetKey(probe, key, '_PROBE_');
    for (final extra in _clearAliasExtras[key] ?? const <String>[]) {
      probe[extra] = '_PROBE_';
    }
    if (probe.isEmpty) return const [];
    return probe.keys.map((tag) => exiftoolWriteArg(tag, '')).toList();
  }

  /// All ExifTool keys for Getty / Photo Mechanic **Title** (= Object Name slug).
  ///
  /// PM often shows slugs like `776360337_MB_00_LEAFS` under Title / Object Name.
  /// Writes IPTC Object Name plus [XMP:Title] (dc:title) — not iptcExt:Title, which
  /// ExifTool does not support on JPEG.
  static void _tagObjectNameAliases(Map<String, String> into, String value) {
    into['IPTC:ObjectName'] = value;
    into['ObjectName'] = value;
    into['XMP:Title'] = value;
  }

  /// IPTC Object Name / XMP Title — dedicated pass so it isn't lost in large batches.
  static Future<bool> applyObjectName(String imagePath, String value) async {
    final v = value.trim();
    if (v.isEmpty) return true;

    if (FloFileStorage.isMobilePlatform) {
      return const DartJpegCaptionWriter().writeToFile(imagePath, {
        'IPTC:ObjectName': v,
        'ObjectName': v,
        'XMP:Title': v,
      });
    }

    final args = <String>[
      exiftoolWriteArg('IPTC:ObjectName', v),
      exiftoolWriteArg('ObjectName', v),
      exiftoolWriteArg('XMP:Title', v),
      '-charset',
      'iptc=UTF8',
      '-overwrite_original',
      // Keep filesystem mtime so the session folder watch does not treat this
      // as a new picture and re-decode the preview (same as caption saves).
      '-P',
      imagePath,
    ];

    final proc = await ExiftoolHelper.run(args);
    if (!proc.isSuccess) {
      print('IPTC Object Name apply failed for $imagePath: ${proc.stderrText}');
      print('IPTC Object Name apply args: ${args.join(' ')}');
      return false;
    }
    return true;
  }

  static String? _meidFromPreset(Map<String, String> preset) {
    for (final key in const [
      'MEID',
      'TransmissionReference',
      'OriginalTransmissionReference',
      'JobID',
    ]) {
      final v = preset[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static String? _descriptionWritersFromPreset(Map<String, String> preset) {
    for (final key in const [
      'Description Writers',
      'CaptionWriter',
      'Writer-Editor',
    ]) {
      final v = preset[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static String? _objectNameFromPreset(Map<String, String> preset) {
    for (final key in const ['Object Name', 'ObjectName']) {
      final v = preset[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  /// Supp cat used as team code in Getty object-name slugs (e.g. …_LEAFS).
  static String? _teamCodeFromPreset(Map<String, String> preset) {
    for (final key in const ['Supp Cat 3', 'Supp Cat 2', 'Supp Cat 1']) {
      final v = preset[key]?.trim();
      if (v != null && v.isNotEmpty && v != 'SPO') return v;
    }
    return null;
  }

  /// Builds `MEID_WRITER_00_TEAM` (e.g. 776360337_MB_00_LEAFS) when components exist.
  static String? buildGettyObjectNameSlug(
    Map<String, String> preset, {
    required int imageIndex,
  }) {
    final meid = _meidFromPreset(preset);
    final writer = _descriptionWritersFromPreset(preset);
    if (meid == null || writer == null) return null;

    final seq = imageIndex.toString().padLeft(2, '0');
    final team = _teamCodeFromPreset(preset);
    if (team != null && team.isNotEmpty) {
      return '${meid}_${writer}_${seq}_$team';
    }
    return '${meid}_${writer}_$seq';
  }

  /// Explicit Object Name from template, else Getty slug from MEID + writer + index + supp cat.
  static String? resolveObjectNameForImage(
    Map<String, String> preset, {
    int? imageIndex,
  }) {
    final explicit = _objectNameFromPreset(preset);
    if (explicit != null && explicit.isNotEmpty) {
      if (imageIndex != null && explicit.contains('{seq}')) {
        return explicit.replaceAll(
          '{seq}',
          imageIndex.toString().padLeft(2, '0'),
        );
      }
      return explicit;
    }
    if (imageIndex == null) return null;
    return buildGettyObjectNameSlug(preset, imageIndex: imageIndex);
  }

  static Set<String> _keywordSet(String raw) {
    var s = raw.trim();
    if (s.startsWith('[') && s.endsWith(']')) {
      s = s.substring(1, s.length - 1);
    }
    return s
        .split(',')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  static bool _keywordsMatch(String expected, String existing) {
    return _keywordSet(expected) == _keywordSet(existing);
  }

  /// Union of delimited list fields. Keeps [existing] order, then appends new
  /// items from [incoming] (case-insensitive dedupe).
  static String mergeDelimitedLists(
    String existing,
    String incoming, {
    required Pattern split,
    required String join,
  }) {
    final parts = <String>[];
    final seen = <String>{};
    void addAll(String raw) {
      var s = raw.trim();
      if (s.startsWith('[') && s.endsWith(']')) {
        s = s.substring(1, s.length - 1);
      }
      for (final piece in s.split(split)) {
        final trimmed = piece.trim();
        if (trimmed.isEmpty) continue;
        if (seen.add(trimmed.toLowerCase())) parts.add(trimmed);
      }
    }

    addAll(existing);
    addAll(incoming);
    return parts.join(join);
  }

  static String mergeKeywords(String existing, String incoming) =>
      mergeDelimitedLists(existing, incoming, split: ',', join: ', ');

  static String mergePersonality(String existing, String incoming) =>
      mergeDelimitedLists(
        existing,
        incoming,
        split: RegExp(r'[;|]'),
        join: ';',
      );

  static bool _personalityMatch(String expected, String existing) {
    return _keywordSet(expected.replaceAll(';', ',')) ==
        _keywordSet(existing.replaceAll(';', ','));
  }

  static bool _fieldNeedsWrite(
      String presetKey, String expected, String existing,
      {bool fillEmptyOnly = false}) {
    final e = expected.trim();
    if (e.isEmpty) return false;
    final x = existing.trim();
    // Fill gaps: never overwrite a value already on the file.
    if (fillEmptyOnly && x.isNotEmpty) return false;
    if (presetKey == 'Urgency') {
      return normalizeUrgencyValue(e) != normalizeUrgencyValue(x);
    }
    if (presetKey.startsWith('Supp Cat')) {
      return e.toUpperCase() != x.toUpperCase();
    }
    return e != x;
  }

  /// Preset fields (plus keywords / object name) that differ from [existingMeta].
  ///
  /// [fieldsToClear] is a set of preset keys where the template is blank but
  /// the file may have a value — these will be cleared.
  static _IptcWritePlan _writePlanForImage(
    Map<String, String> preset,
    Map<String, dynamic> existingMeta, {
    bool skipInAppGenerated = true,
    int? imageIndex,
    Set<String>? fieldsToClear,
    bool skipKeywords = false,
    bool fillEmptyOnly = false,
  }) {
    final existing =
        IptcTemplateImportService.panelValuesFromExiftool(existingMeta);
    final changed = <String, String>{};

    // Determine which supp cat slots actually need clearing (file has a value
    // but template is blank for that slot). Skip clears in fill-gaps mode.
    final suppCatsToClear = <String>{};
    if (!fillEmptyOnly && fieldsToClear != null) {
      for (var i = 1; i <= 3; i++) {
        final key = 'Supp Cat $i';
        if (fieldsToClear.contains(key)) {
          suppCatsToClear.add(key);
        }
      }
    }

    // If any supp cat differs OR a blank slot needs clearing → rewrite all
    // preset slots as a full bag overwrite.
    var anySuppOutOfSync = suppCatsToClear.isNotEmpty;
    if (!anySuppOutOfSync) {
      for (var i = 1; i <= 3; i++) {
        final key = 'Supp Cat $i';
        final v = preset[key]?.trim();
        if (v == null || v.isEmpty) continue;
        if (_fieldNeedsWrite(
          key,
          v,
          existing[key] ?? '',
          fillEmptyOnly: fillEmptyOnly,
        )) {
          anySuppOutOfSync = true;
          break;
        }
      }
    }
    if (anySuppOutOfSync) {
      for (var i = 1; i <= 3; i++) {
        final key = 'Supp Cat $i';
        final v = preset[key]?.trim() ?? '';
        if (v.isNotEmpty) {
          if (!fillEmptyOnly || (existing[key] ?? '').trim().isEmpty) {
            changed[key] = v;
          }
        }
      }
    }

    preset.forEach((key, value) {
      final v = value.trim();
      if (v.isEmpty) return;
      if (key == 'Keywords' ||
          key == 'Object Name' ||
          key == 'ObjectName' ||
          key.startsWith('Supp Cat')) {
        return;
      }
      if (skipInAppGenerated && inAppGeneratedPresetKeys.contains(key)) {
        return;
      }
      // Panel import keys (e.g. Job Title) differ from preset keys
      // (Creator's Job Title) — look up every alias so fill-empty does not
      // treat a filled By-lineTitle as blank and overwrite it.
      // Creator / Copyright fill checks only the PM-visible stores — EXIF
      // Artist or IFD0:Copyright alone must not block writing.
      final presetKey = toPresetKey(key);
      final String existingVal;
      if (fillEmptyOnly && presetKey == 'Creator') {
        existingVal =
            IptcTemplateImportService.creatorPrimaryFromExiftool(existingMeta);
      } else if (fillEmptyOnly && presetKey == 'Copyright') {
        existingVal = IptcTemplateImportService.copyrightPrimaryFromExiftool(
          existingMeta,
        );
      } else {
        existingVal = lookupValue(existing, key) ?? '';
      }
      if (_fieldNeedsWrite(
        key,
        v,
        existingVal,
        fillEmptyOnly: fillEmptyOnly,
      )) {
        changed[key] = v;
      }
    });

    final keywordsRaw = skipKeywords ? '' : (preset['Keywords']?.trim() ?? '');
    final existingKw = lookupValue(existing, 'Keywords') ?? '';
    final keywords = keywordsRaw.isNotEmpty &&
            !(fillEmptyOnly && existingKw.trim().isNotEmpty) &&
            !_keywordsMatch(keywordsRaw, existingKw)
        ? keywordsRaw
        : null;

    final shouldClearObjectName =
        fieldsToClear?.contains('Object Name') == true ||
            fieldsToClear?.contains('ObjectName') == true;
    final resolvedObjectName = shouldClearObjectName
        ? null
        : resolveObjectNameForImage(preset, imageIndex: imageIndex);
    final objectName = resolvedObjectName != null &&
            _fieldNeedsWrite(
              'Object Name',
              resolvedObjectName,
              lookupValue(existing, 'Object Name') ?? '',
              fillEmptyOnly: fillEmptyOnly,
            )
        ? resolvedObjectName
        : null;

    // Compute non-supp-cat fields that need clearing. Keywords are never
    // cleared from a blank template slot (same policy as Caption / Personality
    // in the IPTC dialog) — only rewritten when the preset has a value.
    final toClear = <String>{};
    if (fieldsToClear != null) {
      for (final key in fieldsToClear) {
        if (key.startsWith('Supp Cat')) continue; // handled via suppCatsToClear
        if (key == 'Keywords') continue;
        toClear.add(key);
      }
    }
    // Supp cat clear slots are surfaced via suppCatsToClear (used by caller).
    toClear.addAll(suppCatsToClear);

    return _IptcWritePlan(
      presetFields: changed,
      keywords: keywords,
      objectName: objectName,
      fieldsToClear: toClear,
      skipEntirely: changed.isEmpty &&
          keywords == null &&
          objectName == null &&
          toClear.isEmpty,
    );
  }

  /// Writes keywords using replace semantics (Photo Mechanic compatible).
  ///
  /// Each keyword becomes its own IPTC Keywords and XMP-dc:Subject entry.
  /// Uses repeated `=` (not `+=`) after clears — ExifTool ignores an IPTC
  /// clear when `+=` follows in the same invocation. Never writes a joined
  /// `-Subject=A, B` string.
  ///
  /// On mobile, uses [DartJpegCaptionWriter] instead of ExifTool.
  static Future<void> applyKeywords(
      String imagePath, String keywordsValue) async {
    final cleanValue = keywordsValue.trim();
    if (cleanValue.startsWith('[') && cleanValue.endsWith(']')) {
      keywordsValue = cleanValue.substring(1, cleanValue.length - 1);
    } else {
      keywordsValue = cleanValue;
    }

    final kw = dedupeMetadataListValues(
      keywordsValue.split(RegExp(r'[,;]')),
    );
    final joined = kw.join(', ');

    if (FloFileStorage.isMobilePlatform) {
      final ok = await const DartJpegCaptionWriter().writeToFile(imagePath, {
        'IPTC:Keywords': joined,
        'Keywords': joined,
        'XMP-dc:Subject': joined,
        'XMP:Subject': joined,
      });
      if (!ok) {
        throw Exception('Failed to write keywords (dart jpeg)');
      }
      return;
    }

    final args = <String>[
      '-IPTC:Keywords=',
      '-Subject=',
      '-XMP-dc:Subject=',
      '-XMP:Subject=',
      '-Keywords=',
      '-XMP:Keywords=',
      '-XMP-photoshop:Keywords=',
      for (final keyword in kw) ...[
        '-IPTC:Keywords=$keyword',
        '-XMP-dc:Subject=$keyword',
      ],
      '-overwrite_original',
      '-P',
      imagePath,
    ];
    final proc = await ExiftoolHelper.run(args);
    if (!proc.isSuccess) {
      throw Exception('Failed to write keywords: ${proc.stderrText}');
    }
  }

  /// IPTC plus the XMP/EXIF aliases this app writes, so a replace does not
  /// leave an old caption or credit sitting in XMP.
  ///
  /// When [preserveKeys] includes Caption, IPTC:all is skipped so the caption
  /// survives; other fields are cleared individually (including Keywords /
  /// Personality).
  static List<String> _replaceClearArgs({
    Set<String> preserveKeys = const {},
  }) {
    final preserve = {
      for (final key in preserveKeys) toPresetKey(key),
    };
    final preserveCaptionFields = preserve.contains('Caption');
    const keys = [
      'Creator',
      'MEID',
      'Description Writers',
      'Creator\'s Job Title',
      'Copyright',
      'Credit',
      'Source',
      'Headline',
      'Category',
      'Object Name',
      'Stadium',
      'City',
      'Province/State',
      'Country',
      'Country Code',
      'Special Instructions',
      'Personality',
      'Caption',
      'Urgency',
      'Creator\'s Identity',
    ];
    final args = <String>[
      if (!preserveCaptionFields) '-IPTC:all=',
      '-SupplementalCategories=',
      '-IPTC:SupplementalCategories=',
      '-XMP:SupplementalCategories=',
      '-XMP-photoshop:SupplementalCategories=',
      if (!preserve.contains('Keywords')) ...[
        '-IPTC:Keywords=',
        '-Keywords=',
        '-Subject=',
        '-XMP-dc:Subject=',
        '-XMP:Subject=',
        '-XMP:Keywords=',
        '-XMP-photoshop:Keywords=',
      ],
      '-${FloCaptionMark.tag}=',
    ];
    final seen = args.toSet();
    for (final key in keys) {
      if (preserve.contains(key)) continue;
      for (final arg in clearArgsForPresetKey(key)) {
        // Bare -Copyright is exiftool's copyright switch, not the IPTC tag.
        if (arg == '-Copyright=' || arg == '--Copyright=') continue;
        if (seen.add(arg)) args.add(arg);
      }
    }
    return args;
  }

  /// Wipes IPTC (and the caption/credit aliases Photo Mechanic reads) so the
  /// following write is the only metadata left on the file.
  static Future<bool> _clearIptcForReplace(
    String imagePath, {
    Set<String> preserveKeys = const {},
  }) async {
    try {
      if (FloFileStorage.isMobilePlatform) {
        return _clearIptcForReplaceViaDart(
          imagePath,
          preserveKeys: preserveKeys,
        );
      }
      final config = await FloCaptionMark.configPath();
      final args = <String>[
        '-config',
        config,
        ..._replaceClearArgs(preserveKeys: preserveKeys),
        '-overwrite_original',
        '-P',
        imagePath,
      ];
      final proc = await ExiftoolHelper.run(args);
      if (proc.exitCode > 1) {
        print(
          'IPTC clear failed for $imagePath: ${proc.stderrText}',
        );
        return false;
      }
      return true;
    } catch (e) {
      print('IPTC clear error for $imagePath: $e');
      return false;
    }
  }

  /// Clears IPTC/XMP fields FloFile writes, via [DartJpegCaptionWriter].
  static Future<bool> _clearIptcForReplaceViaDart(
    String imagePath, {
    Set<String> preserveKeys = const {},
  }) async {
    final preserve = {
      for (final key in preserveKeys) toPresetKey(key),
    };
    final tags = <String, String>{};
    void clear(String tag) => tags[tag] = '';

    if (!preserve.contains('Keywords')) {
      clear('IPTC:Keywords');
      clear('Keywords');
      clear('XMP-dc:Subject');
      clear('XMP:Subject');
    }
    clear('IPTC:SupplementalCategories');
    clear('SupplementalCategories');
    clear('SupplementalCategories1');
    clear('SupplementalCategories2');
    clear('SupplementalCategories3');

    const keys = [
      'Creator',
      'MEID',
      'Description Writers',
      "Creator's Job Title",
      'Copyright',
      'Credit',
      'Source',
      'Headline',
      'Category',
      'Object Name',
      'Stadium',
      'City',
      'Province/State',
      'Country',
      'Country Code',
      'Special Instructions',
      'Personality',
      'Caption',
      'Urgency',
    ];
    for (final key in keys) {
      if (preserve.contains(key)) continue;
      final probe = <String, String>{};
      addExiftoolTagsForPresetKey(probe, key, '_CLEAR_');
      for (final tag in probe.keys) {
        clear(tag);
      }
      // Ensure DartJpeg recognizes at least one clear key per field.
      switch (key) {
        case 'Creator':
          clear('IPTC:By-line');
          clear('XMP-dc:Creator');
        case 'MEID':
          clear('IPTC:OriginalTransmissionReference');
          clear('TransmissionReference');
        case 'Description Writers':
          clear('IPTC:Writer-Editor');
          clear('XMP-photoshop:CaptionWriter');
        case "Creator's Job Title":
          clear('IPTC:By-lineTitle');
          clear('By-lineTitle');
        case 'Copyright':
          clear('IPTC:CopyrightNotice');
          clear('XMP-dc:Rights');
        case 'Credit':
          clear('IPTC:Credit');
          clear('Credit');
        case 'Source':
          clear('IPTC:Source');
          clear('Source');
        case 'Headline':
          clear('IPTC:Headline');
          clear('Headline');
        case 'Category':
          clear('IPTC:Category');
          clear('Category');
        case 'Object Name':
          clear('IPTC:ObjectName');
          clear('ObjectName');
          clear('XMP:Title');
        case 'Stadium':
          clear('IPTC:Sub-location');
          clear('SubLocation');
          clear('Location');
        case 'City':
          clear('IPTC:City');
          clear('City');
        case 'Province/State':
          clear('IPTC:Province-State');
          clear('ProvinceState');
          clear('State');
        case 'Country':
          clear('IPTC:Country-PrimaryLocationName');
          clear('Country');
        case 'Country Code':
          clear('IPTC:Country-PrimaryLocationCode');
          clear('CountryCode');
          clear('XMP-iptcCore:CountryCode');
        case 'Special Instructions':
          clear('IPTC:SpecialInstructions');
          clear('XMP:Instructions');
        case 'Personality':
          clear('XMP-getty:Personality');
        case 'Caption':
          clear('IPTC:Caption-Abstract');
          clear('Description');
          clear('XMP-dc:Description');
        case 'Urgency':
          clear('IPTC:Urgency');
          clear('Urgency');
      }
    }

    return const DartJpegCaptionWriter().writeToFile(imagePath, tags);
  }

  /// The template compare read leaves the caption out, so ask for it directly.
  static Future<bool> _fileHasCaption(String imagePath) async {
    if (FloFileStorage.isMobilePlatform) return false;
    try {
      final proc = await ExiftoolHelper.run([
        '-s3',
        '-IPTC:Caption-Abstract',
        '-XMP-dc:Description',
        imagePath,
      ]);
      return proc.stdoutText.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Applies [template] (preset display keys) to [imagePath].
  ///
  /// When [existingMetadata] is supplied, fields that already match the template
  /// are skipped (no ExifTool write for that field). Returns [IptcApplyToImageResult.skipped]
  /// when the entire image is unchanged.
  ///
  /// [fieldsToClear] is the set of preset keys whose template values are
  /// intentionally blank — if the file currently has a value for any of these,
  /// it will be explicitly cleared.
  ///
  /// When [replaceExisting] is true, IPTC already on the file is cleared first,
  /// then the full template is written. On session load ([preserveOnLoad]),
  /// Caption is never cleared or rewritten. Keywords / Personality follow the
  /// same replace or fill-empty rules as every other field (never merged).
  ///
  /// When [fillEmptyOnly] is true, non-empty file fields are left alone (no
  /// replace wipe). Template values are written only into blank slots.
  static Future<IptcApplyToImageResult> applyToImage(
    String imagePath,
    Map<String, String> template, {
    bool skipInAppGenerated = true,
    int? imageIndex,
    Map<String, dynamic>? existingMetadata,
    Set<String>? fieldsToClear,
    bool replaceExisting = false,
    bool preserveOnLoad = false,
    bool fillEmptyOnly = false,
    bool keepCaptionedPersonality = false,
  }) async {
    if (fillEmptyOnly) {
      replaceExisting = false;
      fieldsToClear = null;
    }
    if (replaceExisting && !preserveOnLoad) {
      skipInAppGenerated = false;
      fieldsToClear = null;
    }
    // A photo that already carries a caption and its own Personality keeps
    // that Personality: it names the people in that caption, not the
    // template's. Only a full wipe (caption included) replaces it.
    var keepPersonality = false;
    if (keepCaptionedPersonality && !(replaceExisting && !preserveOnLoad)) {
      final before = existingMetadata ??
          await IptcTemplateImportService.readMetadata(imagePath);
      if (before != null) {
        final onFile = IptcTemplateImportService.panelValuesFromExiftool(before);
        keepPersonality = (onFile['Personality'] ?? '').trim().isNotEmpty &&
            ((onFile['Caption'] ?? '').trim().isNotEmpty ||
                await _fileHasCaption(imagePath));
      }
    }
    if (keepPersonality && fieldsToClear != null) {
      fieldsToClear = fieldsToClear
          .where((key) => toPresetKey(key) != 'Personality')
          .toSet();
    }
    if (preserveOnLoad) {
      skipInAppGenerated = true;
      if (fieldsToClear != null && fieldsToClear.isNotEmpty) {
        fieldsToClear = fieldsToClear
            .where((key) => !preserveOnLoadPresetKeys.contains(toPresetKey(key)))
            .toSet();
      }
    }
    final preset = Map<String, String>.from(
      normalizeForPreset(
        template,
        includeInAppGenerated: !skipInAppGenerated,
      ),
    );

    if (preserveOnLoad) {
      preset.removeWhere(
        (key, _) => preserveOnLoadPresetKeys.contains(toPresetKey(key)),
      );
    }
    if (keepPersonality) {
      preset.removeWhere((key, _) => toPresetKey(key) == 'Personality');
    }
    final hasClearWork = fieldsToClear != null && fieldsToClear.isNotEmpty;

    if (preset.isEmpty && !hasClearWork) {
      return const IptcApplyToImageResult(success: true, skipped: true);
    }

    if (replaceExisting) {
      final preserveKeys = <String>{
        if (preserveOnLoad) ...preserveOnLoadCaptionKeys,
        if (keepPersonality) 'Personality',
      };
      final cleared = await _clearIptcForReplace(
        imagePath,
        preserveKeys: preserveKeys,
      );
      if (!cleared) {
        return const IptcApplyToImageResult(success: false);
      }
      // Re-read after a preserving clear so Caption stays visible to the write
      // plan; full wipe starts from empty.
      existingMetadata = preserveOnLoad
          ? await IptcTemplateImportService.readMetadata(imagePath)
          : <String, dynamic>{};
    }

    Map<String, dynamic>? meta = existingMetadata;
    meta ??= await IptcTemplateImportService.readMetadata(imagePath);

    Map<String, String> fieldsToWrite;
    String? keywordsToWrite;
    final String? objectNameToWrite;
    Set<String> planFieldsToClear = const {};

    if (meta != null) {
      final plan = _writePlanForImage(
        preset,
        meta,
        skipInAppGenerated: skipInAppGenerated,
        imageIndex: imageIndex,
        fieldsToClear: fieldsToClear,
        skipKeywords: false,
        fillEmptyOnly: fillEmptyOnly,
      );
      fieldsToWrite = Map<String, String>.from(plan.presetFields);
      keywordsToWrite = plan.keywords;
      objectNameToWrite = plan.objectName;
      planFieldsToClear = plan.fieldsToClear;
    } else {
      fieldsToWrite = Map<String, String>.from(preset)
        ..removeWhere((key, _) =>
            key == 'Keywords' ||
            key == 'Object Name' ||
            key == 'ObjectName' ||
            (skipInAppGenerated && inAppGeneratedPresetKeys.contains(key)) ||
            (preserveOnLoad &&
                preserveOnLoadPresetKeys.contains(toPresetKey(key))));
      final kw = preset['Keywords']?.trim();
      keywordsToWrite = (kw == null || kw.isEmpty) ? null : kw;
      final shouldClearObjectName =
          fieldsToClear?.contains('Object Name') == true ||
              fieldsToClear?.contains('ObjectName') == true;
      objectNameToWrite = shouldClearObjectName
          ? null
          : resolveObjectNameForImage(preset, imageIndex: imageIndex);
      if (fieldsToClear != null && fieldsToClear.isNotEmpty) {
        planFieldsToClear = fieldsToClear
            .where((key) =>
                key != 'Time and Date' && key != 'Date' && key != 'Time')
            .toSet();
      }
    }

    if (fieldsToWrite.isEmpty &&
        keywordsToWrite == null &&
        objectNameToWrite == null &&
        planFieldsToClear.isEmpty) {
      return const IptcApplyToImageResult(success: true, skipped: true);
    }

    try {
      if (FloFileStorage.isMobilePlatform) {
        return await _applyToImageViaDartJpeg(
          imagePath,
          fieldsToWrite: fieldsToWrite,
          keywordsToWrite: keywordsToWrite,
          objectNameToWrite: objectNameToWrite,
          planFieldsToClear: planFieldsToClear,
          preset: preset,
          meta: meta,
        );
      }

      // Handle keywords: either clear (blank template) or write new value.
      if (planFieldsToClear.contains('Keywords')) {
        await applyKeywords(imagePath, '');
      } else if (keywordsToWrite != null) {
        await applyKeywords(imagePath, keywordsToWrite);
      }

      if (objectNameToWrite != null) {
        final objectOk = await applyObjectName(imagePath, objectNameToWrite);
        if (!objectOk) {
          return const IptcApplyToImageResult(success: false);
        }
      }

      final allValues = <String, String>{};
      String? countryCodeToWrite;
      final writingCountryCode = fieldsToWrite.containsKey('Country Code') ||
          planFieldsToClear.contains('Country Code');
      fieldsToWrite.forEach((key, value) {
        if (value.trim().isEmpty) return;
        if (key == 'Supp Cat 1') {
          allValues['SupplementalCategories1'] = value;
        } else if (key == 'Supp Cat 2') {
          allValues['SupplementalCategories2'] = value;
        } else if (key == 'Supp Cat 3') {
          allValues['SupplementalCategories3'] = value;
        } else if (key == 'Country Code') {
          countryCodeToWrite = value;
        } else {
          addExiftoolTagsForPresetKey(allValues, key, value);
        }
      });

      // Build clear args for non-supp-cat, non-keyword, non-country fields.
      final clearArgs = <String>[];
      for (final key in planFieldsToClear) {
        if (key.startsWith('Supp Cat') ||
            key == 'Keywords' ||
            key == 'Country Code') {
          continue;
        }
        clearArgs.addAll(clearArgsForPresetKey(key));
      }

      final hasSuppCatClearSlot =
          planFieldsToClear.any((k) => k.startsWith('Supp Cat'));
      final needsSuppCatBlock =
          fieldsToWrite.keys.any((k) => k.startsWith('Supp Cat')) ||
              hasSuppCatClearSlot;
      final needsCountryBlock = writingCountryCode;

      if (allValues.isNotEmpty ||
          clearArgs.isNotEmpty ||
          needsSuppCatBlock ||
          needsCountryBlock) {
        final args = <String>[];

        // Write non-supp-cat / non-country fields.
        allValues.forEach((tag, value) {
          if (value.trim().isNotEmpty) {
            args.add(exiftoolWriteArg(tag, value));
          }
        });

        // Append clear args for blank template fields.
        args.addAll(clearArgs);

        if (needsCountryBlock) {
          args.addAll(buildCountryCodeArgs(
            countryCodeToWrite ?? fieldsToWrite['Country Code'] ?? '',
          ));
        }

        if (needsSuppCatBlock) {
          // When clearing supp cat slots, do NOT fall back to existing values —
          // template is authoritative. Omitted slots become empty (cleared).
          final existing = meta != null
              ? IptcTemplateImportService.panelValuesFromExiftool(meta)
              : <String, String>{};
          for (var i = 1; i <= 3; i++) {
            final key = 'Supp Cat $i';
            final value = fieldsToWrite[key] ??
                preset[key]?.trim() ??
                (hasSuppCatClearSlot ? '' : existing[key] ?? '');
            if (value.isNotEmpty) {
              allValues['SupplementalCategories$i'] = value;
            }
          }
          final rawInputs = supplementalCategoryRawInputsForSave(
            allValues,
            hasSuppCatClearSlot ? null : meta,
          );
          args.removeWhere((arg) =>
              arg.contains('SupplementalCategories1') ||
              arg.contains('SupplementalCategories2') ||
              arg.contains('SupplementalCategories3'));
          args.addAll(buildSupplementalCategoriesArgs(rawInputs));
        } else if (allValues.keys
            .any((k) => k.contains('SupplementalCategories'))) {
          final rawInputs = supplementalCategoryRawInputsForSave(
            allValues,
            meta,
          );
          args.removeWhere((arg) =>
              arg.contains('SupplementalCategories1') ||
              arg.contains('SupplementalCategories2') ||
              arg.contains('SupplementalCategories3'));
          args.addAll(buildSupplementalCategoriesArgs(rawInputs));
        }

        if (args.isEmpty) {
          // Nothing to do (only supp cat block was attempted but no args produced).
        } else {
          args.addAll(['-charset', 'iptc=UTF8']);
          args.add('-overwrite_original');
          // Preserve mtime — folder watch reloads the preview on clock changes.
          args.add('-P');
          args.add(imagePath);

          final copyrightInPlan = fieldsToWrite.keys.any(
            (k) => toPresetKey(k) == 'Copyright',
          );
          final copyrightArgs = args
              .where(
                (a) =>
                    a.contains('Copyright') ||
                    a.contains('Rights') ||
                    a.contains('CopyrightNotice'),
              )
              .toList();
          print(
            'DEBUG IPTC Copyright plan=$copyrightInPlan '
            'args=$copyrightArgs file=$imagePath',
          );

          await ExiftoolHelper.run(args);
        }
      }

      return const IptcApplyToImageResult(success: true);
    } catch (e) {
      print('IPTC template apply error for $imagePath: $e');
      return const IptcApplyToImageResult(success: false);
    }
  }

  /// Mobile apply path: one [DartJpegCaptionWriter] pass (no ExifTool).
  static Future<IptcApplyToImageResult> _applyToImageViaDartJpeg(
    String imagePath, {
    required Map<String, String> fieldsToWrite,
    required String? keywordsToWrite,
    required String? objectNameToWrite,
    required Set<String> planFieldsToClear,
    required Map<String, String> preset,
    required Map<String, dynamic>? meta,
  }) async {
    final tags = <String, String>{};

    if (planFieldsToClear.contains('Keywords')) {
      tags['IPTC:Keywords'] = '';
      tags['Keywords'] = '';
      tags['XMP-dc:Subject'] = '';
      tags['XMP:Subject'] = '';
    } else if (keywordsToWrite != null) {
      var kw = keywordsToWrite.trim();
      if (kw.startsWith('[') && kw.endsWith(']')) {
        kw = kw.substring(1, kw.length - 1);
      }
      final joined = dedupeMetadataListValues(kw.split(RegExp(r'[,;]'))).join(', ');
      tags['IPTC:Keywords'] = joined;
      tags['Keywords'] = joined;
      tags['XMP-dc:Subject'] = joined;
      tags['XMP:Subject'] = joined;
    }

    if (objectNameToWrite != null && objectNameToWrite.trim().isNotEmpty) {
      final v = objectNameToWrite.trim();
      tags['IPTC:ObjectName'] = v;
      tags['ObjectName'] = v;
      tags['XMP:Title'] = v;
    }

    for (final key in planFieldsToClear) {
      if (key.startsWith('Supp Cat') ||
          key == 'Keywords' ||
          key == 'Object Name' ||
          key == 'ObjectName') {
        continue;
      }
      final probe = <String, String>{};
      addExiftoolTagsForPresetKey(probe, toPresetKey(key), '_CLEAR_');
      for (final tag in probe.keys) {
        tags.putIfAbsent(tag, () => '');
      }
    }

    fieldsToWrite.forEach((key, value) {
      if (value.trim().isEmpty) return;
      if (key == 'Supp Cat 1') {
        tags['SupplementalCategories1'] = value;
      } else if (key == 'Supp Cat 2') {
        tags['SupplementalCategories2'] = value;
      } else if (key == 'Supp Cat 3') {
        tags['SupplementalCategories3'] = value;
      } else if (key == 'Country Code') {
        tags['IPTC:Country-PrimaryLocationCode'] = value;
        tags['CountryCode'] = value;
        tags['XMP-iptcCore:CountryCode'] = value;
      } else {
        addExiftoolTagsForPresetKey(tags, key, value);
      }
    });

    final hasSuppCatClearSlot =
        planFieldsToClear.any((k) => k.startsWith('Supp Cat'));
    final needsSuppCatBlock =
        fieldsToWrite.keys.any((k) => k.startsWith('Supp Cat')) ||
            hasSuppCatClearSlot;
    if (needsSuppCatBlock) {
      final existing = meta != null
          ? IptcTemplateImportService.panelValuesFromExiftool(meta)
          : <String, String>{};
      final slots = <String>[];
      for (var i = 1; i <= 3; i++) {
        final key = 'Supp Cat $i';
        final value = fieldsToWrite[key] ??
            preset[key]?.trim() ??
            (hasSuppCatClearSlot ? '' : existing[key] ?? '');
        if (value.isNotEmpty) {
          tags['SupplementalCategories$i'] = value;
          slots.add(value);
        }
      }
      tags['IPTC:SupplementalCategories'] = slots.join(', ');
      tags['SupplementalCategories'] = slots.join(', ');
      if (slots.isEmpty) {
        tags['IPTC:SupplementalCategories'] = '';
        tags['SupplementalCategories'] = '';
        tags['SupplementalCategories1'] = '';
        tags['SupplementalCategories2'] = '';
        tags['SupplementalCategories3'] = '';
      }
    }

    if (planFieldsToClear.contains('Country Code') &&
        !fieldsToWrite.containsKey('Country Code')) {
      tags['IPTC:Country-PrimaryLocationCode'] = '';
      tags['CountryCode'] = '';
      tags['XMP-iptcCore:CountryCode'] = '';
    }

    if (tags.isEmpty) {
      return const IptcApplyToImageResult(success: true, skipped: true);
    }

    final ok = await const DartJpegCaptionWriter().writeToFile(imagePath, tags);
    return IptcApplyToImageResult(success: ok);
  }
}
