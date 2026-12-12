import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../caption_style/caption_template.dart';
import '../caption_style/game_info.dart';
import '../caption_style/sport_verb_categories.dart';
import '../caption_style/verb_defaults_bundle.dart';
import '../caption_style/verb_sort_mode.dart';
import '../theme/ff_backdrop.dart';
import '../theme/ff_tokens.dart';
import 'app_defaults_firestore_service.dart';
import 'camera_serial_service.dart';
import 'ftp_credential_store.dart';
import 'iptc_template_apply_service.dart';
import 'user_preferences_firestore_service.dart';

final RegExp _hockeyAnimalSkatePhrase = RegExp(
  r'\bskat(?:e|es|ing)\s+like\s+a(?:\s+fucking)?\s+animal\b',
  caseSensitive: false,
);

bool _hockeySaysSkatesLikeAnAnimal(Object? value) {
  if (value is String) return _hockeyAnimalSkatePhrase.hasMatch(value);
  if (value is Map) {
    for (final entry in value.entries) {
      if (_hockeySaysSkatesLikeAnAnimal(entry.key) ||
          _hockeySaysSkatesLikeAnAnimal(entry.value)) {
        return true;
      }
    }
    return false;
  }
  if (value is Iterable) {
    for (final item in value) {
      if (_hockeySaysSkatesLikeAnAnimal(item)) return true;
    }
  }
  return false;
}

String _replaceHockeyAnimalSkatePhrase(String value) {
  final next = value.replaceAll(_hockeyAnimalSkatePhrase, 'skates');
  return next.replaceAll(
      RegExp(r'\bskates(\s+skates)+\b', caseSensitive: false), 'skates');
}

Object? _scrubHockeyAnimalSkateValue(Object? value) {
  if (value is String) return _replaceHockeyAnimalSkatePhrase(value);
  if (value is Map) {
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = entry.key is String
          ? _replaceHockeyAnimalSkatePhrase(entry.key as String)
          : entry.key.toString();
      out[key] = _scrubHockeyAnimalSkateValue(entry.value);
    }
    return out;
  }
  if (value is List) {
    return [
      for (final item in value) _scrubHockeyAnimalSkateValue(item),
    ];
  }
  return value;
}

Map<String, String> _withoutHockeyAnimalWordings(
  String sport,
  Map<String, String> wordings,
) {
  if (sport.trim().toLowerCase() != 'hockey') return wordings;
  final out = <String, String>{};
  for (final entry in wordings.entries) {
    final key = _replaceHockeyAnimalSkatePhrase(entry.key);
    final value = _replaceHockeyAnimalSkatePhrase(entry.value);
    out[key] = value;
  }
  return out;
}

List<Map<String, dynamic>> _withoutHockeyAnimalVerbs(
  String sport,
  List<Map<String, dynamic>> verbs,
) {
  if (sport.trim().toLowerCase() != 'hockey') return verbs;
  return [
    for (final verb in verbs)
      Map<String, dynamic>.from(
        (_scrubHockeyAnimalSkateValue(verb) as Map).cast<String, dynamic>(),
      ),
  ];
}

class AdminVerbChoice {
  const AdminVerbChoice({
    required this.key,
    required this.added,
    required this.takeAdmin,
  });

  final String key;
  final bool added;

  /// Added: put the verb on the list. Changed: replace the personal copy.
  final bool takeAdmin;
}

class PreferencesService {
  static const String _keyCategoryOrder = 'category_order';
  static const String _keyCategoryOrderBaseball = 'category_order_baseball';

  /// Per-category ordered verb lists (JSON map: category name -> list of verb strings).
  static const String _keyVerbOrderBaseball = 'verb_order_baseball';
  static const String _keyFavoriteVerbs = 'favorite_verbs';
  static const String _keyFavoriteVerbsBaseball =
      'favorite_verbs_baseball'; // Sport-specific favorites
  /// Ordered quick-use verb keys for the remote / Big Picture strip (max 12).
  static const String _keyQuickVerbs = 'quick_verbs';
  static const String _keyWheelCategories = 'wheel_categories';
  static const String _keyFavoritePlayers = 'favorite_players';
  static const String _keyFavoritePlayersBaseball =
      'favorite_players_baseball'; // Sport-specific player favorites
  /// One-time clear of favorites that were seeded from app defaults.
  static const String _keyClearedDefaultFavoriteVerbs =
      'cleared_default_favorite_verbs_v1';

  /// One-time: force verb sort to A–Z for every existing install.
  static const String _keyForcedAlphabeticalVerbSort =
      'forced_alphabetical_verb_sort_v1';
  static const String _keyCurrentSport = 'current_sport'; // Track current sport
  static const String _keyFavoriteTeams = 'favorite_teams';
  static const String _keyFavoriteTeamsBaseball =
      'favorite_teams_baseball'; // Sport-specific team favorites
  static const String _keyFtpProfiles = 'ftp_profiles';
  static const String _keyCurrentFtpProfile = 'current_ftp_profile';

  /// App-wide `{n}` sequence: zero-pad width (1–8) and next value.
  static const String _keyNumberSequenceDigits = 'number_sequence_digits';
  static const String _keyNumberSequenceNext = 'number_sequence_next';
  static const int numberSequenceDigitsDefault = 4;
  static const int numberSequenceDigitsMin = 1;
  static const int numberSequenceDigitsMax = 8;

  /// Default `{initials}` when serial-number bylines is off. Empty → Creator.
  static const String _keyRenameInitials = 'rename_initials';

  /// Photographer / byline name for previews (syncs to Firebase with prefs).
  static const String _keyPhotographerName = 'photographer_name';
  static const String _keyPlaceFirebarOnRight = 'place_firebar_on_right';
  static const String _keyLastSavedMetadata = 'last_saved_metadata';
  // Custom verb wordings (per sport)
  static const String _keyCustomVerbWordings = 'custom_verb_wordings';
  static const String _keyCustomVerbWordingsBaseball =
      'custom_verb_wordings_baseball';
  static const String _keySerialNumberBylines = 'serial_number_bylines';

  /// When true, selecting a verb merges its keyword presets into the IPTC keywords field.
  static const String _keyApplyVerbKeywords = 'apply_verb_keywords';

  /// When true, selected player names are also merged into the IPTC keywords field.
  static const String _keyApplyPlayerNamesToKeywords =
      'apply_player_names_to_keywords';
  static const String _keyResolutionWarningThreshold =
      'resolution_warning_threshold';

  /// JPEG quality (1–100) used when baking edited photos on save.
  static const String _keySaveJpegQuality = 'save_jpeg_quality';
  static const int saveJpegQualityDefault = 92;
  static const int saveJpegQualityMin = 1;
  static const int saveJpegQualityMax = 100;

  /// Preset labels for the Save quality setting (value → label).
  static const List<({int quality, String label})> saveJpegQualityPresets =
      <({int quality, String label})>[
    (quality: 100, label: 'Maximum'),
    (quality: 92, label: 'High'),
    (quality: 85, label: 'Medium'),
    (quality: 70, label: 'Low'),
  ];
  static const String _keyPhotoshopPath = 'photoshop_path';
  static const String _keyCurrentLayout = 'current_layout';

  /// Caption entry mode: 'keyboard_fire' (default) or 'classic'.
  static const String _keyCaptionEntryMode = 'caption_entry_mode';
  static const String _keyCustomVerbs = 'custom_verbs';
  static const String _keyVerbOverrides =
      'verb_overrides'; // For editing built-in verbs
  /// Factory verbs the user moved to another category. Plain override
  /// `category` is healed back to the factory category on load.
  static const String _keyVerbCategoryOverrides = 'verb_category_overrides';

  /// Per-verb reset baselines (phrases / flags / subOptions), like caption wire defaults.
  static const String _keyVerbWordingDefaults = 'verb_wording_defaults';
  static const String _keyDeletedVerbs =
      'deleted_verbs'; // For tracking deleted built-in verbs
  static const String _keyHiddenCategories = 'hidden_categories';

  /// Caption V2 verb list ordering: alphabetical | mostUsed | custom.
  static const String _keyVerbSortMode = 'verb_sort_mode';
  static const String _keyVerbMultiOpen = 'verb_multi_open';
  static const String _keyVerbCascadeLimit = 'verb_cascade_limit';
  static const String _keyVerbFontStep = 'verb_font_step';

  /// Caption box / startup preview body text size (points).
  static const String _keyCaptionTextSize = 'caption_text_size';
  static const double captionTextSizeDefault = 15;
  static const double captionTextSizeMin = 13;
  static const double captionTextSizeMax = 26;

  /// Verb panel layout: false is category cascade, true is one A–Z list.
  static const String _keyVerbListAll = 'verb_list_all';

  /// Verb Index sort: "category" (default) or "letter".
  static const String _keyVerbIndexSort = 'verb_index_sort';

  /// One-time: force Letter grouping as the shipped default for existing installs.
  static const String _keyVerbIndexSortLetterDefaultV1 =
      'verb_index_sort_letter_default_v1';

  /// One-time: ship Index + Group by Category as the default for every install.
  static const String _keyVerbIndexCategoryDefaultV2 =
      'verb_index_category_default_v2';

  /// Verb Index font step: 0→13px / 1→15px / 2→17px.
  static const String _keyVerbIndexFontStep = 'verb_index_font_step';
  static const String _keyVerbIndexShowSuggestions =
      'verb_index_show_suggestions';

  /// A–Z verb arrangement: "rows" | "columns".
  static const String _keyVerbIndexArrange = 'verb_index_arrange';
  static const String _keyVerbIndexFavoritesOnly = 'verb_index_favorites_only';

  /// Verb Index filter bar: "all" | "faves" | "mostUsed".
  static const String _keyVerbIndexFilterMode = 'verb_index_filter_mode';

  /// When true, Faves / Most used hide non-matches instead of greying them.
  static const String _keyVerbIndexHideOthers = 'verb_index_hide_others';

  /// How many recent history verbs to show (1–5, default 5).
  static const String _keyVerbIndexHistoryLimit = 'verb_index_history_limit';
  static const String _keyVerbIndexShowHistory = 'verb_index_show_history';

  /// Last 10 picked verb keys (newest first), JSON array.
  static const String _keyVerbIndexHistory = 'verb_index_history';

  /// Last 5 user-built captions for one image folder (newest first).
  /// JSON: `{ "folder": "<normalized path>", "entries": [ ... ] }`.
  static const String _keyCaptionHistory = 'caption_v2_caption_history';
  static const String _keyCaptionStory = 'caption_v2_caption_story';

  /// Per-sport map of verb key → usage count (synced via user Firebase prefs).
  static const String _keyVerbUsageCounts = 'verb_usage_counts';
  static const String _keySportDefaultPrefix =
      'sport_default_'; // Per-sport "Set as default" bundle
  static const String _keySyncServerUrl = 'sync_server_url';
  static const String _keySyncAccountId = 'sync_account_id';

  /// IANA zone: EXIF capture times are interpreted as this local zone when
  /// resolving MLB innings from play-by-play (internal / allowlisted users).
  static const String _keyMlbInningExifTimezone = 'mlb_inning_exif_timezone';
  static const String _keyMlbInningFromClockEnabled =
      'mlb_inning_from_clock_enabled';
  static const String mlbInningExifTimezoneDefault = 'America/New_York';

  /// Legacy prefs key; optional headline strip under the caption is no longer offered.
  static const String _keyShowHeadlineField = 'show_headline_field';
  static const String _keyShowKeywordsField = 'show_keywords_field';
  static const String _keyShowPersonalityField = 'show_personality_field';

  /// Keyboard Fire: Actions column — expand/collapse shortcut cheatsheet under FTP.
  static const String _keyShowKeyboardFireShortcutsHelp =
      'show_keyboard_fire_shortcuts_help';
  static const String _keyKeywordShortcuts = 'keyword_shortcuts';
  static const String _keyHasLaunchedBefore = 'has_launched_before';

  /// When true, saving may prompt to apply captions across rapid (≤1s) sequences.
  static const String _keyBurstDetectionEnabled = 'burst_detection_enabled';
  static const String _keyFreeformPillHintSeen = 'freeform_pill_hint_seen';

  /// Admin-only: load rosters from Tank01 RapidAPI instead of Firestore/live APIs
  /// for sports Tank01 supports (baseball, basketball, hockey, wnba). Soccer stays ESPN.
  ///
  /// Deprecated in favor of [_keyUseOfficialLeagueApis] — kept so old installs
  /// don't crash; new code should use the official-API flag.
  static const String _keyUseTank01MlbRosters = 'use_tank01_mlb_rosters';

  /// Admin-only: when true, use league APIs + `sports/...` Firebase.
  /// When false (default), everyone — including admin — uses `sports_tank01/...`.
  static const String _keyUseOfficialLeagueApis = 'use_official_league_apis';

  /// Admin-only: show photo-model verb suggestions in the Verb Index.
  static const String _keyPhotoVerbSuggestions = 'photo_verb_suggestions';
  // Not the older 'claude_connector': the AI picker switched that one off
  // whenever another AI was picked.
  static const String _keyClaudeConnector = 'claude_connector_available';

  /// When true, jersey/name OCR may run in caption V2 (macOS).
  /// Default off — even admins must opt in.
  static const String _keyJerseyOcrEnabled = 'jersey_ocr_enabled';

  /// When false, caption V2 hides FTP buttons/shortcuts for the session.
  static const String _keyFtpModeEnabled = 'ftp_mode_enabled';

  /// Desktop advertises a BLE GATT host so a phone remote can drive captioning.
  static const String _keyBluetoothRemoteHostEnabled =
      'bluetooth_remote_host_enabled';

  /// Stable 4-digit PIN for desktop BLE host advertising / auth.
  static const String _keyBluetoothRemotePairingPin =
      'bluetooth_remote_pairing_pin';

  /// Phone: last successful remote PIN (auto-reconnect).
  static const String _keyBluetoothRemoteRememberedPin =
      'bluetooth_remote_remembered_pin';

  /// Phone: last successful host advertise name (optional match hint).
  static const String _keyBluetoothRemoteActionsView =
      'bluetoothRemoteActionsView';

  /// Phone remote hold/double-tap verb picker: `wheel` (default) or `list`.
  static const String _keyBluetoothRemoteHoldVerbUi =
      'bluetoothRemoteHoldVerbUi';

  /// Remote / Big Picture caption box height (px).
  static const String _keyBluetoothRemoteCaptionHeight =
      'bluetooth_remote_caption_height';
  static const double bluetoothRemoteCaptionHeightDefault = 140;
  static const double bluetoothRemoteCaptionHeightMin = 90;
  static const double bluetoothRemoteCaptionHeightMax = 320;

  static const String _keyBluetoothRemoteRememberedHostName =
      'bluetooth_remote_remembered_host_name';

  /// Phone: last known friendly device label sent to the desktop host.
  static const String _keyBluetoothRemoteDeviceLabel =
      'bluetooth_remote_device_label';

  /// Desktop: last phone label that successfully connected over remote.
  static const String _keyBluetoothRemoteLastPhoneLabel =
      'bluetooth_remote_last_phone_label';

  /// Desktop caption layout mode chosen in the last session title bar.
  static const String _keyDesktopCaptionLayoutMode =
      'desktop_caption_layout_mode';

  /// Mode the user pinned with "Use as Default" — wins over the last-used
  /// mode at launch.
  static const String _keyDesktopDefaultLayoutMode =
      'desktop_default_layout_mode';

  /// Auto-switch the desktop session into Big Picture while the phone remote is connected.
  static const String _keyBigPictureOnRemoteConnect =
      'big_picture_on_remote_connect';

  /// When true (default), FTP uploads use the profile rename template.
  static const String _keyFileRenamingEnabled = 'file_renaming_enabled';
  static const String _keyRenameOnSave = 'file_rename_on_save';
  static const String _keyRenameWhen = 'file_rename_when';
  static const String _keyRenamedOnSave = 'file_renamed_on_save_paths';
  static const String _keyFtpCompleteSoundPath = 'ftp_complete_sound_path';

  /// Master mute for all app chimes (FTP complete, burst detection, …).
  static const String _keySoundsEnabled = 'sounds_enabled';
  static const String _keyFtpCompleteSoundEnabled =
      'ftp_complete_sound_enabled';
  static const String _keyBurstDetectionSoundEnabled =
      'burst_detection_sound_enabled';
  static const String _keyHideFirebar = 'hide_firebar';
  static const String _keyPlainBackgrounds = 'plain_backgrounds';
  static const String _keyBackgroundStyle = 'background_style';
  static const String _keyThemeMode = 'theme_mode';
  static const String _keyLightLoader = 'light_loader';
  static const String _keyCaptionTypewriter = 'caption_typewriter';

  /// Beta default on: send crash / error reports (Sentry). Never includes captions or paths.
  static const String _keySendCrashReports = 'send_crash_reports';
  static const String _keyShareUsageStats = 'share_usage_stats';
  static const String _keyPrivacyChoiceConfirmed =
      'privacy_choice_confirmed_v1';
  static const String _keyAutoAdvanceTabs = 'auto_advance_tabs';

  /// JSON list of recent desktop game sessions (folder + matchup) for the hub.
  static const String _keyRecentGameSessions =
      'caption_v2_recent_game_sessions';

  /// JSON list of recent `{away,home}` matchups per sport (startup screen).
  static const String _keyRecentMatchupsPrefix = 'startup_recent_matchups_';

  /// Last home/away team picks on the V2 startup screen (per sport).
  static const String _keyStartupLastHomePrefix = 'startup_last_home_';
  static const String _keyStartupLastAwayPrefix = 'startup_last_away_';

  /// `none` | `on_import` | `on_save` — when startup IPTC template is applied.
  static const String _keyIptcApplyMode = 'iptc_apply_mode';

  /// Startup: user handles IPTC outside FloFile — skip write + caption IPTC gate.
  static const String _keyIptcAppliedElsewhere = 'iptc_applied_elsewhere';

  /// Startup: on ingest, write template fields only when the file field is empty.
  static const String _keyIptcFillGapsOnly = 'iptc_fill_gaps_only';

  /// `merge` | `overwrite` — Personality / Keywords on session load.
  static const String _keyIptcOnLoadListMode = 'iptc_on_load_list_mode';
  static const String _keyApplyIptcOnImport = 'apply_iptc_on_import';
  static const String _keyApplyIptcOnSave = 'apply_iptc_on_save';
  static const String _legacyApplyPresetToAllImages =
      'apply_preset_to_all_images';

  /// [package_info_plus] build number for which “What’s new” was dismissed.
  static const String _keyLastAcknowledgedAppBuild =
      'last_acknowledged_app_build';

  /// JSON array of segment ids for caption wire order (game_date, location, body, venue, credit).
  static const String _keyCaptionLayoutOrder = 'caption_layout_order';

  /// `getty` or `imagn` — legacy; superseded by [CaptionTemplate] JSON.
  static const String _keyCaptionLayoutFlavor = 'caption_layout_flavor';
  static const String _keyCaptionTemplateJson = 'caption_template_json';
  static const String _keyBasketballUserNote = 'basketball_user_note';

  /// `getty` or `nbae`. NBAE keeps the Getty structure and adds the copyright line.
  static const String _keyGettyNoteVariant = 'getty_note_variant';

  /// Optional per-wire layout baselines (Getty USA / Imagn / AP) for [CaptionLayoutBuilderDialog].
  static const String _keyCaptionTemplateDefaultGettyJson =
      'caption_template_default_getty_json';
  static const String _keyCaptionTemplateDefaultImagnJson =
      'caption_template_default_imagn_json';
  static const String _keyCaptionTemplateDefaultApJson =
      'caption_template_default_ap_json';
  static const String _keyCaptionTemplateDefaultCpJson =
      'caption_template_default_cp_json';
  static const String _keyCaptionTemplateDefaultGettyInternationalJson =
      'caption_template_default_getty_international_json';

  /// Named snapshots from “Save new caption style” in the layout builder.
  static const String _keyCaptionStyleLibraryJson =
      'caption_style_library_json';

  /// User-chosen labels shown in the Caption Style menu for the built-in wires.
  /// Null / absent → fall back to the factory name (Getty USA / Imagn / AP /
  /// Getty International).
  static const String _keyCaptionWireLabelGetty = 'caption_wire_label_getty';
  static const String _keyCaptionWireLabelImagn = 'caption_wire_label_imagn';
  static const String _keyCaptionWireLabelAp = 'caption_wire_label_ap';
  static const String _keyCaptionWireLabelCp = 'caption_wire_label_cp';
  static const String _keyCaptionWireLabelGettyInternational =
      'caption_wire_label_getty_international';

  /// One-time migration flag — true once the legacy "Getty International"
  /// library entry has been promoted to the new built-in wire.
  static const String _keyGettyInternationalMigrationDone =
      'getty_international_migration_done';

  /// One-time: rewrite Getty wire default + active Getty template to factory shell.
  static const String _keyGettyFactoryCementDone =
      'getty_factory_cement_2026_09_06_b';
  static const String _keyCaptionGameInfoJson = 'caption_game_info_json';
  static const String _keyCaptionPreviewHomePrefix =
      'caption_preview_last_home_';
  static const String _keyCaptionPreviewAwayPrefix =
      'caption_preview_last_away_';
  static const String _keyFavoriteCaptionStylePrefix =
      'favorite_caption_style_';

  /// `gettyImages` | `imagn` | `ap` for sample credit line in caption layout preview.
  static const String _keyCaptionCreditSampleAgency =
      'caption_credit_sample_agency';
  static const String _keySavedDefaultPreferences = 'saved_default_preferences';
  static const String _keyHiddenIptcTemplateIds = 'hidden_iptc_template_ids';
  static const String _keyIptcWirePresetPrefix = 'iptc_wire_preset_';
  static const String _keyIptcWireClearedPrefix = 'iptc_wire_cleared_';
  static const String _keySelectedIptcTemplateId = 'selected_iptc_template_id';

  /// Named IPTC templates saved from the template editor.
  static const String _keyLocalIptcTemplates = 'iptc_local_templates';

  /// Per-wire, per-sport game identifier phrases (mirrors Firebase catalog).
  static const String _keyGameIdentifierByWireAndSportJson =
      'game_identifier_by_wire_and_sport_json';
  static const String _keyUserPreferencesUpdatedAtMs =
      'user_preferences_updated_at_ms';
  static const String _keyUserPreferencesCloudUpdatedAtMs =
      'user_preferences_cloud_updated_at_ms';

  /// Set when the user personally edits verbs / caption styles / wire baselines.
  /// Seeded app defaults do not set this — so first sign-in can still replace
  /// untouched local seeds with published Firebase defaults.
  static const String _keyUserTypedAppDefaultAdjustments =
      'user_typed_app_default_adjustments';

  /// Pre-release: always load published admin verbs on startup/sync.
  /// Keeps each user's [customVerbs] (+ favorites). Turn off before release to
  /// restore the "keep personal verbs?" choice dialog.
  static const bool forceAdminVerbsPreservingCustomsUntilRelease = true;

  static PreferencesService? _instance;
  static SharedPreferences? _prefs;

  /// Fires after cloud preferences are applied so open screens can reload.
  final StreamController<void> cloudPreferencesAppliedController =
      StreamController<void>.broadcast();

  /// Bumped when FTP profiles or the current profile are saved.
  final ValueNotifier<int> ftpProfilesRevision = ValueNotifier<int>(0);

  /// Profiles whose password could not be stored in the Keychain and is still
  /// in the plain settings file. Retried on every load and save.
  final ValueNotifier<Set<String>> ftpPasswordsOutsideKeychain =
      ValueNotifier<Set<String>>(const {});

  /// Bumped when the jersey OCR preference is saved.
  final ValueNotifier<int> jerseyOcrRevision = ValueNotifier<int>(0);

  /// Bumped when FTP mode, serial bylines, or burst detection is saved.
  final ValueNotifier<int> applicationModesRevision = ValueNotifier<int>(0);

  bool _suppressCloudSync = false;
  int _suppressUserTypedMarkDepth = 0;
  bool get _suppressUserTypedMark => _suppressUserTypedMarkDepth > 0;

  void _beginSuppressUserTypedMark() => _suppressUserTypedMarkDepth++;
  void _endSuppressUserTypedMark() {
    if (_suppressUserTypedMarkDepth > 0) _suppressUserTypedMarkDepth--;
  }

  PreferencesService._();

  static Future<PreferencesService> getInstance() async {
    _instance ??= PreferencesService._();
    _prefs ??= await SharedPreferences.getInstance();
    await _instance!._applyFirstLaunchDefaults();
    await _instance!._clearSeededDefaultFavoriteVerbsOnce();
    await _instance!._forceAlphabeticalVerbSortDefaultOnce();
    // Camera serials live in their own service but sync with this cloud bundle.
    CameraSerialService.onChangedForCloudSync ??= () async {
      await _instance!.noteCameraSerialsChanged();
    };
    await CameraSerialService.instance.initialize();
    ffBackdropStyle.value = _readBackgroundStyle(_prefs!);
    ffThemeMode.value = FfThemeMode.fromName(_prefs!.getString(_keyThemeMode));
    ffLightLoader.value =
        FfLightLoader.fromName(_prefs!.getString(_keyLightLoader));
    ffCaptionTypewriter.value = _prefs!.getBool(_keyCaptionTypewriter) ?? true;
    return _instance!;
  }

  /// Called when camera serial mappings change so they upload with user prefs.
  Future<void> noteCameraSerialsChanged() async {
    _afterLocalPreferencesChanged();
  }

  /// On first launch, explicitly save keyword-related prefs as off.
  /// Existing users already have saved prefs so this is a no-op for them.
  Future<void> _applyFirstLaunchDefaults() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyHasLaunchedBefore) == true) return;
    await prefs.setBool(_keyHasLaunchedBefore, true);

    // Only set defaults if user has never saved these prefs
    if (!prefs.containsKey(_keyApplyVerbKeywords)) {
      await prefs.setBool(_keyApplyVerbKeywords, false);
    }
    if (!prefs.containsKey(_keyApplyPlayerNamesToKeywords)) {
      await prefs.setBool(_keyApplyPlayerNamesToKeywords, false);
    }
    if (!prefs.containsKey(_keyShowKeywordsField)) {
      await prefs.setBool(_keyShowKeywordsField, false);
    }
    if (!prefs.containsKey(_keyBurstDetectionEnabled)) {
      await prefs.setBool(_keyBurstDetectionEnabled, false);
    }
    if (!prefs.containsKey(_keyVerbSortMode)) {
      await prefs.setString(
        _keyVerbSortMode,
        VerbSortMode.alphabetical.storageValue,
      );
    }
  }

  /// Favorites are personal. Clear any verbs that were previously seeded from
  /// app defaults / sport defaults so each user starts empty and picks their own.
  Future<void> _clearSeededDefaultFavoriteVerbsOnce() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyClearedDefaultFavoriteVerbs) == true) return;
    _beginSuppressUserTypedMark();
    try {
      for (final sport in AppDefaultsFirestoreService.catalogSports) {
        await saveFavoriteVerbs(<String>{}, sport: sport);
        final sportDefault = await getSportDefault(sport);
        if (sportDefault != null && sportDefault.containsKey('favoriteVerbs')) {
          final cleaned = Map<String, dynamic>.from(sportDefault)
            ..['favoriteVerbs'] = <String>[];
          await setSportDefault(sport, cleaned);
        }
      }
      await prefs.setBool(_keyClearedDefaultFavoriteVerbs, true);
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  /// Existing installs may still have Most used / Custom saved. Reset everyone
  /// to A–Z once; users can still change sort mid-session afterward.
  Future<void> _forceAlphabeticalVerbSortDefaultOnce() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyForcedAlphabeticalVerbSort) == true) return;
    _beginSuppressUserTypedMark();
    try {
      await saveVerbSortMode(VerbSortMode.alphabetical);
      await prefs.setBool(_keyForcedAlphabeticalVerbSort, true);
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  Future<bool> getBurstDetectionEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyBurstDetectionEnabled) ?? false;
  }

  Future<void> saveBurstDetectionEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyBurstDetectionEnabled, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// One-time Freeform pill tooltip ("Anthem, fans, ceremony?").
  Future<bool> getFreeformPillHintSeen() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyFreeformPillHintSeen) ?? false;
  }

  Future<void> saveFreeformPillHintSeen([bool seen = true]) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyFreeformPillHintSeen, seen);
  }

  Future<bool> getUseTank01MlbRosters() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyUseTank01MlbRosters) ?? false;
  }

  /// Alias — Tank01 now covers MLB/NBA/NHL/WNBA (same stored flag).
  Future<bool> getUseTank01Rosters() => getUseTank01MlbRosters();

  Future<void> saveUseTank01MlbRosters(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyUseTank01MlbRosters, enabled);
    _afterLocalPreferencesChanged();
  }

  Future<void> saveUseTank01Rosters(bool enabled) =>
      saveUseTank01MlbRosters(enabled);

  /// Admin-only: prefer MLB Stats / NHL / ESPN (+ `sports/...` cache).
  /// Non-admins should ignore this and always use Tank01 Firebase.
  Future<bool> getUseOfficialLeagueApis() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyUseOfficialLeagueApis) ?? false;
  }

  Future<bool> getPhotoVerbSuggestions() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyPhotoVerbSuggestions) ?? false;
  }

  Future<void> savePhotoVerbSuggestions(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyPhotoVerbSuggestions, enabled);
  }

  /// FloFile connector for the Claude desktop app (local bridge on/off).
  /// On unless switched off in Preferences.
  Future<bool> getClaudeConnector() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyClaudeConnector) ?? true;
  }

  Future<void> saveClaudeConnector(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyClaudeConnector, enabled);
  }

  /// Whether the Claude connector may save captions into files (off: Claude
  /// only fills in the caption; the photographer saves).
  Future<bool> getClaudeConnectorSave() async {
    final prefs = await _getPrefs();
    return prefs.getBool('claude_connector_save') ?? false;
  }

  Future<void> saveClaudeConnectorSave(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool('claude_connector_save', enabled);
  }

  Future<void> saveUseOfficialLeagueApis(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyUseOfficialLeagueApis, enabled);
    // Keep legacy key inverted so older builds don't flip unexpectedly.
    await prefs.setBool(_keyUseTank01MlbRosters, !enabled);
    _afterLocalPreferencesChanged();
  }

  /// Opt-in for on-device jersey / name OCR. Default: off.
  Future<bool> getJerseyOcrEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyJerseyOcrEnabled) ?? false;
  }

  Future<void> saveJerseyOcrEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyJerseyOcrEnabled, enabled);
    jerseyOcrRevision.value = jerseyOcrRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// When true (default), FTP buttons and shortcuts are shown in caption V2.
  Future<bool> getFtpModeEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyFtpModeEnabled) ?? true;
  }

  Future<void> saveFtpModeEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyFtpModeEnabled, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// When true, desktop listens for a Bluetooth phone remote.
  /// Defaults on so FloFile looks for a phone as soon as it launches.
  Future<bool> getBluetoothRemoteHostEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyBluetoothRemoteHostEnabled) ?? true;
  }

  Future<void> saveBluetoothRemoteHostEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyBluetoothRemoteHostEnabled, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  Future<String> getDesktopCaptionLayoutMode() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyDesktopCaptionLayoutMode)?.trim().isNotEmpty ==
            true
        ? prefs.getString(_keyDesktopCaptionLayoutMode)!.trim()
        : 'captioning';
  }

  Future<void> saveDesktopCaptionLayoutMode(String mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyDesktopCaptionLayoutMode, mode.trim());
    // Not an application mode: only read at launch. Bumping the revision
    // here made every Mode switch reload all modes and rebuild the screen.
    _afterLocalPreferencesChanged();
  }

  /// Pinned default mode, or null when none is set.
  Future<String?> getDesktopDefaultLayoutMode() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keyDesktopDefaultLayoutMode)?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  Future<void> saveDesktopDefaultLayoutMode(String? mode) async {
    final prefs = await _getPrefs();
    if (mode == null || mode.trim().isEmpty) {
      await prefs.remove(_keyDesktopDefaultLayoutMode);
    } else {
      await prefs.setString(_keyDesktopDefaultLayoutMode, mode.trim());
    }
    _afterLocalPreferencesChanged();
  }

  Future<bool> getBigPictureOnRemoteConnect() async {
    final prefs = await _getPrefs();
    // Default on — opening Remote on the phone should flip the Mac to Big Picture.
    return prefs.getBool(_keyBigPictureOnRemoteConnect) ?? true;
  }

  Future<void> saveBigPictureOnRemoteConnect(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyBigPictureOnRemoteConnect, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// Desktop: stable pairing PIN (does not rotate each listen session).
  Future<String?> getBluetoothRemotePairingPin() async {
    final prefs = await _getPrefs();
    final pin = prefs.getString(_keyBluetoothRemotePairingPin)?.trim();
    if (pin == null || pin.length != 4 || int.tryParse(pin) == null) {
      return null;
    }
    return pin;
  }

  Future<void> saveBluetoothRemotePairingPin(String pin) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyBluetoothRemotePairingPin, pin.trim());
  }

  Future<void> clearBluetoothRemotePairingPin() async {
    final prefs = await _getPrefs();
    await prefs.remove(_keyBluetoothRemotePairingPin);
  }

  /// Phone: remembered desktop pairing after first successful connect.
  Future<String?> getBluetoothRemoteRememberedPin() async {
    final prefs = await _getPrefs();
    final pin = prefs.getString(_keyBluetoothRemoteRememberedPin)?.trim();
    if (pin == null || pin.length != 4 || int.tryParse(pin) == null) {
      return null;
    }
    return pin;
  }

  Future<String?> getBluetoothRemoteRememberedHostName() async {
    final prefs = await _getPrefs();
    final name = prefs.getString(_keyBluetoothRemoteRememberedHostName)?.trim();
    if (name == null || name.isEmpty) return null;
    return name;
  }

  Future<void> saveBluetoothRemoteRememberedPairing({
    required String pin,
    String? hostName,
  }) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyBluetoothRemoteRememberedPin, pin.trim());
    final name = hostName?.trim();
    if (name != null && name.isNotEmpty) {
      await prefs.setString(_keyBluetoothRemoteRememberedHostName, name);
    }
  }

  Future<void> clearBluetoothRemoteRememberedPairing() async {
    final prefs = await _getPrefs();
    await prefs.remove(_keyBluetoothRemoteRememberedPin);
    await prefs.remove(_keyBluetoothRemoteRememberedHostName);
  }

  Future<String?> getBluetoothRemoteDeviceLabel() async {
    final prefs = await _getPrefs();
    final name = prefs.getString(_keyBluetoothRemoteDeviceLabel)?.trim();
    if (name == null || name.isEmpty) return null;
    return name;
  }

  Future<void> saveBluetoothRemoteDeviceLabel(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    await prefs.setString(_keyBluetoothRemoteDeviceLabel, trimmed);
  }

  Future<String?> getBluetoothRemoteLastPhoneLabel() async {
    final prefs = await _getPrefs();
    final name = prefs.getString(_keyBluetoothRemoteLastPhoneLabel)?.trim();
    if (name == null || name.isEmpty) return null;
    return name;
  }

  Future<void> saveBluetoothRemoteLastPhoneLabel(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    await prefs.setString(_keyBluetoothRemoteLastPhoneLabel, trimmed);
  }

  /// Phone remote: `list` (default) or `wheel` for the Actions section.
  Future<String> getBluetoothRemoteActionsView() async {
    final prefs = await _getPrefs();
    final view =
        prefs.getString(_keyBluetoothRemoteActionsView)?.trim().toLowerCase();
    return view == 'wheel' ? 'wheel' : 'list';
  }

  Future<void> saveBluetoothRemoteActionsView(String view) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyBluetoothRemoteActionsView,
      view.trim().toLowerCase() == 'wheel' ? 'wheel' : 'list',
    );
  }

  /// Big Picture keyboard hints, per key (`space`, `tab`). Big Picture stores
  /// 999 when the user taps Hide; [resetBigPictureKeyHints] shows them again.
  static const String _keyBigPictureKeyHintUses = 'big_picture_key_hint_uses_';
  static const int keyHintLearnedUses = 3;
  static const List<String> keyHintKeys = ['space', 'tab'];

  Future<Map<String, int>> getBigPictureKeyHintUses() async {
    final prefs = await _getPrefs();
    return {
      for (final k in keyHintKeys)
        k: prefs.getInt('$_keyBigPictureKeyHintUses$k') ?? 0,
    };
  }

  Future<void> saveBigPictureKeyHintUses(String key, int uses) async {
    final prefs = await _getPrefs();
    await prefs.setInt('$_keyBigPictureKeyHintUses$key', uses);
  }

  Future<void> resetBigPictureKeyHints() async {
    final prefs = await _getPrefs();
    for (final k in keyHintKeys) {
      await prefs.remove('$_keyBigPictureKeyHintUses$k');
    }
  }

  /// Phone remote: `wheel` (default) or `list` for the hold/double-tap verb picker.
  Future<String> getBluetoothRemoteHoldVerbUi() async {
    final prefs = await _getPrefs();
    final view =
        prefs.getString(_keyBluetoothRemoteHoldVerbUi)?.trim().toLowerCase();
    return view == 'list' ? 'list' : 'wheel';
  }

  Future<void> saveBluetoothRemoteHoldVerbUi(String ui) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyBluetoothRemoteHoldVerbUi,
      ui.trim().toLowerCase() == 'list' ? 'list' : 'wheel',
    );
  }

  Future<double> getBluetoothRemoteCaptionHeight() async {
    final prefs = await _getPrefs();
    var raw = prefs.getDouble(_keyBluetoothRemoteCaptionHeight);
    // 168 was the old default (before the compact caption box) — treat it as
    // unset so existing installs pick up the new, shorter default.
    if (raw == 168) raw = null;
    return (raw ?? bluetoothRemoteCaptionHeightDefault).clamp(
      bluetoothRemoteCaptionHeightMin,
      bluetoothRemoteCaptionHeightMax,
    );
  }

  Future<void> saveBluetoothRemoteCaptionHeight(double height) async {
    final prefs = await _getPrefs();
    final clamped = height.clamp(
      bluetoothRemoteCaptionHeightMin,
      bluetoothRemoteCaptionHeightMax,
    );
    await prefs.setDouble(_keyBluetoothRemoteCaptionHeight, clamped);
    _afterLocalPreferencesChanged();
  }

  /// When true (default), FTP uploads apply the profile’s rename template.
  Future<bool> getFileRenamingEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyFileRenamingEnabled) ?? true;
  }

  /// When photos are renamed: [renameWhenSave] renames the original file
  /// in the folder on its first save, [renameWhenFtp] renames only the FTP
  /// copy (default), [renameWhenBoth] does both (FTP renames the copy of
  /// any photo that was not renamed on save).
  static const renameWhenSave = 'save';
  static const renameWhenFtp = 'ftp';
  static const renameWhenBoth = 'both';

  Future<String> getRenameWhen() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keyRenameWhen);
    if (v == renameWhenSave || v == renameWhenFtp || v == renameWhenBoth) {
      return v!;
    }
    // Earlier builds stored a yes/no "rename on save".
    return (prefs.getBool(_keyRenameOnSave) ?? false)
        ? renameWhenSave
        : renameWhenFtp;
  }

  Future<void> saveRenameWhen(String when) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyRenameWhen, when);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// Files renamed in the folder on save, so FTP (in "both") does not
  /// rename them again. Newest last, capped.
  Future<Set<String>> getRenamedOnSavePaths() async {
    final prefs = await _getPrefs();
    return (prefs.getStringList(_keyRenamedOnSave) ?? const []).toSet();
  }

  Future<void> addRenamedOnSavePaths(Iterable<String> paths) async {
    final prefs = await _getPrefs();
    final list = prefs.getStringList(_keyRenamedOnSave) ?? <String>[];
    list.addAll(paths);
    final kept = list.length > 5000 ? list.sublist(list.length - 5000) : list;
    await prefs.setStringList(_keyRenamedOnSave, kept);
  }

  Future<void> saveFileRenamingEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyFileRenamingEnabled, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// When false, no app chimes play (individual sound toggles are ignored).
  Future<bool> getSoundsEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keySoundsEnabled) ?? true;
  }

  Future<void> saveSoundsEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keySoundsEnabled, enabled);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getFtpCompleteSoundEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyFtpCompleteSoundEnabled) ?? true;
  }

  Future<void> saveFtpCompleteSoundEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyFtpCompleteSoundEnabled, enabled);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getBurstDetectionSoundEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyBurstDetectionSoundEnabled) ?? true;
  }

  Future<void> saveBurstDetectionSoundEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyBurstDetectionSoundEnabled, enabled);
    _afterLocalPreferencesChanged();
  }

  /// Local copy played when an FTP batch finishes. Empty uses the built-in chime.
  Future<String?> getFtpCompleteSoundPath() async {
    final prefs = await _getPrefs();
    final path = prefs.getString(_keyFtpCompleteSoundPath)?.trim();
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) {
      return path;
    }
    final dir = await _ftpChimeDirectory();
    if (!p.isWithin(dir.path, file.absolute.path)) {
      await saveFtpCompleteSoundPath(file.path);
      return getFtpCompleteSoundPath();
    }
    return file.path;
  }

  Future<void> saveFtpCompleteSoundPath(String? path) async {
    final prefs = await _getPrefs();
    final dir = await _ftpChimeDirectory();
    final trimmed = path?.trim();
    final source = trimmed == null || trimmed.isEmpty ? null : File(trimmed);
    if (source == null || !source.existsSync()) {
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          if (entity is File) await entity.delete();
        }
      }
      await prefs.remove(_keyFtpCompleteSoundPath);
      _afterLocalPreferencesChanged();
      return;
    }

    final dest = File(p.join(dir.path, _ftpChimeFileName(source.path)));
    final sameFile =
        p.normalize(source.absolute.path) == p.normalize(dest.absolute.path);
    if (dir.existsSync()) {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        if (p.normalize(entity.absolute.path) ==
            p.normalize(dest.absolute.path)) {
          continue;
        }
        await entity.delete();
      }
    }
    if (!sameFile) await source.copy(dest.path);
    await prefs.setString(_keyFtpCompleteSoundPath, dest.path);
    _afterLocalPreferencesChanged();
  }

  Future<Directory> _ftpChimeDirectory() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'ftp_chime'));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  String _ftpChimeFileName(String sourcePath) {
    final base = p.basename(sourcePath).replaceAll(RegExp(r'[\\/]'), '');
    if (base.isEmpty || base == '.' || base == '..') return 'chime.wav';
    return base;
  }

  /// Workspace and loading background style: noir or plain. Falls
  /// back to the older plain on/off switch when no style was saved.
  static FfBackdropStyle _readBackgroundStyle(SharedPreferences prefs) {
    final name = prefs.getString(_keyBackgroundStyle);
    if (name != null) return FfBackdropStyle.fromName(name);
    return (prefs.getBool(_keyPlainBackgrounds) ?? false)
        ? FfBackdropStyle.plain
        : FfBackdropStyle.noir;
  }

  Future<FfBackdropStyle> getBackgroundStyle() async =>
      _readBackgroundStyle(await _getPrefs());

  Future<void> saveBackgroundStyle(FfBackdropStyle style) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyBackgroundStyle, style.name);
    await prefs.setBool(_keyPlainBackgrounds, style == FfBackdropStyle.plain);
    ffBackdropStyle.value = style;
    _afterLocalPreferencesChanged();
  }

  /// Appearance: which loading animation Light mode shows.
  Future<void> saveLightLoader(FfLightLoader loader) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyLightLoader, loader.name);
    ffLightLoader.value = loader;
    _afterLocalPreferencesChanged();
  }

  /// Appearance: new caption text types in letter by letter.
  Future<bool> getCaptionTypewriter() async =>
      (await _getPrefs()).getBool(_keyCaptionTypewriter) ?? true;

  Future<void> saveCaptionTypewriter(bool on) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyCaptionTypewriter, on);
    ffCaptionTypewriter.value = on;
    _afterLocalPreferencesChanged();
  }

  /// Appearance: dark, light or follow the system.
  Future<FfThemeMode> getThemeMode() async =>
      FfThemeMode.fromName((await _getPrefs()).getString(_keyThemeMode));

  Future<void> saveThemeMode(FfThemeMode mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyThemeMode, mode.name);
    ffThemeMode.value = mode;
    _afterLocalPreferencesChanged();
  }

  /// When true, the caption Firebar is hidden.
  Future<bool> getHideFirebar() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyHideFirebar) ?? false;
  }

  Future<void> saveHideFirebar(bool hidden) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyHideFirebar, hidden);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  /// When true (default in beta), crash / error reports may be sent.
  /// Product usage analytics (sessions, captions saved, FTP sends) for
  /// signed-in users. On by default; users can opt out in Preferences.
  Future<bool> getShareUsageStats() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyShareUsageStats) ?? true;
  }

  Future<void> saveShareUsageStats(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyShareUsageStats, enabled);
    _afterLocalPreferencesChanged();
  }

  /// True once the user has seen and confirmed the first-launch privacy
  /// choices (crash reports + usage stats). Per device, not cloud-synced.
  Future<bool> getPrivacyChoiceConfirmed() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyPrivacyChoiceConfirmed) ?? false;
  }

  Future<void> savePrivacyChoiceConfirmed(bool confirmed) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyPrivacyChoiceConfirmed, confirmed);
  }

  Future<bool> getSendCrashReports() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keySendCrashReports) ?? true;
  }

  Future<void> saveSendCrashReports(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keySendCrashReports, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  Future<bool> getAutoAdvanceTabs() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyAutoAdvanceTabs) ?? true;
  }

  Future<void> saveAutoAdvanceTabs(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyAutoAdvanceTabs, enabled);
    _afterLocalPreferencesChanged();
  }

  Future<IptcApplyMode> getIptcApplyMode() async {
    final prefs = await _getPrefs();
    if (!prefs.containsKey(_keyIptcApplyMode)) {
      final onImport = prefs.getBool(_keyApplyIptcOnImport);
      final onSave = prefs.getBool(_keyApplyIptcOnSave);
      final legacy = prefs.getBool(_legacyApplyPresetToAllImages);

      IptcApplyMode mode;
      if (onSave == true && onImport != true) {
        mode = IptcApplyMode.onSave;
      } else if (onImport == true || legacy == true) {
        mode = IptcApplyMode.onImport;
      } else if (onImport == false && onSave == false) {
        mode = IptcApplyMode.none;
      } else {
        mode = IptcApplyMode.none;
      }

      await prefs.setString(_keyIptcApplyMode, mode.storageValue);
      return mode;
    }
    return IptcApplyMode.fromStorage(prefs.getString(_keyIptcApplyMode));
  }

  Future<void> saveIptcApplyMode(IptcApplyMode mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyIptcApplyMode, mode.storageValue);
  }

  Future<bool> getIptcAppliedElsewhere() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyIptcAppliedElsewhere) ?? false;
  }

  Future<void> saveIptcAppliedElsewhere(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyIptcAppliedElsewhere, enabled);
  }

  Future<bool> getIptcFillGapsOnly() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyIptcFillGapsOnly) ?? false;
  }

  Future<void> saveIptcFillGapsOnly(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyIptcFillGapsOnly, enabled);
  }

  Future<IptcOnLoadListMode> getIptcOnLoadListMode() async {
    final prefs = await _getPrefs();
    return IptcOnLoadListMode.fromStorage(
      prefs.getString(_keyIptcOnLoadListMode),
    );
  }

  Future<void> saveIptcOnLoadListMode(IptcOnLoadListMode mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyIptcOnLoadListMode, mode.storageValue);
  }

  /// Last [package_info_plus] build number the user saw update notes for (0 = never).
  Future<int> getLastAcknowledgedAppBuild() async {
    final prefs = await _getPrefs();
    return prefs.getInt(_keyLastAcknowledgedAppBuild) ?? 0;
  }

  Future<void> setLastAcknowledgedAppBuild(int buildNumber) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyLastAcknowledgedAppBuild, buildNumber);
  }

  /// Bumped when keywords/personality visibility toggles — caption UI listens to reflow.
  final ValueNotifier<int> captionFieldVisibilityRevision =
      ValueNotifier<int>(0);

  void _notifyCaptionFieldVisibilityChanged() {
    captionFieldVisibilityRevision.value =
        captionFieldVisibilityRevision.value + 1;
  }

  Future<bool> getShowHeadlineField() async {
    return false;
  }

  Future<void> saveShowHeadlineField(bool show) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyShowHeadlineField, false);
    _notifyCaptionFieldVisibilityChanged();
  }

  Future<bool> getShowKeywordsField() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyShowKeywordsField) ?? false;
  }

  Future<void> saveShowKeywordsField(bool show) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyShowKeywordsField, show);
    final active =
        CaptionTemplate.tryDecode(prefs.getString(_keyCaptionTemplateJson));
    if (active != null && active.showKeywordsField != show) {
      await prefs.setString(
        _keyCaptionTemplateJson,
        active.copyWith(showKeywordsField: show).encode(),
      );
    }
    _notifyCaptionFieldVisibilityChanged();
  }

  Future<bool> getShowPersonalityField() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyShowPersonalityField) ?? true;
  }

  Future<void> saveShowPersonalityField(bool show) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyShowPersonalityField, show);
    final active =
        CaptionTemplate.tryDecode(prefs.getString(_keyCaptionTemplateJson));
    if (active != null && active.showPersonalityField != show) {
      await prefs.setString(
        _keyCaptionTemplateJson,
        active.copyWith(showPersonalityField: show).encode(),
      );
    }
    _notifyCaptionFieldVisibilityChanged();
  }

  /// Immediate read after [getInstance]; matches on-disk values right after each
  /// `saveShow*Field` call (avoids async lag when [captionFieldVisibilityRevision] fires).
  bool get captionFieldHeadlineVisibleSync => false;
  bool get captionFieldKeywordsVisibleSync =>
      _prefs?.getBool(_keyShowKeywordsField) ?? false;
  bool get captionFieldPersonalityVisibleSync =>
      _prefs?.getBool(_keyShowPersonalityField) ?? true;

  Future<bool> getShowKeyboardFireShortcutsHelp() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyShowKeyboardFireShortcutsHelp) ?? true;
  }

  Future<void> saveShowKeyboardFireShortcutsHelp(bool show) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyShowKeyboardFireShortcutsHelp, show);
  }

  /// Returns saved keyword shortcuts as a list of maps with 'label' (String)
  /// and 'keywords' (List<String>). Returns empty list when nothing is saved
  /// (caller should fall back to built-in defaults).
  Future<List<Map<String, dynamic>>> getKeywordShortcuts() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyKeywordShortcuts);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List;
      return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveKeywordShortcuts(
      List<Map<String, dynamic>> shortcuts) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyKeywordShortcuts, jsonEncode(shortcuts));
  }

  bool get showKeyboardFireShortcutsHelpSync =>
      _prefs?.getBool(_keyShowKeyboardFireShortcutsHelp) ?? true;

  // Category Order Preferences (sport-specific)
  Future<List<String>> getCategoryOrder({String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getCategoryOrderKey(sport);
    final orderJson = prefs.getString(key);
    if (orderJson != null) {
      try {
        final List<dynamic> orderList = json.decode(orderJson);
        final order = orderList.cast<String>();
        print('DEBUG: Loaded category order for ' +
            sport +
            ': ' +
            order.toString() +
            ' (key=' +
            key +
            ')');
        return order;
      } catch (e) {
        print(
            'Error parsing category order for ' + sport + ': ' + e.toString());
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['categoryOrder'] != null) {
      try {
        final order =
            List<String>.from(sportDefault['categoryOrder'] as List<dynamic>);
        if (order.isNotEmpty) return order;
      } catch (_) {}
    }
    // Return sport-specific default order if not found or error
    final List<String> defaultOrder;
    switch (sport.toLowerCase()) {
      case 'hockey':
        defaultOrder = [
          'Offense',
          'Defense',
          'Goalie',
          'Non Game-Action',
          'Favorites',
        ];
        break;
      case 'soccer':
        defaultOrder = [
          'Offense',
          'Defense',
          'Goalkeeper',
          'Set Pieces',
          'Non Game-Action',
          'Reactions',
          'Favorites',
        ];
        break;
      case 'baseball':
      default:
        defaultOrder = [
          'Offense',
          'Defense',
          'Pitching',
          'Running',
          'Reactions',
          'Non Game-Action',
          'Favorites',
        ];
        break;
    }
    print('DEBUG: No saved category order for ' +
        sport +
        '; using default ' +
        defaultOrder.toString() +
        ' (key=' +
        key +
        ')');
    return defaultOrder;
  }

  Future<void> saveCategoryOrder(List<String> order,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getCategoryOrderKey(sport);
    await prefs.setString(key, json.encode(order));
    print('DEBUG: Saved category order for ' +
        sport +
        ': ' +
        order.toString() +
        ' (key=' +
        key +
        ')');
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  // Current sport
  Future<void> saveCurrentSport(String sport) async {
    final prefs = await _getPrefs();
    final normalized = sport.toLowerCase().trim();
    await prefs.setString(_keyCurrentSport, normalized);

    // Built-in wires refresh from admin Structure masters (no league-phrase
    // overlay). Custom / named styles keep their authored free-text.
    final active =
        CaptionTemplate.tryDecode(prefs.getString(_keyCaptionTemplateJson));
    if (active != null && !active.isUserAuthoredCaptionStyle) {
      final admin = AppDefaultsFirestoreService.mergedCaptionWireDefaults(
        sport: normalized,
      )[active.wireStyle];
      final updated = admin == null
          ? active.stripGameIdentifierForWireMaster()
          : admin.stripGameIdentifierForWireMaster().copyWith(
                wireStyle: active.wireStyle,
                includeTimingPhrase: active.includeTimingPhrase,
                showKeywordsField: active.showKeywordsField,
                showPersonalityField: active.showPersonalityField,
              );
      if (updated.encode() != active.encode()) {
        await prefs.setString(_keyCaptionTemplateJson, updated.encode());
      }
    }
    _afterLocalPreferencesChanged();
  }

  /// Local per-wire-per-sport game identifier map (wire name → sport → text).
  Future<Map<String, Map<String, String>>>
      getGameIdentifierByWireAndSport() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyGameIdentifierByWireAndSportJson);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      final out = <String, Map<String, String>>{};
      decoded.forEach((wireKey, sportMap) {
        if (sportMap is! Map) return;
        final bySport = <String, String>{};
        sportMap.forEach((sportKey, value) {
          final text = value?.toString().trim() ?? '';
          if (text.isNotEmpty) {
            bySport[sportKey.toString().toLowerCase().trim()] = text;
          }
        });
        if (bySport.isNotEmpty) out[wireKey.toString()] = bySport;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveGameIdentifierByWireAndSport(
    Map<String, Map<String, String>> map,
  ) async {
    final prefs = await _getPrefs();
    if (map.isEmpty) {
      await prefs.remove(_keyGameIdentifierByWireAndSportJson);
      _markUserTypedAppDefaultAdjustments();
      _afterLocalPreferencesChanged();
      return;
    }
    await prefs.setString(
      _keyGameIdentifierByWireAndSportJson,
      json.encode(map),
    );
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> setGameIdentifierForWireAndSport(
    WireStyle wire,
    String sport,
    String text,
  ) async {
    final map = await getGameIdentifierByWireAndSport();
    final bySport = Map<String, String>.from(map[wire.name] ?? {});
    final normalizedSport = sport.toLowerCase().trim();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      bySport.remove(normalizedSport);
    } else {
      bySport[normalizedSport] = trimmed;
    }
    if (bySport.isEmpty) {
      map.remove(wire.name);
    } else {
      map[wire.name] = bySport;
    }
    await saveGameIdentifierByWireAndSport(map);
  }

  /// Local overlay → Firebase catalog. Factory league phrases are no longer
  /// used — Structure free-text is the source of truth.
  Future<String> resolveGameIdentifierText(
    WireStyle wire,
    String sport,
  ) async {
    final normalizedSport = sport.toLowerCase().trim();
    final local = await getGameIdentifierByWireAndSport();
    final fromLocal = local[wire.name]?[normalizedSport]?.trim();
    if (fromLocal != null &&
        fromLocal.isNotEmpty &&
        !kKnownGameIdentifierDefaults.contains(fromLocal)) {
      return fromLocal;
    }
    final fromCatalog =
        await AppDefaultsFirestoreService.resolveGameIdentifierText(
      wire,
      normalizedSport,
    );
    if (fromCatalog.isNotEmpty &&
        !kKnownGameIdentifierDefaults.contains(fromCatalog)) {
      return fromCatalog;
    }
    return '';
  }

  Future<CaptionTemplate> applyGameIdentifierForSport(
    CaptionTemplate template,
    WireStyle wire,
    String sport,
  ) async {
    // Named / Custom styles keep authored Structure free-text as-is.
    if (template.isUserAuthoredCaptionStyle) {
      return CaptionTemplate.withSportGameIdentifierDefault(
        template,
        sport,
        replaceKnownDefaults: false,
      );
    }
    // Built-in wires: never inject league phrases; strip any leftover defaults.
    return template.stripGameIdentifierForWireMaster();
  }

  Future<String> getCurrentSport() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyCurrentSport) ?? 'baseball';
  }

  /// Last sport the user picked, or null if they have never chosen one.
  /// Unlike [getCurrentSport], this does not fall back to baseball.
  Future<String?> getLastSelectedSport() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCurrentSport)?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  // Helper to get sport-specific key
  String _getSportSpecificKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyFavoriteVerbsBaseball;
      default:
        return '${_keyFavoriteVerbs}_${sport.toLowerCase()}';
    }
  }

  // Helper for category order key per sport
  String _getCategoryOrderKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyCategoryOrderBaseball;
      default:
        return '${_keyCategoryOrder}_${sport.toLowerCase()}';
    }
  }

  String _getVerbOrderKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyVerbOrderBaseball;
      default:
        return 'verb_order_${sport.toLowerCase()}';
    }
  }

  /// Saved verb order per category for [sport]. Empty map if none.
  Future<Map<String, List<String>>> getVerbOrder(
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_getVerbOrderKey(sport));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = json.decode(raw) as Map<String, dynamic>;
        return decoded.map(
          (k, v) => MapEntry(k, List<String>.from(v as List<dynamic>)),
        );
      } catch (_) {}
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['verbOrder'] is Map) {
      try {
        final vo = sportDefault['verbOrder'] as Map<String, dynamic>;
        return vo.map(
          (k, v) => MapEntry(k, List<String>.from(v as List<dynamic>)),
        );
      } catch (_) {}
    }
    return {};
  }

  Future<void> saveVerbOrder(
    Map<String, List<String>> order, {
    String sport = 'baseball',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbOrderKey(sport);
    if (order.isEmpty) {
      await prefs.remove(key);
      _markUserTypedAppDefaultAdjustments();
      _afterLocalPreferencesChanged();
      return;
    }
    await prefs.setString(key, json.encode(order));
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  // Per-sport default (e.g. "Set as default for Baseball") — used when user has no saved prefs for that sport
  String _getSportDefaultKey(String sport) =>
      '$_keySportDefaultPrefix${sport.toLowerCase()}';

  Future<Map<String, dynamic>?> getSportDefault(String sport) async {
    final fromAppDefaults =
        await AppDefaultsFirestoreService.getCachedSportVerbSettings(sport);
    if (fromAppDefaults != null && fromAppDefaults.isNotEmpty) {
      return fromAppDefaults;
    }
    return getStoredSportDefault(sport);
  }

  /// This device's saved sport catalog. Unlike [getSportDefault], this does
  /// not substitute the published app-default catalog.
  Future<Map<String, dynamic>?> getStoredSportDefault(String sport) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_getSportDefaultKey(sport));
    if (raw == null) return null;
    try {
      return json.decode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasExplicitDeletedVerbs({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    return prefs.containsKey(_getDeletedVerbsKey(sport));
  }

  Future<bool> hasSportDefault(String sport) async {
    final prefs = await _getPrefs();
    return prefs.containsKey(_getSportDefaultKey(sport));
  }

  Future<void> setSportDefault(String sport, Map<String, dynamic> data) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _getSportDefaultKey(sport),
      json.encode(VerbDefaultsBundle.withoutFavoriteVerbs(data)),
    );
  }

  Future<void> clearSportDefault(String sport) async {
    final prefs = await _getPrefs();
    await prefs.remove(_getSportDefaultKey(sport));
  }

  // Helper for custom verb wordings key per sport
  String _getCustomVerbWordingsKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyCustomVerbWordingsBaseball;
      default:
        return '${_keyCustomVerbWordings}_${sport.toLowerCase()}';
    }
  }

  // Favorite Verbs Preferences (sport-specific, user-chosen only — no defaults)
  Future<Set<String>> getFavoriteVerbs({String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getSportSpecificKey(sport);
    final verbsJson = prefs.getString(key);
    if (verbsJson != null) {
      try {
        final List<dynamic> verbsList = json.decode(verbsJson);
        return verbsList.cast<String>().toSet();
      } catch (e) {
        print('Error parsing favorite verbs for $sport: $e');
      }
    }
    return <String>{};
  }

  Future<void> saveFavoriteVerbs(Set<String> verbs,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getSportSpecificKey(sport);
    await prefs.setString(key, json.encode(verbs.toList()));
    _afterLocalPreferencesChanged();
  }

  String _getQuickVerbsKey(String sport) =>
      '${_keyQuickVerbs}_${sport.toLowerCase()}';

  /// Ordered quick-use verb keys for [sport] (newest first, max 12).
  Future<List<String>> getQuickVerbs({String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_getQuickVerbsKey(sport));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = json.decode(raw);
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item.toString().trim().isNotEmpty) item.toString().trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveQuickVerbs(
    List<String> keys, {
    String sport = 'baseball',
  }) async {
    final prefs = await _getPrefs();
    final cleaned = <String>[];
    final seen = <String>{};
    for (final key in keys) {
      final trimmed = key.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      cleaned.add(trimmed);
      if (cleaned.length >= 12) break;
    }
    await prefs.setString(_getQuickVerbsKey(sport), json.encode(cleaned));
    _afterLocalPreferencesChanged();
  }

  String _getWheelCategoriesKey(String sport) =>
      '${_keyWheelCategories}_${sport.toLowerCase()}';

  /// Ordered verb-wheel categories for [sport] (max 6). Empty → caller uses defaults.
  Future<List<Map<String, dynamic>>> getWheelCategories({
    String sport = 'baseball',
  }) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_getWheelCategoriesKey(sport));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = json.decode(raw);
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map<String, dynamic>)
            item
          else if (item is Map)
            Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveWheelCategories(
    List<Map<String, dynamic>> categories, {
    String sport = 'baseball',
  }) async {
    final prefs = await _getPrefs();
    final cleaned = categories.take(6).toList(growable: false);
    await prefs.setString(
      _getWheelCategoriesKey(sport),
      json.encode(cleaned),
    );
    _afterLocalPreferencesChanged();
  }

  // Favorite Players Preferences (sport-specific, user-chosen — syncs like verbs)
  Future<Set<String>> getFavoritePlayers({String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getFavoritePlayersKey(sport);
    final playersJson = prefs.getString(key);
    if (playersJson != null) {
      try {
        final List<dynamic> playersList = json.decode(playersJson);
        return playersList.cast<String>().toSet();
      } catch (e) {
        print('Error parsing favorite players for $sport: $e');
      }
    }
    return <String>{};
  }

  Future<void> saveFavoritePlayers(Set<String> players,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getFavoritePlayersKey(sport);
    await prefs.setString(key, json.encode(players.toList()));
    _afterLocalPreferencesChanged();
  }

  String _getFavoritePlayersKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyFavoritePlayersBaseball;
      default:
        return '${_keyFavoritePlayers}_${sport.toLowerCase()}';
    }
  }

  // Favorite Teams Preferences (sport-specific)
  Future<Set<String>> getFavoriteTeams({String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getFavoriteTeamsKey(sport);
    final teamsJson = prefs.getString(key);
    if (teamsJson != null) {
      try {
        final List<dynamic> teamsList = json.decode(teamsJson);
        return teamsList.cast<String>().toSet();
      } catch (e) {
        print('Error parsing favorite teams for $sport: $e');
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['favoriteTeams'] != null) {
      try {
        return Set<String>.from(sportDefault['favoriteTeams'] as List<dynamic>);
      } catch (_) {}
    }
    return <String>{};
  }

  Future<void> saveFavoriteTeams(Set<String> teams,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getFavoriteTeamsKey(sport);
    await prefs.setString(key, json.encode(teams.toList()));
    _afterLocalPreferencesChanged();
  }

  // Helper for favorite teams key per sport
  String _getFavoriteTeamsKey(String sport) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return _keyFavoriteTeamsBaseball;
      default:
        return '${_keyFavoriteTeams}_${sport.toLowerCase()}';
    }
  }

  // FTP Profiles Preferences
  /// Loads FTP profiles and merges Keychain-backed passwords.
  ///
  /// Migrates any legacy plaintext `password` fields out of SharedPreferences
  /// into [FtpCredentialStore] on first read.
  Future<Map<String, Map<String, dynamic>>> getFtpProfiles() async {
    final prefs = await _getPrefs();
    final profilesJson = prefs.getString(_keyFtpProfiles);
    if (profilesJson == null) {
      return <String, Map<String, dynamic>>{};
    }
    try {
      final Map<String, dynamic> profilesMap = json.decode(profilesJson);
      final profiles = profilesMap
          .map((key, value) => MapEntry(key, Map<String, dynamic>.from(value)));
      return await _hydrateFtpPasswords(profiles, persistMigration: true);
    } catch (e) {
      print('Error parsing FTP profiles: $e');
      return <String, Map<String, dynamic>>{};
    }
  }

  /// Profiles as stored for cloud sync — passwords omitted.
  Future<Map<String, Map<String, dynamic>>> getFtpProfilesForSync() async {
    final profiles = await getFtpProfiles();
    return FtpCredentialStore.stripPasswords(profiles);
  }

  Future<void> saveFtpProfiles(
      Map<String, Map<String, dynamic>> profiles) async {
    final prefs = await _getPrefs();
    final store = FtpCredentialStore.instance;
    // Passwords stay in SharedPreferences until the keychain read-back matches.
    final storedInKeychain = <String>{};
    for (final entry in profiles.entries) {
      final password = entry.value['password']?.toString();
      if (password == null) continue;
      if (password.isEmpty) {
        await store.deletePassword(entry.key);
        storedInKeychain.add(entry.key);
        continue;
      }
      try {
        await store.writePassword(entry.key, password);
        storedInKeychain.add(entry.key);
      } catch (e) {
        debugPrint('[Ftp] kept password in prefs for "${entry.key}": $e');
      }
    }
    await store.retainOnly(profiles.keys);
    ftpPasswordsOutsideKeychain.value = {
      for (final entry in profiles.entries)
        if (!storedInKeychain.contains(entry.key) &&
            (entry.value['password']?.toString() ?? '').isNotEmpty)
          entry.key,
    };
    final toStore = profiles.map((name, data) {
      final copy = Map<String, dynamic>.from(data);
      if (storedInKeychain.contains(name)) copy.remove('password');
      return MapEntry(name, copy);
    });
    await prefs.setString(_keyFtpProfiles, json.encode(toStore));
    _afterLocalPreferencesChanged();
    ftpProfilesRevision.value++;
  }

  /// Merge cloud FTP profiles without clobbering local Keychain passwords.
  Future<void> applyFtpProfilesFromSync(
    Map<String, Map<String, dynamic>> cloudProfiles,
  ) async {
    final local = await getFtpProfiles();
    final merged = FtpCredentialStore.mergeProfiles(
      local: local,
      cloud: cloudProfiles,
    );
    await saveFtpProfiles(merged);
  }

  Future<Map<String, Map<String, dynamic>>> _hydrateFtpPasswords(
    Map<String, Map<String, dynamic>> profiles, {
    required bool persistMigration,
  }) async {
    final store = FtpCredentialStore.instance;
    var migratedPlaintext = false;
    final hydrated = <String, Map<String, dynamic>>{};
    // Only these profiles are safe to drop from SharedPreferences. A password
    // that is not yet readable from the login keychain stays in prefs.
    final confirmedInKeychain = <String>{};

    for (final entry in profiles.entries) {
      final name = entry.key;
      final data = Map<String, dynamic>.from(entry.value);
      final plaintext = data['password']?.toString();
      String? secured;
      try {
        secured = await store.readPassword(name);
      } catch (e) {
        debugPrint('[Ftp] keychain read failed for "$name": $e');
      }

      if (secured != null && secured.isNotEmpty) {
        data['password'] = secured;
        confirmedInKeychain.add(name);
        if (plaintext != null) migratedPlaintext = true;
      } else if (plaintext != null && plaintext.isNotEmpty) {
        // Keep the prefs copy until a later launch can read it back. The
        // macOS data-protection keychain used by 2.0.67–2.0.69 did not
        // survive the next update, and stripping on the write launch lost
        // the only copy.
        data['password'] = plaintext;
        try {
          await store.writePassword(name, plaintext);
        } catch (e) {
          debugPrint('[Ftp] keychain write failed for "$name": $e');
        }
      } else {
        data.remove('password');
        if (plaintext != null) migratedPlaintext = true;
      }
      hydrated[name] = data;
    }

    if (persistMigration && migratedPlaintext) {
      final prefs = await _getPrefs();
      final toStore = hydrated.map((name, data) {
        final copy = Map<String, dynamic>.from(data);
        if (confirmedInKeychain.contains(name)) copy.remove('password');
        return MapEntry(name, copy);
      });
      await prefs.setString(_keyFtpProfiles, json.encode(toStore));
    }
    ftpPasswordsOutsideKeychain.value = {
      for (final entry in hydrated.entries)
        if (!confirmedInKeychain.contains(entry.key) &&
            (entry.value['password']?.toString() ?? '').isNotEmpty)
          entry.key,
    };
    return hydrated;
  }

  // Current FTP Profile
  Future<String?> getCurrentFtpProfile() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyCurrentFtpProfile);
  }

  Future<void> saveCurrentFtpProfile(String? profileName) async {
    final prefs = await _getPrefs();
    if (profileName != null) {
      await prefs.setString(_keyCurrentFtpProfile, profileName);
    } else {
      await prefs.remove(_keyCurrentFtpProfile);
    }
    _afterLocalPreferencesChanged();
    ftpProfilesRevision.value++;
  }

  /// Zero-pad width for the app-wide `{n}` number sequence (1–8).
  Future<int> getNumberSequenceDigits() async {
    final prefs = await _getPrefs();
    final raw = prefs.getInt(_keyNumberSequenceDigits);
    if (raw == null) return numberSequenceDigitsDefault;
    return raw.clamp(numberSequenceDigitsMin, numberSequenceDigitsMax);
  }

  Future<void> saveNumberSequenceDigits(int digits) async {
    final prefs = await _getPrefs();
    final clamped =
        digits.clamp(numberSequenceDigitsMin, numberSequenceDigitsMax);
    await prefs.setInt(_keyNumberSequenceDigits, clamped);
    _afterLocalPreferencesChanged();
  }

  /// Next integer used when `{n}` is resolved without IPTC digits.
  /// Starts at 1 for a new session (`0001` with default digit width).
  Future<int> getNumberSequenceNext() async {
    final prefs = await _getPrefs();
    final raw = prefs.getInt(_keyNumberSequenceNext);
    if (raw == null || raw < 1) return 1;
    return raw;
  }

  Future<void> saveNumberSequenceNext(int next) async {
    final prefs = await _getPrefs();
    final safe = next < 1 ? 1 : next;
    await prefs.setInt(_keyNumberSequenceNext, safe);
    _afterLocalPreferencesChanged();
  }

  /// Preferred `{initials}` when serial-number bylines is off.
  /// Empty means derive from Creator (first letter of each name).
  Future<String> getRenameInitials() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyRenameInitials)?.trim() ?? '';
  }

  Future<void> saveRenameInitials(String initials) async {
    final prefs = await _getPrefs();
    final trimmed = initials.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(_keyRenameInitials);
    } else {
      await prefs.setString(_keyRenameInitials, trimmed);
    }
    _afterLocalPreferencesChanged();
  }

  /// Photographer name for caption preview / bylines.
  Future<String> getPhotographerName() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyPhotographerName)?.trim() ?? '';
  }

  Future<void> savePhotographerName(String name) async {
    final prefs = await _getPrefs();
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(_keyPhotographerName);
    } else {
      await prefs.setString(_keyPhotographerName, trimmed);
    }
    _afterLocalPreferencesChanged();
  }

  // Firebar Position Preference
  Future<bool> getPlaceFirebarOnRight() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyPlaceFirebarOnRight) ?? true;
  }

  Future<void> savePlaceFirebarOnRight(bool placeOnRight) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyPlaceFirebarOnRight, placeOnRight);
    _afterLocalPreferencesChanged();
  }

  // Last Saved Metadata
  Future<Map<String, dynamic>?> getLastSavedMetadata() async {
    final prefs = await _getPrefs();
    final metadataJson = prefs.getString(_keyLastSavedMetadata);
    if (metadataJson != null) {
      try {
        final Map<String, dynamic> metadata = json.decode(metadataJson);
        return metadata;
      } catch (e) {
        print('Error parsing last saved metadata: $e');
      }
    }
    return null;
  }

  Future<void> saveLastSavedMetadata(Map<String, dynamic>? metadata) async {
    final prefs = await _getPrefs();
    if (metadata != null) {
      await prefs.setString(_keyLastSavedMetadata, json.encode(metadata));
    } else {
      await prefs.remove(_keyLastSavedMetadata);
    }
  }

  // Custom Verb Wordings (per sport)
  Future<Map<String, String>> getCustomVerbWordings(
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getCustomVerbWordingsKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString != null) {
      try {
        final Map<String, dynamic> decoded = json.decode(jsonString);
        return _withoutHockeyAnimalWordings(
          sport,
          decoded.map((k, v) => MapEntry(k, v.toString())),
        );
      } catch (e) {
        print('Error parsing custom verb wordings for ' +
            sport +
            ': ' +
            e.toString());
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['customVerbWordings'] != null) {
      try {
        final m = sportDefault['customVerbWordings'] as Map<String, dynamic>;
        return _withoutHockeyAnimalWordings(
          sport,
          m.map((k, v) => MapEntry(k, v.toString())),
        );
      } catch (_) {}
    }
    return <String, String>{};
  }

  Future<void> saveCustomVerbWording(String verb, String wording,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getCustomVerbWordingsKey(sport);
    final existing = await getCustomVerbWordings(sport: sport);
    existing[verb] = wording;
    await prefs.setString(key, json.encode(existing));
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> removeCustomVerbWording(String verb,
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    final key = _getCustomVerbWordingsKey(sport);
    final existing = await getCustomVerbWordings(sport: sport);
    existing.remove(verb);
    if (existing.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(existing));
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  // Serial Number Bylines Preference
  Future<bool> getSerialNumberBylines() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keySerialNumberBylines) ?? false;
  }

  Future<void> saveSerialNumberBylines(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keySerialNumberBylines, enabled);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  Future<bool> getApplyVerbKeywords() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyApplyVerbKeywords) ?? true;
  }

  Future<void> saveApplyVerbKeywords(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyApplyVerbKeywords, enabled);
  }

  Future<bool> getApplyPlayerNamesToKeywords() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyApplyPlayerNamesToKeywords) ?? true;
  }

  Future<void> saveApplyPlayerNamesToKeywords(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyApplyPlayerNamesToKeywords, enabled);
  }

  // Resolution Warning Threshold Preference
  Future<int> getResolutionWarningThreshold() async {
    final prefs = await _getPrefs();
    return prefs.getInt(_keyResolutionWarningThreshold) ?? 3000;
  }

  Future<void> saveResolutionWarningThreshold(int threshold) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyResolutionWarningThreshold, threshold);
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  // Save JPEG Quality Preference (edited-photo bake)
  static int clampSaveJpegQuality(int quality) =>
      quality.clamp(saveJpegQualityMin, saveJpegQualityMax);

  static String saveJpegQualityLabel(int quality) {
    final q = clampSaveJpegQuality(quality);
    for (final preset in saveJpegQualityPresets) {
      if (preset.quality == q) return preset.label;
    }
    return '$q';
  }

  /// Nearest preset when [quality] is a custom value (for dropdown selection).
  static int nearestSaveJpegQualityPreset(int quality) {
    final q = clampSaveJpegQuality(quality);
    var best = saveJpegQualityPresets.first.quality;
    var bestDist = (best - q).abs();
    for (final preset in saveJpegQualityPresets) {
      final dist = (preset.quality - q).abs();
      if (dist < bestDist) {
        best = preset.quality;
        bestDist = dist;
      }
    }
    return best;
  }

  Future<int> getSaveJpegQuality() async {
    final prefs = await _getPrefs();
    final raw = prefs.getInt(_keySaveJpegQuality);
    if (raw == null) return saveJpegQualityDefault;
    return clampSaveJpegQuality(raw);
  }

  Future<void> saveSaveJpegQuality(int quality) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keySaveJpegQuality, clampSaveJpegQuality(quality));
    applicationModesRevision.value = applicationModesRevision.value + 1;
    _afterLocalPreferencesChanged();
  }

  // Photoshop Path Preference
  Future<String?> getPhotoshopPath() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyPhotoshopPath);
  }

  Future<void> savePhotoshopPath(String? path) async {
    final prefs = await _getPrefs();
    if (path != null && path.isNotEmpty) {
      await prefs.setString(_keyPhotoshopPath, path);
    } else {
      await prefs.remove(_keyPhotoshopPath);
    }
    _afterLocalPreferencesChanged();
  }

  // Current Layout Preference
  Future<String> getCurrentLayout() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyCurrentLayout) ?? 'player_popup_board';
  }

  Future<void> saveCurrentLayout(String layout) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyCurrentLayout, layout);
  }

  /// Caption entry: 'keyboard_fire' (default) or 'classic'.
  Future<String> getCaptionEntryMode() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyCaptionEntryMode) ?? 'keyboard_fire';
  }

  Future<void> saveCaptionEntryMode(String mode) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyCaptionEntryMode, mode);
    _afterLocalPreferencesChanged();
  }

  // Custom Verbs (user-created verbs)
  String _getCustomVerbsKey(String sport) {
    return '${_keyCustomVerbs}_${sport.toLowerCase()}';
  }

  /// True when this device has saved a customVerbs list for [sport]
  /// (including an intentional empty list after deleting the last custom).
  Future<bool> hasLocalCustomVerbs({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    return prefs.containsKey(_getCustomVerbsKey(sport));
  }

  Future<List<Map<String, dynamic>>> getCustomVerbs(
      {String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final key = _getCustomVerbsKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString != null) {
      try {
        final List<dynamic> decoded = json.decode(jsonString);
        return _withoutHockeyAnimalVerbs(
          sport,
          decoded.map((e) => Map<String, dynamic>.from(e)).toList(),
        );
      } catch (e) {
        print('Error parsing custom verbs for $sport: $e');
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['customVerbs'] != null) {
      try {
        return _withoutHockeyAnimalVerbs(
          sport,
          (sportDefault['customVerbs'] as List<dynamic>)
              .map((e) => Map<String, dynamic>.from(e as Map<String, dynamic>))
              .toList(),
        );
      } catch (_) {}
    }
    return [];
  }

  Future<void> saveCustomVerbs(List<Map<String, dynamic>> verbs,
      {String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final key = _getCustomVerbsKey(sport);
    await prefs.setString(key, json.encode(verbs));
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> addCustomVerb(Map<String, dynamic> verb,
      {String sport = 'hockey'}) async {
    final verbs = await getCustomVerbs(sport: sport);
    verbs.add(verb);
    await saveCustomVerbs(verbs, sport: sport);
  }

  Future<void> removeCustomVerb(String verbPhrase,
      {String sport = 'hockey'}) async {
    final verbs = await getCustomVerbs(sport: sport);
    verbs.removeWhere((v) => v['verbPhrase'] == verbPhrase);
    await saveCustomVerbs(verbs, sport: sport);
  }

  // Verb Overrides (modifications to built-in verbs)
  String _getVerbOverridesKey(String sport) {
    return '${_keyVerbOverrides}_${sport.toLowerCase()}';
  }

  Future<Map<String, Map<String, dynamic>>> getVerbOverrides(
      {String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final key = _getVerbOverridesKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString != null) {
      try {
        final Map<String, dynamic> decoded = json.decode(jsonString);
        return decoded.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
      } catch (e) {
        print('Error parsing verb overrides for $sport: $e');
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['verbOverrides'] != null) {
      try {
        final m = sportDefault['verbOverrides'] as Map<String, dynamic>;
        return m.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
      } catch (_) {}
    }
    return {};
  }

  /// Local overrides only — never falls back to app-default sport catalogs.
  /// Mutating via [getVerbOverrides] can re-import poisoned phrase-key aliases
  /// after a key is cleared.
  Future<Map<String, Map<String, dynamic>>> _localVerbOverrides({
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbOverridesKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString == null) return {};
    try {
      final Map<String, dynamic> decoded = json.decode(jsonString);
      return decoded.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
    } catch (e) {
      print('Error parsing verb overrides for $sport: $e');
      return {};
    }
  }

  Future<void> saveVerbOverrides(
    Map<String, Map<String, dynamic>> overrides, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbOverridesKey(sport);
    if (overrides.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(overrides));
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> saveVerbOverride(
      String originalVerbPhrase, Map<String, dynamic> override,
      {String sport = 'hockey'}) async {
    final overrides = await _localVerbOverrides(sport: sport);
    overrides[originalVerbPhrase] = override;
    await saveVerbOverrides(overrides, sport: sport);
  }

  Future<void> removeVerbOverride(String originalVerbPhrase,
      {String sport = 'hockey'}) async {
    final overrides = await _localVerbOverrides(sport: sport);
    overrides.remove(originalVerbPhrase);
    await saveVerbOverrides(overrides, sport: sport);
  }

  String _getVerbCategoryOverridesKey(String sport) =>
      '${_keyVerbCategoryOverrides}_${sport.toLowerCase()}';

  Future<Map<String, String>> getVerbCategoryOverrides({
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_getVerbCategoryOverridesKey(sport));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      final out = <String, String>{};
      decoded.forEach((key, value) {
        final category = value?.toString().trim() ?? '';
        if (category.isEmpty) return;
        out[key.toString()] = category;
      });
      return out;
    } catch (e) {
      print('Error parsing verb category overrides for $sport: $e');
      return {};
    }
  }

  Future<void> saveVerbCategoryOverrides(
    Map<String, String> overrides, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbCategoryOverridesKey(sport);
    if (overrides.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(overrides));
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  String _verbAdminAckKey(String sport) =>
      'verb_admin_ack_${sport.toLowerCase().trim()}';

  /// Fingerprint of the published verb catalog the user already answered for.
  Future<String?> getVerbAdminAcknowledgement(String sport) async {
    final prefs = await _getPrefs();
    final value = prefs.getString(_verbAdminAckKey(sport));
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> saveVerbAdminAcknowledgement(
    String sport,
    String fingerprint,
  ) async {
    final prefs = await _getPrefs();
    await prefs.setString(_verbAdminAckKey(sport), fingerprint);
  }

  String _verbAdminSnapshotKey(String sport) =>
      'verb_admin_snapshot_${sport.toLowerCase().trim()}';

  /// Last published verb signatures the user already reviewed.
  Future<Map<String, String>?> getVerbAdminSnapshot(String sport) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_verbAdminSnapshotKey(sport));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return null;
      return decoded.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveVerbAdminSnapshot(
    String sport,
    Map<String, String> snapshot,
  ) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _verbAdminSnapshotKey(sport),
      json.encode(snapshot),
    );
  }

  /// Apply per-verb answers after an admin catalog publish.
  ///
  /// [takeAdmin] for an added verb puts it on the list. For a changed verb it
  /// replaces the personal copy with the published record. Otherwise an added
  /// admin verb is hidden, and a changed verb is left as the user saved it.
  Future<void> applyAdminVerbChoices({
    required String sport,
    required Map<String, dynamic> published,
    required List<AdminVerbChoice> choices,
  }) async {
    final normalized = sport.toLowerCase().trim();
    if (choices.isEmpty) return;
    final publishedCustoms = <String, Map<String, dynamic>>{};
    for (final raw in ((published['customVerbs'] as List?) ?? const [])) {
      if (raw is! Map) continue;
      final key = (raw['key'] ?? raw['label'] ?? '').toString().trim();
      if (key.isEmpty) continue;
      publishedCustoms[key] = Map<String, dynamic>.from(raw);
    }

    final overrides = await _localVerbOverrides(sport: normalized);
    final pins = await getVerbCategoryOverrides(sport: normalized);
    final hasCustoms = await hasLocalCustomVerbs(sport: normalized);
    final customs = hasCustoms
        ? await getCustomVerbs(sport: normalized)
        : <Map<String, dynamic>>[];
    final hidden = await hasExplicitDeletedVerbs(sport: normalized)
        ? await getDeletedVerbs(sport: normalized)
        : <String>{};
    var overridesChanged = false;
    var pinsChanged = false;
    var customsChanged = false;
    var hiddenChanged = false;

    for (final choice in choices) {
      final key = choice.key.trim();
      if (key.isEmpty) continue;
      if (choice.added && !choice.takeAdmin) {
        if (hidden.add(key)) hiddenChanged = true;
        continue;
      }
      if (choice.added && choice.takeAdmin) {
        if (hidden.remove(key)) hiddenChanged = true;
        continue;
      }
      if (!choice.takeAdmin) continue;
      if (hidden.remove(key)) hiddenChanged = true;
      if (pins.remove(key) != null) pinsChanged = true;
      if (overrides.remove(key) != null) overridesChanged = true;
      final custom = publishedCustoms[key];
      if (custom != null && hasCustoms) {
        customs.removeWhere(
          (item) =>
              (item['key'] ?? item['label'] ?? '').toString().trim() == key,
        );
        customs.add(Map<String, dynamic>.from(custom));
        customsChanged = true;
      }
    }

    if (overridesChanged) {
      await saveVerbOverrides(overrides, sport: normalized);
    }
    if (pinsChanged) {
      await saveVerbCategoryOverrides(pins, sport: normalized);
    }
    if (customsChanged) {
      await saveCustomVerbs(customs, sport: normalized);
    }
    if (hiddenChanged) await saveDeletedVerbs(hidden, sport: normalized);
  }

  /// Drop personal verb copies for [sport] so the published admin catalog shows.
  /// Favorites, category order, and usage counts stay.
  Future<void> adoptPublishedVerbs(String sport) async {
    final prefs = await _getPrefs();
    final normalized = sport.toLowerCase().trim();
    await prefs.remove(_getVerbOverridesKey(normalized));
    await prefs.remove(_getCustomVerbsKey(normalized));
    await prefs.remove(_getCustomVerbWordingsKey(normalized));
    await prefs.remove(_getVerbWordingDefaultsKey(normalized));
    await prefs.remove(_getDeletedVerbsKey(normalized));
    await prefs.remove(_getVerbCategoryOverridesKey(normalized));
    _afterLocalPreferencesChanged();
  }

  // Verb wording defaults (reset baselines for Edit Verb — mirror of caption wire defaults)
  String _getVerbWordingDefaultsKey(String sport) {
    return '${_keyVerbWordingDefaults}_${sport.toLowerCase()}';
  }

  Future<Map<String, Map<String, dynamic>>> getVerbWordingDefaults({
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbWordingDefaultsKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString != null) {
      try {
        final Map<String, dynamic> decoded = json.decode(jsonString);
        return decoded.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
      } catch (e) {
        print('Error parsing verb wording defaults for $sport: $e');
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['verbWordingDefaults'] != null) {
      try {
        final m = sportDefault['verbWordingDefaults'] as Map<String, dynamic>;
        return m.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
      } catch (_) {}
    }
    return {};
  }

  Future<Map<String, dynamic>?> getVerbWordingDefault(
    String originalVerbKey, {
    String sport = 'hockey',
  }) async {
    final all = await getVerbWordingDefaults(sport: sport);
    final direct = all[originalVerbKey];
    if (direct != null) return Map<String, dynamic>.from(direct);
    return null;
  }

  Future<void> saveVerbWordingDefault(
    String originalVerbKey,
    Map<String, dynamic> override, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbWordingDefaultsKey(sport);
    final defaults = await getVerbWordingDefaults(sport: sport);
    defaults[originalVerbKey] = override;
    await prefs.setString(key, json.encode(defaults));
    _afterLocalPreferencesChanged();
  }

  Future<void> removeVerbWordingDefault(
    String originalVerbKey, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbWordingDefaultsKey(sport);
    final defaults = await getVerbWordingDefaults(sport: sport);
    defaults.remove(originalVerbKey);
    if (defaults.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(defaults));
    }
    _afterLocalPreferencesChanged();
  }

  static const String _keyWantsOpponentDefaultOn =
      'wants_opponent_default_on_v2';

  /// One-time per sport: set [wantsOpponent] true on all saved verb maps so
  /// Edit Verb starts with "Include opponent" checked.
  Future<void> ensureWantsOpponentDefaultOn({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final flagKey = '${_keyWantsOpponentDefaultOn}_${sport.toLowerCase()}';
    if (prefs.getBool(flagKey) == true) return;

    bool flipMap(Map<String, dynamic> m) {
      if (m['wantsOpponent'] == true) return false;
      m['wantsOpponent'] = true;
      return true;
    }

    bool overridesTouched = false;
    final overrides = await getVerbOverrides(sport: sport);
    for (final entry in overrides.entries) {
      if (flipMap(entry.value)) overridesTouched = true;
    }
    if (overridesTouched) {
      await prefs.setString(
          _getVerbOverridesKey(sport), json.encode(overrides));
    }

    bool defaultsTouched = false;
    final wordingDefaults = await getVerbWordingDefaults(sport: sport);
    for (final entry in wordingDefaults.entries) {
      if (flipMap(entry.value)) defaultsTouched = true;
    }
    if (defaultsTouched) {
      await prefs.setString(
          _getVerbWordingDefaultsKey(sport), json.encode(wordingDefaults));
    }

    final customVerbs = await getCustomVerbs(sport: sport);
    var customTouched = false;
    for (final verb in customVerbs) {
      if (flipMap(verb)) customTouched = true;
    }
    if (customTouched) {
      await saveCustomVerbs(customVerbs, sport: sport);
    }

    await prefs.setBool(flagKey, true);
    if (overridesTouched || defaultsTouched || customTouched) {
      _afterLocalPreferencesChanged();
    }

    await ensurePostGameVerbWordingAligned(sport: sport);
  }

  static const String _keyPostGameVerbWordingAligned =
      'post_game_verb_wording_aligned_v1';

  /// One-time: Post Game Win/Loss captions use celebrate(s)/react(s) with no
  /// opponent — fix editor defaults that fell back to "post game win".
  Future<void> ensurePostGameVerbWordingAligned({
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final flagKey = '${_keyPostGameVerbWordingAligned}_${sport.toLowerCase()}';
    if (prefs.getBool(flagKey) == true) return;

    const targets = <String, String>{
      'Post Game Win': 'celebrates',
      'Post Game Loss': 'reacts',
    };
    const plurals = <String, String>{
      'Post Game Win': 'celebrate',
      'Post Game Loss': 'react',
    };

    bool fixMap(String key, Map<String, dynamic> m) {
      var changed = false;
      final label = (m['label'] as String?)?.trim() ?? key;
      final canonical = targets.containsKey(label) ? label : key;
      final singular = targets[canonical];
      if (singular == null) return false;

      final phrase = (m['verbPhrase'] as String?)?.trim() ?? '';
      final lowerLabel = canonical.toLowerCase();
      if (phrase.isEmpty || phrase == lowerLabel || phrase == canonical) {
        m['verbPhrase'] = singular;
        changed = true;
      }
      final plural = (m['pluralPhrase'] as String?)?.trim() ?? '';
      if (plural.isEmpty ||
          plural == lowerLabel ||
          plural == phrase ||
          plural == canonical) {
        m['pluralPhrase'] = plurals[canonical];
        changed = true;
      }
      // Do not force wantsOpponent off — authoring may opt in so captions
      // can name the club they won/lost against.
      return changed;
    }

    var touched = false;
    final overrides = await getVerbOverrides(sport: sport);
    for (final entry in overrides.entries) {
      if (fixMap(entry.key, entry.value)) touched = true;
    }
    if (touched) {
      await prefs.setString(
          _getVerbOverridesKey(sport), json.encode(overrides));
    }

    var defaultsTouched = false;
    final wordingDefaults = await getVerbWordingDefaults(sport: sport);
    for (final entry in wordingDefaults.entries) {
      if (fixMap(entry.key, entry.value)) defaultsTouched = true;
    }
    if (defaultsTouched) {
      await prefs.setString(
          _getVerbWordingDefaultsKey(sport), json.encode(wordingDefaults));
    }

    await prefs.setBool(flagKey, true);
    if (touched || defaultsTouched) {
      _afterLocalPreferencesChanged();
    }
  }

  // Deleted Verbs (for tracking deleted built-in verbs during reorganization)
  String _getDeletedVerbsKey(String sport) {
    return '${_keyDeletedVerbs}_${sport.toLowerCase()}';
  }

  String _getVerbCatalogCompleteKey(String sport) {
    return 'verb_catalog_complete_${sport.toLowerCase()}';
  }

  Future<bool> getVerbCatalogComplete({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    return prefs.getBool(_getVerbCatalogCompleteKey(sport)) ?? false;
  }

  Future<void> saveVerbCatalogComplete(
    bool complete, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getVerbCatalogCompleteKey(sport);
    if (complete) {
      await prefs.setBool(key, true);
    } else {
      await prefs.remove(key);
    }
    _afterLocalPreferencesChanged();
  }

  Future<VerbSortMode> getVerbSortMode() async {
    final prefs = await _getPrefs();
    // Default for all users is A–Z when nothing is stored yet.
    return VerbSortModeX.fromStorage(
      prefs.getString(_keyVerbSortMode) ??
          VerbSortMode.alphabetical.storageValue,
    );
  }

  Future<void> saveVerbSortMode(VerbSortMode mode) async {
    final prefs = await _getPrefs();
    // Unchanged: don't mark settings dirty. Launch re-saves A–Z every time,
    // which used to trigger a full settings export + cloud upload 3 s later.
    if (prefs.getString(_keyVerbSortMode) == mode.storageValue) return;
    await prefs.setString(_keyVerbSortMode, mode.storageValue);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbMultiOpen() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyVerbMultiOpen) ?? false;
  }

  Future<void> saveVerbMultiOpen(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbMultiOpen, value);
    _afterLocalPreferencesChanged();
  }

  /// How many verb categories can stay open. Missing value keeps the old
  /// on/off toggle: off is 1, on is every category.
  Future<int> getVerbCascadeLimit() async {
    final prefs = await _getPrefs();
    final stored = prefs.getInt(_keyVerbCascadeLimit);
    if (stored != null && stored >= 0) return stored;
    return (prefs.getBool(_keyVerbMultiOpen) ?? false) ? 99 : 1;
  }

  Future<void> saveVerbCascadeLimit(int value) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyVerbCascadeLimit, value < 0 ? 0 : value);
    _afterLocalPreferencesChanged();
  }

  Future<int> getVerbFontStep() async {
    final prefs = await _getPrefs();
    return prefs.getInt(_keyVerbFontStep) ?? 0;
  }

  Future<void> saveVerbFontStep(int step) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyVerbFontStep, step);
    _afterLocalPreferencesChanged();
  }

  Future<double> getCaptionTextSize() async {
    final prefs = await _getPrefs();
    final raw = prefs.getDouble(_keyCaptionTextSize);
    return (raw ?? captionTextSizeDefault).clamp(
      captionTextSizeMin,
      captionTextSizeMax,
    );
  }

  Future<void> saveCaptionTextSize(double size) async {
    final prefs = await _getPrefs();
    final clamped = size.clamp(captionTextSizeMin, captionTextSizeMax);
    await prefs.setDouble(_keyCaptionTextSize, clamped);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbListAll() async {
    final prefs = await _getPrefs();
    await _ensureVerbIndexLetterDefault(prefs);
    return prefs.getBool(_keyVerbListAll) ?? false;
  }

  Future<void> saveVerbListAll(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbListAll, value);
    if (prefs.getBool(_keyVerbIndexCategoryDefaultV2) != true) {
      await prefs.setBool(_keyVerbIndexCategoryDefaultV2, true);
    }
    _afterLocalPreferencesChanged();
  }

  /// Ships Index + Group by Category once for existing installs; a later
  /// pick of either control sticks.
  Future<void> _ensureVerbIndexLetterDefault(SharedPreferences prefs) async {
    if (prefs.getBool(_keyVerbIndexCategoryDefaultV2) == true) return;
    await prefs.setBool(_keyVerbListAll, false);
    await prefs.setString(_keyVerbIndexSort, 'category');
    await prefs.setBool(_keyVerbIndexSortLetterDefaultV1, true);
    await prefs.setBool(_keyVerbIndexCategoryDefaultV2, true);
  }

  Future<String> getVerbIndexSort() async {
    final prefs = await _getPrefs();
    await _ensureVerbIndexLetterDefault(prefs);
    // Category is the default; Letter (A–W) remains optional.
    final raw = (prefs.getString(_keyVerbIndexSort) ?? 'category').trim();
    return raw == 'letter' ? 'letter' : 'category';
  }

  Future<void> saveVerbIndexSort(String value) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyVerbIndexSort,
      value == 'category' ? 'category' : 'letter',
    );
    // Choosing either side after ship counts as migrated.
    if (prefs.getBool(_keyVerbIndexCategoryDefaultV2) != true) {
      await prefs.setBool(_keyVerbIndexCategoryDefaultV2, true);
    }
    _afterLocalPreferencesChanged();
  }

  static const String _keyVerbIndexFontStepV2 = 'verb_index_font_step_v2';

  static const String _keyVerbIndexFontSize = 'verb_index_font_size';

  /// Exact Verb Index type size in px (Fit stores tenths).
  /// Falls back to the older whole-pixel step table.
  Future<double> getVerbIndexFontSize() async {
    final prefs = await _getPrefs();
    final exact = prefs.getDouble(_keyVerbIndexFontSize);
    if (exact != null) return exact.clamp(12.0, 18.0);
    final step = await getVerbIndexFontStep();
    // Legacy step table was 10–24; map into 12–18 (default 14).
    return (10 + step).clamp(12, 18).toDouble();
  }

  Future<void> saveVerbIndexFontSize(double size) async {
    final prefs = await _getPrefs();
    await prefs.setDouble(_keyVerbIndexFontSize, size.clamp(12.0, 18.0));
    _afterLocalPreferencesChanged();
  }

  /// Verb Index font step into an expanded size table (10–24px).
  /// Migrates legacy 0/1/2 ([11,13,15]) once.
  Future<int> getVerbIndexFontStep() async {
    final prefs = await _getPrefs();
    const max = 14; // 15 sizes: 10…24
    const defaultStep = 3; // 13px
    final raw = prefs.getInt(_keyVerbIndexFontStep);
    if (raw == null) return defaultStep;
    if (prefs.getBool(_keyVerbIndexFontStepV2) != true) {
      // Legacy steps 0/1/2 → 11/13/15 in the new table.
      final mapped = switch (raw) {
        0 => 1,
        1 => 3,
        2 => 5,
        _ => raw,
      }
          .clamp(0, max);
      await prefs.setInt(_keyVerbIndexFontStep, mapped);
      await prefs.setBool(_keyVerbIndexFontStepV2, true);
      return mapped;
    }
    return raw.clamp(0, max);
  }

  Future<void> saveVerbIndexFontStep(int step) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyVerbIndexFontStep, step.clamp(0, 14));
    await prefs.setBool(_keyVerbIndexFontStepV2, true);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbIndexShowSuggestions() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyVerbIndexShowSuggestions) ?? true;
  }

  Future<void> saveVerbIndexShowSuggestions(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbIndexShowSuggestions, value);
    _afterLocalPreferencesChanged();
  }

  Future<String> getVerbIndexArrange() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyVerbIndexArrange) ?? 'rows';
    return raw == 'columns' ? 'columns' : 'rows';
  }

  Future<void> saveVerbIndexArrange(String value) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyVerbIndexArrange, value);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbIndexFavoritesOnly() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyVerbIndexFavoritesOnly) ?? false;
  }

  Future<void> saveVerbIndexFavoritesOnly(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbIndexFavoritesOnly, value);
    _afterLocalPreferencesChanged();
  }

  Future<String> getVerbIndexFilterMode() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyVerbIndexFilterMode);
    if (raw != null && raw.isNotEmpty) return raw;
    // Migrate legacy favorites-only toggle.
    if (await getVerbIndexFavoritesOnly()) return 'faves';
    return 'all';
  }

  Future<void> saveVerbIndexFilterMode(String value) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyVerbIndexFilterMode, value);
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbIndexHideOthers() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyVerbIndexHideOthers) ?? false;
  }

  Future<void> saveVerbIndexHideOthers(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbIndexHideOthers, value);
    _afterLocalPreferencesChanged();
  }

  Future<int> getVerbIndexHistoryLimit() async {
    final prefs = await _getPrefs();
    final raw = prefs.getInt(_keyVerbIndexHistoryLimit);
    if (raw == null) return 5;
    return raw.clamp(1, 5);
  }

  Future<void> saveVerbIndexHistoryLimit(int value) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyVerbIndexHistoryLimit, value.clamp(1, 5));
    _afterLocalPreferencesChanged();
  }

  Future<bool> getVerbIndexShowHistory() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyVerbIndexShowHistory) ?? true;
  }

  Future<void> saveVerbIndexShowHistory(bool value) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyVerbIndexShowHistory, value);
    _afterLocalPreferencesChanged();
  }

  Future<List<String>> getVerbIndexHistory() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyVerbIndexHistory);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveVerbIndexHistory(List<String> keys) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyVerbIndexHistory, json.encode(keys));
    _afterLocalPreferencesChanged();
  }

  /// Caption history tied to [folderPath]. Empty / missing folder → no match.
  Future<({String? folder, List<Map<String, dynamic>> entries})>
      getCaptionHistory() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCaptionHistory);
    if (raw == null || raw.isEmpty) {
      return (folder: null, entries: const <Map<String, dynamic>>[]);
    }
    try {
      final decoded = json.decode(raw);
      // Legacy: bare list with no folder — treat as unmatched so a new session
      // starts empty instead of leaking captions across shoots.
      if (decoded is List) {
        return (folder: null, entries: const <Map<String, dynamic>>[]);
      }
      if (decoded is! Map) {
        return (folder: null, entries: const <Map<String, dynamic>>[]);
      }
      final map = Map<String, dynamic>.from(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      );
      final folder = (map['folder'] ?? '').toString().trim();
      final rawEntries = map['entries'];
      if (rawEntries is! List) {
        return (
          folder: folder.isEmpty ? null : folder,
          entries: const <Map<String, dynamic>>[],
        );
      }
      return (
        folder: folder.isEmpty ? null : folder,
        entries: [
          for (final item in rawEntries)
            if (item is Map)
              Map<String, dynamic>.from(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ),
        ],
      );
    } catch (_) {
      return (folder: null, entries: const <Map<String, dynamic>>[]);
    }
  }

  Future<void> saveCaptionHistory(
    String folderPath,
    List<Map<String, dynamic>> entries,
  ) async {
    final folder = folderPath.trim();
    if (folder.isEmpty) return;
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyCaptionHistory,
      json.encode({'folder': folder, 'entries': entries}),
    );
    _afterLocalPreferencesChanged();
  }

  /// Story view log for [folderPath]: photo path -> the caption buttons it
  /// was saved with. Kept for the most recent few folders only.
  Future<Map<String, Map<String, dynamic>>> getCaptionStory(
    String folderPath,
  ) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCaptionStory);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      final entries = decoded[folderPath.trim()];
      if (entries is! Map) return {};
      return {
        for (final e in entries.entries)
          if (e.value is Map)
            e.key.toString(): Map<String, dynamic>.from(
              (e.value as Map)
                  .map((key, value) => MapEntry(key.toString(), value)),
            ),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> saveCaptionStory(
    String folderPath,
    Map<String, Map<String, dynamic>> entries,
  ) async {
    final folder = folderPath.trim();
    if (folder.isEmpty) return;
    final prefs = await _getPrefs();
    var all = <String, dynamic>{};
    try {
      final decoded = json.decode(prefs.getString(_keyCaptionStory) ?? '{}');
      if (decoded is Map) {
        all = decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } catch (_) {}
    // Re-insert so this folder is newest, then keep the last 8 folders.
    all.remove(folder);
    all[folder] = entries;
    while (all.length > 8) {
      all.remove(all.keys.first);
    }
    await prefs.setString(_keyCaptionStory, json.encode(all));
    _afterLocalPreferencesChanged();
  }

  /// Usage counts keyed as `"$sport::$verbKey"` so sports stay independent.
  Future<Map<String, int>> getVerbUsageCounts() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyVerbUsageCounts);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      return decoded.map(
        (key, value) => MapEntry(
          key.toString(),
          value is int ? value : (value is num ? value.toInt() : 0),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> saveVerbUsageCounts(Map<String, int> counts) async {
    final prefs = await _getPrefs();
    if (counts.isEmpty) {
      await prefs.remove(_keyVerbUsageCounts);
    } else {
      await prefs.setString(_keyVerbUsageCounts, json.encode(counts));
    }
    _afterLocalPreferencesChanged();
  }

  Future<int> incrementVerbUsage(String sport, String verbKey) async {
    final key = '${sport.toLowerCase().trim()}::${verbKey.trim()}';
    if (key.endsWith('::')) return 0;
    final counts = await getVerbUsageCounts();
    final next = (counts[key] ?? 0) + 1;
    counts[key] = next;
    await saveVerbUsageCounts(counts);
    return next;
  }

  Future<Map<String, int>> getVerbUsageCountsForSport(String sport) async {
    final prefix = '${sport.toLowerCase().trim()}::';
    final all = await getVerbUsageCounts();
    final out = <String, int>{};
    all.forEach((key, value) {
      if (key.startsWith(prefix)) {
        out[key.substring(prefix.length)] = value;
      }
    });
    return out;
  }

  /// Wipe local verb catalog for [sport] and reseeds factory category/order.
  Future<void> resetSportVerbsToFactory(String sport) async {
    final prefs = await _getPrefs();
    final normalized = sport.toLowerCase().trim();
    final factory = SportVerbCategories.copyForSport(normalized);
    final categoryOrder = <String>[
      for (final entry in factory.entries)
        if (entry.value.any((label) => label.trim().isNotEmpty)) entry.key,
    ];
    final verbOrder = <String, List<String>>{
      for (final entry in factory.entries)
        if (entry.value.any((label) => label.trim().isNotEmpty))
          entry.key: [
            for (final label in entry.value)
              if (label.trim().isNotEmpty) label.trim(),
          ],
    };

    await prefs.remove(_getVerbOverridesKey(normalized));
    await prefs.remove(_getCustomVerbsKey(normalized));
    await prefs.remove(_getCustomVerbWordingsKey(normalized));
    await prefs.remove(_getVerbWordingDefaultsKey(normalized));
    await prefs.remove(_getDeletedVerbsKey(normalized));
    await prefs.remove(_getVerbCatalogCompleteKey(normalized));
    await prefs.remove(_getSportDefaultKey(normalized));
    await saveCategoryOrder(categoryOrder, sport: normalized);
    await saveVerbOrder(verbOrder, sport: normalized);
    await saveFavoriteVerbs(<String>{}, sport: normalized);
    await saveVerbSortMode(VerbSortMode.alphabetical);
    _afterLocalPreferencesChanged();
  }

  Future<Set<String>> getDeletedVerbs({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final key = _getDeletedVerbsKey(sport);
    final jsonString = prefs.getString(key);
    if (jsonString != null) {
      try {
        final List<dynamic> decoded = json.decode(jsonString);
        return decoded.cast<String>().toSet();
      } catch (e) {
        print('Error parsing deleted verbs for $sport: $e');
      }
    }
    final sportDefault = await getSportDefault(sport);
    if (sportDefault != null && sportDefault['deletedVerbs'] != null) {
      try {
        return Set<String>.from(sportDefault['deletedVerbs'] as List<dynamic>);
      } catch (_) {}
    }
    return <String>{};
  }

  String _getHiddenCategoriesKey(String sport) =>
      '${_keyHiddenCategories}_${sport.toLowerCase()}';

  Future<Set<String>> getHiddenCategories({String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final jsonString = prefs.getString(_getHiddenCategoriesKey(sport));
    if (jsonString == null || jsonString.isEmpty) return <String>{};
    try {
      final decoded = json.decode(jsonString);
      if (decoded is! List) return <String>{};
      return decoded.map((value) => value.toString()).toSet();
    } catch (e) {
      print('Error parsing hidden categories for $sport: $e');
      return <String>{};
    }
  }

  Future<void> saveHiddenCategories(
    Set<String> categories, {
    String sport = 'hockey',
  }) async {
    final prefs = await _getPrefs();
    final key = _getHiddenCategoriesKey(sport);
    if (categories.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(categories.toList()));
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> saveDeletedVerbs(Set<String> deletedVerbs,
      {String sport = 'hockey'}) async {
    final prefs = await _getPrefs();
    final key = _getDeletedVerbsKey(sport);
    if (deletedVerbs.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, json.encode(deletedVerbs.toList()));
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> addDeletedVerb(String verbPhrase,
      {String sport = 'hockey'}) async {
    final deletedVerbs = await getDeletedVerbs(sport: sport);
    deletedVerbs.add(verbPhrase);
    await saveDeletedVerbs(deletedVerbs, sport: sport);
  }

  Future<void> removeDeletedVerb(String verbPhrase,
      {String sport = 'hockey'}) async {
    final deletedVerbs = await getDeletedVerbs(sport: sport);
    deletedVerbs.remove(verbPhrase);
    await saveDeletedVerbs(deletedVerbs, sport: sport);
  }

  /// Saves the current effective state for [sport] as that sport's default (used when user has no prefs yet).
  Future<void> setCurrentSportAsDefault(String sport) async {
    final data = {
      'categoryOrder': await getCategoryOrder(sport: sport),
      'verbOrder': await getVerbOrder(sport: sport),
      // Favorites stay personal — never part of sport defaults.
      'favoriteVerbs': <String>[],
      'favoriteTeams': (await getFavoriteTeams(sport: sport)).toList(),
      'customVerbWordings': await getCustomVerbWordings(sport: sport),
      'verbOverrides': await getVerbOverrides(sport: sport),
      'categoryOverrides': await getVerbCategoryOverrides(sport: sport),
      'verbWordingDefaults': await getVerbWordingDefaults(sport: sport),
      'customVerbs': await getCustomVerbs(sport: sport),
      'deletedVerbs': (await getDeletedVerbs(sport: sport)).toList(),
    };
    await setSportDefault(sport, data);
  }

  // Sync server (your hosted endpoint for cloud sync)
  Future<String> getSyncServerUrl() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keySyncServerUrl) ?? '';
  }

  Future<void> setSyncServerUrl(String url) async {
    final prefs = await _getPrefs();
    if (url.isEmpty) {
      await prefs.remove(_keySyncServerUrl);
    } else {
      await prefs.setString(_keySyncServerUrl, url.trim());
    }
  }

  Future<String> getSyncAccountId() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keySyncAccountId) ?? '';
  }

  Future<void> setSyncAccountId(String id) async {
    final prefs = await _getPrefs();
    if (id.isEmpty) {
      await prefs.remove(_keySyncAccountId);
    } else {
      await prefs.setString(_keySyncAccountId, id.trim());
    }
  }

  Future<int> getUserPreferencesUpdatedAtMs() async {
    final prefs = await _getPrefs();
    return prefs.getInt(_keyUserPreferencesUpdatedAtMs) ?? 0;
  }

  Future<void> touchUserPreferencesUpdatedAt() async {
    final prefs = await _getPrefs();
    await prefs.setInt(
      _keyUserPreferencesUpdatedAtMs,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> markCloudPreferencesSynced(int updatedAtMs) async {
    final prefs = await _getPrefs();
    await prefs.setInt(_keyUserPreferencesUpdatedAtMs, updatedAtMs);
    await prefs.setInt(_keyUserPreferencesCloudUpdatedAtMs, updatedAtMs);
  }

  /// Applies a cloud bundle without triggering an immediate re-upload.
  Future<void> applyCloudPreferences(
    Map<String, dynamic> preferences,
    int cloudUpdatedAtMs,
  ) async {
    _suppressCloudSync = true;
    try {
      final cleaned = Map<String, dynamic>.from(preferences);
      stripFtpFromCloudBundle(cleaned);
      await importPreferences(cleaned);
      await markCloudPreferencesSynced(cloudUpdatedAtMs);
    } finally {
      _suppressCloudSync = false;
    }
    cloudPreferencesAppliedController.add(null);
  }

  void _afterLocalPreferencesChanged() {
    if (_suppressCloudSync) return;
    unawaited(_afterLocalPreferencesChangedAsync());
  }

  Future<void> _afterLocalPreferencesChangedAsync() async {
    if (_suppressCloudSync) return;
    await touchUserPreferencesUpdatedAt();
    UserPreferencesFirestoreService.scheduleUpload(this);
  }

  Future<Map<String, String>> _exportCaptionWireLabels() async {
    final out = <String, String>{};
    for (final wire in WireStyle.values) {
      if (wire == WireStyle.custom) continue;
      final label = await getCaptionWireLabel(wire);
      if (label != null && label.trim().isNotEmpty) {
        out[wire.name] = label.trim();
      }
    }
    return out;
  }

  Future<Map<String, String>> _exportFavoriteCaptionStyleBySport() async {
    const sports = ['baseball', 'hockey', 'basketball', 'wnba', 'soccer'];
    final out = <String, String>{};
    for (final sport in sports) {
      final token = await getFavoriteCaptionStyleToken(sport: sport);
      if (token != null && token.trim().isNotEmpty) {
        out[sport] = token.trim();
      }
    }
    return out;
  }

  /// FTP stays on this device only — never written to or restored from cloud.
  static const List<String> _ftpCloudExcludedKeys = [
    'ftpProfiles',
    'currentFtpProfile',
    'ftpModeEnabled',
    'ftpCompleteSoundPath',
    'ftpCompleteSoundEnabled',
  ];

  /// Drop every FTP field from a preferences bundle (upload or download).
  static void stripFtpFromCloudBundle(Map<String, dynamic> bundle) {
    for (final key in _ftpCloudExcludedKeys) {
      bundle.remove(key);
    }
  }

  /// Preferences bundle for cloud sync (excludes device-local account metadata
  /// and all FTP settings / credentials).
  Future<Map<String, dynamic>> exportSyncablePreferences() async {
    final bundle = await exportAllPreferences();
    bundle.remove('syncAccountId');
    bundle.remove('syncServerUrl');
    stripFtpFromCloudBundle(bundle);
    return bundle;
  }

  Future<String> getMlbInningExifTimezone() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keyMlbInningExifTimezone);
    if (v == null || v.trim().isEmpty) {
      return mlbInningExifTimezoneDefault;
    }
    return v.trim();
  }

  Future<void> setMlbInningExifTimezone(String iana) async {
    final prefs = await _getPrefs();
    final t = iana.trim();
    if (t.isEmpty) {
      await prefs.remove(_keyMlbInningExifTimezone);
    } else {
      await prefs.setString(_keyMlbInningExifTimezone, t);
    }
  }

  /// When true (default), baseball photos auto-resolve inning from MLB vs EXIF.
  Future<bool> getMlbInningFromClockEnabled() async {
    final prefs = await _getPrefs();
    return prefs.getBool(_keyMlbInningFromClockEnabled) ?? true;
  }

  Future<void> setMlbInningFromClockEnabled(bool enabled) async {
    final prefs = await _getPrefs();
    await prefs.setBool(_keyMlbInningFromClockEnabled, enabled);
  }

  /// Exports all preferences as JSON, including per-sport verb settings so they can be saved and passed on.
  Future<Map<String, dynamic>> exportAllPreferences() async {
    const sports = ['baseball', 'hockey', 'basketball', 'wnba', 'soccer'];
    final verbSettingsBySport = <String, Map<String, dynamic>>{};
    for (final sport in sports) {
      verbSettingsBySport[sport] = {
        'categoryOrder': await getCategoryOrder(sport: sport),
        'verbOrder': await getVerbOrder(sport: sport),
        'favoriteVerbs': (await getFavoriteVerbs(sport: sport)).toList(),
        'favoritePlayers': (await getFavoritePlayers(sport: sport)).toList(),
        'favoriteTeams': (await getFavoriteTeams(sport: sport)).toList(),
        'customVerbWordings': await getCustomVerbWordings(sport: sport),
        'verbOverrides': await getVerbOverrides(sport: sport),
        'categoryOverrides': await getVerbCategoryOverrides(sport: sport),
        'verbWordingDefaults': await getVerbWordingDefaults(sport: sport),
        'customVerbs': await getCustomVerbs(sport: sport),
        'deletedVerbs': (await getDeletedVerbs(sport: sport)).toList(),
      };
    }
    final captionWireDefaultGetty =
        await getCaptionTemplateWireDefault(WireStyle.getty);
    final captionWireDefaultImagn =
        await getCaptionTemplateWireDefault(WireStyle.imagn);
    final captionWireDefaultAp =
        await getCaptionTemplateWireDefault(WireStyle.ap);
    final captionWireDefaultCp =
        await getCaptionTemplateWireDefault(WireStyle.cp);
    final captionWireDefaultGettyIntl =
        await getCaptionTemplateWireDefault(WireStyle.gettyInternational);
    return {
      'version': 2,
      'currentSport': await getCurrentSport(),
      'verbSettingsBySport': verbSettingsBySport,
      'verbSortMode': (await getVerbSortMode()).storageValue,
      'verbUsageCounts': await getVerbUsageCounts(),
      'categoryOrder': await getCategoryOrder(),
      'favoriteVerbs': (await getFavoriteVerbs()).toList(),
      'favoritePlayers': (await getFavoritePlayers()).toList(),
      'favoriteTeams': (await getFavoriteTeams()).toList(),
      'syncServerUrl': await getSyncServerUrl(),
      'syncAccountId': await getSyncAccountId(),
      'mlbInningExifTimezone': await getMlbInningExifTimezone(),
      'mlbInningFromClockEnabled': await getMlbInningFromClockEnabled(),
      'ftpProfiles': await getFtpProfilesForSync(),
      'currentFtpProfile': await getCurrentFtpProfile(),
      'placeFirebarOnRight': await getPlaceFirebarOnRight(),
      'lastSavedMetadata': await getLastSavedMetadata(),
      'currentLayout': await getCurrentLayout(),
      'captionEntryMode': await getCaptionEntryMode(),
      'showHeadlineField': await getShowHeadlineField(),
      'showKeywordsField': await getShowKeywordsField(),
      'showPersonalityField': await getShowPersonalityField(),
      'burstDetectionEnabled': await getBurstDetectionEnabled(),
      'serialNumberBylines': await getSerialNumberBylines(),
      'ftpModeEnabled': await getFtpModeEnabled(),
      'bluetoothRemoteHostEnabled': await getBluetoothRemoteHostEnabled(),
      'desktopCaptionLayoutMode': await getDesktopCaptionLayoutMode(),
      'bigPictureOnRemoteConnect': await getBigPictureOnRemoteConnect(),
      'fileRenamingEnabled': await getFileRenamingEnabled(),
      'renameWhen': await getRenameWhen(),
      'renameInitials': await getRenameInitials(),
      'photographerName': await getPhotographerName(),
      'ftpCompleteSoundPath': await getFtpCompleteSoundPath(),
      'soundsEnabled': await getSoundsEnabled(),
      'ftpCompleteSoundEnabled': await getFtpCompleteSoundEnabled(),
      'burstDetectionSoundEnabled': await getBurstDetectionSoundEnabled(),
      'hideFirebar': await getHideFirebar(),
      'backgroundStyle': (await getBackgroundStyle()).name,
      'themeMode': (await getThemeMode()).name,
      'captionTypewriter': await getCaptionTypewriter(),
      'sendCrashReports': await getSendCrashReports(),
      'shareUsageStats': await getShareUsageStats(),
      'jerseyOcrEnabled': await getJerseyOcrEnabled(),
      'resolutionWarningThreshold': await getResolutionWarningThreshold(),
      'saveJpegQuality': await getSaveJpegQuality(),
      'photoshopPath': await getPhotoshopPath(),
      'captionLayoutOrder': await getCaptionLayoutOrder(),
      'captionLayoutFlavor': await getCaptionLayoutFlavor(),
      'captionTemplate': (await getCaptionTemplateRaw()).toJson(),
      'captionStyleLibrary':
          (await getCaptionStyleLibrary()).map((e) => e.toJson()).toList(),
      'localIptcTemplates':
          (await getLocalIptcTemplates()).map((e) => e.toFirestore()).toList(),
      'selectedIptcTemplateId': await getSelectedIptcTemplateId(),
      'captionTemplateWireDefaults': <String, dynamic>{
        if (captionWireDefaultGetty != null)
          'getty': CaptionTemplate.wireMasterJsonFromTemplate(
            captionWireDefaultGetty,
          ),
        if (captionWireDefaultImagn != null)
          'imagn': CaptionTemplate.wireMasterJsonFromTemplate(
            captionWireDefaultImagn,
          ),
        if (captionWireDefaultAp != null)
          'ap':
              CaptionTemplate.wireMasterJsonFromTemplate(captionWireDefaultAp),
        if (captionWireDefaultCp != null)
          'cp':
              CaptionTemplate.wireMasterJsonFromTemplate(captionWireDefaultCp),
        if (captionWireDefaultGettyIntl != null)
          'gettyInternational': CaptionTemplate.wireMasterJsonFromTemplate(
            captionWireDefaultGettyIntl,
          ),
      },
      'gameIdentifierByWireAndSport': await getGameIdentifierByWireAndSport(),
      'captionGameInfo': (await getCaptionGameInfo()).toJson(),
      'captionCreditSampleAgency': await getCaptionCreditSampleAgency(),
      'captionWireLabels': await _exportCaptionWireLabels(),
      'favoriteCaptionStyleBySport': await _exportFavoriteCaptionStyleBySport(),
      'recentMatchupsBySport': await _exportRecentMatchupsBySport(),
      'cameraSerialMappings': CameraSerialService.instance.exportMappings(),
    };
  }

  /// Saves the current preferences as the "default" bundle. Reset to defaults will restore this if present.
  Future<void> saveAsDefaultPreferences() async {
    final prefs = await _getPrefs();
    final bundle = await exportAllPreferences();
    await prefs.setString(_keySavedDefaultPreferences, json.encode(bundle));
    _markUserTypedAppDefaultAdjustments();
  }

  /// Returns the saved default bundle, or null if none.
  Future<Map<String, dynamic>?> getSavedDefaultPreferences() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keySavedDefaultPreferences);
    if (raw == null) return null;
    try {
      return json.decode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Imports preferences from JSON (export format). Supports full verbSettingsBySport and legacy flat keys.
  Future<void> importPreferences(Map<String, dynamic> preferences) async {
    // Imports (seeds, cloud restore, catalog apply) are not interactive typing.
    _beginSuppressUserTypedMark();
    try {
      await _importPreferencesInner(preferences);
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  Future<void> _importPreferencesInner(Map<String, dynamic> preferences) async {
    if (preferences.containsKey('verbSettingsBySport')) {
      final bySport =
          preferences['verbSettingsBySport'] as Map<String, dynamic>;
      for (final entry in bySport.entries) {
        final sport = entry.key;
        final data =
            Map<String, dynamic>.from(entry.value as Map<String, dynamic>);
        if (data.containsKey('categoryOrder')) {
          await saveCategoryOrder(List<String>.from(data['categoryOrder']),
              sport: sport);
        }
        if (data.containsKey('favoriteVerbs')) {
          await saveFavoriteVerbs(Set<String>.from(data['favoriteVerbs']),
              sport: sport);
        }
        if (data.containsKey('favoritePlayers')) {
          await saveFavoritePlayers(
            Set<String>.from(data['favoritePlayers']),
            sport: sport,
          );
        }
        if (data.containsKey('favoriteTeams')) {
          await saveFavoriteTeams(Set<String>.from(data['favoriteTeams']),
              sport: sport);
        }
        if (data.containsKey('customVerbWordings')) {
          final existing = await getCustomVerbWordings(sport: sport);
          for (final k in existing.keys) {
            await removeCustomVerbWording(k, sport: sport);
          }
          final wordings =
              Map<String, dynamic>.from(data['customVerbWordings']);
          for (final w in wordings.entries) {
            await saveCustomVerbWording(w.key, w.value.toString(),
                sport: sport);
          }
        }
        if (data.containsKey('verbOverrides')) {
          final overrides = data['verbOverrides'] as Map<String, dynamic>;
          await saveVerbOverrides(
            {
              for (final o in overrides.entries)
                o.key: Map<String, dynamic>.from(o.value as Map),
            },
            sport: sport,
          );
        }
        if (data.containsKey('categoryOverrides')) {
          final raw = data['categoryOverrides'];
          final pins = <String, String>{};
          if (raw is Map) {
            raw.forEach((key, value) {
              final category = value?.toString().trim() ?? '';
              if (category.isEmpty) return;
              pins[key.toString()] = category;
            });
          }
          await saveVerbCategoryOverrides(pins, sport: sport);
        }
        if (data.containsKey('verbWordingDefaults')) {
          final existing = await getVerbWordingDefaults(sport: sport);
          for (final k in existing.keys) {
            await removeVerbWordingDefault(k, sport: sport);
          }
          final defaults = data['verbWordingDefaults'] as Map<String, dynamic>;
          for (final o in defaults.entries) {
            await saveVerbWordingDefault(
              o.key,
              Map<String, dynamic>.from(o.value as Map<String, dynamic>),
              sport: sport,
            );
          }
        }
        if (data.containsKey('customVerbs')) {
          await saveCustomVerbs(
              (data['customVerbs'] as List<dynamic>)
                  .map((e) =>
                      Map<String, dynamic>.from(e as Map<String, dynamic>))
                  .toList(),
              sport: sport);
        }
        if (data.containsKey('deletedVerbs')) {
          await saveDeletedVerbs(Set<String>.from(data['deletedVerbs']),
              sport: sport);
        }
        if (data.containsKey('verbOrder')) {
          final vo = data['verbOrder'];
          if (vo is Map<String, dynamic>) {
            await saveVerbOrder(
              vo.map(
                (k, v) => MapEntry(
                  k,
                  List<String>.from(v as List<dynamic>),
                ),
              ),
              sport: sport,
            );
          }
        }
        await saveVerbCatalogComplete(
          VerbDefaultsBundle.isComplete(data),
          sport: sport,
        );
      }
    }
    if (preferences.containsKey('currentSport')) {
      await saveCurrentSport(preferences['currentSport'] as String);
    }
    // Sort mode is session UI state (always A–Z on launch). Do not import it.
    if (preferences.containsKey('verbUsageCounts')) {
      final raw = preferences['verbUsageCounts'];
      if (raw is Map) {
        await saveVerbUsageCounts(
          raw.map(
            (key, value) => MapEntry(
              key.toString(),
              value is int ? value : (value is num ? value.toInt() : 0),
            ),
          ),
        );
      }
    }
    if (preferences.containsKey('syncServerUrl')) {
      await setSyncServerUrl(preferences['syncServerUrl'] as String? ?? '');
    }
    if (preferences.containsKey('syncAccountId')) {
      await setSyncAccountId(preferences['syncAccountId'] as String? ?? '');
    }
    if (preferences.containsKey('mlbInningExifTimezone')) {
      await setMlbInningExifTimezone(
          preferences['mlbInningExifTimezone'] as String? ?? '');
    }
    if (preferences.containsKey('mlbInningFromClockEnabled')) {
      await setMlbInningFromClockEnabled(
        preferences['mlbInningFromClockEnabled'] as bool? ?? true,
      );
    }
    if (preferences.containsKey('useBallDontLieApi')) {
      final prefs = await _getPrefs();
      await prefs.remove('use_balldontlie_api');
    }
    if (preferences.containsKey('categoryOrder')) {
      await saveCategoryOrder(List<String>.from(preferences['categoryOrder']));
    }
    if (preferences.containsKey('favoriteVerbs')) {
      await saveFavoriteVerbs(Set<String>.from(preferences['favoriteVerbs']));
    }
    if (preferences.containsKey('favoritePlayers')) {
      await saveFavoritePlayers(
        Set<String>.from(preferences['favoritePlayers']),
      );
    }
    if (preferences.containsKey('favoriteTeams')) {
      await saveFavoriteTeams(Set<String>.from(preferences['favoriteTeams']));
    }
    if (preferences.containsKey('cameraSerialMappings')) {
      await CameraSerialService.instance.importMappings(
        preferences['cameraSerialMappings'],
        syncCloud: false,
      );
    }
    if (preferences.containsKey('ftpProfiles')) {
      final profiles = Map<String, Map<String, dynamic>>.from(
          (preferences['ftpProfiles'] as Map<String, dynamic>).map(
              (key, value) => MapEntry(key, Map<String, dynamic>.from(value))));
      await applyFtpProfilesFromSync(profiles);
    }
    if (preferences.containsKey('currentFtpProfile')) {
      await saveCurrentFtpProfile(preferences['currentFtpProfile']);
    }
    if (preferences.containsKey('placeFirebarOnRight')) {
      await savePlaceFirebarOnRight(preferences['placeFirebarOnRight'] as bool);
    }
    if (preferences.containsKey('lastSavedMetadata')) {
      await saveLastSavedMetadata(
          Map<String, dynamic>.from(preferences['lastSavedMetadata']));
    }
    if (preferences.containsKey('currentLayout')) {
      await saveCurrentLayout(preferences['currentLayout'] as String);
    }
    if (preferences.containsKey('captionEntryMode')) {
      await saveCaptionEntryMode(preferences['captionEntryMode'] as String);
    }
    if (preferences.containsKey('showHeadlineField')) {
      await saveShowHeadlineField(preferences['showHeadlineField'] as bool);
    }
    if (preferences.containsKey('showKeywordsField')) {
      await saveShowKeywordsField(preferences['showKeywordsField'] as bool);
    }
    if (preferences.containsKey('showPersonalityField')) {
      await saveShowPersonalityField(
          preferences['showPersonalityField'] as bool);
    }
    if (preferences.containsKey('burstDetectionEnabled')) {
      await saveBurstDetectionEnabled(
          preferences['burstDetectionEnabled'] as bool);
    }
    if (preferences.containsKey('serialNumberBylines')) {
      await saveSerialNumberBylines(preferences['serialNumberBylines'] as bool);
    }
    if (preferences.containsKey('ftpModeEnabled')) {
      await saveFtpModeEnabled(preferences['ftpModeEnabled'] as bool);
    }
    if (preferences.containsKey('bluetoothRemoteHostEnabled')) {
      await saveBluetoothRemoteHostEnabled(
          preferences['bluetoothRemoteHostEnabled'] as bool);
    }
    if (preferences.containsKey('fileRenamingEnabled')) {
      await saveFileRenamingEnabled(preferences['fileRenamingEnabled'] as bool);
    }
    final renameWhen = preferences['renameWhen'];
    if (renameWhen is String && renameWhen.isNotEmpty) {
      await saveRenameWhen(renameWhen);
    }
    if (preferences.containsKey('renameInitials')) {
      final raw = preferences['renameInitials'];
      await saveRenameInitials(raw is String ? raw : '');
    }
    if (preferences.containsKey('photographerName')) {
      final raw = preferences['photographerName'];
      await savePhotographerName(raw is String ? raw : '');
    }
    if (preferences.containsKey('ftpCompleteSoundPath')) {
      final raw = preferences['ftpCompleteSoundPath'];
      await saveFtpCompleteSoundPath(raw is String ? raw : null);
    }
    if (preferences.containsKey('soundsEnabled')) {
      await saveSoundsEnabled(preferences['soundsEnabled'] as bool);
    }
    if (preferences.containsKey('ftpCompleteSoundEnabled')) {
      await saveFtpCompleteSoundEnabled(
          preferences['ftpCompleteSoundEnabled'] as bool);
    }
    if (preferences.containsKey('burstDetectionSoundEnabled')) {
      await saveBurstDetectionSoundEnabled(
          preferences['burstDetectionSoundEnabled'] as bool);
    }
    if (preferences.containsKey('hideFirebar')) {
      await saveHideFirebar(preferences['hideFirebar'] as bool);
    }
    if (preferences['themeMode'] is String) {
      await saveThemeMode(
          FfThemeMode.fromName(preferences['themeMode'] as String));
    }
    if (preferences['backgroundStyle'] is String) {
      await saveBackgroundStyle(
          FfBackdropStyle.fromName(preferences['backgroundStyle'] as String));
    } else if (preferences['plainBackgrounds'] is bool) {
      await saveBackgroundStyle(preferences['plainBackgrounds'] as bool
          ? FfBackdropStyle.plain
          : FfBackdropStyle.noir);
    }
    if (preferences['shareUsageStats'] is bool) {
      await saveShareUsageStats(preferences['shareUsageStats'] as bool);
    }
    if (preferences.containsKey('sendCrashReports')) {
      await saveSendCrashReports(preferences['sendCrashReports'] as bool);
    }
    if (preferences.containsKey('jerseyOcrEnabled')) {
      await saveJerseyOcrEnabled(preferences['jerseyOcrEnabled'] as bool);
    }
    if (preferences.containsKey('resolutionWarningThreshold')) {
      final raw = preferences['resolutionWarningThreshold'];
      final threshold =
          raw is int ? raw : int.tryParse(raw?.toString() ?? '') ?? 3000;
      await saveResolutionWarningThreshold(threshold);
    }
    if (preferences.containsKey('saveJpegQuality')) {
      final raw = preferences['saveJpegQuality'];
      final quality = raw is int
          ? raw
          : int.tryParse(raw?.toString() ?? '') ?? saveJpegQualityDefault;
      await saveSaveJpegQuality(quality);
    }
    if (preferences.containsKey('photoshopPath')) {
      await savePhotoshopPath(preferences['photoshopPath'] as String?);
    }
    if (preferences.containsKey('captionLayoutOrder')) {
      await saveCaptionLayoutOrder(
        List<String>.from(preferences['captionLayoutOrder'] as List<dynamic>),
      );
    }
    if (preferences.containsKey('captionLayoutFlavor')) {
      await saveCaptionLayoutFlavor(
        preferences['captionLayoutFlavor'] as String,
      );
    }
    if (preferences.containsKey('captionTemplate')) {
      final raw = preferences['captionTemplate'];
      if (raw is Map<String, dynamic>) {
        await saveCaptionTemplate(CaptionTemplate.fromJson(raw));
      } else if (raw is String && raw.isNotEmpty) {
        final t = CaptionTemplate.tryDecode(raw);
        if (t != null) await saveCaptionTemplate(t);
      }
    }
    if (preferences.containsKey('captionGameInfo')) {
      final raw = preferences['captionGameInfo'];
      if (raw is Map<String, dynamic>) {
        await saveCaptionGameInfo(GameInfo.fromJson(raw));
      }
    }
    if (preferences.containsKey('captionCreditSampleAgency')) {
      await saveCaptionCreditSampleAgency(
        preferences['captionCreditSampleAgency'] as String? ?? 'gettyImages',
      );
    }
    if (preferences.containsKey('captionTemplateWireDefaults')) {
      final raw = preferences['captionTemplateWireDefaults'];
      if (raw is Map<String, dynamic>) {
        for (final name in [
          'getty',
          'imagn',
          'ap',
          'cp',
          'gettyInternational',
        ]) {
          final entry = raw[name];
          if (entry is Map<String, dynamic>) {
            await saveCaptionTemplateWireDefault(
              WireStyle.values.firstWhere((e) => e.name == name),
              CaptionTemplate.fromJson(Map<String, dynamic>.from(entry)),
            );
          }
        }
      }
    }
    if (preferences.containsKey('gameIdentifierByWireAndSport')) {
      final raw = preferences['gameIdentifierByWireAndSport'];
      if (raw is Map) {
        final map = <String, Map<String, String>>{};
        raw.forEach((wireKey, sportMap) {
          if (sportMap is! Map) return;
          final bySport = <String, String>{};
          sportMap.forEach((sportKey, value) {
            final text = value?.toString().trim() ?? '';
            if (text.isNotEmpty) {
              bySport[sportKey.toString().toLowerCase().trim()] = text;
            }
          });
          if (bySport.isNotEmpty) map[wireKey.toString()] = bySport;
        });
        await saveGameIdentifierByWireAndSport(map);
      }
    }
    if (preferences.containsKey('captionStyleLibrary')) {
      final raw = preferences['captionStyleLibrary'];
      if (raw is List) {
        final list = <CaptionStyleLibraryEntry>[];
        for (final e in raw) {
          if (e is! Map) continue;
          try {
            list.add(CaptionStyleLibraryEntry.fromJson(
              Map<String, dynamic>.from(e),
            ));
          } catch (_) {}
        }
        await _saveCaptionStyleLibrary(list);
      }
    }
    if (preferences.containsKey('localIptcTemplates')) {
      final raw = preferences['localIptcTemplates'];
      if (raw is List) {
        final list = <IptcTemplateCatalogEntry>[];
        for (final e in raw) {
          if (e is! Map) continue;
          final parsed = IptcTemplateCatalogEntry.fromMap(
            Map<String, dynamic>.from(e),
          );
          if (parsed != null) list.add(parsed);
        }
        await saveLocalIptcTemplates(list, syncCloud: false);
      }
    }
    if (preferences.containsKey('selectedIptcTemplateId')) {
      final id = preferences['selectedIptcTemplateId']?.toString().trim() ?? '';
      if (id.isNotEmpty) {
        await setSelectedIptcTemplateId(id, syncCloud: false);
      }
    }
    if (preferences.containsKey('captionWireLabels')) {
      final raw = preferences['captionWireLabels'];
      if (raw is Map) {
        for (final wire in WireStyle.values) {
          if (wire == WireStyle.custom) continue;
          final label = raw[wire.name]?.toString();
          await saveCaptionWireLabel(wire, label);
        }
      }
    }
    if (preferences.containsKey('favoriteCaptionStyleBySport')) {
      final raw = preferences['favoriteCaptionStyleBySport'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          final sport = entry.key.toString();
          final token = entry.value?.toString();
          if (token == null || token.trim().isEmpty) {
            await saveFavoriteCaptionStyleToken(null, sport: sport);
          } else {
            await saveFavoriteCaptionStyleToken(token.trim(), sport: sport);
          }
        }
      }
    }
    if (preferences.containsKey('recentMatchupsBySport')) {
      final raw = preferences['recentMatchupsBySport'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          await _writeRecentMatchups(
            sport: entry.key.toString(),
            matchups: _decodeRecentMatchups(entry.value),
          );
        }
      }
    }
    if (!_suppressCloudSync) {
      _afterLocalPreferencesChanged();
    }
  }

  Future<List<String>> getCaptionLayoutOrder() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCaptionLayoutOrder);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return const [];
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCaptionLayoutOrder(List<String> order) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyCaptionLayoutOrder, json.encode(order));
    _afterLocalPreferencesChanged();
  }

  /// Returns `getty` or `imagn`.
  Future<String> getCaptionLayoutFlavor() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keyCaptionLayoutFlavor);
    if (v == 'imagn') return 'imagn';
    if (v == 'getty') return 'getty';
    return 'getty';
  }

  Future<void> saveCaptionLayoutFlavor(String flavor) async {
    final prefs = await _getPrefs();
    final v = flavor == 'imagn' ? 'imagn' : 'getty';
    await prefs.setString(_keyCaptionLayoutFlavor, v);
    _afterLocalPreferencesChanged();
  }

  /// Active caption template as stored on disk (no sport game-ID overlay).
  /// Prefer [getCaptionTemplate] for rendering; use this for cloud export so
  /// authored Custom / named-style text is not replaced by wire defaults.
  Future<CaptionTemplate> getCaptionTemplateRaw() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCaptionTemplateJson);
    final decoded = CaptionTemplate.tryDecode(raw);
    if (decoded != null) {
      // One-time: templates saved before per-style layout options stored globals.
      if (raw != null && !raw.contains('"showKeywordsField"')) {
        return decoded.copyWith(
          showKeywordsField: prefs.getBool(_keyShowKeywordsField) ?? false,
          showPersonalityField: prefs.getBool(_keyShowPersonalityField) ?? true,
        );
      }
      return decoded;
    }
    final migrated = await _migrateCaptionTemplateFromLegacy();
    return migrated ?? CaptionTemplate.getty();
  }

  /// Full caption wire template (presets + custom). Migrates legacy order/flavor once if needed.
  ///
  /// Built-in wire masters stay Structure-only (no league-phrase overlay). Custom
  /// and named library styles keep their authored free-text.
  Future<CaptionTemplate> getCaptionTemplate() async {
    final sport = await getCurrentSport();
    var template = await getCaptionTemplateRaw();
    // Getty, Imagn, AP, and CP stay the published admin originals. A user's
    // edits live on a saved style or Custom, never on the built-in wire.
    if (!template.isUserAuthoredCaptionStyle &&
        template.wireStyle != WireStyle.custom) {
      final admin = AppDefaultsFirestoreService.mergedCaptionWireDefaults(
        sport: sport,
      )[template.wireStyle];
      if (admin != null) {
        template = admin.copyWith(
          wireStyle: template.wireStyle,
          includeTimingPhrase: template.includeTimingPhrase,
          showKeywordsField: template.showKeywordsField,
          showPersonalityField: template.showPersonalityField,
          basketballUserNote: admin.basketballUserNote,
        );
      }
    }
    final noteOverride = (await _getPrefs()).getString(_keyBasketballUserNote);
    if (noteOverride != null) {
      template = template.copyWith(basketballUserNote: noteOverride);
    }
    return await applyGameIdentifierForSport(
      template,
      template.wireStyle,
      sport,
    );
  }

  Future<CaptionTemplate?> _migrateCaptionTemplateFromLegacy() async {
    final prefs = await _getPrefs();
    if (!prefs.containsKey(_keyCaptionLayoutOrder) &&
        !prefs.containsKey(_keyCaptionLayoutFlavor)) {
      return null;
    }
    final order = await getCaptionLayoutOrder();
    final flavor = await getCaptionLayoutFlavor();
    if (order.isEmpty) {
      return flavor == 'imagn'
          ? CaptionTemplate.imagn()
          : CaptionTemplate.getty();
    }
    return CaptionTemplate.fromLegacySegmentOrder(order, flavor);
  }

  /// Text typed after the byline for basketball and WNBA. Null when the user
  /// has not set one, so the published caption structure's note is used.
  Future<String?> getBasketballUserNote() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyBasketballUserNote);
  }

  Future<void> saveBasketballUserNote(String note) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyBasketballUserNote, note);
    _afterLocalPreferencesChanged();
  }

  /// True when Getty captions should include the NBAE copyright line.
  Future<bool> getGettyNoteIsNbae() async {
    final prefs = await _getPrefs();
    return prefs.getString(_keyGettyNoteVariant) == 'nbae';
  }

  Future<void> saveGettyNoteIsNbae(bool nbae) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyGettyNoteVariant, nbae ? 'nbae' : 'getty');
    _afterLocalPreferencesChanged();
  }

  Future<void> saveCaptionTemplate(CaptionTemplate template) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyCaptionTemplateJson, template.encode());
    await prefs.remove(_keyCaptionLayoutOrder);
    await prefs.remove(_keyCaptionLayoutFlavor);
    // Keep legacy global keys in sync with the active caption style.
    await prefs.setBool(_keyShowKeywordsField, template.showKeywordsField);
    await prefs.setBool(
        _keyShowPersonalityField, template.showPersonalityField);
    _notifyCaptionFieldVisibilityChanged();
    _afterLocalPreferencesChanged();
  }

  static String? _captionTemplateWireDefaultKey(WireStyle wire) {
    switch (wire) {
      case WireStyle.getty:
        return _keyCaptionTemplateDefaultGettyJson;
      case WireStyle.imagn:
        return _keyCaptionTemplateDefaultImagnJson;
      case WireStyle.ap:
        return _keyCaptionTemplateDefaultApJson;
      case WireStyle.cp:
        return _keyCaptionTemplateDefaultCpJson;
      case WireStyle.gettyInternational:
        return _keyCaptionTemplateDefaultGettyInternationalJson;
      case WireStyle.custom:
        return null;
    }
  }

  /// User-saved baseline for a wire (used when switching to that wire in the layout builder).
  Future<CaptionTemplate?> getCaptionTemplateWireDefault(WireStyle wire) async {
    final key = _captionTemplateWireDefaultKey(wire);
    if (key == null) return null;
    final prefs = await _getPrefs();
    final decoded = CaptionTemplate.tryDecode(prefs.getString(key));
    if (decoded == null) return null;
    final sport = await getCurrentSport();
    return applyGameIdentifierForSport(decoded, wire, sport);
  }

  Future<void> saveCaptionTemplateWireDefault(
    WireStyle wire,
    CaptionTemplate template,
  ) async {
    final key = _captionTemplateWireDefaultKey(wire);
    if (key == null) return;
    final prefs = await _getPrefs();
    final normalized = template.copyWith(wireStyle: wire);
    await prefs.setString(key, normalized.encode());
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  Future<void> clearCaptionTemplateWireDefault(WireStyle wire) async {
    final key = _captionTemplateWireDefaultKey(wire);
    if (key == null) return;
    final prefs = await _getPrefs();
    await prefs.remove(key);
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  static String? _captionWireLabelKey(WireStyle wire) {
    switch (wire) {
      case WireStyle.getty:
        return _keyCaptionWireLabelGetty;
      case WireStyle.imagn:
        return _keyCaptionWireLabelImagn;
      case WireStyle.ap:
        return _keyCaptionWireLabelAp;
      case WireStyle.cp:
        return _keyCaptionWireLabelCp;
      case WireStyle.gettyInternational:
        return _keyCaptionWireLabelGettyInternational;
      case WireStyle.custom:
        return null;
    }
  }

  /// User's custom label for a built-in wire in the Caption Style menu,
  /// or `null` if the factory name (Getty USA / Imagn / AP) should be shown.
  Future<String?> getCaptionWireLabel(WireStyle wire) async {
    final key = _captionWireLabelKey(wire);
    if (key == null) return null;
    final prefs = await _getPrefs();
    final v = prefs.getString(key);
    if (v == null) return null;
    final trimmed = v.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Pass [label] = null or empty to restore the factory wire name.
  Future<void> saveCaptionWireLabel(WireStyle wire, String? label) async {
    final key = _captionWireLabelKey(wire);
    if (key == null) return;
    final prefs = await _getPrefs();
    final trimmed = label?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, trimmed);
    }
    _afterLocalPreferencesChanged();
  }

  /// One-time migration: if the user had saved a library entry called
  /// "Getty International" before it became a built-in wire, promote it to
  /// [WireStyle.gettyInternational]'s wire default and drop it from the
  /// library so the Caption Style menu doesn't double up.
  ///
  /// Safe to call repeatedly — [_keyGettyInternationalMigrationDone] short-
  /// circuits subsequent runs.
  Future<void> migrateGettyInternationalLibraryEntry() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyGettyInternationalMigrationDone) == true) return;
    final lib = await getCaptionStyleLibrary();
    final matches = lib
        .where(
            (e) => e.displayName.trim().toLowerCase() == 'getty international')
        .toList();
    if (matches.isEmpty) {
      await prefs.setBool(_keyGettyInternationalMigrationDone, true);
      return;
    }
    final first = matches.first;
    final existingWireDefault =
        await getCaptionTemplateWireDefault(WireStyle.gettyInternational);
    if (existingWireDefault == null) {
      await saveCaptionTemplateWireDefault(
        WireStyle.gettyInternational,
        first.template.copyWith(wireStyle: WireStyle.gettyInternational),
      );
    }
    final remaining =
        lib.where((e) => !matches.any((m) => m.id == e.id)).toList();
    await _saveCaptionStyleLibrary(remaining);
    await prefs.setBool(_keyGettyInternationalMigrationDone, true);
  }

  /// Rewrites the Getty wire baseline (and active template if it is Getty) to
  /// the current factory shell. Custom/saved library styles are left alone.
  Future<void> cementGettyFactoryDefaultsIfNeeded() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyGettyFactoryCementDone) == true) return;

    final factory = CaptionTemplate.getty().normalizePerOccurrenceLists();
    await saveCaptionTemplateWireDefault(WireStyle.getty, factory);
    await clearCaptionTemplateWireDefault(WireStyle.gettyInternational);

    final active = await getCaptionTemplate();
    if (active.wireStyle == WireStyle.getty ||
        active.wireStyle == WireStyle.gettyInternational) {
      final sport = await getCurrentSport();
      final withSport = await applyGameIdentifierForSport(
        factory,
        WireStyle.getty,
        sport,
      );
      await saveCaptionTemplate(withSport);
    }

    await prefs.setBool(_keyGettyFactoryCementDone, true);
  }

  /// User-named layouts saved from the caption layout builder (not the active template).
  Future<List<CaptionStyleLibraryEntry>> getCaptionStyleLibrary() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyCaptionStyleLibraryJson);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return const [];
      final out = <CaptionStyleLibraryEntry>[];
      for (final e in decoded) {
        if (e is! Map) continue;
        try {
          out.add(CaptionStyleLibraryEntry.fromJson(
            Map<String, dynamic>.from(e),
          ));
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveCaptionStyleLibrary(
    List<CaptionStyleLibraryEntry> entries,
  ) async {
    final prefs = await _getPrefs();
    final encoded = json.encode(entries.map((e) => e.toJson()).toList());
    final ok = await prefs.setString(_keyCaptionStyleLibraryJson, encoded);
    if (!ok) {
      throw StateError(
        'Could not write caption style library (preferences storage rejected the write).',
      );
    }
    _markUserTypedAppDefaultAdjustments();
    _afterLocalPreferencesChanged();
  }

  /// Appends a deep copy of [template] with a stable library [id] and [displayName].
  /// Returns the new entry’s [CaptionStyleLibraryEntry.id].
  Future<String> addCaptionStyleToLibrary({
    required String displayName,
    required CaptionTemplate template,
  }) async {
    final name = displayName.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(
          displayName, 'displayName', 'must be non-empty');
    }
    final id = 'saved_${DateTime.now().millisecondsSinceEpoch}';
    final raw =
        json.decode(json.encode(template.toJson())) as Map<String, dynamic>;
    final stored = CaptionTemplate.fromJson(raw).copyWith(id: id, name: name);
    final entry = CaptionStyleLibraryEntry(
      id: id,
      displayName: name,
      template: stored,
    );
    final list = [...await getCaptionStyleLibrary(), entry];
    await _saveCaptionStyleLibrary(list);
    return id;
  }

  /// Removes one entry from the saved caption style library by [id].
  Future<void> removeCaptionStyleFromLibrary(String id) async {
    if (id.isEmpty) return;
    final list =
        (await getCaptionStyleLibrary()).where((e) => e.id != id).toList();
    await _saveCaptionStyleLibrary(list);
  }

  /// Updates the display name (and template [CaptionTemplate.name]) for one library entry.
  Future<void> renameCaptionStyleInLibrary({
    required String id,
    required String newDisplayName,
  }) async {
    final name = newDisplayName.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(
          newDisplayName, 'newDisplayName', 'must be non-empty');
    }
    final list = await getCaptionStyleLibrary();
    final out = <CaptionStyleLibraryEntry>[];
    var found = false;
    for (final e in list) {
      if (e.id == id) {
        found = true;
        final t = e.template.copyWith(name: name);
        out.add(CaptionStyleLibraryEntry(
          id: e.id,
          displayName: name,
          template: t,
        ));
      } else {
        out.add(e);
      }
    }
    if (!found) {
      throw StateError('No saved caption style with id "$id".');
    }
    await _saveCaptionStyleLibrary(out);
  }

  /// Replaces the stored [CaptionTemplate] for one library row (same [id] and display name).
  /// Used when the user edits the active layout while a saved caption style is selected.
  Future<void> updateCaptionStyleTemplateInLibrary({
    required String id,
    required CaptionTemplate template,
  }) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'must be non-empty');
    }
    final list = await getCaptionStyleLibrary();
    final out = <CaptionStyleLibraryEntry>[];
    var found = false;
    for (final e in list) {
      if (e.id == id) {
        found = true;
        final raw =
            json.decode(json.encode(template.toJson())) as Map<String, dynamic>;
        final stored = CaptionTemplate.fromJson(raw).copyWith(
          id: e.id,
          name: e.displayName,
        );
        out.add(CaptionStyleLibraryEntry(
          id: e.id,
          displayName: e.displayName,
          template: stored,
        ));
      } else {
        out.add(e);
      }
    }
    if (!found) {
      throw StateError('No saved caption style with id "$id".');
    }
    await _saveCaptionStyleLibrary(out);
  }

  Future<GameInfo> getCaptionGameInfo() async {
    final prefs = await _getPrefs();
    return GameInfo.tryDecode(prefs.getString(_keyCaptionGameInfoJson)) ??
        const GameInfo();
  }

  Future<void> saveCaptionGameInfo(GameInfo info) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyCaptionGameInfoJson, info.encode());
    _afterLocalPreferencesChanged();
  }

  Future<void> saveLastCaptionPreviewTeams({
    required String sport,
    required String homeTeam,
    required String awayTeam,
  }) async {
    final prefs = await _getPrefs();
    final s = sport.toLowerCase().trim();
    await prefs.setString('$_keyCaptionPreviewHomePrefix$s', homeTeam);
    await prefs.setString('$_keyCaptionPreviewAwayPrefix$s', awayTeam);
  }

  Future<MapEntry<String?, String?>> getLastCaptionPreviewTeams({
    required String sport,
  }) async {
    final prefs = await _getPrefs();
    final s = sport.toLowerCase().trim();
    return MapEntry(
      prefs.getString('$_keyCaptionPreviewHomePrefix$s'),
      prefs.getString('$_keyCaptionPreviewAwayPrefix$s'),
    );
  }

  Future<void> saveStartupLastTeams({
    required String sport,
    required String homeTeam,
    required String awayTeam,
  }) async {
    final prefs = await _getPrefs();
    final s = sport.toLowerCase().trim();
    await prefs.setString('$_keyStartupLastHomePrefix$s', homeTeam);
    await prefs.setString('$_keyStartupLastAwayPrefix$s', awayTeam);
    await saveLastCaptionPreviewTeams(
      sport: s,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
    );
  }

  Future<MapEntry<String?, String?>> getStartupLastTeams({
    required String sport,
  }) async {
    final prefs = await _getPrefs();
    final s = sport.toLowerCase().trim();
    final home = prefs.getString('$_keyStartupLastHomePrefix$s');
    final away = prefs.getString('$_keyStartupLastAwayPrefix$s');
    if ((home != null && home.isNotEmpty) ||
        (away != null && away.isNotEmpty)) {
      return MapEntry(home, away);
    }
    return getLastCaptionPreviewTeams(sport: s);
  }

  /// Recent caption sessions for the desktop past-games hub (newest first).
  Future<List<CaptionRecentGameSession>> getRecentGameSessions({
    int limit = 24,
  }) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyRecentGameSessions);
    var sessions = <CaptionRecentGameSession>[];
    if (raw != null) {
      if (raw.isNotEmpty) {
        try {
          sessions = _decodeRecentGameSessions(json.decode(raw));
        } catch (_) {
          sessions = const [];
        }
      }
    } else {
      // First run only: seed from the last images folder so existing users
      // see at least one row. An explicit empty list means "cleared".
      final last = prefs.getString('last_images_folder')?.trim() ?? '';
      if (last.isNotEmpty && await Directory(last).exists()) {
        final sport = (await getCurrentSport()).trim();
        final sportKey = sport.isEmpty ? 'hockey' : sport;
        final teams = await getStartupLastTeams(sport: sportKey);
        sessions = [
          CaptionRecentGameSession(
            folderPath: last,
            sport: sportKey,
            homeTeam: teams.key?.trim() ?? '',
            awayTeam: teams.value?.trim() ?? '',
            openedAt: DateTime.now(),
          ),
        ];
        await _writeRecentGameSessions(sessions);
      } else {
        await prefs.setString(_keyRecentGameSessions, '[]');
      }
    }
    if (limit > 0 && sessions.length > limit) {
      return sessions.sublist(0, limit);
    }
    return sessions;
  }

  List<CaptionRecentGameSession> _decodeRecentGameSessions(Object? raw) {
    if (raw is! List) return const [];
    final out = <CaptionRecentGameSession>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final path = item['path']?.toString().trim() ?? '';
      if (path.isEmpty) continue;
      final sport = item['sport']?.toString().trim() ?? '';
      final home = item['home']?.toString().trim() ?? '';
      final away = item['away']?.toString().trim() ?? '';
      final openedMs = item['openedAt'];
      DateTime openedAt;
      if (openedMs is int) {
        openedAt = DateTime.fromMillisecondsSinceEpoch(openedMs);
      } else if (openedMs is num) {
        openedAt = DateTime.fromMillisecondsSinceEpoch(openedMs.toInt());
      } else {
        openedAt = DateTime.tryParse(item['openedAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
      }
      final photoRaw = item['photoCount'];
      final photoCount = photoRaw is int
          ? photoRaw
          : photoRaw is num
              ? photoRaw.toInt()
              : int.tryParse(photoRaw?.toString() ?? '');
      out.add(
        CaptionRecentGameSession(
          folderPath: path,
          sport: sport.isEmpty ? 'hockey' : sport,
          homeTeam: home,
          awayTeam: away,
          openedAt: openedAt,
          photoCount: photoCount,
        ),
      );
      if (out.length >= 40) break;
    }
    return out;
  }

  Future<void> _writeRecentGameSessions(
    List<CaptionRecentGameSession> sessions,
  ) async {
    final prefs = await _getPrefs();
    // Always persist (including `[]`) so we don't re-seed from last_images_folder.
    await prefs.setString(
      _keyRecentGameSessions,
      json.encode([
        for (final s in sessions.take(24)) s.toJson(),
      ]),
    );
  }

  /// Remembers a finished Go Time / hub reopen so desktop can resume it.
  Future<void> pushRecentGameSession({
    required String folderPath,
    required String sport,
    required String homeTeam,
    required String awayTeam,
    int? photoCount,
  }) async {
    final path = folderPath.trim();
    if (path.isEmpty) return;
    final existing = await getRecentGameSessions(limit: 40);
    final next = <CaptionRecentGameSession>[
      CaptionRecentGameSession(
        folderPath: path,
        sport: sport.trim().isEmpty ? 'hockey' : sport.trim(),
        homeTeam: homeTeam.trim(),
        awayTeam: awayTeam.trim(),
        openedAt: DateTime.now(),
        photoCount: photoCount,
      ),
      ...existing.where(
        (s) => p.normalize(s.folderPath) != p.normalize(path),
      ),
    ];
    if (next.length > 24) next.removeRange(24, next.length);
    await _writeRecentGameSessions(next);
    await (await _getPrefs()).setString('last_images_folder', path);
    _afterLocalPreferencesChanged();
  }

  Future<void> removeRecentGameSession(String folderPath) async {
    final path = p.normalize(folderPath.trim());
    if (path.isEmpty) return;
    final existing = await getRecentGameSessions(limit: 40);
    final next = [
      for (final s in existing)
        if (p.normalize(s.folderPath) != path) s,
    ];
    if (next.length == existing.length) return;
    await _writeRecentGameSessions(next);
    _afterLocalPreferencesChanged();
  }

  Future<List<MapEntry<String, String>>> getRecentMatchups({
    required String sport,
  }) async {
    final prefs = await _getPrefs();
    final raw = prefs
        .getString('$_keyRecentMatchupsPrefix${sport.toLowerCase().trim()}');
    if (raw == null || raw.isEmpty) return const [];
    try {
      return _decodeRecentMatchups(json.decode(raw));
    } catch (_) {
      return const [];
    }
  }

  List<MapEntry<String, String>> _decodeRecentMatchups(Object? raw) {
    if (raw is! List) return const [];
    final out = <MapEntry<String, String>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final away = item['away']?.toString().trim() ?? '';
      final home = item['home']?.toString().trim() ?? '';
      if (away.isEmpty || home.isEmpty || away == home) continue;
      out.add(MapEntry(away, home));
      if (out.length == 4) break;
    }
    return out;
  }

  Future<Map<String, List<Map<String, String>>>>
      _exportRecentMatchupsBySport() async {
    final out = <String, List<Map<String, String>>>{};
    for (final sport in AppDefaultsFirestoreService.catalogSports) {
      final matchups = await getRecentMatchups(sport: sport);
      out[sport] = [
        for (final e in matchups) {'away': e.key, 'home': e.value},
      ];
    }
    return out;
  }

  Future<void> _writeRecentMatchups({
    required String sport,
    required List<MapEntry<String, String>> matchups,
  }) async {
    final s = sport.toLowerCase().trim();
    if (s.isEmpty) return;
    final prefs = await _getPrefs();
    final key = '$_keyRecentMatchupsPrefix$s';
    if (matchups.isEmpty) {
      await prefs.remove(key);
      return;
    }
    await prefs.setString(
      key,
      json.encode([
        for (final e in matchups.take(4)) {'away': e.key, 'home': e.value},
      ]),
    );
  }

  /// Prepends [away] @ [home] for [sport], keeping at most four unique matchups.
  Future<void> pushRecentMatchup({
    required String sport,
    required String away,
    required String home,
  }) async {
    final a = away.trim();
    final h = home.trim();
    if (a.isEmpty || h.isEmpty || a == h) return;
    final s = sport.toLowerCase().trim();
    final existing = await getRecentMatchups(sport: s);
    final next = <MapEntry<String, String>>[
      MapEntry(a, h),
      ...existing.where((e) => !(e.key == a && e.value == h)),
    ];
    if (next.length > 4) next.removeRange(4, next.length);
    await _writeRecentMatchups(sport: s, matchups: next);
    _afterLocalPreferencesChanged();
  }

  /// Menu token for the user's favorite caption layout style (per sport).
  Future<String?> getFavoriteCaptionStyleToken(
      {String sport = 'baseball'}) async {
    final prefs = await _getPrefs();
    return prefs.getString(
      '${_keyFavoriteCaptionStylePrefix}${sport.toLowerCase().trim()}',
    );
  }

  Future<void> saveFavoriteCaptionStyleToken(
    String? token, {
    String sport = 'baseball',
  }) async {
    final prefs = await _getPrefs();
    final key =
        '${_keyFavoriteCaptionStylePrefix}${sport.toLowerCase().trim()}';
    if (token == null || token.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, token.trim());
    }
    _afterLocalPreferencesChanged();
  }

  /// One of `gettyImages`, `imagn`, `ap`.
  Future<String> getCaptionCreditSampleAgency() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keyCaptionCreditSampleAgency);
    if (v == 'imagn') return 'imagn';
    if (v == 'ap') return 'ap';
    if (v == 'gettyImages') return 'gettyImages';
    return 'gettyImages';
  }

  Future<void> saveCaptionCreditSampleAgency(String value) async {
    final prefs = await _getPrefs();
    final v = value == 'imagn' || value == 'ap' || value == 'gettyImages'
        ? value
        : 'gettyImages';
    await prefs.setString(_keyCaptionCreditSampleAgency, v);
    _afterLocalPreferencesChanged();
  }

  // Clear all preferences
  Future<void> clearAllPreferences() async {
    final prefs = await _getPrefs();
    await prefs.clear();
  }

  // --- App originals (Firebase catalog) — IPTC templates + restore ---

  Future<Set<String>> getHiddenIptcTemplateIds() async {
    final prefs = await _getPrefs();
    final list = prefs.getStringList(_keyHiddenIptcTemplateIds);
    if (list == null) return <String>{};
    return list.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
  }

  Future<void> hideIptcTemplate(String templateId) async {
    final id = templateId.trim();
    if (id.isEmpty) return;
    final hidden = await getHiddenIptcTemplateIds();
    hidden.add(id);
    final prefs = await _getPrefs();
    await prefs.setStringList(_keyHiddenIptcTemplateIds, hidden.toList());
  }

  Future<void> clearHiddenIptcTemplateIds() async {
    final prefs = await _getPrefs();
    await prefs.remove(_keyHiddenIptcTemplateIds);
  }

  Future<String?> getSelectedIptcTemplateId() async {
    final prefs = await _getPrefs();
    final v = prefs.getString(_keySelectedIptcTemplateId);
    if (v == null || v.trim().isEmpty) return null;
    return v.trim();
  }

  Future<void> setSelectedIptcTemplateId(
    String id, {
    bool syncCloud = true,
  }) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keySelectedIptcTemplateId, id.trim());
    if (syncCloud) _afterLocalPreferencesChanged();
  }

  Future<List<IptcTemplateCatalogEntry>> getLocalIptcTemplates() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyLocalIptcTemplates);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return const [];
      final out = <IptcTemplateCatalogEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          final parsed = IptcTemplateCatalogEntry.fromMap(
            Map<String, dynamic>.from(item),
          );
          if (parsed != null) out.add(parsed);
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveLocalIptcTemplates(
    List<IptcTemplateCatalogEntry> templates, {
    bool syncCloud = true,
  }) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyLocalIptcTemplates,
      json.encode(templates.map((e) => e.toFirestore()).toList()),
    );
    if (syncCloud) _afterLocalPreferencesChanged();
  }

  String _iptcWirePresetKey(WireStyle wire) =>
      '$_keyIptcWirePresetPrefix${wire.name}';

  String _iptcWireClearedKey(WireStyle wire) =>
      '$_keyIptcWireClearedPrefix${wire.name}';

  /// Each sport keeps its own IPTC template per wire: a basketball headline,
  /// venue and special instructions must not turn up on a baseball game.
  Future<String> _iptcSportSuffix(String? sport) async {
    final s = (sport ?? await getCurrentSport()).trim().toLowerCase();
    return s.isEmpty ? '' : '__$s';
  }

  /// Fields that describe one event or league. They never carry over from the
  /// old one-per-wire template to a different sport.
  static const Set<String> _iptcEventPresetKeys = {
    'Headline',
    'Object Name',
    'MEID',
    'Stadium',
    'Location',
    'City',
    'Province/State',
    'Country',
    'Country Code',
    'Special Instructions',
    'Keywords',
    'Personality',
    'Caption',
    'Category',
    'Supp Cat 1',
    'Supp Cat 2',
    'Supp Cat 3',
  };

  /// Sport a one-per-wire template was written for, read from its own words.
  static String? _sportOfLegacyIptcPreset(Map<String, String> preset) {
    final text = preset.values.join(' ').toLowerCase();
    const words = {
      'wnba': ['wnba'],
      'basketball': ['basketball', 'nba'],
      'baseball': ['baseball', 'mlb'],
      'hockey': ['hockey', 'nhl'],
      'soccer': ['soccer', 'mls'],
    };
    for (final entry in words.entries) {
      for (final word in entry.value) {
        if (RegExp('\\b$word\\b').hasMatch(text)) return entry.key;
      }
    }
    return null;
  }

  /// NBA and WNBA share one basketball template to start from.
  static bool _legacyIptcPresetIsFor(Map<String, String> preset, String sport) {
    String family(String? s) => s == 'wnba' ? 'basketball' : (s ?? '');
    return family(_sportOfLegacyIptcPreset(preset)) == family(sport);
  }

  Future<void> saveIptcWirePreset(
    WireStyle wire, {
    required Map<String, String> preset,
    List<String> clearedFields = const [],
    String? sport,
  }) async {
    final prefs = await _getPrefs();
    final suffix = await _iptcSportSuffix(sport);
    final key = '${_iptcWirePresetKey(wire)}$suffix';
    // An emptied template is stored as "{}" so the old one-per-wire template
    // does not come back for this sport.
    await prefs.setString(key, json.encode(preset));
    final clearedKey = '${_iptcWireClearedKey(wire)}$suffix';
    await prefs.setStringList(clearedKey, clearedFields);
  }

  Map<String, String> _decodeIptcPreset(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return decoded.map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, String>> getIptcWirePreset(
    WireStyle wire, {
    String? sport,
  }) async {
    final prefs = await _getPrefs();
    final suffix = await _iptcSportSuffix(sport);
    final own = prefs.getString('${_iptcWirePresetKey(wire)}$suffix');
    if (own != null) return _decodeIptcPreset(own);
    // First use for this sport: start from the old one-per-wire template.
    final legacy = _decodeIptcPreset(prefs.getString(_iptcWirePresetKey(wire)));
    if (legacy.isEmpty || suffix.isEmpty) return legacy;
    if (_legacyIptcPresetIsFor(legacy, suffix.substring(2))) return legacy;
    // Another sport's template: keep who made the photo, drop the event.
    return {
      for (final entry in legacy.entries)
        if (!_iptcEventPresetKeys.contains(
          IptcTemplateApplyService.toPresetKey(entry.key),
        ))
          entry.key: entry.value,
    };
  }

  Future<List<String>> getIptcWireClearedFields(
    WireStyle wire, {
    String? sport,
  }) async {
    final prefs = await _getPrefs();
    final suffix = await _iptcSportSuffix(sport);
    final own = prefs.getStringList('${_iptcWireClearedKey(wire)}$suffix');
    if (own != null) return own;
    if (suffix.isNotEmpty) {
      final legacy =
          _decodeIptcPreset(prefs.getString(_iptcWirePresetKey(wire)));
      if (legacy.isNotEmpty &&
          !_legacyIptcPresetIsFor(legacy, suffix.substring(2))) {
        return const [];
      }
    }
    return prefs.getStringList(_iptcWireClearedKey(wire)) ?? const [];
  }

  /// Writes [selected_metadata_preset] for the active wire from per-wire storage.
  Future<void> syncActiveMetadataPresetFromWire(
    WireStyle wire, {
    String? sport,
  }) async {
    final preset = await getIptcWirePreset(wire, sport: sport);
    final cleared = await getIptcWireClearedFields(wire, sport: sport);
    final prefs = await _getPrefs();
    if (preset.isNotEmpty) {
      await prefs.setString(
        'selected_metadata_preset',
        json.encode(preset),
      );
    } else {
      await prefs.remove('selected_metadata_preset');
    }
    await prefs.setStringList(
      'selected_metadata_preset_cleared_fields',
      cleared,
    );
    await setSelectedIptcTemplateId(
        AppDefaultsFirestoreService.templateIdForWire(wire));
  }

  Future<void> applyIptcCatalogToLocal(
    List<IptcTemplateCatalogEntry> templates,
  ) async {
    for (final t in templates) {
      await saveIptcWirePreset(
        t.wireStyle,
        preset: t.preset,
        clearedFields: t.clearedFields,
      );
    }
    if (templates.isNotEmpty) {
      final wire = templates.first.wireStyle;
      await syncActiveMetadataPresetFromWire(wire);
    }
  }

  /// Publish one verb's wording into Firebase app originals for [sport].
  ///
  /// Merges into the existing published sport bundle (or the local export if
  /// none is cached). Does not overwrite other users' personal prefs — they
  /// only pick this up on restore / first seed.
  Future<void> publishVerbAsAppDefault({
    required String sport,
    required String verbKey,
    required Map<String, dynamic> override,
  }) async {
    final normalized = sport.toLowerCase().trim();
    await AppDefaultsFirestoreService.fetchAndCacheAppDefaults(
      forceNetwork: true,
    );
    final cached = await AppDefaultsFirestoreService.getCachedSportVerbSettings(
        normalized);
    final localExport = await exportVerbSettingsBySport();
    final local = localExport[normalized] ?? <String, dynamic>{};
    // Prefer published app originals as the base so we only change this verb.
    final bundle = Map<String, dynamic>.from(
      (cached != null && cached.isNotEmpty) ? cached : local,
    );
    for (final key in local.keys) {
      if (!bundle.containsKey(key) || bundle[key] == null) {
        bundle[key] = local[key];
      }
    }

    final overrides = Map<String, dynamic>.from(
      (bundle['verbOverrides'] as Map?) ??
          (local['verbOverrides'] as Map?) ??
          const {},
    );
    overrides[verbKey] = Map<String, dynamic>.from(override);
    bundle['verbOverrides'] = overrides;

    final wordingDefaults = Map<String, dynamic>.from(
      (bundle['verbWordingDefaults'] as Map?) ??
          (local['verbWordingDefaults'] as Map?) ??
          const {},
    );
    wordingDefaults[verbKey] = Map<String, dynamic>.from(override);
    bundle['verbWordingDefaults'] = wordingDefaults;

    final singular = (override['verbPhrase'] as String?)?.trim();
    if (singular != null && singular.isNotEmpty) {
      final wordings = Map<String, dynamic>.from(
        (bundle['customVerbWordings'] as Map?) ??
            (local['customVerbWordings'] as Map?) ??
            const {},
      );
      wordings[verbKey] = singular;
      bundle['customVerbWordings'] = wordings;
    }

    // Prefer keeping catalog structure fields from local when cache was sparse.
    for (final key in [
      'categoryOrder',
      'verbOrder',
      'favoriteVerbs',
      'favoriteTeams',
      'customVerbs',
      'deletedVerbs',
    ]) {
      if (!bundle.containsKey(key) && local.containsKey(key)) {
        bundle[key] = local[key];
      }
    }

    await AppDefaultsFirestoreService.publishVerbsForSport(normalized, bundle);
    await setSportDefault(
      normalized,
      VerbDefaultsBundle.withoutFavoriteVerbs(bundle),
    );
  }

  /// Per-sport verb bundle for admin publish (matches export format).
  Future<Map<String, Map<String, dynamic>>> exportVerbSettingsBySport() async {
    final out = <String, Map<String, dynamic>>{};
    for (final sport in AppDefaultsFirestoreService.catalogSports) {
      out[sport] = {
        'categoryOrder': await getCategoryOrder(sport: sport),
        'verbOrder': await getVerbOrder(sport: sport),
        // Personal — export for backup/sync only; publish paths strip these.
        'favoriteVerbs': (await getFavoriteVerbs(sport: sport)).toList(),
        'favoritePlayers': (await getFavoritePlayers(sport: sport)).toList(),
        'favoriteTeams': (await getFavoriteTeams(sport: sport)).toList(),
        'customVerbWordings': await getCustomVerbWordings(sport: sport),
        'verbOverrides': await getVerbOverrides(sport: sport),
        'categoryOverrides': await getVerbCategoryOverrides(sport: sport),
        'verbWordingDefaults': await getVerbWordingDefaults(sport: sport),
        'customVerbs': await getCustomVerbs(sport: sport),
        'deletedVerbs': (await getDeletedVerbs(sport: sport)).toList(),
        VerbDefaultsBundle.catalogCompleteKey:
            await getVerbCatalogComplete(sport: sport),
      };
      out[sport] = VerbDefaultsBundle.ensureComplete(out[sport]!, sport);
    }
    return out;
  }

  /// When the user has no saved category order for [sport], apply cached app defaults.
  Future<void> seedVerbsFromAppDefaultsIfEmpty(String sport) async {
    final prefs = await _getPrefs();
    if (prefs.containsKey(_getCategoryOrderKey(sport))) return;
    final slice =
        await AppDefaultsFirestoreService.getCachedSportVerbSettings(sport);
    if (slice == null || slice.isEmpty) return;
    await importPreferences({
      'verbSettingsBySport': {
        sport: VerbDefaultsBundle.withoutFavoriteVerbs(slice),
      },
    });
  }

  /// Seeds the local caption style library from app defaults when the user has
  /// never saved any custom styles. Local customisations are always preserved.
  Future<void> seedCaptionStyleLibraryFromAppDefaultsIfEmpty() async {
    final existing = await getCaptionStyleLibrary();
    if (existing.isNotEmpty) return;
    final rawMaps =
        await AppDefaultsFirestoreService.getCachedCaptionStyleLibrary();
    if (rawMaps.isEmpty) return;
    final entries = <CaptionStyleLibraryEntry>[];
    for (final map in rawMaps) {
      try {
        entries.add(CaptionStyleLibraryEntry.fromJson(map));
      } catch (_) {}
    }
    if (entries.isEmpty) return;
    _beginSuppressUserTypedMark();
    try {
      await _saveCaptionStyleLibrary(entries);
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  /// Seeds caption wire layout defaults from the published catalog when the
  /// user has never saved any wire baseline.
  Future<void> seedCaptionWireDefaultsFromAppDefaultsIfEmpty() async {
    final prefs = await _getPrefs();
    final anySaved = AppDefaultsFirestoreService.captionWireStyles.any((wire) {
      final key = _captionTemplateWireDefaultKey(wire);
      return key != null && prefs.containsKey(key);
    });
    if (anySaved) return;
    final catalog = AppDefaultsFirestoreService.getCachedCatalog();
    final defaults = catalog?.captionTemplateWireDefaults ?? const {};
    if (defaults.isEmpty) return;
    await importPreferences({'captionTemplateWireDefaults': defaults});
  }

  /// Seeds per-wire/per-sport game identifier phrases when none are saved.
  Future<void> seedGameIdentifiersFromAppDefaultsIfEmpty() async {
    final local = await getGameIdentifierByWireAndSport();
    if (local.isNotEmpty) return;
    final catalog = AppDefaultsFirestoreService.getCachedCatalog();
    final fromCatalog = catalog?.gameIdentifierByWireAndSport ?? const {};
    _beginSuppressUserTypedMark();
    try {
      if (fromCatalog.isNotEmpty) {
        await saveGameIdentifierByWireAndSport(fromCatalog);
        return;
      }
      if ((catalog?.captionTemplateWireDefaults ?? const {}).isNotEmpty) {
        await saveGameIdentifierByWireAndSport(
          AppDefaultsFirestoreService.seededGameIdentifierByWireAndSport(),
        );
      }
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  /// Seeds all published app defaults into empty local prefs (verbs, caption
  /// styles, wire layouts, game identifiers). Never overwrites existing data.
  Future<void> seedAllFromAppDefaultsIfEmpty() async {
    _beginSuppressUserTypedMark();
    try {
      for (final sport in AppDefaultsFirestoreService.catalogSports) {
        await seedVerbsFromAppDefaultsIfEmpty(sport);
      }
      await seedCaptionStyleLibraryFromAppDefaultsIfEmpty();
      await seedCaptionWireDefaultsFromAppDefaultsIfEmpty();
      await seedGameIdentifiersFromAppDefaultsIfEmpty();
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  /// Fetch Firebase `appDefaults/current` (public read — no sign-in required)
  /// and seed empty local prefs. Safe for skip-sign-in and signed-in users.
  ///
  /// Does not sync cloud user prefs. IPTC templates remain in the appDefaults
  /// cache for readers ([AppDefaultsFirestoreService.getVisibleIptcTemplates]).
  ///
  /// Seeded keys alone do not block later first-sign-in apply — only
  /// [hasUserTypedAppDefaultAdjustments] (real edits) keeps local values.
  Future<void> ensureAppDefaultsHydrated({bool forceNetwork = false}) async {
    await AppDefaultsFirestoreService.fetchAndCacheAppDefaults(
      forceNetwork: forceNetwork,
    );
    if (forceAdminVerbsPreservingCustomsUntilRelease) {
      await forceAdminVerbsPreservingUserCustoms();
    }
    await seedAllFromAppDefaultsIfEmpty();
  }

  void _markUserTypedAppDefaultAdjustments() {
    if (_suppressUserTypedMark) return;
    unawaited(() async {
      try {
        final prefs = await _getPrefs();
        await prefs.setBool(_keyUserTypedAppDefaultAdjustments, true);
      } catch (_) {}
    }());
  }

  /// True only when the user personally edited verbs / caption styles / wires
  /// (or legacy signs of that). Auto-seeded defaults do not count.
  Future<bool> hasUserTypedAppDefaultAdjustments() async {
    final prefs = await _getPrefs();
    if (prefs.getBool(_keyUserTypedAppDefaultAdjustments) == true) {
      return true;
    }

    // Legacy installs (before the flag): only clear personal edits count.
    for (final sport in AppDefaultsFirestoreService.catalogSports) {
      if (_rawJsonListNonEmpty(prefs.getString(_getCustomVerbsKey(sport)))) {
        return true;
      }
      if (_rawJsonListNonEmpty(prefs.getString(_getDeletedVerbsKey(sport)))) {
        return true;
      }
      final catalogSlice = AppDefaultsFirestoreService.getCachedCatalog()
          ?.sportVerbSettings(sport);
      if (_rawStringMapDiffersFromCatalog(
        prefs.getString(_getCustomVerbWordingsKey(sport)),
        catalogSlice?['customVerbWordings'],
      )) {
        return true;
      }
      if (_rawOverrideMapDiffersFromCatalog(
        prefs.getString(_getVerbOverridesKey(sport)),
        catalogSlice?['verbOverrides'],
      )) {
        return true;
      }
    }

    final savedDefault = await getSavedDefaultPreferences();
    return savedDefault != null && savedDefault.isNotEmpty;
  }

  static bool _rawJsonListNonEmpty(String? raw) {
    if (raw == null || raw.isEmpty || raw == '[]') return false;
    try {
      final decoded = json.decode(raw);
      return decoded is List && decoded.isNotEmpty;
    } catch (_) {
      return true;
    }
  }

  static bool _rawStringMapDiffersFromCatalog(String? raw, dynamic catalogRaw) {
    if (raw == null || raw.isEmpty || raw == '{}') return false;
    Map<String, String> local;
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return true;
      local = decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return true;
    }
    if (local.isEmpty) return false;
    final catalog = <String, String>{};
    if (catalogRaw is Map) {
      catalogRaw.forEach((k, v) {
        catalog[k.toString()] = v.toString();
      });
    }
    if (local.length != catalog.length) return true;
    for (final entry in local.entries) {
      if (catalog[entry.key] != entry.value) return true;
    }
    return false;
  }

  static bool _rawOverrideMapDiffersFromCatalog(
      String? raw, dynamic catalogRaw) {
    if (raw == null || raw.isEmpty || raw == '{}') return false;
    Map<String, dynamic> local;
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return true;
      local = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return true;
    }
    if (local.isEmpty) return false;
    final catalog = <String, dynamic>{};
    if (catalogRaw is Map) {
      catalogRaw.forEach((k, v) {
        catalog[k.toString()] = v;
      });
    }
    if (local.length != catalog.length) return true;
    for (final entry in local.entries) {
      final catalogValue = catalog[entry.key];
      if (catalogValue == null) return true;
      try {
        if (json.encode(entry.value) != json.encode(catalogValue)) return true;
      } catch (_) {
        return true;
      }
    }
    return false;
  }

  /// First cloud account setup: always load published app defaults unless the
  /// user already typed personal adjustments. Seeded-but-untouched local prefs
  /// are replaced. Later admin edits never overwrite existing accounts
  /// automatically (use [restoreAppOriginals]).
  Future<void> applyPublishedAppDefaultsForFirstSignIn() async {
    await AppDefaultsFirestoreService.fetchAndCacheAppDefaults(
      forceNetwork: true,
    );
    if (await hasUserTypedAppDefaultAdjustments()) {
      await seedAllFromAppDefaultsIfEmpty();
      return;
    }
    final catalog = AppDefaultsFirestoreService.getCachedCatalog();
    if (catalog == null) {
      await seedAllFromAppDefaultsIfEmpty();
      return;
    }
    _beginSuppressUserTypedMark();
    try {
      await _applyCatalogBaseline(catalog);
      final rawMaps = catalog.captionStyleLibrary;
      if (rawMaps.isNotEmpty) {
        final entries = <CaptionStyleLibraryEntry>[];
        for (final map in rawMaps) {
          try {
            entries.add(CaptionStyleLibraryEntry.fromJson(map));
          } catch (_) {}
        }
        if (entries.isNotEmpty) {
          await _saveCaptionStyleLibrary(entries);
        }
      }
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  Future<void> _applyCatalogBaseline(AppDefaultsCatalog catalog) async {
    if (catalog.verbSettingsBySport.isNotEmpty) {
      await importPreferences({
        'verbSettingsBySport': catalog.verbSettingsBySport,
      });
    }
    if (catalog.captionTemplateWireDefaults.isNotEmpty) {
      await importPreferences({
        'captionTemplateWireDefaults': catalog.captionTemplateWireDefaults,
      });
    }
    if (catalog.gameIdentifierByWireAndSport.isNotEmpty) {
      await importPreferences({
        'gameIdentifierByWireAndSport': catalog.gameIdentifierByWireAndSport,
      });
    } else if (catalog.captionTemplateWireDefaults.isNotEmpty) {
      await saveGameIdentifierByWireAndSport(
        AppDefaultsFirestoreService.seededGameIdentifierByWireAndSport(),
      );
    }
  }

  /// Replace local verb catalogs with published admin originals for every sport.
  /// Preserves each sport's personal [customVerbs], favorites, and favorite teams.
  ///
  /// Used while [forceAdminVerbsPreservingCustomsUntilRelease] is true.
  /// Map keys sorted recursively, so equal settings encode identically no
  /// matter what order they were built in.
  static Object? _canonicalJson(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: _canonicalJson(v[k])};
    }
    if (v is Iterable) return [for (final e in v) _canonicalJson(e)];
    return v;
  }

  Future<bool> forceAdminVerbsPreservingUserCustoms() async {
    final catalog = AppDefaultsFirestoreService.getCachedCatalog();
    if (catalog == null || catalog.verbSettingsBySport.isEmpty) {
      return false;
    }

    final bySport = <String, Map<String, dynamic>>{};
    var changed = false;
    _beginSuppressUserTypedMark();
    try {
      // Read the current settings once (was re-exported for every sport,
      // which stalled the UI at launch).
      final existing = await exportVerbSettingsBySport();
      for (final sport in AppDefaultsFirestoreService.catalogSports) {
        final adminRaw = catalog.sportVerbSettings(sport);
        if (adminRaw == null || adminRaw.isEmpty) continue;

        final admin = VerbDefaultsBundle.ensureComplete(
          Map<String, dynamic>.from(adminRaw),
          sport,
        );
        final userCustoms = await getCustomVerbs(sport: sport);
        final favorites = await getFavoriteVerbs(sport: sport);
        final favoriteTeams = await getFavoriteTeams(sport: sport);
        final favoritePlayers = await getFavoritePlayers(sport: sport);

        final adminCustoms = <Map<String, dynamic>>[
          for (final raw in ((admin['customVerbs'] as List?) ?? const []))
            if (raw is Map) Map<String, dynamic>.from(raw),
        ];
        final adminOverrides = Map<String, dynamic>.from(
          (admin['verbOverrides'] as Map?) ?? const {},
        );
        final mergedCustoms = _mergeCustomVerbLists(
          adminCustoms: adminCustoms,
          userCustoms: userCustoms,
          adminOverrides: adminOverrides,
        );

        final next = Map<String, dynamic>.from(admin);
        next['customVerbs'] = mergedCustoms;
        next['favoriteVerbs'] = favorites.toList();
        next['favoriteTeams'] = favoriteTeams.toList();
        next['favoritePlayers'] = favoritePlayers.toList();
        final complete = VerbDefaultsBundle.ensureComplete(next, sport);
        bySport[sport] = complete;

        final before = existing[sport];
        try {
          // Compare only fields the local store actually keeps: catalog-only
          // keys (e.g. defaultCategories) never round-trip, and used to make
          // this look changed on every launch — a full rewrite + upload.
          final bm = before;
          final keys = bm == null ? complete.keys : bm.keys;
          final differs = bm == null ||
              keys.any((k) =>
                  json.encode(_canonicalJson(bm[k])) !=
                  json.encode(_canonicalJson(complete[k])));
          if (differs) {
            changed = true;
          }
        } catch (_) {
          changed = true;
        }
      }

      if (bySport.isEmpty) return false;
      // Nothing differs: skip the full rewrite (and the caller's upload).
      if (!changed) return false;
      await importPreferences({'verbSettingsBySport': bySport});
      return changed;
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  static List<Map<String, dynamic>> _mergeCustomVerbLists({
    required List<Map<String, dynamic>> adminCustoms,
    required List<Map<String, dynamic>> userCustoms,
    required Map<String, dynamic> adminOverrides,
  }) {
    final byKey = <String, Map<String, dynamic>>{};
    String keyOf(Map<String, dynamic> raw) =>
        (raw['key'] ?? raw['label'] ?? '').toString().trim();

    for (final raw in adminCustoms) {
      final key = keyOf(raw);
      if (key.isEmpty) continue;
      byKey[key.toLowerCase()] = Map<String, dynamic>.from(raw);
    }
    for (final raw in userCustoms) {
      final key = keyOf(raw);
      if (key.isEmpty) continue;
      final lower = key.toLowerCase();
      if (byKey.containsKey(lower)) continue;
      final overrideHit = adminOverrides.keys.any(
        (k) => k.toString().trim().toLowerCase() == lower,
      );
      if (overrideHit) continue;
      byKey[lower] = Map<String, dynamic>.from(raw);
    }
    return byKey.values.toList();
  }

  /// Fetches latest app originals from Firebase and applies verbs + caption structures.
  /// Explicit user action — this is how existing users pick up admin default changes.
  Future<void> restoreAppOriginals() async {
    await AppDefaultsFirestoreService.fetchAndCacheAppDefaults(
      forceNetwork: true,
    );
    final catalog = AppDefaultsFirestoreService.getCachedCatalog();
    if (catalog == null) {
      throw StateError(
        'Could not load app originals. Sign in and check your connection.',
      );
    }
    _beginSuppressUserTypedMark();
    try {
      await _applyCatalogBaseline(catalog);
      // Force caption style library back to the published catalog.
      final rawMaps = catalog.captionStyleLibrary;
      if (rawMaps.isNotEmpty) {
        final entries = <CaptionStyleLibraryEntry>[];
        for (final map in rawMaps) {
          try {
            entries.add(CaptionStyleLibraryEntry.fromJson(map));
          } catch (_) {}
        }
        if (entries.isNotEmpty) {
          await _saveCaptionStyleLibrary(entries);
        }
      }
      final prefs = await _getPrefs();
      await prefs.setBool(_keyUserTypedAppDefaultAdjustments, false);
    } finally {
      _endSuppressUserTypedMark();
    }
  }

  /// Reset to defaults. If a "Save as default" bundle exists, restores that; otherwise clears and applies hardcoded defaults.
  Future<void> resetToDefaults() async {
    final savedDefault = await getSavedDefaultPreferences();
    if (savedDefault != null && savedDefault.isNotEmpty) {
      await clearAllPreferences();
      await importPreferences(savedDefault);
      await saveAsDefaultPreferences();
      return;
    }
    await clearAllPreferences();
    await saveCategoryOrder([
      'Offense',
      'Defense',
      'Running',
      'Reactions',
      'Non Game-Action',
      'Favorites',
    ]);
    await savePlaceFirebarOnRight(true);
    await saveCaptionEntryMode('keyboard_fire');
  }

  Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }
}

/// One named caption layout stored in [PreferencesService] (library, not active template).
class CaptionStyleLibraryEntry {
  const CaptionStyleLibraryEntry({
    required this.id,
    required this.displayName,
    required this.template,
  });

  final String id;
  final String displayName;
  final CaptionTemplate template;

  Map<String, dynamic> toJson() => {
        'id': id,
        'displayName': displayName,
        'template': template.toJson(),
      };

  factory CaptionStyleLibraryEntry.fromJson(Map<String, dynamic> j) {
    final templateRaw = j['template'];
    if (templateRaw is! Map) {
      throw FormatException('CaptionStyleLibraryEntry missing template map');
    }
    return CaptionStyleLibraryEntry(
      id: j['id']?.toString() ?? 'saved_unknown',
      displayName: (j['displayName'] ?? j['name'] ?? 'Saved style').toString(),
      template: CaptionTemplate.fromJson(
        Map<String, dynamic>.from(templateRaw),
      ),
    );
  }
}

/// One remembered caption session for the desktop past-games hub.
class CaptionRecentGameSession {
  const CaptionRecentGameSession({
    required this.folderPath,
    required this.sport,
    required this.homeTeam,
    required this.awayTeam,
    required this.openedAt,
    this.photoCount,
  });

  final String folderPath;
  final String sport;
  final String homeTeam;
  final String awayTeam;
  final DateTime openedAt;
  final int? photoCount;

  Map<String, dynamic> toJson() => {
        'path': folderPath,
        'sport': sport,
        'home': homeTeam,
        'away': awayTeam,
        'openedAt': openedAt.millisecondsSinceEpoch,
        if (photoCount != null) 'photoCount': photoCount,
      };
}
