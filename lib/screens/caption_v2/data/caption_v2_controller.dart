import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Color;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../caption_style/caption_frame.dart';
import '../../../caption_style/verb_suggestion_ranker.dart';
import '../../../caption_style/caption_formula_renderer.dart';
import '../../../caption_style/caption_session_context.dart';
import '../../../caption_style/caption_style_catalog.dart';
import '../../../caption_style/getty_editors_note.dart';
import '../../../caption_style/getty_note_variant.dart';
import '../../../caption_style/caption_template.dart';
import '../../../caption_style/caption_text_normalize.dart';
import '../../../caption_style/game_info.dart';
import '../../../caption_style/sport_verb_categories.dart';
import '../../../caption_style/verb_authoring_model.dart';
import '../../../caption_style/verb_category_colors.dart';
import '../../../caption_style/verb_caption_wording.dart';
import '../../../caption_style/verb_game_timing.dart';
import '../../../caption_style/verb_index_filter_mode.dart';
import '../../../caption_style/verb_sort_mode.dart';
import '../../../caption_style/verb_sub_options.dart';
import '../../../caption_style/wire_iptc_specs.dart';
import '../../../metadata/caption_metadata_writer.dart';
import '../../../metadata/jpeg/dart_jpeg_caption_writer.dart';
import '../../../metadata/jpeg/dart_jpeg_metadata_reader.dart';
import '../../../metadata/jpeg/jpeg_pick_flags.dart';
import '../../../services/user_preferences_firestore_service.dart';
import '../../../services/ai_features.dart';
import '../../../services/api_manager.dart';
import '../../../services/flofile_storage_service.dart';
import '../../../services/burst_detection_sound.dart';
import '../../../services/card_ingest_service.dart';
import '../../../services/voice_pick_parser.dart';
import '../../../services/ftp_complete_sound.dart';
import '../../../services/ftp_rename_template.dart';
import '../../../services/ftpclient_service.dart';
import '../../../services/usage_analytics_service.dart';
import '../../../services/number_sequence_service.dart';
import '../../../services/flo_caption_mark.dart';
import '../../../services/iptc_template_apply_service.dart';
import '../../../services/iptc_template_import_service.dart';
import '../../../services/jersey_ocr_channel.dart';
import '../../../services/jersey_scan_store.dart';
import '../layout/ai_folder_options_dialog.dart' show AiFolderOptions;
import '../../../services/ai_captioner.dart';
import '../../../services/training_print_service.dart';
import '../../../services/claude_connector_server.dart';
import '../../../services/claude_verb_picker.dart';
import '../../../services/verb_classifier_channel.dart';
import '../../../services/mlb_api_service.dart';
import '../../../services/mlb_inning_feature_gate.dart';
import '../../../services/mlb_inning_from_timestamp_service.dart';
import '../../../services/preferences_service.dart';
import '../../../services/bluetooth_remote/wheel_categories.dart';
import '../../../services/roster_history_service.dart';
import '../../../services/camera_serial_service.dart';
import '../../../services/admin_service.dart';
import '../../../services/crash_reporting_service.dart';
import '../../../config/tank01_config.dart';
import '../../../utils/background_task_bridge.dart';
import '../../../utils/exiftool_helper.dart';
import '../../../utils/live_activity_bridge.dart';
import '../../../utils/default_verb_keywords.dart';
import '../../../utils/image_file_operations.dart';
import 'staff_line.dart';
import '../../../utils/image_file_ready.dart';
import '../../../utils/native_file_picker.dart';
import '../../../utils/oriented_image_bytes.dart';
import '../../../utils/photo_write_queue.dart';
import '../widgets/frame_status_dot.dart';
import '../../../widgets/top_toast.dart';
import 'burst_groups.dart';
import 'caption_file_class.dart';
import 'caption_transfer_payload.dart';
import 'caption_v2_caption_domain.dart';
import 'effective_verb_catalog.dart';
import 'firebar_shorthand.dart';
import 'caption_history.dart';
import 'ftp_history.dart';
import 'iptc_caption_writer.dart';
import 'team_abbrev.dart';

/// Snackbar payload after toggling Freeform.
class FreeformToggleResult {
  const FreeformToggleResult({
    required this.hadUserContent,
    required this.wasExternal,
    required this.undo,
  });

  final bool hadUserContent;
  final bool wasExternal;
  final CaptionUndoSnapshot undo;
}

/// Board state for Freeform Undo.
/// A caption FloFile wrote by itself and nobody has verified yet.
class _AutoCaption {
  const _AutoCaption({
    required this.path,
    required this.before,
    required this.timingBefore,
    required this.timingAfter,
    required this.writtenAt,
    required this.evidence,
  });

  final String path;
  final CaptionUndoSnapshot before;
  final CaptionTimingState timingBefore;
  final CaptionTimingState timingAfter;
  final DateTime writtenAt;
  final String evidence;
}

/// The period buttons, for putting them back on Undo.
typedef CaptionTimingState = ({
  bool preGame,
  bool postGame,
  bool picked,
  int inning,
  String? half,
  bool byQuarter,
});

class CaptionUndoSnapshot {
  const CaptionUndoSnapshot({
    required this.selectedPlayers,
    required this.selectedPlayer,
    required this.selectedIsHome,
    required this.teamPlayersIsHome,
    required this.opposingTeamPlayersIsHome,
    required this.withTeammatesIsHome,
    required this.selectedVerb,
    required this.customVerbPhrase,
    required this.freeformMode,
    required this.freeformLead,
    required this.freeformFrozen,
    required this.manualCaptionOverride,
    required this.externalCaptionEdited,
    required this.captionSelectionStarted,
  });

  final List<RosterHit> selectedPlayers;
  final Player? selectedPlayer;
  final bool selectedIsHome;
  final bool? teamPlayersIsHome;
  final bool? opposingTeamPlayersIsHome;
  final bool? withTeammatesIsHome;
  final String? selectedVerb;
  final String customVerbPhrase;
  final bool freeformMode;
  final String freeformLead;
  final bool freeformFrozen;
  final String? manualCaptionOverride;
  final bool externalCaptionEdited;
  final bool captionSelectionStarted;
}

class LastUsedCombo {
  const LastUsedCombo({
    required this.verb,
    required this.rbi,
    this.playerLabel,
    this.verbLabel,
  });

  final String verb;
  final int rbi;
  final String? playerLabel;
  final String? verbLabel;

  String get chipLabel {
    final r = rbi > 0 ? ' · RBI $rbi' : '';
    return '${verbLabel ?? _verbChip(verb)}$r';
  }
}

class SearchHit {
  const SearchHit({
    required this.kind,
    required this.label,
    required this.apply,
    this.aliases = const [],
    this.shortcutLabel,
  });

  final String kind;
  final String label;
  final VoidCallback apply;
  final List<String> aliases;
  final String? shortcutLabel;
}

/// How a player was added to the caption selection.
enum PlayerInputSource {
  /// Clicked in roster / drum / jersey keypad / search.
  user,

  /// Chosen from on-photo text recognition (OCR).
  textRecognition,

  /// Typed as a custom name.
  typed,

  /// Spoken into the mic (voice pick).
  voice,
}

/// Actions that also have a keyboard shortcut. Using one with the mouse
/// shows its shortcut in the title bar ([CaptionV2Controller.noteMouseAction]).
enum ShortcutTip {
  saveNext,
  savePrevious,
  pasteLast,
  saveToBurst,
  ftp,
  firebar,
  crop,
  cropSwap,
  iptc,
  verbFaves,
  pin,
}

/// What the next tap pins while pin mode is on (header 📌 button).
/// How the title-bar tip pill is dressed.
enum HeaderTipKind { shortcut, phoneConnected, phoneDisconnected }

enum PinModeTarget { homePlayer, awayPlayer, verb }

/// One-off coaching message the screen shows as a snackbar. [id] changes on
/// every new tip so the same text can show twice.
class CaptionV2Tip {
  const CaptionV2Tip({
    required this.id,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final int id;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
}

class RosterHit {
  const RosterHit({
    required this.player,
    required this.isHome,
    this.source = PlayerInputSource.user,
    this.recognitionDetail,
  });

  final Player player;
  final bool isHome;
  final PlayerInputSource source;

  /// Extra OCR detail for tips, e.g. `Jersey #44` or `Name "Matthews"`.
  final String? recognitionDetail;

  RosterHit copyWith({
    Player? player,
    bool? isHome,
    PlayerInputSource? source,
    String? recognitionDetail,
    bool clearRecognitionDetail = false,
  }) =>
      RosterHit(
        player: player ?? this.player,
        isHome: isHome ?? this.isHome,
        source: source ?? this.source,
        recognitionDetail: clearRecognitionDetail
            ? null
            : (recognitionDetail ?? this.recognitionDetail),
      );
}

/// A caption substring with a hover tip explaining where it came from.
class CaptionProvenanceSpan {
  const CaptionProvenanceSpan({
    required this.phrase,
    required this.tip,
    this.background,
  });

  final String phrase;
  final String tip;

  /// Soft fill behind the phrase. Used for inserted verbs.
  final Color? background;
}

enum _BylineProvenance { none, iptc, serial, serialAssigned }

class _FrameSerialScan {
  const _FrameSerialScan({
    required this.serial,
    required this.hasCreator,
    this.body = '',
  });

  final String serial;
  final bool hasCreator;
  final String body;
}

class _SerialPrompt {
  const _SerialPrompt({required this.serial, this.imagePath, this.body = ''});

  final String serial;
  final String? imagePath;
  final String body;
}

/// How an OCR token matched a roster player.
enum JerseyOcrMatchKind { jersey, name }

/// Roster player matched from on-device OCR on the current frame.
class JerseyOcrSuggestion {
  const JerseyOcrSuggestion({
    required this.player,
    required this.isHome,
    required this.confidence,
    required this.matchedText,
    required this.matchKind,
    this.box,
    this.jerseyTone,
    this.region,
    this.confirmed = false,
  });

  final Player player;
  final bool isHome;
  final double confidence;

  /// Raw OCR token that produced this match.
  final String matchedText;
  final JerseyOcrMatchKind matchKind;

  /// Vision-normalized box of [matchedText] (origin bottom-left).
  final JerseyOcrRegion? box;

  /// Fabric tone under the read (`dark` / `light`), when Vision sampled it.
  final String? jerseyTone;

  /// `torso` / `sleeve` / `helmet` / `body` / `loupe`.
  final String? region;

  /// Both the number and the name were read and agree on this player.
  final bool confirmed;

  String get jersey => (player.jerseyNumber ?? '').trim();

  JerseyOcrSuggestion copyWith({double? confidence, bool? confirmed}) =>
      JerseyOcrSuggestion(
        player: player,
        isHome: isHome,
        confidence: confidence ?? this.confidence,
        matchedText: matchedText,
        matchKind: matchKind,
        box: box,
        jerseyTone: jerseyTone,
        region: region,
        confirmed: confirmed ?? this.confirmed,
      );
}

/// A roster pick the user confirmed on a recent frame — players on the ice
/// together in one shift tend to be in the next frame too.
class _RecentPick {
  const _RecentPick({
    required this.playerKey,
    required this.isHome,
    required this.capturedAt,
    required this.frameIndex,
  });

  final String playerKey;
  final bool isHome;
  final DateTime? capturedAt;
  final int frameIndex;
}

/// Result of a manual OCR test scan on the current frame.
class OcrScanResult {
  const OcrScanResult({
    required this.supported,
    required this.hits,
    required this.matches,
  });

  final bool supported;
  final List<JerseyOcrHit> hits;
  final List<JerseyOcrSuggestion> matches;
}

enum FirebarResultKind { player, verb }

enum FirebarOptionKind {
  homeRun,
  rbi,
  celebration,
  base,
  destination,
  jerseySide,
}

enum RosterSortMode { number, firstName, lastName }

/// Whole-side caption subject on the Other row.
enum TeamSubjectKind { players, name, teammates }

class FirebarOption {
  const FirebarOption(
    this.label, {
    this.rbi,
    this.verbOverride,
    this.celebration,
    this.base,
    this.transmit,
    this.jerseyIsHome,
  });

  final String label;
  final int? rbi;
  final String? verbOverride;
  final String? celebration;
  final String? base;

  /// Destination actions only: `false` = Save, `true` = FTP.
  final bool? transmit;

  /// Jersey-side prompt only: `true` = home, `false` = visitor.
  final bool? jerseyIsHome;
}

class FirebarResult {
  const FirebarResult.player({
    required this.player,
    required this.isHome,
  })  : kind = FirebarResultKind.player,
        verbKey = null;

  const FirebarResult.verb(this.verbKey)
      : kind = FirebarResultKind.verb,
        player = null,
        isHome = null;

  final FirebarResultKind kind;
  final Player? player;
  final bool? isHome;
  final String? verbKey;

  String get key => kind == FirebarResultKind.player
      ? 'player:${isHome == true ? 'home' : 'away'}:'
          '${player?.playerId ?? ''}:${player?.jerseyNumber ?? ''}:'
          '${player?.fullName ?? ''}'
      : 'verb:$verbKey';
}

class _FirebarMenuHit {
  const _FirebarMenuHit({
    required this.result,
    required this.score,
    required this.name,
  });

  final FirebarResult result;
  final int score;
  final String name;
}

/// One token's autocomplete block (e.g. jersey `#41` or verb `skates`).
class FirebarMenuSection {
  const FirebarMenuSection({
    required this.title,
    required this.results,
  });

  final String title;
  final List<FirebarResult> results;
}

/// Snapshot for ⌘Z undo of Firebar commits / chip removals.
class _FirebarUndoSnapshot {
  _FirebarUndoSnapshot({
    required this.players,
    required this.selectedVerb,
    required this.customVerbPhrase,
    required this.committed,
    required this.personality,
    required this.basePersonalityNames,
    required this.captionSelectionStarted,
    required this.rbi,
    required this.selectedBase,
    required this.celebrationType,
  });

  final List<RosterHit> players;
  final String? selectedVerb;
  final String customVerbPhrase;
  final List<FirebarResult> committed;
  final String personality;
  final Set<String> basePersonalityNames;
  final bool captionSelectionStarted;
  final int rbi;
  final String? selectedBase;
  final String? celebrationType;
}

class _FirebarJerseyToken {
  const _FirebarJerseyToken({this.side, required this.jersey});

  final String? side;
  final String jersey;
}

class _PendingJerseySideQuery {
  const _PendingJerseySideQuery({
    required this.prefix,
    required this.jersey,
    required this.suffix,
  });

  /// Sided jersey tokens already typed before the ambiguous number.
  final String prefix;

  final String jersey;

  /// Verb text or later jersey tokens after the ambiguous number.
  final String suffix;
}

class _FirebarJerseyVerbCompound {
  const _FirebarJerseyVerbCompound({
    required this.jerseys,
    required this.verbQuery,
  });

  /// One or more jersey tokens (`88`, `h4 v3`, …) before the verb text.
  final List<_FirebarJerseyToken> jerseys;
  final String verbQuery;
}

class _CaptionJerseyExpansion {
  const _CaptionJerseyExpansion({
    required this.text,
    required this.players,
    required this.clearManual,
  });

  final String text;
  final List<RosterHit> players;
  final bool clearManual;
}

class CaptionSaveResult {
  const CaptionSaveResult({
    required this.requestedPaths,
    required this.succeededPaths,
    this.renamedPaths = const {},
  });

  final List<String> requestedPaths;
  final List<String> succeededPaths;

  /// Old path → new path for files renamed on save. [requestedPaths] and
  /// [succeededPaths] already hold the new paths.
  final Map<String, String> renamedPaths;

  /// Where [path] lives after the save.
  String pathAfterSave(String path) => renamedPaths[path] ?? path;

  List<String> get failedPaths => requestedPaths
      .where((path) => !succeededPaths.contains(path))
      .toList(growable: false);
  bool get anySucceeded => succeededPaths.isNotEmpty;
  bool get allSucceeded => requestedPaths.isNotEmpty && failedPaths.isEmpty;
}

String _verbChip(String verb) {
  switch (verb) {
    case 'Single':
      return 'singles';
    case 'Double':
      return 'doubles';
    case 'Triple':
      return 'triples';
    default:
      return VerbCaptionWording.defaultWording(verb);
  }
}

String _ordinal(int n) {
  final mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return '${n}th';
  switch (n % 10) {
    case 1:
      return '${n}st';
    case 2:
      return '${n}nd';
    case 3:
      return '${n}rd';
    default:
      return '${n}th';
  }
}

String _ordinalWord(int n) {
  switch (n) {
    case 1:
      return 'first';
    case 2:
      return 'second';
    case 3:
      return 'third';
    case 4:
      return 'fourth';
    case 5:
      return 'fifth';
    case 6:
      return 'sixth';
    case 7:
      return 'seventh';
    case 8:
      return 'eighth';
    case 9:
      return 'ninth';
    default:
      return _ordinal(n);
  }
}

/// Session controller for caption V2 — UI talks only to this.
class _FtpSendJob {
  const _FtpSendJob({
    required this.path,
    required this.host,
    required this.username,
    required this.password,
    required this.port,
    required this.remoteDir,
    required this.passive,
    required this.tls,
    required this.renameAs,
    required this.duplicateFolder,
    required this.profileName,
  });

  final String path;
  final String host;
  final String username;
  final String password;
  final int port;
  final String remoteDir;
  final bool passive;
  final FtpTls tls;
  final String renameAs;
  final String duplicateFolder;
  final String profileName;
}

/// Spoken words shown in the Firebar's typing spot; [dim] for words that
/// didn't match anything, or a mic note.
class FirebarVoiceDraft {
  const FirebarVoiceDraft(this.text, {this.dim = false, this.miss = false});

  final String text;
  final bool dim;

  /// Heard words that matched nothing: shown with an X, then dropped.
  final bool miss;

  @override
  bool operator ==(Object other) =>
      other is FirebarVoiceDraft &&
      other.text == text &&
      other.dim == dim &&
      other.miss == miss;

  @override
  int get hashCode => Object.hash(text, dim, miss);
}

class CaptionV2Controller extends ChangeNotifier {
  CaptionV2Controller({
    ApiManager? apiManager,
    CaptionMetadataWriter? writer,
  })  : _api = apiManager ?? ApiManager(),
        _writer = writer ??
            (FloFileStorage.isMobilePlatform
                ? const DartJpegCaptionWriter()
                : const IptcCaptionWriter()),
        _mlbTimestamp = MlbInningFromTimestampService();

  final ApiManager _api;
  final CaptionMetadataWriter _writer;
  final MlbInningFromTimestampService _mlbTimestamp;
  PreferencesService? _prefs;
  EffectiveVerbRepository? _verbRepository;
  EffectiveVerbCatalog _verbCatalog = EffectiveVerbCatalog.factory('baseball');

  /// Bumps on each editor preview so a disk reload cannot paint over a newer save.
  int _verbPreviewToken = 0;
  VerbSortMode verbSortMode = VerbSortMode.alphabetical;

  /// How many verb categories can stay open at once.
  /// 0 is none, [verbCascadeAll] is every category.
  int verbCascadeLimit = 1;
  static const int verbCascadeNone = 0;
  static const int verbCascadeAll = 99;

  bool get verbMultiOpen => verbCascadeLimit > 1;

  int cascadeLimitFor(int categoryCount) {
    final max = categoryCount < 1 ? 1 : categoryCount;
    if (verbCascadeLimit <= verbCascadeNone) return 0;
    if (verbCascadeLimit >= verbCascadeAll) return max;
    return verbCascadeLimit > max ? max : verbCascadeLimit;
  }

  /// Steps from the default verb-menu type size. Each step is 0.5px
  /// at the default 13.5px size (~3.7% per click).
  int verbFontStep = 0;

  /// False keeps categories. True lists every verb once, A–Z.
  bool verbListAll = false;

  /// Verb Index type size in px. Gear stepper moves by 1. Fit uses 0.1px.
  double verbIndexFontSize = verbIndexFontSizeDefault;

  /// Last auto-fit size. aA stepping pauses here so you can return to Fit.
  double? verbIndexFitFontSize;

  /// Verb Index sort: false = letter rows, true = category groups.
  bool verbIndexSortByCategory = true;

  bool verbIndexShowSuggestions = true;

  /// A–Z verb arrangement: "rows" (one row per letter) or "columns"
  /// (letter rows in two columns).
  String verbIndexArrange = 'rows';

  /// Legacy: true when filter mode is Faves (kept for older call sites).
  bool get verbIndexFavoritesOnly =>
      verbIndexFilterMode == VerbIndexFilterMode.faves;
  VerbIndexFilterMode verbIndexFilterMode = VerbIndexFilterMode.all;

  /// When true, Faves / Most used hide non-matches instead of greying them.
  bool verbIndexHideOthers = false;
  bool verbIndexShowHistory = true;

  /// How many history verbs to show (1–5). Full store keeps last 10.
  int verbIndexHistoryLimit = 5;
  static const int verbIndexHistoryLimitMax = 5;

  /// Last 10 picked verb keys, newest first.
  List<String> verbIndexHistory = [];

  /// User-curated quick-use verb keys for the remote strip (newest first, max 12).
  List<String> quickVerbKeys = [];
  static const int quickVerbLimit = 12;

  /// Verb-wheel categories for the remote hold-to-pick UI (max 6).
  List<WheelCategory> wheelCategories = [];

  /// Faint caption preview while searching or burst-remembering a verb.
  String? verbGhostPreview;

  /// Verb Index panels on screen. The ghost is that panel's preview: with
  /// none showing (Firebar layout) a stale ghost must not touch the caption.
  int verbIndexPanelsShown = 0;

  /// Last verb picked in the current burst (pre-highlight on next frame).
  String? burstMemoryVerb;
  String? _burstMemoryBurstId;

  /// On-device photo model guesses, by '<sport>|<path>'. Absent = not asked
  /// yet; an unavailable result means no model is installed for the sport.
  final Map<String, PhotoVerbResult> _photoVerbsByKey = {};
  final Set<String> _photoVerbsInFlight = {};

  /// Admin "Suggest" mode (title bar). Off: no model runs and no row shows.
  bool photoVerbSuggestionsEnabled = false;

  /// Suggestion row is admin-only while the feature is being tested.
  bool get showPhotoVerbSuggestions =>
      photoVerbSuggestionsEnabled &&
      AdminService.isActuallyAdminSync() &&
      !AdminService.previewAsNonAdmin.value;

  Future<void> setPhotoVerbSuggestionsEnabled(bool enabled) async {
    if (enabled == photoVerbSuggestionsEnabled) return;
    photoVerbSuggestionsEnabled = enabled;
    final path = currentPath;
    if (enabled && path != null) {
      _photoVerbsByKey.remove('${sport.trim().toLowerCase()}|$path');
      _photoVerbsFor(path);
    }
    notifyListeners();
    _maybeAutoCaption();
    await _prefs?.savePhotoVerbSuggestions(enabled);
  }

  /// True once a verb model answered for the current sport.
  bool get photoVerbModelAvailable =>
      _photoVerbModelSports.contains(sport.trim().toLowerCase());
  final Set<String> _photoVerbModelSports = {};

  static const double verbFontBasePx = 13.5;
  static const double verbFontStepPx = 0.5;

  /// About −3px … +6px around the default, matching the old 80%–140% span.
  static const int verbFontStepMin = -6;
  static const int verbFontStepMax = 12;

  /// A–Z auto-fit only grows this far past the default (about +1.5px) when a
  /// short list (e.g. game timing hid verbs) leaves room; aA can go further.
  static const int verbFontFitGrowMaxStep = 3;

  /// Verb Index type range (gear stepper). Fit may use tenths inside it.
  /// Design default is 14px; Fit shrinks below this when needed, and grows
  /// up to [verbIndexFitFontSizeMax] to fill empty space under the last letter.
  static const double verbIndexFontSizeDefault = 14;
  static const double verbIndexFontSizeMin = 12;
  static const double verbIndexFontSizeMax = 20;

  /// Index Fit never grows type past this to fill spare room; the gear / aA
  /// stepper can still go up to [verbIndexFontSizeMax].
  static const double verbIndexFitFontSizeMax = 16;

  double get verbFontScale =>
      1 + verbFontStep * (verbFontStepPx / verbFontBasePx);
  Map<String, int> _verbUsageCounts = {};

  // --- Game / teams ---
  String homeTeam = '';
  String awayTeam = '';

  /// Session has one roster only ([homeTeam]); captions omit opponent clauses.
  bool singleTeamMode = false;

  /// True when captions can name an opposing team for the current subjects.
  bool get hasOpponentTeam {
    if (singleTeamMode) return false;
    final subjects = subjectPlayers;
    final subjectIsHome =
        subjects.isEmpty ? selectedIsHome : subjects.first.isHome;
    final opponent = subjectIsHome ? awayTeam : homeTeam;
    return opponent.trim().isNotEmpty;
  }

  String venue = '';
  String sport = 'baseball';
  String city = '';
  String region = '';
  String country = '';
  String countryCode = '';

  /// IPTC/EXIF from the current frame (date, photographer, location, …).
  Map<String, String> currentIptcMeta = {};
  String photographerName = '';
  String agencyName = '';
  String headline = '';
  String keywords = '';
  bool showKeywordsField = false;
  bool showPersonalityField = true;
  bool applyVerbKeywords = true;
  bool applyPlayerNamesToKeywords = true;

  /// Longest-side pixel threshold for the low-resolution warning. `0` is off.
  int resolutionWarningThreshold = 3000;
  bool metadataDirty = false;
  final Set<String> _basePersonalityNames = {};
  final Set<String> _managedKeywordKeys = {};
  final Set<String> _baseKeywordKeys = {};
  int _iptcLoadGen = 0;

  /// Frame whose IPTC finished loading. Between frames the metadata is
  /// empty while it loads, which must not read as "fields missing".
  String? _iptcLoadedPath;

  /// True once the current frame's IPTC has loaded (or failed to).
  bool get frameIptcLoaded =>
      currentPath != null && _iptcLoadedPath == currentPath;

  /// How [photographerName] was resolved for the current frame (hover tips).
  _BylineProvenance _photographerProvenance = _BylineProvenance.none;
  String? _photographerSerialUsed;

  /// When serial bylines is on and a camera serial is not in the app yet,
  /// set to that EXIF serial (or '' if the file has none) so the UI can prompt.
  /// One prompt per distinct serial; the head of [_serialBylinesQueue].
  String? pendingSerialBylinesPrompt;

  /// Photo the current prompt's serial was read from.
  String? get pendingSerialBylinesImagePath =>
      _serialBylinesQueue.isEmpty ? null : _serialBylinesQueue.first.imagePath;

  /// Camera body (make/model) read from the same EXIF as the pending serial.
  String? get pendingSerialBylinesBody {
    if (_serialBylinesQueue.isEmpty) return null;
    final body = _serialBylinesQueue.first.body.trim();
    return body.isEmpty ? null : body;
  }

  final List<_SerialPrompt> _serialBylinesQueue = [];
  final Set<String> _serialBylinesHandled = {};
  final Set<String> _serialBylinesPromptDismissed = {};
  Completer<void>? _serialBylinesGate;

  /// Skip the prompt UI while the session is still scanning the folder, then
  /// ask once for every unmapped serial before [sessionReady].
  bool _deferSerialBylinesUi = false;

  /// Folder had no pictures at session start, so each file is checked as it
  /// lands instead of in the pre-session scan.
  bool _scanSerialsOnArrival = false;

  /// Active caption style from prefs (Getty / Imagn / AP / …).
  CaptionTemplate captionTemplate = CaptionTemplate.getty();

  /// Getty note to user includes the NBAE copyright line.
  bool gettyNoteIsNbae = false;

  /// Optional Getty editors note inserted before the caption body.
  GettyEditorsNote? gettyEditorsNote;

  /// Body text for [GettyEditorsNote.custom] (without the `EDITORS NOTE:` prefix).
  String gettyEditorsNoteCustomText = '';

  /// Resolved parenthetical to insert, or null when none / custom is empty.
  String? get resolvedGettyEditorsNoteText {
    final note = gettyEditorsNote;
    if (note == null) return null;
    final text = note.captionTextFor(gettyEditorsNoteCustomText).trim();
    return text.isEmpty ? null : text;
  }

  CaptionStyleCatalog? _captionStyleCatalog;
  String _activeCaptionStyleToken = CaptionStyleCatalog.tokGetty;

  /// False until the V2 startup screen completes.
  bool sessionReady = false;
  bool sessionLoading = false;
  String? sessionLoadingLabel;
  int sessionGeneration = 0;

  /// Honest 0..1 session/folder load progress (kept for status / remote sync).
  /// Never decreases within one load.
  double sessionLoadProgress = 0;

  /// Upper bound of the stage currently running (creep ceiling for the UI).
  double sessionLoadStageEnd = 0;

  double _sessionLoadStageStart = 0;
  DateTime? _sessionLoadNotifyAt;
  Timer? _sessionLoadNotifyTimer;

  String get homeAbbr => mlbTeamAbbreviation(homeTeam);
  String get awayAbbr => mlbTeamAbbreviation(awayTeam);

  bool get isGettyWire {
    final w = captionTemplate.wireStyle;
    return w == WireStyle.getty || w == WireStyle.gettyInternational;
  }

  String get captionStyleLabel =>
      WireIptcSpecs.displayWireLabel(captionTemplate.wireStyle, null);
  List<CaptionStyleOption> get captionStyleOptions =>
      _captionStyleCatalog?.options ?? const [];
  String get activeCaptionStyleToken => _activeCaptionStyleToken;

  List<Player> homeRoster = const [];
  List<Player> awayRoster = const [];
  List<StaffLine> homeStaff = const [];
  List<StaffLine> awayStaff = const [];
  bool rostersLoading = false;
  String? rosterError;

  /// e.g. "Tank01 MLB" / "MLB API" — shown in session chrome.
  String rosterSourceLabel = '';

  // --- Selection ---
  final List<RosterHit> selectedPlayers = [];
  Player? selectedPlayer;
  bool selectedIsHome = true;

  /// When set, the caption subject is the whole side instead of named athletes.
  /// First side clicked wins — same rule as named players.
  bool? teamPlayersIsHome;

  /// Players, the team name, or teammates (subject side).
  TeamSubjectKind teamSubjectKind = TeamSubjectKind.players;

  /// Second whole-side click (other club). Caption order follows click order:
  /// subject first, then this as the opposing group.
  bool? opposingTeamPlayersIsHome;

  /// Players / Team / Teammates for [opposingTeamPlayersIsHome].
  TeamSubjectKind opposingTeamSubjectKind = TeamSubjectKind.players;

  /// Teammates is an extra pick on this side: the selected player stays the
  /// subject and the caption gains a trailing "with teammates".
  bool? withTeammatesIsHome;
  String? selectedVerb;
  final Map<String, String?> verbModifierSelections = {};

  String customVerbPhrase = '';
  String lastCustomVerbPhrase = '';
  bool customVerbPinned = false;

  /// Freeform mode — only on via pill tap or restoring a Flo-saved freeform
  /// frame. Never auto-enabled from classification, and never carried onto
  /// the next frame after Save.
  bool freeformMode = false;

  /// User-typed freeform lead (primary colour). Empty → placeholder in UI.
  String freeformLead = '';

  /// When true, caption text is frozen exactly as typed (period taps ignored).
  bool freeformFrozen = false;

  /// Session IPTC template Caption from New Session (BOILERPLATE match).
  String sessionTemplateCaption = '';

  /// Taught boilerplate (normalizeLoose), persisted per session folder.
  final List<String> taughtBoilerplateLoose = [];

  /// Cached file class per path — compute on load / ingest, never per paint.
  final Map<String, CaptionFileClass> captionClassByPath = {};

  /// Embedded caption text cached at classify time (for EXTERNAL baseline).
  final Map<String, String> fileCaptionByPath = {};

  /// Flo XMP meta per path (saved/hash/mode/lead/period).
  final Map<String, FloCaptionFileMeta> floCaptionMetaByPath = {};

  /// Paths that have been opened (or have an in-memory draft).
  final Set<String> openedCaptionPaths = {};

  /// Set when a player pick turns Freeform off — UI shows Undo snackbar.
  CaptionUndoSnapshot? pendingFreeformPlayerUndo;

  /// EXTERNAL frame baseline caption for "Revert to file caption".
  String? externalFileCaptionBaseline;

  /// True after the user edits an EXTERNAL caption (before save).
  bool externalCaptionEdited = false;

  String lastCustomPlayerName = '';
  String lastCustomPlayerJersey = '';
  bool captionSelectionStarted = false;
  String? celebrationType;
  String? pinnedVerb;
  RosterHit? pinnedPlayer;

  /// Sport-scoped favorite player keys (Firebase via PreferencesService).
  Set<String> _favoritePlayerKeys = {};
  String? verbCategory = 'Offense';
  String personality = '';
  String? manualCaptionOverride;
  CaptionTransferPayload? previousCaption;

  /// Last 5 user-built caption portions (newest first). Template text omitted.
  final List<CaptionHistoryEntry> captionHistory = [];

  /// Button clicks that built a caption, kept per picture so opening that
  /// picture, copy, and paste press the same buttons again.
  final Map<String, CaptionClickSnapshot> _clicksByPath = {};

  /// Story view log: the buttons each photo's caption was saved with, kept
  /// per folder across launches (unlike [_clicksByPath]). Lazy so a live
  /// controller survives hot reload.
  Map<String, CaptionClickSnapshot>? _storyClicksStore;
  Map<String, CaptionClickSnapshot> get _storyClicks =>
      _storyClicksStore ??= {};

  /// Pictures that should press their saved clicks when that frame is opened.
  final Set<String> _restoreClicksOnOpen = {};
  int rbi = 0;

  /// Running-verb base: `1B`, `2B`, `3B`, `Home`, or null.
  String? selectedBase;
  int inning = 2;
  bool preGame = false;
  bool postGame = false;

  /// A period button has been picked this session. Until then no period is
  /// lit and no time of game is written; picking the lit one again clears it.
  bool timingPicked = false;

  /// The period to light on the buttons (0 = none picked).
  int get pickedInning => timingPicked ? inning : 0;

  /// The half to light on the buttons (null = none picked).
  String? get pickedTimingHalf => timingPicked ? timingHalf : null;

  /// True when this game offered a game-date roster that differs from today.
  bool rosterHistoryCanSwitch = false;

  /// True when the session is showing the roster from the game date.
  bool usingGameDateRoster = false;
  bool _homeRosterPasted = false;
  bool _awayRosterPasted = false;
  String? _rosterHistoryGameDate;
  bool _rosterHistoryApplied = false;

  /// Basketball/WNBA half selection (`1H` / `2H`); null = use quarter/OT via [inning].
  String? timingHalf;

  /// Basketball/WNBA period bar. True shows quarters; false shows halves.
  bool timingByQuarter = false;

  bool mlbTimestampAvailable = false;
  bool mlbTimestampEnabled = true;
  bool mlbTimestampLoading = false;
  String? mlbTimestampMatchedPath;
  int _mlbTimestampToken = 0;

  bool get mlbTimestampMatched =>
      currentPath != null && mlbTimestampMatchedPath == currentPath;

  final List<LastUsedCombo> lastUsed = [];
  // --- Frames ---
  List<String> imagePaths = [];
  int currentIndex = 0;
  final Map<String, DateTime> captureByPath = {};
  final Set<String> savedImages = {};
  final Set<String> captionedImages = {};
  final Set<String> sentImages = {};
  final Set<String> selectedImagePaths = {};

  /// Paths copied in by [ingestFromCard] (mobile "New from card" status).
  final Set<String> cardIngestedImages = {};

  /// Pick flags (rated / tagged / locked) keyed by session path.
  final Map<String, JpegPickFlags> pickFlagsByPath = {};
  bool cardIngestBusy = false;
  String? cardIngestStatus;

  /// Camera name when the last ingest read a USB camera (null for a card).
  String? cardIngestSourceName;

  /// Live counts while [cardIngestBusy] (copied / matched during scan).
  int cardIngestScanned = 0;
  int cardIngestMatched = 0;
  int cardIngestCopied = 0;

  /// Locked photos shown on the ingest screen (copying, copied, or skipped).
  final List<CardIngestItem> cardIngestItems = [];

  /// New picks from the last card ingest the user hasn't opened yet.
  int cardIngestUnseen = 0;

  /// Paths copied by the most recent card ingest (for jumping to first new).
  List<String> cardIngestLastCopied = [];
  bool burstDetectionEnabled = false;
  bool serialBylinesEnabled = false;
  bool loadingImages = false;
  bool refreshingFolder = false;
  bool _folderScanInFlight = false;
  bool _folderScanAgain = false;
  StreamSubscription<FileSystemEvent>? _folderWatch;
  Timer? _folderIngestTimer;
  Timer? _folderPollTimer;
  int _folderWatchGeneration = 0;
  int _previewWarmGeneration = 0;

  /// Independent of [_previewWarmGeneration] so flipping frames doesn't cancel
  /// the full-folder thumb preload.
  int _thumbWarmGeneration = 0;

  /// Decode width for neighbor preview warmup. Phone uses
  /// [OrientedImageBytes.mobilePreviewMaxWidth] so Save & Next hits cache.
  int previewWarmMaxWidth = OrientedImageBytes.previewMaxWidth;

  /// Switch preview warmup size when the layout flips phone ↔ desktop.
  void setPreviewWarmMaxWidth(int maxWidth) {
    if (previewWarmMaxWidth == maxWidth) return;
    previewWarmMaxWidth = maxWidth;
    _schedulePreviewWarmup();
  }

  String? _watchedFolder;
  final Set<String> _pendingIngest = {};
  final Map<String, int> _imageContentStamp = {};
  final Map<String, int> _fileLength = {};
  final Map<String, int> _fileModifiedMs = {};
  final Map<String, int> _fileChangedMs = {};

  /// OCR roster matches for [currentPath].
  List<JerseyOcrSuggestion> jerseySuggestions = const [];

  /// Which bench wears the dark jersey. Null → use the sport default
  /// (hockey: home dark; basketball/baseball: home light) until picks teach us.
  bool? homeWearsDarkOverride;
  DateTime? _lastRemoteCaptionChangeAt;

  /// +1 per pick that says "home is dark", −1 per pick that says "home is light".
  int _homeDarkVotes = 0;

  /// Recent confirmed picks (newest last) for shift continuity across frames.
  final List<_RecentPick> _recentPicks = [];

  /// Frames each player has been picked on this session (player key → paths).
  /// Nullable backing store so hot reload can add it to a live controller.
  Map<String, Set<String>>? _playerPickFramesStore;
  Map<String, Set<String>> get _playerPickFrames =>
      _playerPickFramesStore ??= <String, Set<String>>{};

  /// Key of the most recently picked player (any bench).
  String? _lastPickedPlayerKey;

  /// Distinct frames [player] has been picked on this session.
  int playerPickCount(Player player, {required bool isHome}) =>
      _playerPickFrames[_ocrPlayerKey(player, isHome: isHome)]?.length ?? 0;

  /// Highest [playerPickCount] on one bench, for scaling usage meters.
  int maxPlayerPickCount({required bool isHome}) {
    final prefix = isHome ? 'h|' : 'a|';
    var best = 0;
    for (final e in _playerPickFrames.entries) {
      if (e.key.startsWith(prefix) && e.value.length > best) {
        best = e.value.length;
      }
    }
    return best;
  }

  bool isLastPickedPlayer(Player player, {required bool isHome}) =>
      _lastPickedPlayerKey == _ocrPlayerKey(player, isHome: isHome);

  /// True when the user answered the jersey-colour question at startup
  /// (even with "not sure") — then the sport default is not assumed.
  bool _homeWearsDarkAnswered = false;

  bool? get homeWearsDark {
    if (homeWearsDarkOverride != null) return homeWearsDarkOverride;
    if (_homeDarkVotes >= 2) return true;
    if (_homeDarkVotes <= -2) return false;
    if (_homeWearsDarkAnswered) return null;
    switch (sport.trim().toLowerCase()) {
      case 'hockey':
        return true;
      case 'basketball':
      case 'wnba':
      case 'baseball':
        return false;
      default:
        return null;
    }
  }

  /// Flip which bench wears dark (retro / third jerseys). Null clears to default.
  void setHomeWearsDark(bool? value) {
    homeWearsDarkOverride = value;
    _homeWearsDarkAnswered = true;
    _homeDarkVotes = 0;
    jerseySuggestions = _matchJerseyOcrHits(jerseyOcrHits);
    notifyListeners();
  }

  /// Eyedropper swatches. Compared to the torso colour on each OCR hit so
  /// two dark kits (navy vs black) can still be told apart.
  ui.Color? homeJerseySwatch;
  ui.Color? awayJerseySwatch;

  /// Store a colour the user sampled from a jersey, and say which bench it is.
  void setJerseySwatch({required bool isHome, required ui.Color color}) {
    if (isHome) {
      homeJerseySwatch = color;
    } else {
      awayJerseySwatch = color;
    }
    final home = homeJerseySwatch;
    final away = awayJerseySwatch;
    if (home != null && away != null) {
      final homeLuma = _swatchLuma(home);
      final awayLuma = _swatchLuma(away);
      if ((homeLuma - awayLuma).abs() >= 0.08) {
        setHomeWearsDark(homeLuma < awayLuma);
        return;
      }
    } else {
      final luma = _swatchLuma(color);
      if (luma < 0.42 || luma > 0.62) {
        final dark = luma < 0.42;
        setHomeWearsDark(isHome ? dark : !dark);
        return;
      }
    }
    jerseySuggestions = _matchJerseyOcrHits(jerseyOcrHits);
    notifyListeners();
  }

  /// Two jersey colours found across scanned frames, shown in the title bar
  /// so the user can say which one is home. Null until the reads separate
  /// cleanly into two kits, or once answered / dismissed.
  List<ui.Color>? teamColorChoices;
  bool _teamColorQuestionClosed = false;
  int _teamColorSampleCount = 0;

  bool get showTeamColorQuestion =>
      teamColorChoices != null &&
      !_teamColorQuestionClosed &&
      !singleTeamMode &&
      sessionReady &&
      jerseyOcrEnabled;

  /// The user tapped the colour that [homeTeam] wears.
  void answerTeamColor(int homeIndex) {
    final choices = teamColorChoices;
    if (choices == null || choices.length != 2) return;
    _teamColorQuestionClosed = true;
    homeJerseySwatch = choices[homeIndex];
    setJerseySwatch(isHome: false, color: choices[1 - homeIndex]);
  }

  void dismissTeamColorQuestion() {
    _teamColorQuestionClosed = true;
    notifyListeners();
  }

  void _resetTeamColors() {
    homeJerseySwatch = null;
    awayJerseySwatch = null;
    teamColorChoices = null;
    _teamColorQuestionClosed = false;
    _teamColorSampleCount = 0;
  }

  /// Splits the fabric colour under every jersey-number read into two kits.
  /// Asks only when both kits show up on several frames and look clearly
  /// different, so one team under odd lighting doesn't raise the question.
  void _refreshTeamColorChoices() {
    if (_teamColorQuestionClosed || singleTeamMode) return;
    final samples = <ui.Color>[];
    final framesBySample = <int>[];
    var frame = 0;
    for (final hits in _jerseyOcrByPath.values) {
      frame++;
      for (final hit in hits) {
        if (!hit.onPerson || hit.region == 'helmet') continue;
        final color = hit.fabricColor;
        if (color == null) continue;
        final digits = hit.text.replaceFirst(RegExp(r'^#+'), '').trim();
        if (!RegExp(r'^\d{1,2}$').hasMatch(digits)) continue;
        samples.add(color);
        framesBySample.add(frame);
      }
    }
    if (samples.length < 12 || samples.length == _teamColorSampleCount) return;
    _teamColorSampleCount = samples.length;

    // Seed with the two samples farthest apart, then refine (2-means).
    var a = samples.first;
    for (final c in samples) {
      if (_jerseyColorDistance(c, samples.first) >
          _jerseyColorDistance(a, samples.first)) {
        a = c;
      }
    }
    var b = a;
    for (final c in samples) {
      if (_jerseyColorDistance(c, a) > _jerseyColorDistance(b, a)) b = c;
    }
    var assign = List<bool>.filled(samples.length, true);
    for (var iter = 0; iter < 8; iter++) {
      for (var i = 0; i < samples.length; i++) {
        assign[i] = _jerseyColorDistance(samples[i], a) <=
            _jerseyColorDistance(samples[i], b);
      }
      ui.Color mean(bool side) {
        var r = 0.0, g = 0.0, bl = 0.0, n = 0;
        for (var i = 0; i < samples.length; i++) {
          if (assign[i] != side) continue;
          r += samples[i].r;
          g += samples[i].g;
          bl += samples[i].b;
          n++;
        }
        if (n == 0) return side ? a : b;
        return ui.Color.from(alpha: 1, red: r / n, green: g / n, blue: bl / n);
      }

      a = mean(true);
      b = mean(false);
    }
    final countA = assign.where((x) => x).length;
    final countB = samples.length - countA;
    final framesA = <int>{};
    final framesB = <int>{};
    for (var i = 0; i < samples.length; i++) {
      (assign[i] ? framesA : framesB).add(framesBySample[i]);
    }
    final minShare = math.min(countA, countB) / samples.length;
    final ok = _jerseyColorDistance(a, b) >= 0.22 &&
        minShare >= 0.2 &&
        framesA.length >= 3 &&
        framesB.length >= 3;
    final next =
        ok ? (_swatchLuma(a) <= _swatchLuma(b) ? [a, b] : [b, a]) : null;
    final had = teamColorChoices != null;
    teamColorChoices = next;
    if (had || next != null) notifyListeners();
  }

  static double _swatchLuma(ui.Color color) {
    return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b;
  }

  /// 0 = same colour, 1 = opposite.
  static double _jerseyColorDistance(ui.Color sample, ui.Color swatch) {
    final dr = sample.r - swatch.r;
    final dg = sample.g - swatch.g;
    final db = sample.b - swatch.b;
    return (math.sqrt(dr * dr + dg * dg + db * db) / math.sqrt(3))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  /// Raw OCR tokens from the last scan (numbers + names).
  List<JerseyOcrHit> jerseyOcrHits = const [];
  bool jerseyOcrBusy = false;

  /// Frame-scan generation; bumped on frame change / full rescan.
  int _jerseyOcrToken = 0;

  /// Loupe-scan generation; a newer loupe position cancels the older one
  /// without touching the frame scan.
  int _loupeOcrToken = 0;
  int _jerseyOcrInflight = 0;
  Timer? _jerseyOcrTimer;
  final Map<String, List<JerseyOcrHit>> _jerseyOcrCache = {};

  /// Full-frame reads keyed by path, ignoring mtime. Metadata/IPTC writes
  /// must not force another Vision pass when the user changes frames.
  final Map<String, List<JerseyOcrHit>> _jerseyOcrByPath = {};

  /// This folder's reads on disk, so opening the session again doesn't scan
  /// it a second time.
  JerseyScanStore? _jerseyScanStore;

  /// Full-frame results for every image in the session can live here, so a
  /// pre-scanned folder never evicts itself (hit lists are tiny).
  static const int _jerseyOcrCacheMax = 1200;

  /// Background pre-scan: warms the OCR cache for upcoming frames while the
  /// user works, so each frame's suggestions appear instantly.
  bool _jerseyOcrPrescanRunning = false;

  /// The folder scan in progress, so a load can wait for it.
  Future<void>? _jerseyOcrPrescanRun;
  final Set<String> _jerseyOcrPrescanned = {};
  int jerseyOcrPrescanDone = 0;
  int jerseyOcrPrescanTotal = 0;
  bool get jerseyOcrPrescanActive =>
      _jerseyOcrPrescanRunning && jerseyOcrPrescanDone < jerseyOcrPrescanTotal;

  /// Photos that landed in the folder and are having their jersey numbers
  /// read: [arrivalScanDone] of [arrivalScanTotal] in this batch. The total
  /// stays up for a moment after the last one, then goes back to 0.
  bool arrivalScanActive = false;
  int arrivalScanDone = 0;
  int arrivalScanTotal = 0;
  final List<String> _arrivalQueue = [];

  /// Queued or being read.
  final Set<String> _arrivalScans = {};
  int _arrivalReaders = 0;
  Timer? _arrivalScanDoneTimer;

  /// User pressed Stop. Holds for this session so a later kick does not resume.
  bool _jerseyOcrPrescanStop = false;
  Completer<void> _jerseyOcrStopSignal = Completer<void>();

  /// Preference gate for jersey OCR (UI + auto/loupe scans).
  /// Default off until the user enables it via the header OCR toggle.
  bool jerseyOcrEnabled = false;

  /// Raw preference value for the header toggle (ignores admin/platform gate).
  bool jerseyOcrPreferenceEnabled = false;

  static const _sessionImageExtensions = {
    '.jpg',
    '.jpeg',
    '.tif',
    '.tiff',
    '.png',
  };

  /// When false, FTP buttons/shortcuts/menu items are hidden.
  bool ftpModeEnabled = true;

  /// When false, FTP uploads keep the original file name.
  bool fileRenamingEnabled = true;

  /// When true, the caption Firebar search row is hidden.
  bool hideFirebar = false;

  /// Mobile dock: after a player with no verb → Verbs; after a verb that
  /// wants an opposing player → that roster. Default on.
  bool autoAdvanceTabs = true;

  // --- Search / focus ---
  String searchQuery = '';
  bool searchOpen = false;
  String? guidedSearchPrompt;
  List<SearchHit> _guidedSearchHits = const [];
  int? _pendingCommandInning;
  int columnFocus = 0; // 0 home, 1 verbs, 2 away, 3 thumbnails
  RosterSortMode rosterSort = RosterSortMode.number;
  bool rosterSortAscending = true;

  /// Bumped when advancing frames so roster/drum player search fields clear.
  int playerSearchClearGeneration = 0;
  int firebarSelectionIndex = -1;

  /// Highlighted row in the Firebar autocomplete menu. The first row starts
  /// selected whenever the query changes.
  int firebarMenuIndex = 0;

  /// Keyboard selection among committed chips. -1 means the text field.
  int firebarChipCursor = -1;

  final List<FirebarResult> _firebarCommitted = [];
  final List<_FirebarUndoSnapshot> _firebarUndoStack = [];

  /// Live shorthand caption line (tokens + preview). Applied only on Return.
  FirebarShorthandLine? _firebarLine;

  /// True after Firebar completed tokens wrote the live caption selection.
  bool _firebarOwnsSelection = false;

  /// After Backspace un-completes a token, don't immediately re-complete it.
  String? _firebarSuppressCompleteTyped;

  /// Player keys auto-applied while Firebar search narrows to roster match(es).
  /// Kept for undo compatibility; shorthand mode does not mutate selection
  /// while typing.
  final Set<String> _firebarAutoPreviewKeys = {};

  /// Verb key auto-applied while Firebar search narrows to a single verb match.
  /// Does not clear [pinnedVerb] — preview is a one-frame override.
  String? _firebarVerbPreviewKey;
  String? _firebarVerbPreviewPriorSelected;
  String? firebarOptionPrompt;

  /// One-line reason when Return cannot apply (red token / ambiguous).
  String? firebarApplyError;
  FirebarOptionKind? _firebarOptionKind;
  List<FirebarOption> firebarOptions = const [];
  int firebarOptionIndex = 0;
  _PendingJerseySideQuery? _pendingJerseySide;

  /// True after ↑↓ moves the Home / Visitor chips, so Enter is a real choice.
  bool _jerseySideChoiceArmed = false;

  /// Screen asks before re-uploading paths already in [sentImages].
  /// Return true to upload those paths again.
  Future<bool> Function(List<String> alreadySent)? confirmRetransmit;
  bool _retransmitPromptOpen = false;

  /// Screen asks once per caption session before the first FTP, so the user
  /// can confirm the active profile / host. Return true to send.
  Future<bool> Function({
    required String profileName,
    required String host,
    required String remoteDir,
  })? confirmFtpDestination;
  bool _ftpDestinationConfirmedThisSession = false;
  bool _ftpDestinationPromptOpen = false;

  /// Screen-provided save path so verb-menu / Firebar Save/FTP can show burst alerts.
  Future<void> Function({required bool transmit})? onSaveTransmit;

  bool get searchGuided => guidedSearchPrompt != null;
  bool get searchHasJerseyAndVerb =>
      RegExp(r'^(?:[hv]\s*)?#?\d+\s+\S', caseSensitive: false)
          .hasMatch(searchQuery.trim());
  bool get searchIsJerseyOnly =>
      RegExp(r'^(?:[hv]\s*)?#?\d+$', caseSensitive: false)
          .hasMatch(searchQuery.trim());
  bool get searchIsTeamPrefixOnly =>
      RegExp(r'^[hv]$', caseSensitive: false).hasMatch(searchQuery.trim());
  bool get searchAwaitingVerb =>
      searchOpen &&
      !searchGuided &&
      selectedPlayers.isNotEmpty &&
      selectedVerb == null;

  /// Current shorthand line (null when Firebar is empty / closed).
  FirebarShorthandLine? get firebarLine => _firebarLine;

  FirebarShorthandPreview? get firebarLinePreview => _firebarLine?.preview;

  List<FirebarShorthandToken> get firebarLineTokens =>
      _firebarLine?.tokens ?? const [];

  FirebarShorthand _firebarShorthandEngine() {
    final verbEntries = <FirebarVerbCatalogEntry>[];
    final seen = <String>{};
    for (final category in verbCategories) {
      for (final verb
          in verbDefinitionsByCategory[category] ?? const <EffectiveVerb>[]) {
        if (!seen.add(verb.key)) continue;
        // Wrong game timing: typing it can't complete it into a chip.
        if (!verb.fitsPhase(gamePhase)) continue;
        verbEntries.add(
          FirebarVerbCatalogEntry(
            key: verb.key,
            label: verb.label,
            matchTexts: [
              verb.label,
              verb.key,
              verb.singularPhrase,
              verb.pluralPhrase,
              verb.ingPhrase,
              ...verb.keywords,
            ],
          ),
        );
      }
    }
    return FirebarShorthand(
      homeRoster: homeRoster,
      awayRoster: awayRoster,
      verbs: verbEntries,
      homeAbbrev: homeAbbr,
      awayAbbrev: awayAbbr,
      playerLastName: playerLastName,
      excludedPlayerKeys: _firebarPickedPlayerKeys(),
    );
  }

  /// Keys for players already on the caption / Firebar chips — not re-pickable.
  /// Live Firebar search preview is temporary and stays matchable.
  Set<String> _firebarPickedPlayerKeys() {
    final keys = <String>{};
    for (final chip in _firebarCommitted) {
      if (chip.kind == FirebarResultKind.player) keys.add(chip.key);
    }
    for (final row in selectedPlayers) {
      final key =
          FirebarResult.player(player: row.player, isHome: row.isHome).key;
      if (_firebarAutoPreviewKeys.contains(key)) continue;
      keys.add(key);
    }
    return keys;
  }

  bool _isFirebarPlayerAlreadyPicked(FirebarResult result) {
    if (result.kind != FirebarResultKind.player) return false;
    return _firebarPickedPlayerKeys().contains(result.key);
  }

  FirebarResult _firebarResultFromMatch(FirebarMatch match) {
    if (match.kind == FirebarMatchKind.verb) {
      return FirebarResult.verb(match.verbKey);
    }
    return FirebarResult.player(
      player: match.player!,
      isHome: match.isHome!,
    );
  }

  FirebarMatch? _firebarMatchFromResult(FirebarResult result) {
    if (result.kind == FirebarResultKind.verb) {
      final key = result.verbKey;
      if (key == null) return null;
      return FirebarMatch.verb(key);
    }
    final player = result.player;
    final isHome = result.isHome;
    if (player == null || isHome == null) return null;
    return FirebarMatch.player(player: player, isHome: isHome);
  }

  List<FirebarResult> get firebarHomeResults {
    final line = _firebarLine;
    if (line == null || !searchOpen) {
      return _firebarRosterResults(homeRoster, isHome: true);
    }
    final active = line.activeMatches
        .where((m) => m.kind == FirebarMatchKind.player && m.isHome == true)
        .map(_firebarResultFromMatch)
        .toList(growable: false);
    if (active.isNotEmpty) return active;
    return [
      for (final m in [
        ...line.preview.subjects,
        ...line.preview.opponents,
      ])
        if (m.kind == FirebarMatchKind.player && m.isHome == true)
          _firebarResultFromMatch(m),
    ];
  }

  List<FirebarResult> get firebarAwayResults {
    final line = _firebarLine;
    if (line == null || !searchOpen) {
      return _firebarRosterResults(awayRoster, isHome: false);
    }
    final active = line.activeMatches
        .where((m) => m.kind == FirebarMatchKind.player && m.isHome == false)
        .map(_firebarResultFromMatch)
        .toList(growable: false);
    if (active.isNotEmpty) return active;
    return [
      for (final m in [
        ...line.preview.subjects,
        ...line.preview.opponents,
      ])
        if (m.kind == FirebarMatchKind.player && m.isHome == false)
          _firebarResultFromMatch(m),
    ];
  }

  List<FirebarResult> get firebarVerbResults {
    final query = _normalizedFirebarQuery;
    final compound = _parseFirebarJerseyVerbCompound(query);
    final verbQuery = compound?.verbQuery ?? _firebarFocusedQuery;
    if (compound == null) {
      if (RegExp(r'^(?:[hv])?\d+$').hasMatch(query)) return const [];
      if (_parseFirebarJerseyTokens(query) != null) return const [];
    }
    final seen = <String>{};
    final results = <FirebarResult>[];
    for (final category in verbCategories) {
      for (final verb
          in verbDefinitionsByCategory[category] ?? const <EffectiveVerb>[]) {
        if (!seen.add(verb.key)) continue;
        if (verbQuery.isEmpty || _firebarVerbMatches(verb, verbQuery)) {
          results.add(FirebarResult.verb(verb.key));
        }
      }
    }
    // Verbs that fit the game timing first; the rest show dimmed after.
    final fit = [
      for (final r in results)
        if (verbFitsTiming(r.verbKey)) r
    ];
    if (fit.length == results.length) return results;
    return [
      ...fit,
      for (final r in results)
        if (!verbFitsTiming(r.verbKey)) r,
    ];
  }

  List<FirebarResult> get firebarOrderedResults {
    final home = firebarHomeResults;
    final away = firebarAwayResults;
    final custom = firebarCustomVerbOffer;
    final extras =
        custom == null ? const <FirebarResult>[] : [FirebarResult.verb(custom)];
    return selectedIsHome
        ? [...home, ...firebarVerbResults, ...away, ...extras]
        : [...away, ...firebarVerbResults, ...home, ...extras];
  }

  /// Typed wording that isn't a catalog verb, offered as its own Firebar chip.
  String? get firebarCustomVerbOffer {
    if (!searchOpen || firebarOptions.isNotEmpty) return null;
    final raw = searchQuery.trim();
    if (raw.isEmpty) return null;
    final normalized = _normalizedFirebarQuery;
    if (RegExp(r'^(?:[hv])?\d+$').hasMatch(normalized)) return null;
    if (_parseFirebarJerseyVerbCompound(normalized) == null &&
        _parseFirebarJerseyTokens(normalized) != null) {
      return null;
    }
    final verbQuery = firebarVerbHighlightQuery;
    if (verbQuery.length < 2) return null;
    if (_catalogVerbExactlyMatches(verbQuery)) return null;
    if (_queryMatchesPlayerName(verbQuery)) return null;
    final catalogHits = firebarVerbResults.isNotEmpty;
    final playerHits =
        firebarHomeResults.isNotEmpty || firebarAwayResults.isNotEmpty;
    final hasSpace = verbQuery.contains(' ');
    if (catalogHits && !hasSpace) return null;
    if (!catalogHits && !hasSpace && playerHits) return null;
    final tail = _typedVerbTail(raw);
    return tail.length < 2 ? null : tail;
  }

  bool _catalogVerbExactlyMatches(String query) {
    for (final result in firebarVerbResults) {
      final verb = verbDefinition(result.verbKey ?? '');
      if (verb == null) continue;
      if (_normalizeFirebarText(verb.label) == query ||
          _normalizeFirebarText(verb.key) == query ||
          _normalizeFirebarText(verb.singularPhrase) == query) {
        return true;
      }
    }
    return false;
  }

  bool _queryMatchesPlayerName(String query) {
    bool matches(List<Player> roster) {
      for (final player in roster) {
        if (_normalizeFirebarText(player.fullName) == query) return true;
      }
      return false;
    }

    return matches(homeRoster) || matches(awayRoster);
  }

  static String _typedVerbTail(String raw) {
    final match = RegExp(
      r'^(?:(?:[hv])?\s*#?\d+\s+)+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    return (match?.group(1) ?? raw).trim();
  }

  FirebarResult? get firebarSelectedResult {
    // Roster/verb orange highlight follows the dropdown's highlighted row.
    if (firebarMenuOpen) {
      return firebarMenuSelection;
    }
    final results = firebarOrderedResults;
    if (firebarSelectionIndex < 0 || firebarSelectionIndex >= results.length) {
      return null;
    }
    return results[firebarSelectionIndex];
  }

  /// True when Firebar has a highlighted player match (name or jersey), so
  /// Shift+Enter can commit that match and save without pressing Enter first.
  bool get firebarCanQuickSavePlayer {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    if (searchQuery.trim().isEmpty) return false;
    return firebarSelectedResult?.kind == FirebarResultKind.player;
  }

  /// True when Firebar has a highlighted verb — commit as a one-frame override
  /// of any pinned verb, then save (or wait for RBI/base chips).
  bool get firebarCanQuickSaveVerb {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    if (searchQuery.trim().isEmpty) return false;
    return firebarSelectedResult?.kind == FirebarResultKind.verb;
  }

  bool get firebarShowingDestinationOptions =>
      searchOpen && _firebarOptionKind == FirebarOptionKind.destination;

  /// Show the Shift+Enter save hint in the Firebar chrome.
  bool get firebarShowShiftEnterSaveHint =>
      firebarCanQuickSavePlayer ||
      firebarCanQuickSaveVerb ||
      firebarShowingDestinationOptions;

  /// Players named in the caption on screen when the bar has no player of
  /// its own (e.g. a caption saved earlier). Shown as chips so the bar says
  /// who's in it; read-only, they don't change the caption.
  List<FirebarResult> get firebarCaptionPlayers {
    if (!searchOpen) return const [];
    // Once anything is picked in the bar, the bar's own chips are the
    // truth: names left in the old caption text don't come back as chips.
    if (_firebarCommitted.isNotEmpty) return const [];
    final text = displayedCaption;
    if (text.trim().isEmpty) return const [];
    final dismissed = _dismissedCaptionChips[currentPath] ?? const <String>{};
    final hits = <(int, FirebarResult)>[];
    void scan(List<Player> roster, bool isHome) {
      for (final p in roster) {
        final name = p.fullName.trim();
        if (name.isEmpty) continue;
        final at = text.indexOf(name);
        if (at < 0) continue;
        final r = FirebarResult.player(player: p, isHome: isHome);
        if (dismissed.contains(r.key)) continue;
        hits.add((at, r));
      }
    }

    scan(homeRoster, true);
    if (!singleTeamMode) scan(awayRoster, false);
    hits.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final h in hits) h.$2];
  }

  /// Caption-player chips closed with × on a frame whose caption keeps
  /// that name (nothing left to rebuild the caption from).
  final Map<String?, Set<String>> _dismissedCaptionChips = {};

  /// What the mic is hearing right now, shown in the Firebar where you'd
  /// type, so spoken words type out in the chip row and the chip takes
  /// their place. Empty when nothing's being said.
  final ValueNotifier<FirebarVoiceDraft?> firebarVoiceDraft =
      ValueNotifier(null);

  /// Whether the Firebar's mic is on: its "talk or type" hint steps aside.
  final ValueNotifier<bool> firebarMicLive = ValueNotifier(false);

  /// Frames where a chip was deleted in the Firebar: the caption saved in
  /// the file no longer shows behind the bar's picks, so what you deleted
  /// leaves the caption too. Cleared when you leave the frame.
  final Set<String> _barClearedFileCaption = {};

  void _hideFileCaptionForBar() {
    final path = currentPath;
    if (path != null) _barClearedFileCaption.add(path);
  }

  /// × on a caption-player chip: the other players named in the caption
  /// become the bar's picks, so the caption is rebuilt without this one.
  /// With no one else to keep, the chip just closes for this frame.
  void dropFirebarCaptionPlayer(FirebarResult drop) {
    final keep = [
      for (final r in firebarCaptionPlayers)
        if (r.key != drop.key) r,
    ];
    if (keep.isEmpty) {
      (_dismissedCaptionChips[currentPath] ??= <String>{}).add(drop.key);
      _hideFileCaptionForBar();
      notifyListeners();
      return;
    }
    _pushFirebarUndoSnapshot();
    _hideFileCaptionForBar();
    _adoptFirebarCaptionPlayers(exceptKey: drop.key);
    selectedPlayers.removeWhere(
      (row) =>
          row.isHome == drop.isHome && _samePlayer(row.player, drop.player!),
    );
    _syncPrimaryPlayer();
    _syncPersonality();
    _syncKeywords();
    notifyListeners();
  }

  /// Turn the read-only caption-player chips into real chips, so editing
  /// the bar (a new verb, Backspace, ×) keeps the players the caption
  /// already names instead of wiping them.
  void _adoptFirebarCaptionPlayers({String? exceptKey}) {
    final players = firebarCaptionPlayers;
    if (players.isEmpty) return;
    // Someone the line being typed just put in the caption isn't an earlier
    // pick: adopting them would add them twice.
    final typed = {
      for (final t in _firebarLine?.tokens ?? const <FirebarShorthandToken>[])
        if (t.completed && !t.error && t.resolved != null)
          _firebarResultFromMatch(t.resolved!).key,
    };
    var at = 0;
    for (final r in players) {
      if (r.key == exceptKey || typed.contains(r.key)) continue;
      if (_firebarCommitted.any((c) => c.key == r.key)) continue;
      _firebarCommitted.insert(at++, r);
      if (!isPlayerSelected(r.player!, isHome: r.isHome!)) {
        selectedPlayers.add(RosterHit(player: r.player!, isHome: r.isHome!));
      }
    }
    if (at == 0) return;
    captionSelectionStarted = true;
    manualCaptionOverride = null;
    _syncPrimaryPlayer();
    _syncPersonality();
  }

  /// A finished verb/name still held in the field (until Space) — drawn as
  /// a chip so it doesn't read as loose text.
  FirebarResult? get firebarHeldChip {
    final line = _firebarLine;
    if (line == null || line.tokens.length != 1 || line.trailingSpace) {
      return null;
    }
    final t = line.tokens.single;
    if (!t.completed || t.error || t.resolved == null) return null;
    return _firebarResultFromMatch(t.resolved!);
  }

  List<FirebarResult> get firebarCommitted =>
      List.unmodifiable(_firebarCommitted);

  List<FirebarOption> get filteredFirebarOptions {
    // H/V keeps the typed # in the field — don't filter those chips by it.
    if (_firebarOptionKind == FirebarOptionKind.jerseySide) {
      return firebarOptions;
    }
    final query = _normalizeFirebarText(searchQuery);
    if (query.isEmpty) return firebarOptions;
    return firebarOptions
        .where(
          (option) => _normalizeFirebarText(option.label).startsWith(query),
        )
        .toList(growable: false);
  }

  int get firebarVerbTotal {
    final seen = <String>{};
    for (final category in verbCategories) {
      for (final verb
          in verbDefinitionsByCategory[category] ?? const <EffectiveVerb>[]) {
        seen.add(verb.key);
      }
    }
    return seen.length;
  }

  int get firebarTotalCount =>
      homeRoster.length + firebarVerbTotal + awayRoster.length;

  int get firebarMatchedCount =>
      firebarHomeResults.length +
      firebarVerbResults.length +
      firebarAwayResults.length;

  /// Player names Firebar put into the caption (Firebar orange while open).
  List<String> get firebarInsertedHighlights =>
      searchOpen ? captionPlayerPhrases : const [];

  /// Selected players' names as they appear in the caption (any layout).
  List<String> get captionPlayerPhrases {
    final caption = displayedCaption;
    if (caption.trim().isEmpty) return const [];
    final found = <String>[];
    void add(String phrase) {
      final text = phrase.trim();
      if (text.isEmpty || found.contains(text)) return;
      if (caption.contains(text)) found.add(text);
    }

    for (final row in selectedPlayers) {
      add(row.player.fullName);
    }
    return found;
  }

  /// Verb / action phrases in the caption (amber orange while Firebar is open).
  List<String> get firebarInsertedVerbHighlights =>
      searchOpen ? captionVerbPhrases : const [];

  /// The verb / action phrase as it appears in the caption (any layout).
  List<String> get captionVerbPhrases {
    final caption = displayedCaption;
    if (caption.trim().isEmpty) return const [];
    final found = <String>[];
    void add(String phrase) {
      final text = phrase.trim();
      if (text.isEmpty || found.contains(text)) return;
      if (caption.contains(text)) found.add(text);
    }

    add(customVerbPhrase);
    final verb = selectedVerb;
    if (verb != null) {
      final def = verbDefinition(verb);
      add(def?.singularPhrase ?? '');
      add(def?.pluralPhrase ?? '');
      add(def?.ingPhrase ?? '');
      add(def?.label ?? verb);
    }
    return found;
  }

  /// Phrases in [displayedCaption] with hover tips explaining where they came from.
  List<CaptionProvenanceSpan> get captionProvenanceSpans {
    final caption = displayedCaption;
    if (caption.trim().isEmpty) return const [];

    final spans = <CaptionProvenanceSpan>[];
    final seen = <String>{};

    bool phraseFits(String captionText, String phrase) {
      var from = 0;
      while (from < captionText.length) {
        final index = captionText.indexOf(phrase, from);
        if (index < 0) return false;
        // Short tokens (state codes, etc.) need word edges so "ON" ≠ "Toronto".
        if (phrase.length > 3) return true;
        final beforeOk = index == 0 ||
            !RegExp(r'[A-Za-z0-9]').hasMatch(captionText[index - 1]);
        final after = index + phrase.length;
        final afterOk = after >= captionText.length ||
            !RegExp(r'[A-Za-z0-9]').hasMatch(captionText[after]);
        if (beforeOk && afterOk) return true;
        from = index + phrase.length;
      }
      return false;
    }

    void add(String raw, String tip, {Color? background}) {
      final base = raw.trim();
      if (base.isEmpty) return;
      for (final phrase in <String>[base, base.toUpperCase()]) {
        if (phrase.isEmpty || seen.contains(phrase)) continue;
        if (!phraseFits(caption, phrase)) continue;
        seen.add(phrase);
        spans.add(CaptionProvenanceSpan(
          phrase: phrase,
          tip: tip,
          background: background,
        ));
        return;
      }
    }

    final photographer = photographerName.trim();
    if (photographer.isNotEmpty) {
      add(photographer, _photographerProvenanceTip);
    }

    final agency = agencyName.trim();
    if (agency.isNotEmpty) {
      final fromIptc =
          (currentIptcMeta['IPTC:Credit'] ?? currentIptcMeta['Credit'] ?? '')
              .trim()
              .isNotEmpty;
      add(
        agency,
        fromIptc ? 'Photo IPTC · Credit' : 'Caption style · Agency',
      );
    }

    final game = currentGameInfoForCaption();
    if (game.city.trim().isNotEmpty) {
      add(
        game.city,
        city.trim().isNotEmpty ? 'Session · City' : 'Photo IPTC · City',
      );
    }
    if (game.region.trim().isNotEmpty) {
      add(
        game.region,
        region.trim().isNotEmpty
            ? 'Session · Province/State'
            : 'Photo IPTC · Province/State',
      );
      final short = game.resolvedRegionShort.trim();
      if (short.isNotEmpty && short != game.region.trim()) {
        add(
          short,
          region.trim().isNotEmpty
              ? 'Session · Province/State'
              : 'Photo IPTC · Province/State',
        );
      }
    }
    if (game.venue.trim().isNotEmpty) {
      add(
        game.venue,
        venue.trim().isNotEmpty ? 'Session · Stadium' : 'Photo IPTC · Stadium',
      );
    }

    final path = currentPath;
    final hasExifDate = path != null && captureByPath[path] != null;
    final dateLine = CaptionFormulaRenderer.formatTemplateDateLine(
      game,
      captionTemplate,
      uppercaseAll: captionTemplate.wireStyle == WireStyle.getty ||
          captionTemplate.wireStyle == WireStyle.gettyInternational,
    ).trim();
    if (dateLine.isNotEmpty && dateLine != '—') {
      add(
        dateLine,
        hasExifDate ? 'Photo EXIF · Date' : 'Session · Date',
      );
    }

    // Colored entry fills are Firebar-only; tips still attach without a fill.
    final nameFill = searchOpen && manualCaptionOverride == null
        ? captionPlayerHighlight
        : null;
    // One span for the whole subject clause ("Name #29 of the Team"), so the
    // fill is continuous through the jersey and "of the" instead of stopping
    // after the name.
    if (nameFill != null && hasCaptionSubject) {
      final lead = (hasTeamPlayersSubject
              ? _teamPlayersLead(captionTemplate)
              : _playerLead(captionTemplate))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final subjectTip =
          subjectPlayers.map(_playerProvenanceTip).toSet().join('\n');
      add(
        lead,
        subjectTip.isEmpty ? 'Session · Team' : subjectTip,
        background: nameFill,
      );
      if (opposingPlayers.isNotEmpty) {
        final opponents =
            _formatPlayersWithTeam(opposingPlayers, captionTemplate)
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
        final opponentTip =
            opposingPlayers.map(_playerProvenanceTip).toSet().join('\n');
        add(opponents, opponentTip, background: nameFill);
      }
    }
    for (final row in selectedPlayers) {
      var name = row.player.fullName.trim();
      if (name.isEmpty) continue;
      if (captionTemplate.removeDiacritics) {
        name = CaptionTextNormalize.stripDiacritics(name);
      }
      add(name, _playerProvenanceTip(row), background: nameFill);
      final jersey = row.player.jerseyNumber?.trim() ?? '';
      if (jersey.isNotEmpty) {
        final numText = captionTemplate.numberFormat == NumberFormatStyle.hash
            ? '#$jersey'
            : '($jersey)';
        add(numText, _playerProvenanceTip(row), background: nameFill);
      }
    }

    final verbFill = searchOpen && manualCaptionOverride == null
        ? captionVerbHighlight
        : null;
    if (customVerbPhrase.trim().isNotEmpty) {
      add(
        customVerbPhrase,
        'Verb · Custom text',
        background: verbFill,
      );
    } else {
      final verb = selectedVerb;
      if (verb != null) {
        final def = verbDefinition(verb);
        final category = def?.category.trim() ?? '';
        final label = def?.label ?? verb;
        final tip =
            category.isEmpty ? 'Verb · $label' : 'Verb · $category · $label';
        final fill = verbFill;
        add(def?.singularPhrase ?? '', tip, background: fill);
        add(def?.pluralPhrase ?? '', tip, background: fill);
        add(def?.ingPhrase ?? '', tip, background: fill);
        add(label, tip, background: fill);
      }
    }

    void addTeam(String raw, String tip) {
      var team = raw.trim();
      if (team.isEmpty) return;
      if (captionTemplate.removeDiacritics) {
        team = CaptionTextNormalize.stripDiacritics(team);
      }
      add(team, tip, background: nameFill);
    }

    addTeam(homeTeam, 'Session · Home team');
    addTeam(awayTeam, 'Session · Away team');

    return spans;
  }

  DateTime? get lastRemoteCaptionChangeAt => _lastRemoteCaptionChangeAt;

  void noteRemoteCaptionChange() {
    _lastRemoteCaptionChangeAt = DateTime.now();
  }

  /// Tip for caption text that did not match a known player, verb, or field.
  String get captionUnmatchedTip {
    if (manualCaptionOverride != null) return 'Typed in the caption box';
    if (!hasCaptionSubject) return 'Photo · Existing caption';
    return 'Caption style';
  }

  Future<void> setVerbCascadeLimit(int value) async {
    final next = value <= verbCascadeNone
        ? verbCascadeNone
        : (value >= verbCascadeAll ? verbCascadeAll : value);
    if (next == verbCascadeLimit) return;
    verbCascadeLimit = next;
    notifyListeners();
    await _prefs?.saveVerbCascadeLimit(next);
  }

  Future<void> setVerbListAll(bool value) async {
    if (verbListAll == value) return;
    verbListAll = value;
    notifyListeners();
    await _prefs?.saveVerbListAll(value);
  }

  Future<void> nudgeVerbFont(int delta) async {
    await setVerbFontStep(verbFontStep + delta);
  }

  Future<void> setVerbFontStep(int step) async {
    final next = step.clamp(verbFontStepMin, verbFontStepMax);
    if (next == verbFontStep) return;
    verbFontStep = next;
    notifyListeners();
    await _prefs?.saveVerbFontStep(next);
  }

  Future<void> nudgeVerbIndexFont(int delta) async {
    final current = verbIndexFontSize;
    final fit = verbIndexFitFontSize;
    // When stepping past the last Fit size, land on Fit first so aA can
    // return to the original auto-fit without a separate Fit button.
    if (fit != null && (current - fit).abs() > 0.05) {
      final proposed = current + delta;
      final crossingDown = delta < 0 && current > fit && proposed < fit;
      final crossingUp = delta > 0 && current < fit && proposed > fit;
      if (crossingDown || crossingUp) {
        await setVerbIndexFontSize(fit);
        return;
      }
    }
    await setVerbIndexFontSize(current + delta);
  }

  void rememberVerbIndexFitFontSize(double size) {
    final next =
        (size.clamp(verbIndexFontSizeMin, verbIndexFontSizeMax) * 10).round() /
            10;
    if (verbIndexFitFontSize != null &&
        (verbIndexFitFontSize! - next).abs() < 0.001) {
      return;
    }
    verbIndexFitFontSize = next;
  }

  Future<void> setVerbIndexFontSize(double size) async {
    final clamped = size.clamp(verbIndexFontSizeMin, verbIndexFontSizeMax);
    final next = (clamped * 10).round() / 10;
    if ((next - verbIndexFontSize).abs() < 0.001) return;
    verbIndexFontSize = next;
    notifyListeners();
    await _prefs?.saveVerbIndexFontSize(next);
  }

  Future<void> setVerbIndexSortByCategory(bool value) async {
    if (verbIndexSortByCategory == value) return;
    verbIndexSortByCategory = value;
    notifyListeners();
    await _prefs?.saveVerbIndexSort(value ? 'category' : 'letter');
  }

  Future<void> setVerbIndexArrange(String value) async {
    if (verbIndexArrange == value) return;
    verbIndexArrange = value;
    notifyListeners();
    await _prefs?.saveVerbIndexArrange(value);
  }

  Future<void> setVerbIndexShowSuggestions(bool value) async {
    if (verbIndexShowSuggestions == value) return;
    verbIndexShowSuggestions = value;
    notifyListeners();
    await _prefs?.saveVerbIndexShowSuggestions(value);
  }

  Future<void> setVerbIndexFavoritesOnly(bool value) async {
    await setVerbIndexFilterMode(
      value ? VerbIndexFilterMode.faves : VerbIndexFilterMode.all,
    );
  }

  Future<void> setVerbIndexFilterMode(VerbIndexFilterMode mode) async {
    if (verbIndexFilterMode == mode) return;
    verbIndexFilterMode = mode;
    notifyListeners();
    await _prefs?.saveVerbIndexFilterMode(mode.storageValue);
    await _prefs?.saveVerbIndexFavoritesOnly(mode == VerbIndexFilterMode.faves);
  }

  /// All ↔ Faves (shortcut: F). Legacy mostUsed maps back to All.
  Future<void> cycleVerbIndexFilterMode() async {
    final next = switch (verbIndexFilterMode) {
      VerbIndexFilterMode.all => VerbIndexFilterMode.faves,
      VerbIndexFilterMode.faves => VerbIndexFilterMode.all,
      VerbIndexFilterMode.mostUsed => VerbIndexFilterMode.all,
    };
    await setVerbIndexFilterMode(next);
  }

  Future<void> setVerbIndexHideOthers(bool value) async {
    if (verbIndexHideOthers == value) return;
    verbIndexHideOthers = value;
    notifyListeners();
    await _prefs?.saveVerbIndexHideOthers(value);
  }

  Future<void> setVerbIndexHistoryLimit(int value) async {
    final next = value.clamp(1, verbIndexHistoryLimitMax);
    if (verbIndexHistoryLimit == next) return;
    verbIndexHistoryLimit = next;
    notifyListeners();
    await _prefs?.saveVerbIndexHistoryLimit(next);
  }

  Future<void> setVerbIndexShowHistory(bool value) async {
    if (verbIndexShowHistory == value) return;
    verbIndexShowHistory = value;
    notifyListeners();
    await _prefs?.saveVerbIndexShowHistory(value);
  }

  /// Most-used tier for a verb key: 3 = top 3, 2 = ranks 4–6, 1 = 7–9, 0 = rest.
  /// Ranking uses local usage counts (Firebase lifetime hooks up in stats work).
  int verbMostUsedTier(String key) {
    final ranked = _mostUsedRankedKeys();
    final i = ranked.indexOf(key);
    if (i < 0) return 0;
    if (i < 3) return 3;
    if (i < 6) return 2;
    if (i < 9) return 1;
    return 0;
  }

  List<String> _mostUsedRankedKeys() {
    final entries = _verbUsageCounts.entries
        .where((e) => e.value > 0)
        .toList(growable: false)
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    return [for (final e in entries) e.key];
  }

  void setVerbGhostPreview(String? label) {
    if (verbGhostPreview == label) return;
    verbGhostPreview = label;
    notifyListeners();
  }

  /// Push [key] to the front of Verb Index History (after save / FTP).
  void rememberVerbIndexPick(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return;
    final next = [
      trimmed,
      for (final item in verbIndexHistory)
        if (item != trimmed) item,
    ].take(10).toList(growable: false);
    if (listEquals(next, verbIndexHistory)) {
      _rememberBurstVerb(trimmed);
      return;
    }
    verbIndexHistory = next;
    unawaited(_prefs?.saveVerbIndexHistory(next));
    _rememberBurstVerb(trimmed);
  }

  void restoreVerbIndexHistory(List<String> keys) {
    verbIndexHistory = List<String>.from(keys);
    unawaited(_prefs?.saveVerbIndexHistory(verbIndexHistory));
  }

  void _rememberBurstVerb(String key) {
    if (!burstDetectionEnabled) {
      burstMemoryVerb = key;
      return;
    }
    final path = currentPath;
    final chain = path == null ? const <String>[] : forwardBurstChain;
    final burstId = chain.length > 1 ? chain.join('|') : path;
    burstMemoryVerb = key;
    _burstMemoryBurstId = burstId;
  }

  /// Call after navigating to another frame so burst memory can pre-highlight.
  void syncBurstMemoryForCurrentFrame() {
    if (burstMemoryVerb == null) return;
    // No bursts: the last-used verb belongs to the frame it was picked on.
    // Only a pin carries a verb to the next photo.
    if (!burstDetectionEnabled) {
      burstMemoryVerb = null;
      _burstMemoryBurstId = null;
      if (verbGhostPreview != null) {
        verbGhostPreview = null;
        notifyListeners();
      }
      return;
    }
    // A pinned verb owns the next frame. Last-used / burst memory must not
    // ghost over it in the caption or Actions panel.
    if (pinnedVerb != null && selectedVerb == pinnedVerb) {
      if (verbGhostPreview != null) {
        verbGhostPreview = null;
        notifyListeners();
      }
      return;
    }
    final path = currentPath;
    final chain = path == null ? const <String>[] : forwardBurstChain;
    final burstId = chain.length > 1 ? chain.join('|') : path;
    if (burstId != _burstMemoryBurstId) {
      burstMemoryVerb = null;
      _burstMemoryBurstId = null;
      if (verbGhostPreview != null) {
        verbGhostPreview = null;
        notifyListeners();
      }
      return;
    }
    // Same burst: ghost the remembered verb for ↵ to confirm.
    final def = verbDefinition(burstMemoryVerb!);
    verbGhostPreview = def?.label ?? burstMemoryVerb;
    notifyListeners();
  }

  /// Promote burst-memory / Verb Index ghost into a real [selectedVerb].
  ///
  /// Save-to-Burst snapshots and per-frame click restore need a committed verb
  /// — ghost preview alone can write the action into IPTC while leaving click
  /// memory without a verb, so a later frame (often the last) reopens
  /// player-only.
  bool commitBurstVerbGhost() {
    if (hasVerbSelection) return false;
    final key = burstMemoryVerb?.trim();
    if (key == null || key.isEmpty) {
      final ghost = _verbIndexResolve(verbGhostPreview);
      if (ghost == null) return false;
      selectVerb(ghost.key);
      return true;
    }
    if (verbDefinition(key) == null && _verbIndexResolve(key) == null) {
      return false;
    }
    selectVerb(key);
    return true;
  }

  EffectiveVerb? _verbIndexResolve(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final byKey = verbDefinition(trimmed);
    if (byKey != null) return byKey;
    for (final verb in _verbCatalog.byKey.values) {
      if (verb.label == trimmed ||
          verb.label.toLowerCase() == trimmed.toLowerCase()) {
        return verb;
      }
    }
    return null;
  }

  /// Suggestions for the Verb Index, blending what the photo looks like
  /// (on-device model), this burst's verb, verbs on photos a few seconds
  /// away, and follow-ups (a goal just before → a celebration).
  List<({EffectiveVerb verb, String reason})> verbIndexSuggestions({
    int limit = 3,
  }) =>
      [
        for (final r in _rankedVerbSuggestions(limit: limit))
          if (_verbIndexResolve(r.verb) case final verb?)
            (verb: verb, reason: r.reason),
      ];

  List<RankedVerb> _rankedVerbSuggestions({int limit = 3}) {
    final path = currentPath;
    if (path == null) return const [];

    String? keyOf(String? raw) => _verbIndexResolve(raw)?.key;

    final photo = <PhotoGuess>[];
    final result = _photoVerbsFor(path);
    for (final g in result?.guesses ?? const <PhotoVerbGuess>[]) {
      final key = keyOf(g.label);
      if (key != null) photo.add(PhotoGuess(key, g.confidence));
    }

    final nearby = <NearbyVerb>[];
    final now = captureByPath[path];
    if (now != null) {
      for (final entry in _clicksByPath.entries) {
        if (entry.key == path) continue;
        final key = keyOf(entry.value.verb?.trim());
        final captured = captureByPath[entry.key];
        if (key == null || captured == null) continue;
        final dt = captured.difference(now).inSeconds;
        if (dt == 0 || dt.abs() > VerbSuggestionRanker.followUpWindowSeconds) {
          continue;
        }
        nearby.add(NearbyVerb(key, dt));
      }
    }

    return VerbSuggestionRanker.rank(
      burstVerb: keyOf(burstMemoryVerb),
      nearby: nearby,
      photo: photo,
      followUpsOf: (key) {
        final label = _verbIndexResolve(key)?.label ?? key;
        return [
          for (final next in _verbIndexLinks[label] ?? const <String>[])
            if (keyOf(next) case final k?) k,
        ];
      },
      labelOf: (key) => _verbIndexResolve(key)?.label ?? key,
      limit: limit,
    );
  }

  /// Jersey-reader players for Suggest mode's "Write caption": the best read
  /// first (number and name both read, then highest confidence), then the
  /// rest in the reader's order. Reads under 50% are dropped after the first,
  /// and at most 4 players are taken.
  List<JerseyOcrSuggestion> get suggestedCaptionPlayers {
    if (jerseySuggestions.isEmpty) return const [];
    final best = ([...jerseySuggestions]..sort((a, b) {
            if (a.confirmed != b.confirmed) return a.confirmed ? -1 : 1;
            return b.confidence.compareTo(a.confidence);
          }))
        .first;
    return [
      best,
      ...jerseySuggestions
          .where((m) => !identical(m, best) && m.confidence >= 0.5),
    ].take(4).toList();
  }

  /// This player was read in the photo by the jersey scan. Drives the roster
  /// tiles' "Detected" tag.
  bool isPlayerDetected(Player player, {required bool isHome}) {
    if (!jerseyOcrEnabled) return false;
    return suggestedCaptionPlayers.any(
      (m) => m.isHome == isHome && _samePlayer(m.player, player),
    );
  }

  // ── Auto-Caption ─────────────────────────────────────────────────────────
  //
  // When the jersey reader and the verb suggestions have enough to go on, an
  // untouched photo's caption is written for the user and marked until they
  // verify it (Verified, or Save). Until then it is only a guess: nothing is
  // learned from it, and leaving the photo takes it back out.

  /// Off for now: the guesses aren't strong enough yet. Verb suggestions are
  /// separate and stay on. Set to true to bring Auto-Caption back.
  static const bool autoCaptionEnabled = false;

  /// The clues for the verb must add up to this (the ranker's score: a 50%
  /// photo guess, or the burst's verb).
  static const _autoCaptionMinVerbScore = 0.5;

  /// Every player used must be read at least this well, or have both the
  /// number and the name read.
  static const _autoCaptionMinPlayerConfidence = 0.5;

  /// A save this soon after the caption appeared can't have been a check.
  static const _autoCaptionMinLook = Duration(milliseconds: 800);

  static const String autoCaptionUnseenWarning =
      'Auto-Caption was just written. Please verify it, then save again.';

  // Nullable so hot reload can add them to a live controller.
  _AutoCaption? _autoCaption;
  Set<String>? _autoCaptionOfferedStore;
  bool? _autoCaptionWriting;

  /// Photos already given an auto-caption: never written twice.
  Set<String> get _autoCaptionOffered =>
      _autoCaptionOfferedStore ??= <String>{};

  /// The caption on screen was written by FloFile and not verified yet.
  bool get autoCaptionNeedsCheck =>
      _autoCaption != null &&
      _autoCaption!.path == currentPath &&
      manualCaptionOverride == null &&
      !freeformMode &&
      hasCaptionSubject;

  /// What the auto-caption was based on, one line per pick.
  String get autoCaptionEvidence => _autoCaption?.evidence ?? '';

  /// Nothing on this photo but the pins, and no caption in the file.
  bool get _autoCaptionUntouched {
    final path = currentPath;
    if (path == null || freeformMode || manualCaptionOverride != null) {
      return false;
    }
    if (hasTeamPlayersSubject ||
        opposingTeamPlayersIsHome != null ||
        withTeammatesIsHome != null ||
        _connectorCustomActive != null ||
        pinMode != null ||
        searchQuery.trim().isNotEmpty) {
      return false;
    }
    if (selectedVerb != null && selectedVerb != pinnedVerb) return false;
    if (customVerbPhrase.trim().isNotEmpty && !customVerbPinned) return false;
    final pin = pinnedPlayer;
    if (selectedPlayers.any((row) =>
        pin == null ||
        row.isHome != pin.isHome ||
        !_samePlayer(row.player, pin.player))) {
      return false;
    }
    // The file must have been read, and hold no caption of its own.
    if (_iptcLoadedPath != path || showsFileCaption) return false;
    if (savedImages.contains(path) || captionedImages.contains(path)) {
      return false;
    }
    final cls = currentCaptionClassOrNull;
    return cls == CaptionFileClass.blank || cls == CaptionFileClass.boilerplate;
  }

  /// Called whenever a clue for the open photo has landed (file read, jersey
  /// scan, verb model). Writes once all of them are in.
  void _maybeAutoCaption() {
    if (!autoCaptionEnabled) return;
    final path = currentPath;
    if (path == null ||
        !showPhotoVerbSuggestions ||
        _autoCaptionOffered.contains(path) ||
        jerseyOcrBusy ||
        jerseySuggestions.isEmpty) {
      return;
    }
    // Wait for the photo model so its answer is part of the ranking.
    final key = '${sport.trim().toLowerCase()}|$path';
    if (VerbClassifierChannel.supported && !_photoVerbsByKey.containsKey(key)) {
      return;
    }
    _writeAutoCaption();
  }

  @visibleForTesting
  bool debugWriteAutoCaption() {
    _iptcLoadedPath = currentPath;
    return _writeAutoCaption();
  }

  bool _writeAutoCaption() {
    final path = currentPath;
    if (path == null || !_autoCaptionUntouched) return false;

    final players = hasCaptionSubject
        ? const <JerseyOcrSuggestion>[]
        : suggestedCaptionPlayers;
    if (!hasCaptionSubject && players.isEmpty) return false;
    if (players.any((p) =>
        !p.confirmed && p.confidence < _autoCaptionMinPlayerConfidence)) {
      return false;
    }
    RankedVerb? ranked;
    EffectiveVerb? verb;
    if (!hasVerbSelection) {
      ranked = _rankedVerbSuggestions(limit: 1).firstOrNull;
      verb = _verbIndexResolve(ranked?.verb);
      if (ranked == null ||
          verb == null ||
          ranked.score < _autoCaptionMinVerbScore) {
        return false;
      }
    }
    if (players.isEmpty && verb == null) return false;

    final before = _captureCaptionUndoSnapshot();
    final timingBefore = timingState;
    final focusBefore = columnFocus;
    _autoCaptionWriting = true;
    try {
      for (final match in players) {
        selectPlayer(
          match.player,
          isHome: match.isHome,
          source: PlayerInputSource.textRecognition,
          recognitionDetail: match.matchKind == JerseyOcrMatchKind.jersey
              ? 'Jersey #${match.matchedText.trim()}'
              : 'Name “${match.matchedText.trim()}”',
          advanceTab: false,
        );
      }
      if (verb != null) selectSuggestedVerb(verb);
    } finally {
      _autoCaptionWriting = false;
    }
    columnFocus = focusBefore;
    _autoCaptionOffered.add(path);
    _autoCaption = _AutoCaption(
      path: path,
      before: before,
      timingBefore: timingBefore,
      timingAfter: timingState,
      writtenAt: DateTime.now(),
      evidence: [
        for (final p in players)
          'Player: ${p.jersey.isEmpty ? '' : '#${p.jersey} '}'
              '${p.player.fullName} · ${p.isHome ? 'home' : 'away'} '
              '(${p.confirmed ? 'number and name read' : p.matchKind == JerseyOcrMatchKind.jersey ? 'jersey number read' : 'name read'}, '
              '${(p.confidence * 100).round()}%)',
        if (verb != null) 'Verb: ${verb.label} (${ranked!.reason})',
      ].join('\n'),
    );
    notifyListeners();
    return true;
  }

  /// The user looked and it is right: from here on these are their picks.
  void verifyAutoCaption() {
    if (!autoCaptionNeedsCheck) return;
    _endAutoCaption();
    for (final row in selectedPlayers) {
      if (StaffLine.isStaffPlayer(row.player)) continue;
      _rememberRecentPick(row.player, isHome: row.isHome);
      _learnJerseyToneFromPick(row.player, isHome: row.isHome);
    }
    final verb = selectedVerb;
    if (verb != null) {
      _rememberBurstVerb(verb);
      unawaited(_recordVerbUsage(verb));
    }
    notifyListeners();
  }

  /// Takes the auto-caption back out; the photo isn't given another one.
  void undoAutoCaption() {
    final auto = _autoCaption;
    if (auto == null || auto.path != currentPath) return;
    _endAutoCaption();
    // A game time picked since is the user's own: it stays.
    if (timingState == auto.timingAfter) restoreTimingState(auto.timingBefore);
    restoreCaptionUndoSnapshot(auto.before);
  }

  void _endAutoCaption() {
    _autoCaption = null;
    if (statusMessage == autoCaptionUnseenWarning) statusMessage = null;
  }

  /// Leaving a photo. An unverified auto-caption is not kept as the user's
  /// picks (or its game time carried over); it is written again on return.
  /// True when there was one.
  bool _dropAutoCaptionOnLeave() {
    final auto = _autoCaption;
    if (auto == null) return false;
    final unverified = autoCaptionNeedsCheck;
    _endAutoCaption();
    if (!unverified) return false;
    if (timingState == auto.timingAfter) restoreTimingState(auto.timingBefore);
    _autoCaptionOffered.remove(auto.path);
    _clicksByPath.remove(auto.path);
    _restoreClicksOnOpen.remove(auto.path);
    return true;
  }

  /// Picks a suggested verb. The photo decides the suggestion, so when it
  /// can't be used at the current game time (the last photo's Pre-game
  /// carried over onto a game photo) the game time moves to fit the verb.
  void selectSuggestedVerb(EffectiveVerb verb) {
    if (!verbFitsTiming(verb.key)) {
      if (verb.fitsPhase(GamePhase.live)) {
        // The period the photos around it agree on, else the Game tab with
        // whatever period was last picked.
        final path = currentPath;
        final tag = path == null ? null : inferredTimingTag(path);
        if (tag != null && tag != 'PRE' && tag != 'POST') {
          applyTimingTag(tag);
        } else {
          activateInning();
        }
      } else if (verb.fitsPhase(GamePhase.pre)) {
        setPre(true);
      } else if (verb.fitsPhase(GamePhase.post)) {
        setPost(true);
      }
    }
    selectVerb(verb.key);
  }

  // ── FloFile connector for the Claude desktop app ─────────────────────────
  //
  // Claude (on the user's own plan) calls these tools through flofile-mcp
  // and the local bridge in [ClaudeConnectorServer]. No API key. The bridge
  // runs the whole time FloFile is open, whichever [aiMode] is picked.

  bool claudeConnectorEnabled = false;
  bool _claudeConnectorListening = false;

  void _listenForClaudeConnector() {
    if (_claudeConnectorListening) return;
    _claudeConnectorListening = true;
    ClaudeConnectorServer.enabled.addListener(_onClaudeConnectorToggled);
  }

  /// Also hooks the connector toggle on the first update, so Preferences
  /// opened from the app menu (no reload on close) still takes effect.
  @override
  void notifyListeners() {
    if (!_claudeConnectorListening) _listenForClaudeConnector();
    super.notifyListeners();
  }

  void _onClaudeConnectorToggled() {
    if (!kClaudeConnectorAvailable) return;
    final on = ClaudeConnectorServer.enabled.value;
    if (on == claudeConnectorEnabled) return;
    unawaited(_applyClaudeConnector(on).then((_) => notifyListeners()));
    // Switched off in Preferences while it is the picked AI.
    if (!on && aiMode == AiMode.connector) unawaited(setAiMode(AiMode.off));
  }

  bool get claudeConnectorRunning => ClaudeConnectorServer.instance.running;

  Future<void> setClaudeConnectorEnabled(bool enabled) async {
    await _applyClaudeConnector(enabled);
    notifyListeners();
    await _prefs?.saveClaudeConnector(enabled);
  }

  Future<void> _applyClaudeConnector(bool on) async {
    // Claude desktop runs on this Mac.
    final enabled = on && kClaudeConnectorAvailable && Platform.isMacOS;
    claudeConnectorEnabled = enabled;
    if (enabled) {
      try {
        await ClaudeConnectorServer.instance.start(handleClaudeCall);
      } catch (e) {
        debugPrint('ClaudeConnector: could not start: $e');
      }
    } else {
      await ClaudeConnectorServer.instance.stop();
    }
  }

  List<Map<String, Object?>> _connectorPlayers(List<Player> roster) => [
        for (final p in roster)
          {
            'name': p.fullName,
            if ((p.jerseyNumber ?? '').trim().isNotEmpty)
              'number': p.jerseyNumber!.trim(),
            if ((p.position ?? '').trim().isNotEmpty)
              'position': p.position!.trim(),
          },
      ];

  bool _connectorHasCaption(String path) =>
      captionedImages.contains(path) ||
      (fileCaptionByPath[path] ?? '').trim().isNotEmpty;

  String? _connectorTime(String? path) {
    final t = path == null ? null : captureByPath[path];
    return t?.toIso8601String().substring(0, 19);
  }

  Map<String, Object?> _connectorState() {
    final verbKey = selectedVerb;
    final path = currentPath;
    return {
      'photo': path?.split('/').last,
      if (_connectorTime(path) != null) 'captured': _connectorTime(path),
      if (path != null) 'saved': _connectorSaved(path),
      if (path != null && !_connectorSaved(path) && _connectorCaptionComplete)
        'save_note': _connectorSaveAllowed
            ? 'The caption in FloFile is not in the file yet.'
            : _connectorUnsavedNote,
      'index': imagePaths.isEmpty ? 0 : currentIndex + 1,
      'count': imagePaths.length,
      'sport': sport,
      'home_team': homeTeam,
      'away_team': awayTeam,
      if (liveTimingTag != null) 'timing': liveTimingTag,
      'selected_players': [
        for (final row in captionOrderedPlayers)
          {
            'name': row.player.fullName,
            if ((row.player.jerseyNumber ?? '').trim().isNotEmpty)
              'number': row.player.jerseyNumber!.trim(),
            'team': row.isHome ? 'home' : 'away',
          },
      ],
      'selected_verb':
          verbKey == null ? null : (verbDefinition(verbKey)?.label ?? verbKey),
      'selected_timing': connectorTimingValue,
      if (connectorTimingValue == null && path != null)
        if (inferredTimingTag(path) case final tag?)
          'likely_timing':
              _connectorTimingValueForTag(_connectorTagFromPhotoTag(tag)),
      if (path != null && _connectorNumbersRead(path).isNotEmpty)
        'numbers_read': _connectorNumbersRead(path),
      'caption': displayedCaption,
    };
  }

  /// Roster players FloFile's own jersey reader found in [path] (the
  /// background pre-scan), best first: a hint, so the AI rarely has to
  /// zoom. Empty when the photo hasn't been scanned.
  List<Map<String, Object?>> _connectorNumbersRead(String path) {
    final hits = _cachedFullFrameOcr(path);
    if (hits == null || hits.isEmpty) return const [];
    final out = <Map<String, Object?>>[];
    for (final s in _matchJerseyOcrHits(hits)) {
      if (s.confidence < 0.5) continue;
      final number = (s.player.jerseyNumber ?? '').trim();
      if (number.isEmpty) continue;
      out.add({
        'number': number,
        'team': s.isHome ? 'home' : 'away',
        'name': s.player.fullName,
        'confidence': double.parse(s.confidence.toStringAsFixed(2)),
      });
      if (out.length >= 4) break;
    }
    return out;
  }

  /// Runs FloFile's jersey reader on [path] if the pre-scan hasn't, so
  /// the AI gets the numbers as a hint. Gives up after a few seconds.
  Future<void> _connectorReadNumbers(String path) {
    if (!jerseyOcrEnabled || _cachedFullFrameOcr(path) != null) {
      return Future.value();
    }
    // The head start and the AI can ask for the same photo: read it once.
    return _connectorReading[path] ??= _connectorReadNumbersNow(path)
        .whenComplete(() => _connectorReading.remove(path));
  }

  final Map<String, Future<void>> _connectorReading = {};

  Future<void> _connectorReadNumbersNow(String path) async {
    try {
      final mtimeMs = (await File(path).lastModified()).millisecondsSinceEpoch;
      final customWords = _ocrCustomWords();
      final sportKey = sport.trim().toLowerCase();
      final key = _jerseyOcrCacheKey(
        path: path,
        mtimeMs: mtimeMs,
        roiKey: 'full',
        sportKey: sportKey,
        customWords: customWords,
      );
      if (_jerseyOcrCache.containsKey(key)) return;
      final hits = await JerseyOcrChannel.recognize(
        path: path,
        customWords: customWords,
        sport: sportKey,
        batch: true,
      ).timeout(const Duration(seconds: 6));
      // Nothing read can also mean the read was cut short: don't keep it,
      // so the pre-scan tries this photo again.
      if (hits.isEmpty) return;
      _putJerseyOcrCache(key, hits);
      _jerseyOcrPrescanned.add(path);
    } catch (_) {
      // No hint for this photo: the AI reads it alone.
    }
  }

  /// State of photo [i] without opening it: what the AI needs to caption
  /// it (teams, capture time, timing, numbers read).
  Map<String, Object?> _connectorPeekState(int i) {
    if (i == currentIndex) return _connectorState();
    final path = imagePaths[i];
    // Planned timings are kept in set_timing's words ("pre-game", "2nd");
    // a photo's own tag ('PRE', '2') needs turning into them.
    final tag = photoTimingTag(path);
    final planned = _connectorPlannedTiming[path] ??
        (tag == null
            ? null
            : _connectorTimingValueForTag(_connectorTagFromPhotoTag(tag)));
    final inferred = inferredTimingTag(path);
    final numbers = _connectorNumbersRead(path);
    return {
      'photo': path.split('/').last,
      if (_connectorTime(path) != null) 'captured': _connectorTime(path),
      'index': i + 1,
      'count': imagePaths.length,
      'sport': sport,
      'home_team': homeTeam,
      'away_team': awayTeam,
      'selected_timing': planned,
      if (planned == null && inferred != null)
        'likely_timing':
            _connectorTimingValueForTag(_connectorTagFromPhotoTag(inferred)),
      if (numbers.isNotEmpty) 'numbers_read': numbers,
    };
  }

  // Game timing through the connector. It drives the same period buttons as
  // the UI (preGame / postGame / inning / timingHalf); nothing is kept twice.

  // ── Connector mode: Claude driving, and captions it wrote ──────────────

  /// Photos whose caption Claude wrote and the photographer has not
  /// checked. Saved photos carry it in the file (XMP CaptionReview=ai).
  final Set<String> aiCaptionNeedsReview = {};

  bool captionNeedsReview(String path) => aiCaptionNeedsReview.contains(path);

  int get aiCaptionsToReview =>
      imagePaths.where(aiCaptionNeedsReview.contains).length;

  /// Paused from FloFile: Claude's calls are refused until resumed.
  bool claudeConnectorPaused = false;

  // ── AI captioning inside FloFile (the user's own API key) ───────────────
  //
  // The same work as the connector without the Claude desktop app:
  // [AiCaptionRunner] sends each uncaptioned photo to the model picked in
  // Preferences and applies its answer through [handleConnectorTool].

  late final AiCaptionRunner aiCaptioner = AiCaptionRunner()
    ..addListener(notifyListeners);

  /// Which AI helps with captions (title bar picker, admin only). One at a
  /// time: the on-device FloFile model (Suggest), the Claude connector, or
  /// the API model from Preferences.
  AiMode aiMode = AiMode.off;

  /// The API model set in Preferences, for the picker ("Haiku 5.5").
  String aiApiModel = AiProvider.anthropic.defaultModel;

  static const _keyAiMode = 'ai_mode';

  /// "claude-haiku-5-5" → "Haiku 5.5"; other providers' ids as they are.
  String get aiApiModelLabel {
    final m =
        RegExp(r'^claude-([a-z]+)-(\d+)(?:-(\d+))?$').firstMatch(aiApiModel);
    if (m == null) return aiApiModel.split('/').last;
    final name = m.group(1)!;
    return '${name[0].toUpperCase()}${name.substring(1)} ${m.group(2)}'
        '${m.group(3) == null ? '' : '.${m.group(3)}'}';
  }

  Future<void> refreshAiApiModel() async {
    final model = (await AiCaptionerSettings.load()).model;
    if (model == aiApiModel) return;
    aiApiModel = model;
    notifyListeners();
  }

  /// The saved mode; before the picker existed, whichever was switched on.
  Future<void> _loadAiMode() async {
    // Hidden: nothing runs, and the saved choice is kept for later.
    if (!kAiFeaturesEnabled) {
      aiMode = AiMode.off;
      aiCaptioner.stop();
      return;
    }
    final saved = (await SharedPreferences.getInstance()).getString(_keyAiMode);
    aiMode = AiMode.values.where((m) => m.name == saved).firstOrNull ??
        (photoVerbSuggestionsEnabled ? AiMode.flofile : AiMode.off);
    // Switched off in Preferences since it was picked.
    if (aiMode == AiMode.connector && !ClaudeConnectorServer.enabled.value) {
      aiMode = AiMode.off;
    }
    await _applyAiMode();
    unawaited(refreshAiApiModel());
  }

  Future<void> setAiMode(AiMode mode) async {
    if (!kAiFeaturesEnabled || mode == aiMode) return;
    aiMode = mode;
    notifyListeners();
    await (await SharedPreferences.getInstance())
        .setString(_keyAiMode, mode.name);
    await _applyAiMode();
    notifyListeners();
  }

  /// Stops the AIs that were not picked. The Claude connector stays
  /// available in every mode; picking it switches it back on.
  Future<void> _applyAiMode() async {
    if (aiMode != AiMode.api) aiCaptioner.stop();
    await setPhotoVerbSuggestionsEnabled(aiMode == AiMode.flofile);
    if (aiMode == AiMode.connector && !claudeConnectorEnabled) {
      await _prefs?.saveClaudeConnector(true);
      await _applyClaudeConnector(true);
      ClaudeConnectorServer.enabled.value = true;
    }
  }

  /// Captions uncaptioned photos from the open one on. [maxPhotos] null
  /// runs to the end of the set.
  Future<void> startAiCaptioning({
    int? maxPhotos,
    String? instructions,
    bool onlyOpenPhoto = false,
    bool wholeFolder = false,
  }) async {
    if (aiCaptioner.running || imagePaths.isEmpty) return;
    if (!kAiFeaturesEnabled || aiMode != AiMode.api) return;
    setClaudeConnectorPaused(false);
    // Whole folder: start at the first photo without a caption, wherever
    // the photographer is; captioned photos are passed over.
    if (wholeFolder) {
      final first = _connectorNextUncaptioned(0);
      if (first != null && first != currentIndex) goToIndex(first);
    }
    await aiCaptioner.run(
      handleConnectorTool,
      maxPhotos: maxPhotos,
      instructions: instructions,
      onlyOpenPhoto: onlyOpenPhoto,
    );
    final error = aiCaptioner.error;
    statusMessage = error ?? 'AI: ${aiCaptioner.summary}';
    notifyListeners();
  }

  void stopAiCaptioning() => aiCaptioner.stop();

  DateTime? _connectorLastCall;
  Timer? _connectorIdleTimer;
  static const _connectorActiveWindow = Duration(seconds: 20);

  /// Claude made a call in the last few seconds.
  bool get claudeConnectorActive =>
      _connectorLastCall != null &&
      DateTime.now().difference(_connectorLastCall!) < _connectorActiveWindow;

  void setClaudeConnectorPaused(bool paused) {
    if (claudeConnectorPaused == paused) return;
    claudeConnectorPaused = paused;
    notifyListeners();
  }

  void _connectorNoteCall() {
    final wasActive = claudeConnectorActive;
    _connectorLastCall = DateTime.now();
    _connectorIdleTimer?.cancel();
    _connectorIdleTimer = Timer(
      _connectorActiveWindow + const Duration(milliseconds: 200),
      notifyListeners,
    );
    if (!wasActive) notifyListeners();
  }

  /// The photographer checked [path]'s caption: drop the AI mark (and
  /// record "verified" in the file when the caption is saved there).
  Future<void> verifyAiCaption(String path) async {
    if (!aiCaptionNeedsReview.remove(path)) return;
    notifyListeners();
    if (savedImages.contains(path)) {
      await FloCaptionMark.setReview([path], FloCaptionMark.reviewVerified);
      final meta = floCaptionMetaByPath[path];
      if (meta != null) {
        floCaptionMetaByPath[path] = FloCaptionFileMeta(
          saved: meta.saved,
          hash: meta.hash,
          mode: meta.mode,
          lead: meta.lead,
          period: meta.period,
          review: FloCaptionMark.reviewVerified,
        );
      }
    }
  }

  /// Verify the open photo and open the next one Claude wrote.
  Future<void> verifyAndNextAiCaption() async {
    final path = currentPath;
    if (path != null) await verifyAiCaption(path);
    goToNextAiCaption();
  }

  /// Opens the next photo (after the open one, wrapping) whose AI caption
  /// needs checking. False when there is none.
  bool goToNextAiCaption() {
    final n = imagePaths.length;
    for (var k = 1; k <= n; k++) {
      final i = (currentIndex + k) % n;
      if (aiCaptionNeedsReview.contains(imagePaths[i])) {
        goToIndex(i);
        return true;
      }
    }
    return false;
  }

  /// Picks the AI marks up from the files' FloFile XMP.
  void _adoptAiReviewMarks(Map<String, FloCaptionFileMeta> meta) {
    for (final e in meta.entries) {
      if (e.value.review == FloCaptionMark.reviewAi) {
        aiCaptionNeedsReview.add(e.key);
      } else {
        aiCaptionNeedsReview.remove(e.key);
      }
    }
  }

  /// True while the connector itself is saving (its saves are not the
  /// photographer's check).
  bool _connectorSaving = false;

  /// Tests: stands in for the "Let Claude save" preference.
  @visibleForTesting
  bool? debugConnectorSaveAllowed;

  /// "Let Claude save" as of the tool call being handled.
  bool _connectorSaveAllowed = false;

  /// This call asked for the caption to be left for the photographer.
  bool _connectorSaveHeld = false;

  String get _connectorUnsavedNote => _connectorSaveHeld
      ? 'The caption is filled in; the photographer saves it.'
      : '"Let Claude save" is off in FloFile: the caption is filled in, the '
          'photographer saves it.';

  /// Photos Claude changed that could not be written to the file.
  final Set<String> _connectorDirty = {};

  /// Timing Claude set on photos that have no picks yet. Timing is not part
  /// of a photo until it has a player or verb, so this presses the period
  /// button when the photo is opened. Follows what the photographer picks.
  final Map<String, String> _connectorPlannedTiming = {};

  /// Captions Claude wrote whole (set_custom_caption), by photo. The
  /// template still wraps them in the dateline and byline.
  final Map<String, String> _connectorCustomBody = {};

  /// Photos where the verb belongs to the first player only and the
  /// teammates follow as "with …" (caption_photo verb_applies_to "first").
  final Set<String> _connectorLeadWith = {};

  /// Photos Claude skipped, with its reason. next_uncaptioned passes them.
  final Map<String, String> _connectorSkipped = {};

  /// Why Claude could not caption a photo, by photo: shown in the title bar
  /// while that photo is open (wait_for_photographer `note`).
  final Map<String, String> _connectorNotes = {};

  /// Claude's reason for leaving the open photo uncaptioned, or null.
  String? get claudeNoteForCurrentPhoto {
    final path = currentPath;
    if (path == null || _connectorCaptionComplete) return null;
    return _connectorNotes[path];
  }

  /// New names of photos renamed this session (rename on save), so the name
  /// Claude last saw still finds the photo.
  final Map<String, String> _connectorRenamed = {};

  /// The latest wait_for_photographer call: a newer one ends an older one.
  int _connectorWaitRun = 0;

  /// Claude is waiting for the photographer to save or change photos.
  bool claudeConnectorWaiting = false;

  /// Tests shorten these.
  @visibleForTesting
  Duration debugConnectorWaitTick = const Duration(milliseconds: 150);
  @visibleForTesting
  Duration debugConnectorWaitSettle = const Duration(milliseconds: 450);

  /// Photo called [name] (a file name Claude was given), or null.
  String? _connectorPathNamed(String name) {
    for (final path in imagePaths) {
      if (path.split('/').last == name) return path;
    }
    for (final old in _connectorRenamed.keys) {
      if (old.split('/').last != name) continue;
      String? path = old;
      final seen = <String>{};
      while (path != null && !imagePaths.contains(path) && seen.add(path)) {
        path = _connectorRenamed[path];
      }
      if (path != null && imagePaths.contains(path)) return path;
    }
    return null;
  }

  /// The open photo is one for Claude to caption: no caption yet, and the
  /// photographer has not started picking players on it.
  bool get _connectorOpenPhotoWantsCaption {
    final path = currentPath;
    if (path == null ||
        _connectorCaptionComplete ||
        showsFileCaption ||
        manualCaptionOverride != null ||
        _connectorHasCaption(path)) {
      return false;
    }
    return selectedPlayers.isEmpty || pinnedPlayer != null;
  }

  /// Follow mode: holds the call until the photographer opens a photo that
  /// has no caption (Save moves on by itself), then returns it with its
  /// preview. [args] `photo` is the one Claude just dealt with; without it
  /// the open photo counts as new. Never moves the photographer.
  Future<ConnectorToolResult> _connectorWaitForPhotographer(
    Map<String, dynamic> args,
  ) async {
    String json(Object o) => const JsonEncoder.withIndent('  ').convert(o);
    if (imagePaths.isEmpty) {
      return const ConnectorToolResult('No photos open.', isError: true);
    }
    final name = (args['photo'] ?? '').toString().trim();
    if (name.isNotEmpty && _connectorPathNamed(name) == null) {
      return ConnectorToolResult(
        'No photo "$name" in the open set. Call wait_for_photographer '
        'without photo to start from the open one.',
        isError: true,
      );
    }
    final note = (args['note'] ?? '').toString().trim();
    if (name.isNotEmpty && note.isNotEmpty) {
      _connectorNotes[_connectorPathNamed(name)!] = note;
    }
    final seconds = ((args['seconds'] as num?)?.toInt() ?? 50).clamp(1, 600);
    final run = ++_connectorWaitRun;
    final clock = Stopwatch()..start();
    Map<String, Object?> previous() {
      final path = name.isEmpty ? null : _connectorPathNamed(name);
      return {
        if (path != null)
          'previous': {
            'photo': path.split('/').last,
            'saved': _connectorSaved(path) && _connectorHasCaption(path),
          },
      };
    }

    claudeConnectorWaiting = true;
    notifyListeners();
    String? open;
    var openedAt = Duration.zero;
    var notedAt = Duration.zero;
    try {
      while (true) {
        if (run != _connectorWaitRun) {
          return const ConnectorToolResult(
            'A newer wait_for_photographer call took over.',
            isError: true,
          );
        }
        if (claudeConnectorPaused) return _connectorPausedResult;
        final path = currentPath;
        if (path == null) {
          return const ConnectorToolResult('No photos open.', isError: true);
        }
        if (path != open) {
          open = path;
          openedAt = clock.elapsed;
        }
        final last = name.isEmpty ? null : _connectorPathNamed(name);
        // Wait until they have stopped on a photo, not flicked past it.
        final settled = path != last && last == null && name.isEmpty ||
            clock.elapsed - openedAt >= debugConnectorWaitSettle;
        if (settled) {
          if (path != last && _connectorOpenPhotoWantsCaption) {
            if (_iptcLoadedPath != path && !debugConnectorSkipIptc) {
              await _refreshFrameIptc();
            }
            List<int>? jpeg;
            try {
              jpeg = await ClaudeConnectorServer.jpegFor(path);
            } catch (e) {
              debugPrint('ClaudeConnector: no preview for $path: $e');
            }
            // Moved on, or started captioning it, while the preview was made.
            if (path != currentPath || !_connectorOpenPhotoWantsCaption) {
              continue;
            }
            return ConnectorToolResult(
              json({
                ...previous(),
                'open': _connectorState(),
                if (jpeg == null)
                  'preview': 'unavailable: call get_current_photo',
              }),
              jpeg: jpeg,
            );
          }
          if ((path != last || _connectorSaved(path)) &&
              !_connectorOpenPhotoWantsCaption &&
              uncaptionedCount() == 0 &&
              _connectorUnsavedCount == 0) {
            return ConnectorToolResult(json({
              ...previous(),
              'open': null,
              'done': 'Every photo in the set has a saved caption.',
            }));
          }
        }
        if (clock.elapsed >= Duration(seconds: seconds)) {
          return ConnectorToolResult(json({
            'waiting': true,
            'next_step': 'Nothing yet: call wait_for_photographer again with '
                'the same photo. Say nothing.',
          }));
        }
        // Keeps the title bar (and its Pause button) up while waiting.
        if (clock.elapsed - notedAt > const Duration(seconds: 10)) {
          notedAt = clock.elapsed;
          _connectorNoteCall();
        }
        await Future<void>.delayed(debugConnectorWaitTick);
      }
    } finally {
      if (run == _connectorWaitRun) {
        claudeConnectorWaiting = false;
        notifyListeners();
      }
    }
  }

  /// Captions filled in but not yet in their file.
  int get _connectorUnsavedCount =>
      imagePaths.where((p) => !_connectorSaved(p)).length;

  static const _connectorPausedResult = ConnectorToolResult(
    'The photographer paused Claude in FloFile. Stop here and tell '
    'them; carry on when they say so.',
    isError: true,
  );

  /// `photo` given with a change: refuse when that photo is no longer open,
  /// so a caption never lands on the one the photographer moved to.
  ConnectorToolResult? _connectorWrongPhoto(Map<String, dynamic> args) {
    final name = (args['photo'] ?? '').toString().trim();
    if (name.isEmpty) return null;
    final path = currentPath;
    if (path != null && _connectorPathNamed(name) == path) return null;
    return ConnectorToolResult(
      'The photographer moved to ${path?.split('/').last ?? 'no photo'}, so '
      '$name was not captioned. Nothing changed. Call wait_for_photographer '
      'without photo to get the open one.',
      isError: true,
    );
  }

  /// [path]'s caption was cleared: forget everything remembered about it,
  /// so it reads as never captioned (by the screen and by Claude).
  void _forgetCaption(String path) {
    captionedImages.remove(path);
    savedImages.remove(path);
    _clicksByPath.remove(path);
    _restoreClicksOnOpen.remove(path);
    fileCaptionByPath[path] = '';
    captionClassByPath[path] = CaptionFileClass.blank;
    floCaptionMetaByPath.remove(path);
    openedCaptionPaths.remove(path);
    aiCaptionNeedsReview.remove(path);
    _connectorDirty.remove(path);
    _connectorPlannedTiming.remove(path);
    _connectorCustomBody.remove(path);
    _connectorLeadWith.remove(path);
    _connectorSkipped.remove(path);
    _connectorNotes.remove(path);
  }

  /// The open photo's custom caption from Claude, while nothing is picked.
  String? get _connectorCustomActive {
    final text = _connectorCustomBody[currentPath];
    if (text == null || hasCaptionSubject || selectedVerb != null) {
      return null;
    }
    return text;
  }

  /// Why [caption] must not be saved (empty or placeholder fields), or null
  /// when it is fine.
  @visibleForTesting
  static String? connectorCaptionProblem(String caption) {
    final c = caption.trim();
    if (c.isEmpty) return 'the caption is empty.';
    final issues = <String>[
      if (c.startsWith('-') || c.startsWith(',')) 'no city in the dateline',
      if (RegExp(r'\bat Location\b').hasMatch(c))
        'the venue is the "Location" placeholder',
      if (RegExp(r'\bPhoto by Photographer\b').hasMatch(c))
        'the photographer is the "Photographer" placeholder',
      if (RegExp(r'Photo by\s*[/)]').hasMatch(c)) 'no photographer',
      if (RegExp(r'\bin [.,]').hasMatch(c)) 'no city after "in"',
      if (RegExp(r'[{}]').hasMatch(c)) 'an unfilled template field',
    ];
    if (issues.isEmpty) return null;
    return 'the caption has ${issues.join(', ')}. Check the game setup and '
        'the photo\'s IPTC in FloFile.';
  }

  /// Opens photo [index] and waits for its IPTC (city, venue, byline), so
  /// the caption Claude reads is the one that would be saved.
  Future<void> _connectorOpen(int index) async {
    goToIndex(index);
    if (!debugConnectorSkipIptc) await _refreshFrameIptc();
  }

  /// Tests: the photo paths are not real files, so don't re-read IPTC.
  @visibleForTesting
  bool debugConnectorSkipIptc = false;

  /// First photo from [from] on (inclusive) with no caption that Claude has
  /// not skipped, or null.
  int? _connectorNextUncaptioned(int from) {
    for (var i = math.max(0, from); i < imagePaths.length; i++) {
      if (_connectorNeedsCaption(i)) return i;
    }
    // Wrap round: photos before [from] still count (the photographer may
    // have moved ahead while the AI worked).
    for (var i = 0; i < math.min(from, imagePaths.length); i++) {
      if (_connectorNeedsCaption(i)) return i;
    }
    return null;
  }

  /// Photo [i] has no caption (in the file or filled in) and wasn't skipped.
  bool _connectorNeedsCaption(int i) {
    final p = imagePaths[i];
    if (_connectorSkipped.containsKey(p)) return false;
    if (p == currentPath) {
      if (_connectorCaptionComplete || showsFileCaption) return false;
      return !_connectorHasCaption(p);
    }
    if (_connectorHasCaption(p) || _connectorSaved(p)) return false;
    // A caption written whole (detail shots, the arena): done, even with
    // no players or verb picked.
    if (_connectorCustomBody.containsKey(p)) return false;
    // Filled in but not saved (saving off): already done.
    if (_clicksByPath[p]?.hasButtons ?? false) return false;
    return true;
  }

  /// Photos with no caption from photo [from] (0-based) on: what an AI run
  /// from there would caption.
  int uncaptionedCount({int from = 0}) {
    var n = 0;
    for (var i = math.max(0, from); i < imagePaths.length; i++) {
      if (_connectorNeedsCaption(i)) n++;
    }
    return n;
  }

  /// Picks [verb] for Claude. A pre- or post-game-only verb on a photo
  /// with no timing given sets that timing first. ok is false when the
  /// verb could not be picked.
  ({bool ok, String? note}) _connectorPickVerb(
    EffectiveVerb verb, {
    required bool timingGiven,
  }) {
    String? note;
    // A pre- or post-game-only verb (National Anthem, Warm Ups, Handshake)
    // decides the timing, even over a period that was given or carried.
    final phaseOnly = !verb.fitsPhase(GamePhase.live);
    if (!verbFitsTiming(verb.key) && (!timingGiven || phaseOnly)) {
      final tag = verb.fitsPhase(GamePhase.pre)
          ? 'PRE'
          : verb.fitsPhase(GamePhase.post)
              ? 'POST'
              : null;
      if (tag != null) {
        _connectorPressTiming(tag);
        final path = currentPath;
        if (path != null) _connectorRememberTiming(path);
        note = 'Timing set to ${_connectorTimingValueForTag(tag)}: '
            '${verb.label} is only used then.';
      } else if (!timingGiven && (preGame || postGame)) {
        // An in-game verb on a photo still set to pre- or post-game (the
        // last photo's timing carried over): use the period the photos
        // around it agree on.
        final path = currentPath;
        final inferred = path == null ? null : inferredTimingTag(path);
        final guess =
            inferred == null ? null : _connectorTagFromPhotoTag(inferred);
        if (guess != null && guess != 'PRE' && guess != 'POST') {
          _connectorPressTiming(guess);
          if (path != null) _connectorRememberTiming(path);
          note = 'Timing set to ${_connectorTimingValueForTag(guess)} from '
              'the photos shot before and after it.';
        }
      }
    }
    // A verb pick armed for pinning in the UI must not eat Claude's pick.
    if (pinMode == PinModeTarget.verb) pinMode = null;
    if (selectedVerb != verb.key) selectVerb(verb.key);
    if (selectedVerb != verb.key) {
      return (
        ok: false,
        note: statusMessage ?? '${verb.label} can\'t be used at this timing.',
      );
    }
    return (ok: true, note: note);
  }

  /// Resolves one {number, name, team} to a roster player and side.
  ({Player? player, bool? isHome, String? problem}) _connectorResolvePlayer(
    Map<String, dynamic> spec,
  ) {
    final label =
        spec['number'] != null ? '#${spec['number']}' : '${spec['name']}';
    final isHome = _connectorIsHome(spec['team']?.toString());
    if (isHome != null) {
      final p = _connectorFindPlayer(spec, isHome);
      return p == null
          ? (
              player: null,
              isHome: null,
              problem: '$label is not on the ${isHome ? homeTeam : awayTeam} '
                  'roster (add_roster_player adds a call-up).',
            )
          : (player: p, isHome: isHome, problem: null);
    }
    final h = _connectorFindPlayer(spec, true);
    final a = _connectorFindPlayer(spec, false);
    if (h != null && a == null) return (player: h, isHome: true, problem: null);
    if (a != null && h == null)
      return (player: a, isHome: false, problem: null);
    if (h != null && a != null) {
      return (
        player: null,
        isHome: null,
        problem: '$label is on both teams: say which team.'
      );
    }
    return (
      player: null,
      isHome: null,
      problem: '$label is not on either roster.'
    );
  }

  /// Takes off every picked player and team subject.
  void _connectorClearPlayers() {
    for (final row in List.of(selectedPlayers)) {
      selectPlayer(row.player, isHome: row.isHome, advanceTab: false);
    }
    if (hasTeamPlayersSubject) _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
  }

  /// One photo's result for caption_photo / skip_photo.
  Map<String, Object?> _connectorDoneRow({List<String> notes = const []}) {
    final path = currentPath;
    final saved = path != null && _connectorSaved(path);
    return {
      'photo': path?.split('/').last,
      'index': currentIndex + 1,
      'saved': saved,
      if (!saved && !_connectorSaveAllowed)
        'save_note': _connectorUnsavedNote,
      'timing': connectorTimingValue,
      'caption': displayedCaption,
      if (notes.isNotEmpty) 'notes': notes,
    };
  }

  /// [head] plus the next uncaptioned photo (state and preview), opened.
  Future<ConnectorToolResult> _connectorThenNext(
    Map<String, Object?> head, {
    required int from,
  }) async {
    String json(Object o) => const JsonEncoder.withIndent('  ').convert(o);
    final next = _connectorNextUncaptioned(from);
    if (next == null) {
      return ConnectorToolResult(json({
        ...head,
        'next': null,
        'done': 'No uncaptioned photos left after this one.',
      }));
    }
    if (next != currentIndex) await _connectorOpen(next);
    final path = currentPath!;
    List<int>? jpeg;
    try {
      jpeg = await ClaudeConnectorServer.jpegFor(path);
    } catch (e) {
      debugPrint('ClaudeConnector: no preview for $path: $e');
    }
    return ConnectorToolResult(
      json({
        ...head,
        'next': _connectorState(),
        if (jpeg == null) 'preview': 'unavailable: call get_current_photo',
      }),
      jpeg: jpeg,
    );
  }

  Future<ConnectorToolResult> _connectorCaptionPhoto(
    Map<String, dynamic> args,
  ) async {
    String json(Object o) => const JsonEncoder.withIndent('  ').convert(o);
    final path = currentPath;
    if (path == null) {
      return const ConnectorToolResult('No photo is open in FloFile.',
          isError: true);
    }
    final wrongPhoto = _connectorWrongPhoto(args);
    if (wrongPhoto != null) return wrongPhoto;
    final verb = _verbIndexResolve(args['verb']?.toString());
    if (verb == null) {
      return ConnectorToolResult(
        'No verb "${args['verb']}" for $sport (use list_verbs). Nothing '
        'changed.',
        isError: true,
      );
    }
    final timingRaw = args['timing'];
    if (timingRaw != null && _connectorTimingTag(timingRaw) == null) {
      return ConnectorToolResult(
        'No timing "$timingRaw" for $sport. Use one of: '
        '$_connectorTimingChoices. Nothing changed.',
        isError: true,
      );
    }
    // Resolve every player first, so a bad number changes nothing.
    final picks = <({Player player, bool isHome})>[];
    final problems = <String>[];
    for (final raw
        in ((args['players'] as List?) ?? const []).whereType<Map>()) {
      final r = _connectorResolvePlayer(raw.cast<String, dynamic>());
      if (r.player == null) {
        problems.add(r.problem!);
      } else if (!picks.any(
          (x) => x.isHome == r.isHome && _samePlayer(x.player, r.player!))) {
        picks.add((player: r.player!, isHome: r.isHome!));
      }
    }
    if (problems.isNotEmpty || picks.isEmpty) {
      return ConnectorToolResult(
        '${problems.isEmpty ? 'Give at least one player.' : problems.join('\n')}'
        '\nNothing changed.',
        isError: true,
      );
    }
    _connectorCustomBody.remove(path);
    _connectorSkipped.remove(path);
    if (args['verb_applies_to'] == 'first') {
      _connectorLeadWith.add(path);
    } else {
      _connectorLeadWith.remove(path);
    }
    _connectorClearPlayers();
    final notes = <String>[];
    if (timingRaw != null) {
      final n = _connectorSetTiming(timingRaw);
      if (n != null) notes.add(n);
    } else if (!timingPicked) {
      // No timing given or planned: use the one the photos shot around it
      // agree on, so a mid-game photo doesn't go out with none.
      final inferred = inferredTimingTag(path);
      final guess =
          inferred == null ? null : _connectorTagFromPhotoTag(inferred);
      final phase = guess == 'PRE'
          ? GamePhase.pre
          : guess == 'POST'
              ? GamePhase.post
              : GamePhase.live;
      if (guess != null && verb.fitsPhase(phase)) {
        _connectorPressTiming(guess);
        _connectorRememberTiming(path);
        notes.add('Timing set to ${_connectorTimingValueForTag(guess)} from '
            'the photos shot before and after it.');
      }
    }
    for (final pick in picks) {
      selectPlayer(
        pick.player,
        isHome: pick.isHome,
        source: PlayerInputSource.textRecognition,
        recognitionDetail: 'Claude',
        advanceTab: false,
      );
    }
    final verbPick = _connectorPickVerb(verb, timingGiven: timingRaw != null);
    if (verbPick.note != null) notes.add(verbPick.note!);
    notifyListeners();
    final saveNote = await _connectorAfterChange();
    if (saveNote != null) notes.add(saveNote);
    if (!verbPick.ok) {
      // Fixable by the caller: say which timing to give, and change
      // nothing it has to undo.
      return ConnectorToolResult(
        '${verbPick.note} Send the caption again with the timing '
        '(one of: $_connectorTimingChoices).',
        isError: true,
      );
    }
    final row = _connectorDoneRow(notes: notes);
    if (saveNote != null) {
      return ConnectorToolResult(json({'captioned': row, 'next': null}),
          isError: true);
    }
    if (args['advance'] == false) {
      return ConnectorToolResult(json({'captioned': row}));
    }
    return _connectorThenNext({'captioned': row}, from: currentIndex + 1);
  }

  /// The picked timing in set_timing's own words, or null when none is.
  String? get connectorTimingValue {
    if (preGame) return 'pre-game';
    if (postGame) return 'post-game';
    if (!timingPicked) return null;
    if (timingHalf == '1H' || timingHalf == '2H') return timingHalf;
    final s = sport.toLowerCase();
    if (isShootoutInning(inning)) return 'shootout';
    if (s == 'baseball') return '$inning';
    if (inning > timingRegulationCount) return s == 'soccer' ? 'ET' : 'OT';
    if (s == 'soccer') return inning == 1 ? '1H' : '2H';
    if (s == 'basketball' || s == 'wnba') return 'Q$inning';
    return _ordinal(inning);
  }

  /// What set_timing accepts for this sport, for error messages.
  String get _connectorTimingChoices {
    final s = sport.toLowerCase();
    final reg = timingRegulationCount;
    final parts = <String>['"pre-game"'];
    if (s == 'baseball') {
      parts.add('an inning number 1–$timingMaxInning (10 and up are extras)');
    } else if (s == 'soccer') {
      parts.addAll(['"1H"', '"2H"', '"ET"']);
    } else {
      for (var i = 1; i <= reg; i++) {
        parts.add(supportsTimingHalves ? '"Q$i"' : '"${_ordinal(i)}"');
      }
      if (supportsTimingHalves) parts.addAll(['"1H"', '"2H"']);
      parts.add('"OT"');
      if (supportsShootout) parts.add('"shootout"');
    }
    parts.addAll(['"post-game"', '"none"']);
    return parts.join(', ');
  }

  /// Reads a set_timing value into the tag [applyTimingTag] presses
  /// ('PRE', 'POST', 'OT', 'SO', '1H', '3', 'NONE'). Null when it is not a
  /// timing this sport has.
  String? _connectorTimingTag(Object? raw) {
    var t = (raw ?? '').toString().trim().toLowerCase();
    t = t.replaceAll(RegExp(r'[\s_]+'), ' ').replaceAll('-', ' ').trim();
    if (t.isEmpty) return null;
    final s = sport.toLowerCase();
    final reg = timingRegulationCount;
    switch (t) {
      case 'none':
      case 'clear':
        return 'NONE';
      case 'pre':
      case 'pregame':
      case 'pre game':
      case 'warmup':
      case 'warmups':
      case 'warm up':
      case 'warm ups':
        return 'PRE';
      case 'post':
      case 'postgame':
      case 'post game':
        return 'POST';
      case 'so':
      case 'shootout':
      case 'shoot out':
        return supportsShootout ? 'SO' : null;
      case 'ot':
      case 'overtime':
      case 'et':
      case 'extra time':
        return s == 'baseball' ? '${reg + 1}' : 'OT';
      case 'extra':
      case 'extras':
      case 'extra innings':
        return s == 'baseball' ? '${reg + 1}' : null;
      case '1h':
      case 'first half':
      case '1st half':
        return supportsTimingHalves || s == 'soccer' ? '1H' : null;
      case '2h':
      case 'second half':
      case '2nd half':
        return supportsTimingHalves || s == 'soccer' ? '2H' : null;
    }
    const words = {
      'first': 1, 'second': 2, 'third': 3, 'fourth': 4, 'fifth': 5,
      'sixth': 6, 'seventh': 7, 'eighth': 8, 'ninth': 9, 'tenth': 10, //
    };
    final m = RegExp(
      r'^(?:q|p|inning |period |quarter )?(\d{1,2}|[a-z]+)(?:st|nd|rd|th)?'
      r'(?: (?:period|inning|quarter))?$',
    ).firstMatch(t);
    if (m == null) return null;
    final n = int.tryParse(m.group(1)!) ?? words[m.group(1)!];
    if (n == null || n < 1) return null;
    if (s == 'baseball') return n <= timingMaxInning ? '$n' : null;
    if (s == 'soccer') return n <= 2 ? '${n}H' : null;
    return n <= reg ? '$n' : null;
  }

  /// [connectorTimingValue] as it will read once [tag] is pressed.
  String? _connectorTimingValueForTag(String tag) {
    final s = sport.toLowerCase();
    switch (tag) {
      case 'NONE':
        return null;
      case 'PRE':
        return 'pre-game';
      case 'POST':
        return 'post-game';
      case 'SO':
        return 'shootout';
      case 'OT':
        return s == 'soccer' ? 'ET' : 'OT';
      case '1H':
      case '2H':
        return tag;
    }
    final n = int.parse(tag);
    if (s == 'baseball') return '$n';
    if (s == 'basketball' || s == 'wnba') return 'Q$n';
    return _ordinal(n);
  }

  /// A caption's timing tag ("2ND", "Q3", "PRE") in the connector's own
  /// form ("2", "3", "PRE").
  static String _connectorTagFromPhotoTag(String tag) {
    final m = RegExp(r'^Q?(\d+)(?:ST|ND|RD|TH)?$').firstMatch(tag);
    return m == null ? tag : m.group(1)!;
  }

  /// Presses the period buttons for [tag] (from [_connectorTimingTag]).
  void _connectorPressTiming(String tag) {
    if (tag == 'NONE') {
      if (preGame) setPre(false);
      if (postGame) setPost(false);
      if (timingPicked) _clearPickedTiming();
      return;
    }
    // The UI buttons toggle; here the same value twice stays picked.
    if (tag == 'PRE' && preGame) return;
    if (tag == 'POST' && postGame) return;
    applyTimingTag(tag);
  }

  /// Sets the open photo's timing. Returns a message when [raw] is not a
  /// timing for this sport, otherwise null.
  String? _connectorSetTiming(Object? raw) {
    final tag = _connectorTimingTag(raw);
    if (tag == null) {
      return 'No timing "$raw" for $sport. Use one of: '
          '$_connectorTimingChoices.';
    }
    final verbBefore = selectedVerb;
    _connectorPressTiming(tag);
    final path = currentPath;
    if (path != null) _connectorRememberTiming(path);
    if (verbBefore != null && selectedVerb == null) {
      return statusMessage ?? 'The verb does not fit this timing: pick one.';
    }
    return null;
  }

  void _connectorRememberTiming(String path) {
    final value = connectorTimingValue;
    if (value == null) {
      _connectorPlannedTiming.remove(path);
    } else {
      _connectorPlannedTiming[path] = value;
    }
  }

  /// Leaving [path]: a timing Claude planned there follows the buttons, so
  /// the photographer's own pick is what comes back.
  void _connectorTimingOnLeave(String? path) {
    if (path == null || !_connectorPlannedTiming.containsKey(path)) return;
    _connectorRememberTiming(path);
  }

  /// Opening a photo Claude gave a timing to: press that period button.
  void _connectorTimingOnOpen() {
    final planned = _connectorPlannedTiming[currentPath];
    if (planned == null || planned == connectorTimingValue) return;
    final tag = _connectorTimingTag(planned);
    if (tag != null) _connectorPressTiming(tag);
  }

  bool get _connectorCaptionComplete =>
      manualCaptionOverride == null &&
      !showsFileCaption &&
      ((selectedPlayers.isNotEmpty && selectedVerb != null) ||
          _connectorCustomActive != null);

  /// True when the file holds the caption FloFile is showing for [path].
  /// A photo saved earlier and then re-picked is not saved until rewritten.
  bool _connectorSaved(String path) {
    if (!savedImages.contains(path)) return false;
    if (path != currentPath) return !_connectorDirty.contains(path);
    final showing = _connectorCaptionComplete
        ? (captionValues()['IPTC:Caption-Abstract'] ?? displayedCaption)
        : displayedCaption;
    if (showing.trim().isEmpty) return !hasCaptionSubject;
    return (fileCaptionByPath[path] ?? '').trim() == showing.trim();
  }

  /// After a change from Claude: write the caption into the file when it is
  /// complete and "Let Claude save" is on. Returns a line for the reply
  /// when a save was tried and failed.
  Future<String?> _connectorAfterChange() async {
    final path = currentPath;
    if (path == null) return null;
    String? note;
    if (_connectorCaptionComplete &&
        _connectorSaveAllowed &&
        !_connectorSaved(path)) {
      // The city, venue and byline come from the photo's IPTC, read after
      // the photo opens: never save before they are in.
      if (_iptcLoadedPath != path && !debugConnectorSkipIptc) {
        await _refreshFrameIptc();
      }
      final text = captionValues()['IPTC:Caption-Abstract'] ?? displayedCaption;
      final problem = connectorCaptionProblem(text);
      if (problem != null) {
        note = 'Not saved: $problem';
      } else {
        _connectorSaving = true;
        final bool ok;
        try {
          ok = await saveCurrent(
              allowIncomplete: _connectorCustomActive != null);
        } finally {
          _connectorSaving = false;
        }
        if (!ok) {
          note = 'Not saved: ${statusMessage ?? 'FloFile could not save'}.';
        } else if (!debugConnectorSkipIptc) {
          await FloCaptionMark.setReview([path], FloCaptionMark.reviewAi);
        }
      }
    }
    // Claude wrote this caption: it waits for the photographer's check.
    if (_connectorCaptionComplete) {
      if (aiCaptionNeedsReview.add(path)) notifyListeners();
    }
    if (_connectorSaved(path) || !hasCaptionSubject && selectedVerb == null) {
      _connectorDirty.remove(path);
    } else {
      _connectorDirty.add(path);
    }
    return note;
  }

  Player? _connectorFindPlayer(Map<String, dynamic> spec, bool isHome) {
    final roster = isHome ? homeRoster : awayRoster;
    final number = spec['number']?.toString().trim().replaceAll('#', '');
    final name = spec['name']?.toString().trim().toLowerCase();
    if (number != null && number.isNotEmpty) {
      final hits =
          roster.where((p) => (p.jerseyNumber ?? '').trim() == number).toList();
      if (hits.length == 1) return hits.first;
      if (hits.length > 1 && name != null && name.isNotEmpty) {
        for (final p in hits) {
          if (p.fullName.toLowerCase().contains(name)) return p;
        }
      }
      if (hits.isNotEmpty) return hits.first;
    }
    if (name != null && name.isNotEmpty) {
      for (final p in roster) {
        if (p.fullName.toLowerCase() == name) return p;
      }
      for (final p in roster) {
        if (p.fullName.toLowerCase().contains(name)) return p;
      }
    }
    return null;
  }

  bool? _connectorIsHome(String? team) {
    final t = (team ?? '').trim().toLowerCase();
    if (t == 'home' || (t.isNotEmpty && t == homeTeam.toLowerCase())) {
      return true;
    }
    if (t == 'away' || (t.isNotEmpty && t == awayTeam.toLowerCase())) {
      return false;
    }
    if (t.isNotEmpty && homeTeam.toLowerCase().contains(t)) return true;
    if (t.isNotEmpty && awayTeam.toLowerCase().contains(t)) return false;
    return null;
  }

  /// Tools that only read, safe while FloFile's own AI is captioning.
  static const _connectorReadTools = {
    'get_current_photo',
    'get_state',
    'get_roster',
    'list_verbs',
    'list_photos',
  };

  /// A call from the Claude desktop app. The connector is always on, so it
  /// must not change photos under FloFile's own AI run.
  Future<ConnectorToolResult> handleClaudeCall(
    String tool,
    Map<String, dynamic> args,
  ) async {
    if (aiCaptioner.running && !_connectorReadTools.contains(tool)) {
      return const ConnectorToolResult(
        'FloFile is captioning with its own AI right now, so nothing was '
        'changed. Wait for it to finish, or ask the photographer to stop it.',
        isError: true,
      );
    }
    return handleConnectorTool(tool, args);
  }

  /// One captioning tool call, from Claude or FloFile's own AI.
  Future<ConnectorToolResult> handleConnectorTool(
    String tool,
    Map<String, dynamic> args,
  ) async {
    String state() => const JsonEncoder.withIndent('  ').convert(
          _connectorState(),
        );
    if (claudeConnectorPaused) {
      return _connectorPausedResult;
    }
    _connectorNoteCall();
    if (tool == 'wait_for_photographer') {
      return _connectorWaitForPhotographer(args);
    }
    final saveAllowed = debugConnectorSaveAllowed ??
        await _prefs?.getClaudeConnectorSave() ??
        false;
    // Follow mode (save: false): the photographer saves each one.
    _connectorSaveHeld = args['save'] == false;
    _connectorSaveAllowed = saveAllowed && !_connectorSaveHeld;
    // After a change: save when allowed, then the state, [notes] first.
    Future<ConnectorToolResult> changed([List<String> notes = const []]) async {
      notifyListeners();
      final saveNote = await _connectorAfterChange();
      final lines = [...notes, if (saveNote != null) saveNote];
      return ConnectorToolResult(
        lines.isEmpty ? state() : '${lines.join('\n')}\n\n${state()}',
      );
    }

    switch (tool) {
      case 'get_current_photo':
        final path = currentPath;
        if (path == null) {
          return const ConnectorToolResult(
            'No photo is open in FloFile.',
            isError: true,
          );
        }
        final crop = args['crop'];
        if (crop is Map) {
          try {
            final jpeg = await ClaudeConnectorServer.jpegCrop(
              path,
              x: (crop['x'] as num?)?.toDouble() ?? 0,
              y: (crop['y'] as num?)?.toDouble() ?? 0,
              w: (crop['w'] as num?)?.toDouble() ?? 1,
              h: (crop['h'] as num?)?.toDouble() ?? 1,
            );
            return ConnectorToolResult(
              'Crop of ${path.split('/').last} at '
              '(${crop['x']}, ${crop['y']}, ${crop['w']}, ${crop['h']}).',
              jpeg: jpeg,
            );
          } catch (e) {
            return ConnectorToolResult('Could not crop: $e', isError: true);
          }
        }
        final jpeg = await ClaudeConnectorServer.jpegFor(path);
        return ConnectorToolResult(state(), jpeg: jpeg);
      case 'get_state':
        return ConnectorToolResult(state());
      case 'list_verbs':
        final out = <String, List<String>>{};
        for (final entry in verbDefinitionsByCategory.entries) {
          if (entry.key == 'Favorites' || entry.key == 'All') continue;
          out[entry.key] = [for (final v in entry.value) v.label];
        }
        if (out.isEmpty) {
          out['All'] = [
            for (final v
                in verbDefinitionsByCategory['All'] ?? const <EffectiveVerb>[])
              v.label,
          ];
        }
        return ConnectorToolResult(
          const JsonEncoder.withIndent('  ').convert(out),
        );
      case 'get_roster':
        return ConnectorToolResult(const JsonEncoder.withIndent('  ').convert({
          'home_team': homeTeam,
          'home': _connectorPlayers(homeRoster),
          'away_team': awayTeam,
          'away': _connectorPlayers(awayRoster),
        }));
      case 'set_players':
        _connectorCustomBody.remove(currentPath);
        final specs = (args['players'] as List?) ?? const [];
        final notes = <String>[];
        if (args['timing'] != null) {
          final timingNote = _connectorSetTiming(args['timing']);
          if (timingNote != null) notes.add(timingNote);
        }
        for (final raw in specs.whereType<Map>()) {
          final spec = raw.cast<String, dynamic>();
          final isHome = _connectorIsHome(spec['team']?.toString());
          Player? player;
          bool? side = isHome;
          if (isHome != null) {
            player = _connectorFindPlayer(spec, isHome);
          } else {
            final h = _connectorFindPlayer(spec, true);
            final a = _connectorFindPlayer(spec, false);
            if (h != null && a == null) {
              player = h;
              side = true;
            } else if (a != null && h == null) {
              player = a;
              side = false;
            } else if (h != null && a != null) {
              notes.add('${spec['number'] ?? spec['name']}: on both teams — '
                  'say which team.');
              continue;
            }
          }
          if (player == null || side == null) {
            notes.add('${spec['number'] ?? spec['name']}: not on the roster.');
            continue;
          }
          final already = selectedPlayers.any(
            (row) => row.isHome == side && _samePlayer(row.player, player!),
          );
          if (!already) {
            selectPlayer(
              player,
              isHome: side,
              source: PlayerInputSource.textRecognition,
              recognitionDetail: 'Claude',
              advanceTab: false,
            );
          }
          notes.add('${player.fullName}: selected.');
        }
        return changed(notes);
      case 'clear_players':
        for (final row in List.of(selectedPlayers)) {
          selectPlayer(row.player, isHome: row.isHome, advanceTab: false);
        }
        return changed();
      case 'set_timing':
        final timingNote = _connectorSetTiming(args['timing']);
        if (timingNote != null && _connectorTimingTag(args['timing']) == null) {
          return ConnectorToolResult(timingNote, isError: true);
        }
        return changed([if (timingNote != null) timingNote]);
      case 'set_timing_range':
        final tag = _connectorTimingTag(args['timing']);
        if (tag == null) {
          return ConnectorToolResult(
            'No timing "${args['timing']}" for $sport. Use one of: '
            '$_connectorTimingChoices.',
            isError: true,
          );
        }
        final first = (args['from'] as num?)?.toInt();
        final last = (args['to'] as num?)?.toInt();
        if (first == null ||
            last == null ||
            first < 1 ||
            last < first ||
            last > imagePaths.length) {
          return ConnectorToolResult(
            'Give from and to as photo numbers, 1–${imagePaths.length}, '
            'from first.',
            isError: true,
          );
        }
        final origin = currentIndex;
        final originPath = currentPath;
        final rewritten = <int>[];
        final unsaved = <int>[];
        final fileCaptions = <int>[];
        final rangeNotes = <String>[];
        final value = _connectorTimingValueForTag(tag);
        for (var i = first - 1; i < last; i++) {
          final path = imagePaths[i];
          // Photos with nothing picked only need the timing waiting for
          // them; photos with a caption are opened so it is rebuilt.
          final hasWork = path == currentPath ||
              _connectorHasCaption(path) ||
              (_clicksByPath[path]?.hasButtons ?? false);
          if (value == null) {
            _connectorPlannedTiming.remove(path);
          } else {
            _connectorPlannedTiming[path] = value;
          }
          if (!hasWork) continue;
          if (path != currentPath) {
            goToIndex(i);
            await _refreshFrameIptc();
          }
          final wasSaved = _connectorSaved(path);
          _connectorPressTiming(tag);
          notifyListeners();
          final saveNote = await _connectorAfterChange();
          if (saveNote != null) rangeNotes.add('Photo ${i + 1}: $saveNote');
          if (showsFileCaption && displayedCaption.trim().isNotEmpty) {
            fileCaptions.add(i + 1);
          } else if (_connectorCaptionComplete) {
            if (!_connectorSaved(path)) {
              unsaved.add(i + 1);
            } else if (!wasSaved) {
              rewritten.add(i + 1);
            }
          }
        }
        if (originPath != null && currentPath != originPath) {
          goToIndex(origin);
          await _refreshFrameIptc();
        }
        final summary = <String>[
          'Timing ${value ?? 'cleared'} on photos $first–$last.',
          if (rewritten.isNotEmpty)
            'Caption rewritten in the file: ${rewritten.join(', ')}.',
          if (unsaved.isNotEmpty)
            'Caption changed but not saved: ${unsaved.join(', ')}.',
          if (fileCaptions.isNotEmpty)
            'Kept the caption already in the file (not built from picks '
                'this session): ${fileCaptions.join(', ')}. Re-pick those '
                'to change their timing.',
          ...rangeNotes,
        ];
        return ConnectorToolResult('${summary.join('\n')}\n\n${state()}');
      case 'set_verb':
        final verbNotes = <String>[];
        if (args['timing'] != null) {
          final timingNote = _connectorSetTiming(args['timing']);
          if (timingNote != null) verbNotes.add(timingNote);
        }
        final verb = _verbIndexResolve(args['verb']?.toString());
        if (verb == null) {
          return ConnectorToolResult(
            'No verb "${args['verb']}" for $sport. Use list_verbs.',
            isError: true,
          );
        }
        _connectorCustomBody.remove(currentPath);
        final verbPick =
            _connectorPickVerb(verb, timingGiven: args['timing'] != null);
        if (verbPick.note != null) verbNotes.add(verbPick.note!);
        return changed(verbNotes);
      case 'list_photos':
        final unsavedOnly = args['only_unsaved'] == true;
        final from = ((args['from'] as num?)?.toInt() ?? 1).clamp(1, 1 << 30);
        final limit = ((args['limit'] as num?)?.toInt() ?? 500).clamp(1, 2000);
        final rows = <Map<String, Object?>>[];
        for (var i = from - 1; i < imagePaths.length; i++) {
          final p = imagePaths[i];
          final saved = _connectorSaved(p);
          if (unsavedOnly && saved) continue;
          rows.add({
            'number': i + 1,
            'photo': p.split('/').last,
            if (_connectorTime(p) != null) 'captured': _connectorTime(p),
            'saved': saved,
            'has_caption': _connectorHasCaption(p),
            if (i == currentIndex && connectorTimingValue != null)
              'timing': connectorTimingValue
            else if (i != currentIndex &&
                (_connectorPlannedTiming[p] ?? photoTimingTag(p)) != null)
              'timing': _connectorPlannedTiming[p] ?? photoTimingTag(p),
            if (i == currentIndex) 'open': true,
          });
          if (rows.length >= limit) break;
        }
        return ConnectorToolResult(const JsonEncoder.withIndent('  ').convert({
          'count': imagePaths.length,
          'open': imagePaths.isEmpty ? null : currentIndex + 1,
          'photos': rows,
        }));
      case 'save_caption':
        final allowed = await _prefs?.getClaudeConnectorSave() ?? false;
        if (!allowed) {
          return const ConnectorToolResult(
            'Saving from Claude is off in FloFile (Preferences → Claude → '
            'Let Claude save). The caption is filled in; the photographer '
            'saves it in FloFile.',
            isError: true,
          );
        }
        if (selectedVerb == null || selectedPlayers.isEmpty) {
          return const ConnectorToolResult(
            'Not saved: pick at least one player and a verb first.',
            isError: true,
          );
        }
        final ok = await saveCurrent();
        if (ok) _connectorDirty.remove(currentPath);
        return ConnectorToolResult(
          ok
              ? 'Saved.\n\n${state()}'
              : 'Not saved: ${statusMessage ?? 'FloFile could not save'}.',
          isError: !ok,
        );
      case 'caption_photo':
        return _connectorCaptionPhoto(args);
      case 'skip_photo':
        final path = currentPath;
        if (path == null) {
          return const ConnectorToolResult('No photo is open.', isError: true);
        }
        final reason = (args['reason'] ?? '').toString().trim();
        _connectorSkipped[path] = reason;
        if (args['advance'] == false) {
          return ConnectorToolResult(
              const JsonEncoder.withIndent('  ').convert({
            'skipped': {'photo': path.split('/').last, 'reason': reason},
          }));
        }
        return _connectorThenNext({
          'skipped': {
            'photo': path.split('/').last,
            'index': currentIndex + 1,
            if (reason.isNotEmpty) 'reason': reason,
          },
        }, from: currentIndex + 1);
      case 'next_uncaptioned':
        if (imagePaths.isEmpty) {
          return const ConnectorToolResult('No photos open.', isError: true);
        }
        return _connectorThenNext(const {}, from: currentIndex);
      case 'add_roster_player':
        final isHome = _connectorIsHome(args['team']?.toString());
        final number =
            (args['number'] ?? '').toString().trim().replaceAll('#', '');
        final name = (args['name'] ?? '').toString().trim();
        if (isHome == null || name.isEmpty) {
          return const ConnectorToolResult(
            'Give team ("home", "away" or the team name) and name.',
            isError: true,
          );
        }
        final roster = isHome ? homeRoster : awayRoster;
        final clash = number.isEmpty
            ? null
            : roster.where((p) => (p.jerseyNumber ?? '').trim() == number);
        if (clash != null && clash.isNotEmpty) {
          return ConnectorToolResult(
            '#$number is already ${clash.first.fullName} on the '
            '${isHome ? homeTeam : awayTeam} roster.',
            isError: true,
          );
        }
        final position = (args['position'] ?? '').toString().trim();
        final added = Player(
          fullName: name,
          firstName: name.split(' ').first,
          displayName: name,
          jerseyNumber: number.isEmpty ? null : number,
          position: position.isEmpty ? null : position,
        );
        if (isHome) {
          homeRoster = _sortPlayers([...homeRoster, added]);
        } else {
          awayRoster = _sortPlayers([...awayRoster, added]);
        }
        _reconcileSelectedPlayersAfterRosterChange();
        notifyListeners();
        return ConnectorToolResult(
          'Added $name${number.isEmpty ? '' : ' #$number'} to the '
          '${isHome ? homeTeam : awayTeam} roster for this session.',
        );
      case 'set_custom_caption':
        final path = currentPath;
        var text = (args['text'] ?? '').toString().trim();
        text = text.replaceFirst(RegExp(r'[\s.]+$'), '');
        if (path == null || text.isEmpty) {
          return const ConnectorToolResult(
            'Give the caption text (the part between the dateline and the '
            'venue).',
            isError: true,
          );
        }
        final wrongPhoto = _connectorWrongPhoto(args);
        if (wrongPhoto != null) return wrongPhoto;
        final customNotes = <String>[];
        if (args['timing'] != null) {
          final n = _connectorSetTiming(args['timing']);
          if (n != null) customNotes.add(n);
        }
        _connectorClearPlayers();
        clearSelectedVerbOnly();
        customVerbPhrase = '';
        manualCaptionOverride = null;
        _connectorLeadWith.remove(path);
        _connectorSkipped.remove(path);
        _connectorCustomBody[path] = text[0].toUpperCase() + text.substring(1);
        captionSelectionStarted = true;
        return changed(customNotes);
      case 'uncaptioned_photos':
        // Every photo an AI run would caption, from the open one on and
        // round to the start: the whole plan up front.
        final order = <Map<String, Object?>>[];
        for (var k = 0; k < imagePaths.length; k++) {
          final i = (currentIndex + k) % imagePaths.length;
          if (!_connectorNeedsCaption(i)) continue;
          final p = imagePaths[i];
          order.add({
            'number': i + 1,
            'photo': p.split('/').last,
            if (captureByPath[p] != null)
              'captured_ms': captureByPath[p]!.millisecondsSinceEpoch,
          });
        }
        return ConnectorToolResult(
            const JsonEncoder.withIndent('  ').convert({'photos': order}));
      case 'peek_photo':
        // A photo's state and preview (or a crop) without opening it, so
        // several can be with the AI at once.
        final n = (args['number'] as num?)?.toInt();
        if (n == null || n < 1 || n > imagePaths.length) {
          return ConnectorToolResult(
            'No photo there (1–${imagePaths.length}).',
            isError: true,
          );
        }
        final path = imagePaths[n - 1];
        final crop = args['crop'];
        if (crop is! Map) await _connectorReadNumbers(path);
        try {
          if (crop is Map) {
            return ConnectorToolResult(
              'Crop of ${path.split('/').last}.',
              jpeg: await ClaudeConnectorServer.jpegCrop(
                path,
                x: (crop['x'] as num?)?.toDouble() ?? 0,
                y: (crop['y'] as num?)?.toDouble() ?? 0,
                w: (crop['w'] as num?)?.toDouble() ?? 1,
                h: (crop['h'] as num?)?.toDouble() ?? 1,
              ),
            );
          }
          return ConnectorToolResult(
            const JsonEncoder.withIndent('  ')
                .convert(_connectorPeekState(n - 1)),
            jpeg: await ClaudeConnectorServer.jpegFor(path),
          );
        } catch (e) {
          return ConnectorToolResult('Could not read the photo: $e',
              isError: true);
        }
      case 'go_to_photo':
        if (imagePaths.isEmpty) {
          return const ConnectorToolResult('No photos open.', isError: true);
        }
        final dir = args['direction']?.toString();
        final n = (args['number'] as num?)?.toInt();
        final target = n != null
            ? n - 1
            : dir == 'previous'
                ? currentIndex - 1
                : currentIndex + 1;
        if (target < 0 || target >= imagePaths.length) {
          return ConnectorToolResult(
            'No photo there (1–${imagePaths.length}).',
            isError: true,
          );
        }
        await _connectorOpen(target);
        return ConnectorToolResult(state());
      default:
        return ConnectorToolResult('Unknown tool: $tool', isError: true);
    }
  }

  // ── Admin test: ask Claude to pick the verb (costs API tokens) ──────────

  final Map<String, ClaudeVerbPick> _claudePicks = {};
  final Map<String, String> _claudeErrors = {};
  final Set<String> _claudeInFlight = {};

  /// Tokens / dollars spent on Claude picks since the app opened.
  int claudeSessionTokens = 0;
  double claudeSessionCostUsd = 0;
  int claudeSessionCalls = 0;

  String? get _claudeKey {
    final path = currentPath;
    if (path == null) return null;
    return '${sport.trim().toLowerCase()}|$path';
  }

  ClaudeVerbPick? get claudePick =>
      showPhotoVerbSuggestions ? _claudePicks[_claudeKey] : null;
  String? get claudePickError =>
      showPhotoVerbSuggestions ? _claudeErrors[_claudeKey] : null;
  bool get claudePickBusy => _claudeInFlight.contains(_claudeKey);

  /// The verb Claude picked, resolved to this sport's catalog.
  EffectiveVerb? get claudePickVerb => _verbIndexResolve(claudePick?.verb);

  /// Sends the current photo and this sport's verb labels to Claude.
  Future<void> askClaudeForVerb() async {
    if (!showPhotoVerbSuggestions) return;
    final path = currentPath;
    final key = _claudeKey;
    if (path == null || key == null || !_claudeInFlight.add(key)) return;
    _claudeErrors.remove(key);
    notifyListeners();
    final labels = <String>{};
    for (final entry in verbDefinitionsByCategory.entries) {
      if (entry.key == 'Favorites') continue;
      for (final v in entry.value) {
        labels.add(v.label);
      }
    }
    try {
      final pick = await ClaudeVerbPicker.pick(
        photoPath: path,
        sport: sport.trim().isEmpty ? 'sports' : sport.trim(),
        verbs: labels.toList()..sort(),
      );
      _claudePicks[key] = pick;
      claudeSessionTokens += pick.totalTokens;
      claudeSessionCostUsd += pick.costUsd;
      claudeSessionCalls++;
    } catch (e) {
      _claudeErrors[key] = e.toString();
    } finally {
      _claudeInFlight.remove(key);
      notifyListeners();
    }
  }

  /// Why Suggest mode has nothing for the current photo, for the empty row.
  String photoVerbEmptyReason() {
    final path = currentPath;
    if (path == null) return 'No photo open';
    final sportKey = sport.trim().toLowerCase();
    final key = '$sportKey|$path';
    if (_photoVerbsInFlight.contains(key)) return 'Checking this photo…';
    final label = SportVerbCategories.displayLabel(sport);
    final result = _photoVerbsByKey[key];
    if (result == null || !result.available) {
      return 'No suggestion · no $label model yet and no captioned '
          'frames nearby';
    }
    if (result.guesses.isEmpty) {
      return "No suggestion · the model couldn't read this photo";
    }
    final known = result.guesses
        .where((g) => _verbIndexResolve(g.label) != null)
        .toList();
    if (known.isEmpty) {
      return "No suggestion · the model's verbs aren't in this sport's list";
    }
    final best = known.first;
    return 'No suggestion · not sure what this is (best guess '
        '${_verbIndexResolve(best.label)!.label}, '
        '${(best.confidence * 100).round()}%)';
  }

  /// What usually comes right after a verb, by label.
  static const Map<String, List<String>> _verbIndexLinks = {
    'Scores': ['Celebrates a Goal', 'Celebrates'],
    'Scores a Goal': ['Celebrates a Goal'],
    'Home Run': ['Celebrates'],
    'Grand Slam': ['Celebrates'],
    'Dunks': ['Celebrates'],
    'Saves': ['Celebrates'],
  };

  /// Cached model result for [path], starting the lookup when missing.
  PhotoVerbResult? _photoVerbsFor(String path) {
    // Admin-only: nothing cached or new is handed out otherwise.
    if (!showPhotoVerbSuggestions) return null;
    final sportKey = sport.trim().toLowerCase();
    final key = '$sportKey|$path';
    final cached = _photoVerbsByKey[key];
    if (cached != null) return cached;
    if (!VerbClassifierChannel.supported || sportKey.isEmpty) return null;
    if (!_photoVerbsInFlight.add(key)) return null;
    unawaited(() async {
      final result =
          await VerbClassifierChannel.classify(path: path, sport: sportKey);
      _photoVerbsInFlight.remove(key);
      _photoVerbsByKey[key] = result;
      if (result.available) {
        _photoVerbModelSports.add(sportKey);
      } else {
        _photoVerbModelSports.remove(sportKey);
      }
      if (currentPath == path) {
        notifyListeners();
        _maybeAutoCaption();
      }
    }());
    return null;
  }

  String _playerProvenanceTip(RosterHit row) {
    final side = row.isHome ? 'Home' : 'Away';
    final team = (row.isHome ? homeTeam : awayTeam).trim();
    final teamBit = team.isEmpty ? side : '$side ($team)';
    switch (row.source) {
      case PlayerInputSource.textRecognition:
        final detail = row.recognitionDetail?.trim() ?? '';
        return detail.isEmpty
            ? 'Text recognition · $teamBit'
            : 'Text recognition · $detail';
      case PlayerInputSource.voice:
        final detail = row.recognitionDetail?.trim() ?? '';
        return detail.isEmpty ? 'Voice · $teamBit' : 'Voice · $detail';
      case PlayerInputSource.typed:
        return 'User input · Typed name';
      case PlayerInputSource.user:
        return 'User input · $teamBit';
    }
  }

  String get _photographerProvenanceTip {
    final serial = _photographerSerialUsed?.trim() ?? '';
    switch (_photographerProvenance) {
      case _BylineProvenance.serial:
        return serial.isEmpty
            ? 'Serial bylines · Filled from camera serial'
            : 'Serial bylines · Filled from camera $serial';
      case _BylineProvenance.serialAssigned:
        return serial.isEmpty
            ? 'Serial bylines · Assigned for this camera'
            : 'Serial bylines · Assigned for camera $serial';
      case _BylineProvenance.iptc:
        return 'Photo IPTC · Creator';
      case _BylineProvenance.none:
        return 'Session · Photographer';
    }
  }

  String get _normalizedFirebarQuery =>
      firebarOptions.isNotEmpty ? '' : _normalizeFirebarText(searchQuery);

  /// Query the menu, roster, and verbs should match.
  ///
  /// A space starts a new word. The words stay together only while they are
  /// still the start of a player's name, so a last name can be typed after a
  /// first name. Any other new word searches names and verbs on its own.
  String get _firebarFocusedQuery {
    final raw = _normalizedFirebarQuery;
    if (!raw.contains(' ')) return raw;
    if (_parseFirebarJerseyVerbCompound(raw) != null ||
        _parseFirebarJerseyTokens(raw) != null) {
      return raw;
    }
    if (_firebarQueryExtendsPlayerName(raw)) return raw;
    final parts = raw.split(RegExp(r'\s+'));
    return parts.isEmpty ? raw : parts.last;
  }

  bool _firebarQueryExtendsPlayerName(String query) {
    for (final player in [...homeRoster, ...awayRoster]) {
      final name = _normalizeFirebarText(player.fullName);
      if (name.isNotEmpty && name.startsWith(query)) return true;
    }
    return false;
  }

  static String _normalizeFirebarText(String value) =>
      CaptionTextNormalize.stripDiacritics(value).trim().toLowerCase();

  static bool _firebarVerbMatches(EffectiveVerb verb, String query) {
    if (_firebarTextMatches(verb.label, query, allowInitials: true)) {
      return true;
    }
    if (_firebarTextMatches(verb.singularPhrase, query)) return true;
    if (_firebarTextMatches(verb.pluralPhrase, query)) return true;
    if (_firebarTextMatches(verb.ingPhrase, query)) return true;
    for (final keyword in verb.keywords) {
      if (_firebarTextMatches(keyword, query, allowInitials: true)) {
        return true;
      }
    }
    final phraseText = verb.authoring.phrase.parts
        .whereType<VerbPhraseText>()
        .map((part) => part.text)
        .join();
    if (_firebarTextMatches(phraseText, query)) return true;
    for (final group in verb.authoring.groups) {
      if (_firebarTextMatches(group.name, query)) return true;
      for (final option in group.options) {
        if (_firebarTextMatches(option.label, query) ||
            _firebarTextMatches(option.value, query)) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _firebarTextMatches(
    String value,
    String query, {
    bool allowInitials = false,
  }) {
    final normalized = _normalizeFirebarText(value);
    if (normalized.isEmpty) return false;
    if (normalized == query || normalized.startsWith(query)) return true;
    final words = normalized
        .split(RegExp(r'[^a-z0-9]+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    if (words.any((word) => word == query || word.startsWith(query))) {
      return true;
    }
    // Multi-word fragments like "hits a" should match inside a longer phrase.
    if (query.contains(' ') && normalized.contains(query)) return true;
    if (!allowInitials) return false;
    final initials = words.map((word) => word[0]).join();
    return initials.startsWith(query);
  }

  static final RegExp _firebarJerseyTokenPattern = RegExp(r'^([hv])?(\d+)$');

  /// Parses `88 looks`, `88 92 look`, or `h4 v3 home run` into jerseys + verb.
  _FirebarJerseyVerbCompound? _parseFirebarJerseyVerbCompound(String query) {
    final parts = query.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return null;

    final jerseys = <_FirebarJerseyToken>[];
    var index = 0;
    for (; index < parts.length; index++) {
      final match = _firebarJerseyTokenPattern.firstMatch(parts[index]);
      if (match == null) break;
      jerseys.add(
        _FirebarJerseyToken(
          side: match.group(1)?.toLowerCase(),
          jersey: match.group(2)!,
        ),
      );
    }
    if (jerseys.isEmpty || index >= parts.length) return null;

    final verbQuery = _normalizeFirebarText(parts.sublist(index).join(' '));
    if (verbQuery.isEmpty) return null;
    return _FirebarJerseyVerbCompound(
      jerseys: jerseys,
      verbQuery: verbQuery,
    );
  }

  /// Verb-only fragment of the Firebar query (e.g. `look` from `88 92 look`).
  String get firebarVerbHighlightQuery {
    final compound = _parseFirebarJerseyVerbCompound(_normalizedFirebarQuery);
    return compound?.verbQuery ?? _firebarFocusedQuery;
  }

  /// Parses space-separated jersey tokens like `11 27` or `h4 v3`.
  List<_FirebarJerseyToken>? _parseFirebarJerseyTokens(String query) {
    final parts = query.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return null;
    final tokens = <_FirebarJerseyToken>[];
    for (final part in parts) {
      final match = _firebarJerseyTokenPattern.firstMatch(part);
      if (match == null) return null;
      tokens.add(
        _FirebarJerseyToken(
          side: match.group(1)?.toLowerCase(),
          jersey: match.group(2)!,
        ),
      );
    }
    return tokens;
  }

  List<_FirebarJerseyToken>? _firebarJerseyTokensForQuery(String query) {
    return _parseFirebarJerseyVerbCompound(query)?.jerseys ??
        _parseFirebarJerseyTokens(query);
  }

  List<FirebarResult> _firebarRosterResults(
    List<Player> roster, {
    required bool isHome,
  }) {
    final query = _normalizedFirebarQuery;
    final nameQuery = _firebarFocusedQuery;
    final jerseyTokens = _firebarJerseyTokensForQuery(query);
    if (jerseyTokens != null) {
      final wantedJerseys = <String>{};
      for (final token in jerseyTokens) {
        if ((token.side == 'h' && !isHome) || (token.side == 'v' && isHome)) {
          continue;
        }
        wantedJerseys.add(token.jersey);
      }
      if (wantedJerseys.isEmpty) return const [];
      final matches = roster
          .where(
            (player) => wantedJerseys.contains(
              (player.jerseyNumber ?? '').trim(),
            ),
          )
          .toList()
        ..sort(_comparePlayers);
      return [
        for (final player in matches)
          FirebarResult.player(
            player: player,
            isHome: isHome,
          ),
      ];
    }
    final jerseyMatch = _firebarJerseyTokenPattern.firstMatch(query);
    final requestedSide = jerseyMatch?.group(1);
    final jerseyQuery = jerseyMatch?.group(2);
    if ((requestedSide == 'h' && !isHome) || (requestedSide == 'v' && isHome)) {
      return const [];
    }
    final matches = roster.where((player) {
      if (nameQuery.isEmpty) return true;
      if (jerseyQuery != null) {
        return (player.jerseyNumber ?? '').trim() == jerseyQuery;
      }
      return _playerMatchScore(player, nameQuery) < 900;
    }).toList();
    if (nameQuery.isNotEmpty) {
      matches.sort((a, b) {
        final score = _playerMatchScore(a, nameQuery)
            .compareTo(_playerMatchScore(b, nameQuery));
        if (score != 0) return score;
        return _comparePlayers(a, b);
      });
    }
    return [
      for (final player in matches)
        FirebarResult.player(
          player: player,
          isHome: isHome,
        ),
    ];
  }

  /// Lower is better. 900+ means no match.
  static int _playerMatchScore(Player player, String query) {
    if (query.isEmpty) return 0;
    final name = _normalizeFirebarText(player.fullName);
    final first = _normalizeFirebarText(player.firstName);
    final last = _normalizeFirebarText(playerLastName(player));
    final jersey = (player.jerseyNumber ?? '').trim().toLowerCase();
    if (jersey == query) return 0;
    if (jersey.startsWith(query)) return 1;
    if (last == query) return 2;
    if (first == query) return 3;
    if (name == query) return 4;
    if (last.startsWith(query)) return 5;
    if (first.startsWith(query)) return 6;
    if (name.startsWith(query)) return 7;
    if (last.contains(query)) return 8;
    if (first.contains(query)) return 9;
    if (name.contains(query)) return 10;
    if (jersey.contains(query)) return 11;
    return 900;
  }

  /// Filter a roster by query with best matches first (exact jersey, then
  /// name prefix / contains). Empty query returns the roster as-is.
  List<Player> filterAndRankPlayers(List<Player> roster, String query) {
    final q = _normalizeFirebarText(query);
    if (q.isEmpty) return List<Player>.from(roster);
    final matches =
        roster.where((player) => _playerMatchScore(player, q) < 900).toList();
    matches.sort((a, b) {
      final score = _playerMatchScore(a, q).compareTo(_playerMatchScore(b, q));
      if (score != 0) return score;
      return _comparePlayers(a, b);
    });
    return matches;
  }

  // --- Transmit ---
  String destinationLabel = 'Photoshelter · FTP';
  String? ftpProfileName;

  String get ftpButtonLabel {
    final selected = orderedSelectedImagePaths.length;
    if (selected > 1) return 'FTP $selected images';
    final name = ftpProfileName?.trim();
    if (name == null || name.isEmpty) return 'FTP';
    return 'FTP: $name';
  }

  /// Mobile dock FTP label — never includes the profile name.
  String get ftpMobileButtonLabel {
    final selected = orderedSelectedImagePaths.length;
    if (selected > 1) return 'FTP $selected';
    return 'FTP';
  }

  int queuedCount = 0;
  String? lastSentLabel;
  bool transmitting = false;
  final List<FtpHistoryEntry> ftpHistory = [];

  /// Failed paths from the last FTP batch; stays until retry or dismiss.
  List<String> ftpUnresolvedFailedPaths = [];

  /// Why each failed photo didn't send, in plain words (from
  /// [ftpFailureFrom]); kept while the photo is still unsent.
  final Map<String, String> ftpFailureReasons = {};

  /// The reason [path] last failed to FTP, or null.
  String? ftpFailureReason(String path) =>
      sentImages.contains(path) ? null : ftpFailureReasons[path];

  /// Count shown on the "Sent N · just now" pill; cleared after ~5s or new send.
  int ftpJustSentCount = 0;
  DateTime? ftpJustSentAt;

  /// Last file of the batch that just finished, for the desktop sent notice.
  String? ftpJustSentPath;

  /// How long the batch that just finished took.
  Duration? ftpJustSentElapsed;

  /// When the current FTP batch started (null when idle).
  DateTime? _ftpSessionStartedAt;

  /// User stopped a send — gold pill until opened or another send starts.
  bool ftpStoppedPending = false;
  int ftpStoppedSent = 0;
  int ftpStoppedTotal = 0;
  List<String> ftpStoppedRemainingPaths = [];

  /// Host / profile for the open (or last) FTP session sheet header.
  String? ftpSessionHost;
  String? ftpSessionProfileLabel;

  /// Failures accumulated during the open FTP session (copied into
  /// [ftpUnresolvedFailedPaths] when the batch finishes).
  final List<String> _ftpSessionFailedPaths = [];

  /// All paths queued in the current FTP session, in order.
  final List<String> _ftpSessionBatchPaths = [];

  /// Paths that completed successfully in the current session.
  final List<String> _ftpSessionSucceededPaths = [];

  /// Last job removed via [removeQueuedFtp] (for Undo snackbar).
  _FtpSendJob? _ftpLastRemovedJob;

  /// Caption session whose uploads the history panel shows. Null on a session
  /// that was already open before sessions were tagged.
  String? ftpSessionId;
  DateTime? ftpSessionStartedAt;

  /// 0.0–1.0 for the whole batch while [transmitting]; cleared when idle.
  double transmitProgress = 0;

  /// 0.0–1.0 for the file in [ftpPreviewPath]. Resets when the next file starts.
  double ftpFileProgress = 0;

  /// Human-readable phase, e.g. "Uploading…".
  String? transmitStatus;

  /// Paths uploading right now, with each file's own 0.0–1.0 progress.
  final Map<String, double> ftpActiveProgress = {};

  /// File whose bytes are on the wire. The upload preview follows this.
  String? ftpPreviewPath;

  /// Path shown on the dock thumbnail while an upload is running.
  String? get transmittingPath => ftpPreviewPath;

  /// Files in the current send, including the one on the wire.
  int get ftpBatchTotal => transmitting ? _ftpSessionTotal : 0;

  /// Paths still waiting behind the file on the wire.
  List<String> get ftpQueuedPaths => [for (final job in _ftpWait) job.path];

  /// 1-based place of the file currently uploading.
  int get ftpBatchIndex {
    if (!transmitting || _ftpSessionTotal <= 0) return 0;
    final shown = _ftpSessionDone + ftpActiveProgress.length;
    if (shown <= 0) return 1;
    return shown.clamp(1, _ftpSessionTotal);
  }

  /// One per upload in flight, so Stop cancels every parallel upload.
  final Map<String, FtpCancelToken> _ftpCancelTokens = {};
  bool _ftpUserCancelled = false;

  /// Stop was pressed and the current upload is winding down.
  bool get ftpStopping => _ftpUserCancelled && transmitting;

  bool ftpUploadingPath(String? path) =>
      path != null && ftpActiveProgress.containsKey(path);

  /// Waiting in the FTP queue (not uploading yet).
  bool ftpQueuedPath(String path) => _ftpWait.any((job) => job.path == path);

  /// Failed in the current or last FTP batch and not sent since.
  bool ftpFailedPath(String path) =>
      !sentImages.contains(path) &&
      (_ftpSessionFailedPaths.contains(path) ||
          ftpUnresolvedFailedPaths.contains(path));

  static const int ftpConcurrency = 1;

  /// Tag → FTP sends this many photos at once.
  static const int tagToFtpConcurrency = 2;

  /// Uploads at once for the open FTP session (set when it starts).
  int _ftpSessionConcurrency = ftpConcurrency;
  final List<_FtpSendJob> _ftpWait = [];
  bool _ftpDraining = false;
  bool _ftpSessionOpen = false;
  int _ftpSessionTotal = 0;
  int _ftpSessionDone = 0;
  int _ftpSessionOk = 0;
  String? _ftpSessionError;
  String? _ftpCopyError;
  String _ftpSessionDuplicateFolder = '';

  String? statusMessage;

  /// Shows [message] in the status snackbar (for the screen's own actions).
  void showStatus(String message) => _warnStatus(message);

  /// Set a status the screen shows as a snackbar, even if it was already showing.
  void _warnStatus(String message) {
    if (statusMessage == message) {
      statusMessage = null;
      notifyListeners();
    }
    statusMessage = message;
    notifyListeners();
  }

  String? get currentPath => imagePaths.isEmpty
      ? null
      : imagePaths[currentIndex.clamp(0, imagePaths.length - 1)];

  String get currentFileName {
    final path = currentPath;
    if (path == null) return 'No image';
    return p.basenameWithoutExtension(path);
  }

  String get originalCaption =>
      _metaFirst(const [
        // Caption-Abstract is the IPTC caption Photo Mechanic / wires write.
        'IPTC:Caption-Abstract',
        'Caption-Abstract',
        'IPTC:Description',
        'Description',
        'ImageDescription',
        'XMP:Description',
      ]) ??
      '';

  String get originalPersonality =>
      _metaFirst(const ['XMP-getty:Personality', 'Personality']) ?? '';

  bool get showHeadlineField => false;
  bool get showMetadataEditor => showKeywordsField || showHeadlineField;
  FrameState frameStateFor(String path) {
    if (sentImages.contains(path)) return FrameState.sent;
    if (savedImages.contains(path)) return FrameState.saved;
    return FrameState.todo;
  }

  /// EXTERNAL captions show as ON FILE (not CAPTIONED).
  bool isOnFile(String path) =>
      captionClassByPath[path] == CaptionFileClass.external &&
      !captionedImages.contains(path);

  /// Flo-saved caption (hash match). Prefers [captionClassByPath] over the
  /// prefs-backed [captionedImages] set, which can lag or over-include FTP.
  bool isFloCaptioned(String path) {
    final cls = captionClassByPath[path];
    if (cls != null) return cls == CaptionFileClass.floSaved;
    return captionedImages.contains(path);
  }

  /// Drop stale captioned marks that aren't FLO_SAVED (prefs / old FTP path).
  void rebuildCaptionedFromClasses() {
    var changed = false;
    for (final path in imagePaths) {
      final cls = captionClassByPath[path];
      if (cls == null) continue;
      if (cls == CaptionFileClass.floSaved) {
        if (captionedImages.add(path)) changed = true;
      } else if (captionedImages.remove(path)) {
        changed = true;
      }
    }
    if (!changed) return;
    unawaited(_persistSaved());
    notifyListeners();
  }

  /// Apply classification / Freeform restore for the open frame.
  void _applyOpenFrameCaptionPolicy() {
    final path = currentPath;
    if (path == null) return;
    openedCaptionPaths.add(path);

    // In-memory draft (remembered clicks) wins over classification.
    if (_restoreClicksOnOpen.contains(path) &&
        _clicksByPath.containsKey(path)) {
      return;
    }

    final cls = captionClassByPath[path] ?? CaptionFileClass.blank;
    final meta = floCaptionMetaByPath[path];

    externalFileCaptionBaseline = cls == CaptionFileClass.external
        ? (fileCaptionByPath[path] ?? originalCaption)
        : null;
    externalCaptionEdited = false;

    // Restore Flo-saved Freeform (user's earlier choice on this frame).
    if (cls == CaptionFileClass.floSaved &&
        meta != null &&
        meta.mode == FloCaptionMark.modeFreeform) {
      freeformMode = true;
      freeformLead = meta.lead;
      freeformFrozen = false;
      manualCaptionOverride = null;
      if (meta.period.isNotEmpty) {
        _applyFreeformPeriodToken(meta.period);
      }
      captionSelectionStarted = freeformLead.trim().isNotEmpty;
      return;
    }

    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
  }

  FrameState get currentFrameState {
    final path = currentPath;
    if (path == null) return FrameState.todo;
    return frameStateFor(path);
  }

  int get sentCount =>
      imagePaths.where((p) => frameStateFor(p) == FrameState.sent).length;
  int get savedNotSentCount =>
      imagePaths.where((p) => frameStateFor(p) == FrameState.saved).length;

  int get todoCount =>
      imagePaths.where((p) => frameStateFor(p) == FrameState.todo).length;

  List<List<String>> get bursts =>
      groupFramesIntoBursts(imagePaths, captureByPath);

  /// True when the loaded folder contains at least one multi-frame burst.
  bool get hasDetectedBursts => bursts.any((group) => group.length > 1);

  List<String> get currentBurst {
    final path = currentPath;
    if (path == null) return const [];
    for (final g in bursts) {
      if (g.contains(path)) return g;
    }
    return [path];
  }

  List<String> get orderedSelectedImagePaths =>
      imagePaths.where(selectedImagePaths.contains).toList(growable: false);

  /// Coherent burst containing the current frame (earlier + later neighbors
  /// within [kCaptionV2BurstGap]).
  List<String> get forwardBurstChain {
    final path = currentPath;
    if (path == null) return const [];
    return burstChainFromAnchor(imagePaths, path, captureByPath);
  }

  /// Save-to-Burst filmstrip order: current first (Original), then the rest of
  /// the coherent burst (earlier and later), skipping already-captioned frames.
  List<String> get forwardBurstChainForSaveDock {
    final path = currentPath;
    if (path == null) return const [];
    return burstChainForSaveDock(
      forwardBurstChain,
      path,
      exclude: captionedImages,
    );
  }

  /// Paths Save-to-Burst writes when every non-Original thumb stays checked.
  List<String> get defaultBurstSaveTargets =>
      defaultBurstSaveTargetsFromDock(forwardBurstChainForSaveDock);

  /// Returns the multi-frame burst that overlaps [paths] with 2+ frames, if any.
  List<String>? burstGroupOverlapping(Iterable<String> paths) {
    final selected = paths.toSet();
    if (selected.length < 2) return null;
    for (final group in bursts) {
      if (group.length < 2) continue;
      var overlap = 0;
      for (final path in group) {
        if (selected.contains(path)) overlap++;
        if (overlap >= 2) return group;
      }
    }
    return null;
  }

  void setSelectedImagePaths(Iterable<String> paths) {
    selectedImagePaths
      ..clear()
      ..addAll(paths.where(imagePaths.contains));
    notifyListeners();
  }

  /// Registered by the thumbnail grid so ⌘A / Ctrl+A can select the
  /// currently visible (filtered) thumbs rather than the whole folder.
  VoidCallback? selectAllVisibleThumbnails;

  /// Selects every visible thumbnail, or every loaded image if the grid
  /// handler is not mounted.
  bool selectAllThumbnails() {
    final handler = selectAllVisibleThumbnails;
    if (handler != null) {
      handler();
      return true;
    }
    if (imagePaths.isEmpty) return false;
    setSelectedImagePaths(imagePaths);
    return true;
  }

  /// The thumbnail grid mutates [selectedImagePaths] in place.
  void noteImageSelectionChanged() {
    notifyListeners();
  }

  Future<void> transmitPaths(List<String> paths) => _transmitPaths(paths);

  void clearSelectedImagePaths() {
    if (selectedImagePaths.isEmpty) return;
    selectedImagePaths.clear();
    notifyListeners();
  }

  EffectiveVerbCatalog get verbCatalog => _verbCatalog;
  List<String> get verbCategories => _verbCatalog.categoryOrder;
  Map<String, List<String>> get verbsByCategory => {
        for (final entry in verbDefinitionsByCategory.entries)
          entry.key: entry.value.map((verb) => verb.key).toList(),
      };
  Map<String, List<EffectiveVerb>> get verbDefinitionsByCategory {
    final sorted = <String, List<EffectiveVerb>>{};
    for (final entry in _verbCatalog.verbsByCategory.entries) {
      sorted[entry.key] = _sortedVerbs(entry.value);
    }
    return sorted;
  }

  List<EffectiveVerb> _sortedVerbs(List<EffectiveVerb> verbs) {
    if (verbs.isEmpty) return const [];
    switch (verbSortMode) {
      case VerbSortMode.custom:
        return List<EffectiveVerb>.from(verbs);
      case VerbSortMode.mostUsed:
        final ranked = List<EffectiveVerb>.from(verbs);
        ranked.sort((a, b) {
          final byCount = (_verbUsageCounts[b.key] ?? 0)
              .compareTo(_verbUsageCounts[a.key] ?? 0);
          if (byCount != 0) return byCount;
          return a.label.toLowerCase().compareTo(b.label.toLowerCase());
        });
        return ranked;
      case VerbSortMode.alphabetical:
        final ranked = List<EffectiveVerb>.from(verbs);
        ranked.sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        );
        return ranked;
    }
  }

  EffectiveVerb? get pinnedVerbDefinition {
    final key = pinnedVerb;
    if (key == null) return null;
    return verbDefinition(key);
  }

  EffectiveVerb? verbDefinition(String key) => _verbCatalog.byKey[key];
  bool isVerbFavorite(String key) => _verbCatalog.favoriteKeys.contains(key);
  bool isVerbPinned(String key) => pinnedVerb == key;
  int verbUsageCount(String key) => _verbUsageCounts[key] ?? 0;

  bool isPlayerPinned(Player player, {required bool isHome}) {
    final pinned = pinnedPlayer;
    if (pinned == null || pinned.isHome != isHome) return false;
    return _samePlayer(pinned.player, player);
  }

  List<String> get verbsInCategory {
    final cat = verbCategory ?? verbsByCategory.keys.first;
    return verbsByCategory[cat] ?? const [];
  }

  String get playerChipLabel {
    if (hasTeamPlayersSubject && selectedPlayers.isEmpty) {
      final lead = teamSubjectLabel(isHome: teamPlayersIsHome!);
      final opp = opposingTeamPlayersIsHome;
      if (opp == null) return lead;
      return '$lead + ${_teamGroupLabel(isHome: opp, kind: opposingTeamSubjectKind)}';
    }
    final names = selectedPlayers.map((row) {
      final j = row.player.jerseyNumber ?? '';
      final short = _shortName(row.player.fullName);
      return j.isEmpty ? short : '$j $short';
    }).join(' + ');
    if (_captionIncludesTeammates) {
      return names.isEmpty ? 'teammates' : '$names + teammates';
    }
    return names;
  }

  /// Selected player stays the subject; "teammates" is appended like another pick.
  bool get _captionIncludesTeammates {
    final side = withTeammatesIsHome;
    if (side == null || hasTeamPlayersSubject || selectedPlayers.isEmpty) {
      return false;
    }
    return _captionSubjectIsHome == side;
  }

  bool get hasTeamPlayersSubject => teamPlayersIsHome != null;

  /// Players button or Teammates, not the bare team name. Verbs use the plural form.
  bool get _playersButtonIsGroup =>
      hasTeamPlayersSubject && teamSubjectKind != TeamSubjectKind.name;

  bool get hasCaptionSubject => selectedPlayer != null || hasTeamPlayersSubject;

  /// Team name used as a caption subject, e.g. "Toronto FC".
  String teamNameLabel({required bool isHome}) {
    final team = (isHome ? homeTeam : awayTeam).trim();
    final name = team.isEmpty ? (isHome ? homeAbbr : awayAbbr) : team;
    return name.isEmpty ? 'Team' : name;
  }

  /// Group subject, e.g. "Toronto FC players".
  String teamPlayersLabel({required bool isHome}) {
    final name = teamNameLabel(isHome: isHome);
    return '$name players';
  }

  /// Group subject, e.g. "Toronto FC teammates".
  String teamTeammatesLabel({required bool isHome}) {
    final name = teamNameLabel(isHome: isHome);
    return '$name teammates';
  }

  String teamSubjectLabel({required bool isHome}) {
    return _teamGroupLabel(isHome: isHome, kind: teamSubjectKind);
  }

  String _teamGroupLabel({
    required bool isHome,
    required TeamSubjectKind kind,
  }) {
    switch (kind) {
      case TeamSubjectKind.players:
        return teamPlayersLabel(isHome: isHome);
      case TeamSubjectKind.teammates:
        return teamTeammatesLabel(isHome: isHome);
      case TeamSubjectKind.name:
        return teamNameLabel(isHome: isHome);
    }
  }

  /// Whether this side's Players / Team / Teammates dock chip is lit.
  bool isTeamSubjectSelected({
    required bool isHome,
    required TeamSubjectKind kind,
  }) {
    if (teamPlayersIsHome == isHome && teamSubjectKind == kind) return true;
    if (opposingTeamPlayersIsHome == isHome &&
        opposingTeamSubjectKind == kind) {
      return true;
    }
    return false;
  }

  bool get _captionSubjectIsHome {
    if (teamPlayersIsHome != null) return teamPlayersIsHome!;
    if (selectedPlayers.isNotEmpty) return captionOrderedPlayers.first.isHome;
    return selectedIsHome;
  }

  void _clearTeamPlayersSubject() {
    teamPlayersIsHome = null;
    opposingTeamPlayersIsHome = null;
  }

  void toggleTeamSubject({
    required bool isHome,
    required TeamSubjectKind kind,
  }) {
    captionSelectionStarted = true;
    manualCaptionOverride = null;
    _turnFreeformOff(notify: false);
    // Named athletes + Teammates: keep the picks and fold "teammates" into the
    // lead like another player. Alone, Teammates is a whole-side subject.
    if (kind == TeamSubjectKind.teammates && selectedPlayers.isNotEmpty) {
      if (withTeammatesIsHome == isHome) {
        withTeammatesIsHome = null;
        captionSelectionStarted =
            selectedPlayers.isNotEmpty || hasTeamPlayersSubject;
      } else {
        withTeammatesIsHome = isHome;
        if (hasTeamPlayersSubject) {
          _clearTeamPlayersSubject();
        }
      }
      _syncPersonality();
      _syncKeywords();
      notifyListeners();
      return;
    }
    withTeammatesIsHome = null;

    // Toggle off the subject chip → promote opposing side if present.
    if (hasTeamPlayersSubject &&
        teamPlayersIsHome == isHome &&
        teamSubjectKind == kind) {
      if (opposingTeamPlayersIsHome != null) {
        teamPlayersIsHome = opposingTeamPlayersIsHome;
        teamSubjectKind = opposingTeamSubjectKind;
        opposingTeamPlayersIsHome = null;
        selectedIsHome = teamPlayersIsHome!;
      } else {
        teamPlayersIsHome = null;
        captionSelectionStarted = selectedPlayers.isNotEmpty;
      }
      _syncPersonality();
      _syncKeywords();
      notifyListeners();
      return;
    }

    // Toggle off the opposing chip.
    if (opposingTeamPlayersIsHome == isHome &&
        opposingTeamSubjectKind == kind) {
      opposingTeamPlayersIsHome = null;
      _syncPersonality();
      _syncKeywords();
      notifyListeners();
      return;
    }

    // Other side while a subject is already set → second click is opponent.
    if (hasTeamPlayersSubject && teamPlayersIsHome != isHome) {
      opposingTeamPlayersIsHome = isHome;
      opposingTeamSubjectKind = kind;
      selectedPlayers.clear();
      selectedPlayer = null;
      playerSearchClearGeneration++;
      _syncPersonality();
      _syncKeywords();
      notifyListeners();
      return;
    }

    // First whole-side click (or same side, different kind).
    teamPlayersIsHome = isHome;
    teamSubjectKind = kind;
    opposingTeamPlayersIsHome = null;
    selectedPlayers.clear();
    selectedPlayer = null;
    selectedIsHome = isHome;
    playerSearchClearGeneration++;
    _syncPersonality();
    _syncKeywords();
    notifyListeners();
  }

  /// Teammates stays armed until the subject leaves that side.
  void _dropTeammatesIfSubjectLeft() {
    final side = withTeammatesIsHome;
    if (side == null) return;
    if (selectedPlayers.isEmpty) return;
    if (selectedPlayers.first.isHome != side &&
        !selectedPlayers.any((row) => row.isHome == side)) {
      withTeammatesIsHome = null;
    }
  }

  bool isPlayerSelected(Player player, {required bool isHome}) {
    return selectedPlayers.any(
      (row) => row.isHome == isHome && _samePlayer(row.player, player),
    );
  }

  static final _goalActionPattern = RegExp(
    r'\bscores\b|^score\b|^celebrates? .*\bgoal\b',
    caseSensitive: false,
  );

  /// The caption's action is a goal: "scores", "celebrates a goal", or custom
  /// wording that says so.
  bool get _captionActionIsGoal {
    final custom = customVerbPhrase.trim();
    if (custom.isNotEmpty) return _goalActionPattern.hasMatch(custom);
    final verb = selectedVerb;
    if (verb == null) return false;
    return _goalActionPattern
        .hasMatch(verbDefinition(verb)?.singularPhrase.trim() ?? verb);
  }

  /// Only hockey and soccer have goalies: "G" is a guard in other sports.
  bool _isGoalie(Player player) {
    final s = sport.trim().toLowerCase();
    if (s != 'hockey' && s != 'soccer') return false;
    return const {'G', 'GK', 'GOALIE', 'GOALKEEPER'}
        .contains((player.position ?? '').trim().toUpperCase());
  }

  /// [selectedPlayers] with the caption's subject first. That is the first
  /// pick, except on a goal: a goalie never leads when a possible scorer is
  /// picked too. The scorer is taken to be the first skater playing against
  /// that goalie, else the first skater. The picks keep their own order, so
  /// changing to "Saves" puts the goalie back in front.
  List<RosterHit> get captionOrderedPlayers {
    if (selectedPlayers.length < 2 ||
        !_isGoalie(selectedPlayers.first.player) ||
        !_captionActionIsGoal) {
      return selectedPlayers;
    }
    final goalie = selectedPlayers.first;
    final skaters = selectedPlayers.where((row) =>
        !_isGoalie(row.player) && !StaffLine.isStaffPlayer(row.player));
    final scorer =
        skaters.where((row) => row.isHome != goalie.isHome).firstOrNull ??
            skaters.firstOrNull;
    if (scorer == null) return selectedPlayers;
    return [
      scorer,
      for (final row in selectedPlayers)
        if (!identical(row, scorer)) row,
    ];
  }

  /// The subject's team is the action team. Same-team picks are ordered
  /// co-subjects; picks from the other team are ordered action participants.
  List<RosterHit> get subjectPlayers {
    if (selectedPlayers.isEmpty) return const [];
    final ordered = captionOrderedPlayers;
    final subjectIsHome = ordered.first.isHome;
    return ordered
        .where((row) => row.isHome == subjectIsHome)
        .toList(growable: false);
  }

  List<RosterHit> get opposingPlayers {
    if (selectedPlayers.isEmpty) return const [];
    final ordered = captionOrderedPlayers;
    final subjectIsHome = ordered.first.isHome;
    return ordered
        .where((row) => row.isHome != subjectIsHome)
        .toList(growable: false);
  }

  bool _samePlayer(Player a, Player b) {
    final aId = a.playerId?.trim();
    final bId = b.playerId?.trim();
    if (aId != null && aId.isNotEmpty && bId != null && bId.isNotEmpty) {
      return aId == bId;
    }
    return a.fullName.trim() == b.fullName.trim() &&
        (a.jerseyNumber ?? '').trim() == (b.jerseyNumber ?? '').trim();
  }

  String get verbChipLabel {
    final custom = customVerbPhrase.trim();
    if (custom.isNotEmpty) return custom;
    final v = selectedVerb;
    if (v == null) return '';
    return verbDefinition(v)?.singularPhrase ?? _verbChip(v);
  }

  bool get hasVerbSelection =>
      selectedVerb != null || customVerbPhrase.trim().isNotEmpty;

  /// Pinned verb is armed for the next frame, but don't compose a caption
  /// until a player is chosen. Manual (unpinned) verb picks still preview.
  bool get pinDefersCaptionUntilPlayer {
    if (hasCaptionSubject) return false;
    if (pinnedVerb != null && selectedVerb == pinnedVerb) return true;
    if (customVerbPinned &&
        selectedVerb == null &&
        customVerbPhrase.trim().isNotEmpty) {
      return true;
    }
    return false;
  }

  /// Cached class for the open frame, or null before classify finishes.
  CaptionFileClass? get currentCaptionClassOrNull {
    final path = currentPath;
    if (path == null) return null;
    return captionClassByPath[path];
  }

  /// Cached class for the open frame (BLANK when unknown).
  CaptionFileClass get currentCaptionClass =>
      currentCaptionClassOrNull ?? CaptionFileClass.blank;

  /// User typed a freeform lead.
  bool get hasFreeformLead => freeformLead.trim().isNotEmpty;

  /// Player-chip empty state (BLANK / BOILERPLATE, Freeform off, no subject).
  bool get showsPlayerTemplateEmpty {
    if (freeformMode || hasCaptionSubject) return false;
    if (manualCaptionOverride != null) return false;
    if (showsFileCaption) return false;
    final cls = currentCaptionClassOrNull;
    // Not classified yet — only empty when the file caption is empty too.
    if (cls == null) return originalCaption.trim().isEmpty;
    return cls == CaptionFileClass.blank || cls == CaptionFileClass.boilerplate;
  }

  /// Show the file's existing caption (FLO_SAVED verb / EXTERNAL).
  ///
  /// Pin-only state (restored player/verb pins with no real user picks) must
  /// not hide an original / Flo file caption — otherwise sticking pins after
  /// Save make every next frame look blank / wipe the IPTC caption. Pins only
  /// compose over a file caption once the user clicks something beyond pins.
  bool get showsFileCaption {
    if (freeformMode) return false;
    if (_connectorCustomActive != null) return false;
    if (manualCaptionOverride != null) return false;
    if (_barClearedFileCaption.contains(currentPath)) return false;
    // Real frame picks (not just restored pins) compose over the file caption.
    if (_frameHasUserClicks || hasTeamPlayersSubject) {
      if (hasCaptionSubject && hasVerbSelection) return false;
      if (hasCaptionSubject) return false;
    }
    final cls = currentCaptionClassOrNull;
    if (cls == CaptionFileClass.floSaved || cls == CaptionFileClass.external) {
      return true;
    }
    // Before classify: still show whatever is on the file.
    if (cls == null && originalCaption.trim().isNotEmpty) return true;
    // Classify missed / blank, but IPTC still has text — show it.
    final path = currentPath;
    final cached = path == null ? '' : (fileCaptionByPath[path] ?? '').trim();
    if (cached.isNotEmpty && cls != CaptionFileClass.boilerplate) {
      return true;
    }
    if (originalCaption.trim().isNotEmpty &&
        cls != CaptionFileClass.boilerplate) {
      return true;
    }
    return false;
  }

  /// EXTERNAL label above the caption ("From file" / revert). Null once saved.
  String? get fileCaptionLabel {
    if (currentCaptionClass != CaptionFileClass.external) return null;
    final path = currentPath;
    if (path != null &&
        captionedImages.contains(path) &&
        !externalCaptionEdited) {
      return null;
    }
    if (externalCaptionEdited) return 'Edited · Revert to file caption';
    return 'From file';
  }

  /// Non-empty lead, or player+verb, or frozen freeform text.
  bool get hasFreeformUserContent {
    if (freeformFrozen) {
      final text = (manualCaptionOverride ?? displayedCaption).trim();
      return text.isNotEmpty;
    }
    return hasFreeformLead;
  }

  static const String freeformEmptyLeadHint = "Type what's happening first.";

  /// Toggle Freeform on (pill). Returns snackbar kind for UI.
  ///
  /// [hadUserContent] true → UI shows "Switched to Freeform · Undo".
  FreeformToggleResult turnFreeformOn() {
    final hadContent = hasCaptionSubject ||
        hasFreeformLead ||
        (manualCaptionOverride?.trim().isNotEmpty ?? false) ||
        (showsFileCaption && originalCaption.trim().isNotEmpty);
    final wasExternal = currentCaptionClass == CaptionFileClass.external &&
        originalCaption.trim().isNotEmpty;
    final previous = _captureCaptionUndoSnapshot();

    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    selectedVerb = null;
    if (!customVerbPinned) {
      customVerbPhrase = '';
    }
    celebrationType = null;
    verbModifierSelections.clear();
    rbi = 0;
    selectedBase = null;
    manualCaptionOverride = null;
    freeformMode = true;
    freeformFrozen = false;
    freeformLead = '';
    externalCaptionEdited = false;
    captionSelectionStarted = true;
    _syncKeywords();
    notifyListeners();
    return FreeformToggleResult(
      hadUserContent: hadContent,
      wasExternal: wasExternal,
      undo: previous,
    );
  }

  /// Turn Freeform off (pill again or player pick).
  FreeformToggleResult turnFreeformOff({bool notify = true}) {
    final previous = _captureCaptionUndoSnapshot();
    final hadContent = freeformMode &&
        (hasFreeformLead ||
            freeformFrozen ||
            (manualCaptionOverride?.trim().isNotEmpty ?? false));
    _turnFreeformOff(notify: false);
    if (notify) notifyListeners();
    return FreeformToggleResult(
      hadUserContent: hadContent,
      wasExternal: false,
      undo: previous,
    );
  }

  void _turnFreeformOff({required bool notify}) {
    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
    if (notify) notifyListeners();
  }

  /// Restore a prior caption board after Undo on the Freeform snackbar.
  void restoreCaptionUndoSnapshot(CaptionUndoSnapshot snap) {
    selectedPlayers
      ..clear()
      ..addAll(snap.selectedPlayers);
    selectedPlayer = snap.selectedPlayer;
    selectedIsHome = snap.selectedIsHome;
    teamPlayersIsHome = snap.teamPlayersIsHome;
    opposingTeamPlayersIsHome = snap.opposingTeamPlayersIsHome;
    withTeammatesIsHome = snap.withTeammatesIsHome;
    selectedVerb = snap.selectedVerb;
    customVerbPhrase = snap.customVerbPhrase;
    freeformMode = snap.freeformMode;
    freeformLead = snap.freeformLead;
    freeformFrozen = snap.freeformFrozen;
    manualCaptionOverride = snap.manualCaptionOverride;
    externalCaptionEdited = snap.externalCaptionEdited;
    captionSelectionStarted = snap.captionSelectionStarted;
    _syncPrimaryPlayer();
    _syncKeywords();
    notifyListeners();
  }

  CaptionUndoSnapshot _captureCaptionUndoSnapshot() {
    return CaptionUndoSnapshot(
      selectedPlayers: List<RosterHit>.from(selectedPlayers),
      selectedPlayer: selectedPlayer,
      selectedIsHome: selectedIsHome,
      teamPlayersIsHome: teamPlayersIsHome,
      opposingTeamPlayersIsHome: opposingTeamPlayersIsHome,
      withTeammatesIsHome: withTeammatesIsHome,
      selectedVerb: selectedVerb,
      customVerbPhrase: customVerbPhrase,
      freeformMode: freeformMode,
      freeformLead: freeformLead,
      freeformFrozen: freeformFrozen,
      manualCaptionOverride: manualCaptionOverride,
      externalCaptionEdited: externalCaptionEdited,
      captionSelectionStarted: captionSelectionStarted,
    );
  }

  CaptionTimingState get timingState => (
        preGame: preGame,
        postGame: postGame,
        picked: timingPicked,
        inning: inning,
        half: timingHalf,
        byQuarter: timingByQuarter,
      );

  /// Puts the period buttons back as [state] had them (Undo). The caller
  /// restores the verb and notifies.
  void restoreTimingState(CaptionTimingState state) {
    preGame = state.preGame;
    postGame = state.postGame;
    timingPicked = state.picked;
    inning = state.inning;
    timingHalf = state.half;
    timingByQuarter = state.byQuarter;
  }

  /// Part E — teach this EXTERNAL caption as session boilerplate.
  Future<void> treatCurrentCaptionAsTemplate() async {
    final caption = (externalFileCaptionBaseline ?? originalCaption).trim();
    if (caption.isEmpty) return;
    final loose = CaptionFileClassifiers.normalizeLoose(caption);
    if (loose.isEmpty) return;
    if (!taughtBoilerplateLoose.contains(loose)) {
      taughtBoilerplateLoose.add(loose);
      await _persistTaughtBoilerplate();
    }
    await _reclassifyNeverOpenedFrames();
    notifyListeners();
  }

  /// Revert an edited EXTERNAL caption to the file text.
  CaptionUndoSnapshot? takePendingFreeformPlayerUndo() {
    final snap = pendingFreeformPlayerUndo;
    pendingFreeformPlayerUndo = null;
    return snap;
  }

  void revertToFileCaption() {
    final baseline = externalFileCaptionBaseline;
    if (baseline == null) return;
    manualCaptionOverride = null;
    externalCaptionEdited = false;
    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
    notifyListeners();
  }

  String get rbiChipLabel => rbi > 0 ? 'RBI $rbi' : '';

  String get baseChipLabel {
    final base = selectedBase?.trim();
    if (base == null || base.isEmpty) return '';
    return base;
  }

  /// Regular regulation segments before OT/extra (classic inning bar counts).
  int get timingRegulationCount {
    switch (sport.toLowerCase()) {
      case 'hockey':
        return 3;
      case 'basketball':
      case 'wnba':
      case 'football':
        return 4;
      case 'soccer':
        return 2;
      case 'baseball':
      default:
        return 9;
    }
  }

  /// Highest selectable inning/period (baseball pages extras through 27).
  int get timingMaxInning {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return 27;
      default:
        return timingRegulationCount + 1;
    }
  }

  /// Hockey only: the shootout is the segment after overtime. It has no
  /// button of its own on the period bar (the OT chip stays lit), so
  /// [timingMaxInning] does not count it.
  bool get supportsShootout => sport.toLowerCase() == 'hockey';

  int get shootoutInning => timingRegulationCount + 2;

  bool isShootoutInning(int? n) => supportsShootout && n == shootoutInning;

  /// Noun used in captions: period / quarter / half / inning.
  String get timingUnitNoun {
    switch (sport.toLowerCase()) {
      case 'hockey':
        return 'period';
      case 'basketball':
      case 'wnba':
      case 'football':
        return 'quarter';
      case 'soccer':
        return 'half';
      case 'baseball':
      default:
        return 'inning';
    }
  }

  /// Strip title (basketball offers halves + quarters).
  String get timingUnitTitle {
    switch (sport.toLowerCase()) {
      case 'basketball':
      case 'wnba':
        return 'Half/Quarter';
      case 'hockey':
        return 'Period';
      case 'football':
        return 'QTR';
      case 'soccer':
        return 'Half';
      case 'baseball':
      default:
        return 'Inning';
    }
  }

  /// Compact track label for mobile/remote (reflects basketball half vs quarter).
  String get timingTrackLabel {
    if (supportsTimingHalves) {
      return timingByQuarter ? 'QTR' : 'HALF';
    }
    return timingUnitTitle;
  }

  /// Extra-time chip label (OT / ET / X).
  String get timingExtraLabel {
    switch (sport.toLowerCase()) {
      case 'soccer':
        return 'ET';
      case 'baseball':
        return 'X';
      default:
        return 'OT';
    }
  }

  bool get supportsTimingHalves {
    final s = sport.toLowerCase();
    return s == 'basketball' || s == 'wnba';
  }

  /// Chip / stepper label (e.g. "2nd", "OT", "ET", "10th", "1H").
  String get inningLabel {
    if (timingHalf == '1H' || timingHalf == '2H') return timingHalf!;
    final max = timingRegulationCount;
    final s = sport.toLowerCase();
    if (isShootoutInning(inning)) return 'SO';
    if (inning > max) {
      switch (s) {
        case 'soccer':
          return 'ET';
        case 'baseball':
          return _ordinal(inning);
        default:
          return 'OT';
      }
    }
    if (s == 'soccer') {
      return inning == 1 ? '1H' : '2H';
    }
    if (s == 'basketball' || s == 'wnba') {
      return 'Q$inning';
    }
    return _ordinal(inning);
  }

  /// Caption clause for the current timing selection (matches classic wording).
  ///
  /// Pre always writes "before the game" into the caption body — including when
  /// the wire style also has an "in their … game" free-text identifier. Folding
  /// Pre into that identifier ("ahead of their …") hid timing on Imagn/AP
  /// (no free-text slot) and did not match the Pre control's expected wording.
  String get timingCaptionClause {
    String phrase;
    if (preGame) {
      phrase = 'before the game';
    } else if (postGame) {
      phrase = 'after the game';
    } else if (timingHalf == '1H') {
      phrase = 'during the first half';
    } else if (timingHalf == '2H') {
      phrase = 'during the second half';
    } else {
      final max = timingRegulationCount;
      final s = sport.toLowerCase();
      if (isShootoutInning(inning)) {
        phrase = 'during the shootout';
      } else if (inning > max && s != 'baseball') {
        switch (s) {
          case 'soccer':
            phrase = 'during extra time';
            break;
          default:
            phrase = 'during overtime';
            break;
        }
      } else {
        switch (s) {
          case 'hockey':
            phrase = 'during the ${_ordinalWord(inning)} period';
            break;
          case 'basketball':
          case 'wnba':
            phrase = 'during the ${_ordinalWord(inning)} quarter';
            break;
          case 'soccer':
            phrase = inning == 1
                ? 'during the first half'
                : 'during the second half';
            break;
          case 'baseball':
          default:
            phrase = 'during the ${_ordinalWord(inning)} inning';
            break;
        }
      }
    }
    if (phrase.isEmpty) return phrase;
    // No period picked: no time of game in the caption.
    if (!preGame && !postGame && !timingPicked) return '';
    return captionTemplate.timingPhraseCaps ? phrase.toUpperCase() : phrase;
  }

  /// Chip-mode leading text (used when the full style caption isn't ready yet).
  String get captionLeading {
    final team = _captionSubjectIsHome ? homeTeam : awayTeam;
    return '$team ';
  }

  String get captionTrailing {
    final venueText = _metaFirst(CaptionFormulaRenderer.stadiumMetadataKeys) ??
        (venue.trim().isNotEmpty ? venue.trim() : '');
    final venueBit = venueText.isEmpty ? '' : ' at $venueText';
    if (!hasOpponentTeam) {
      return ' $timingCaptionClause$venueBit.'.replaceAll(RegExp(r'\s+'), ' ');
    }
    // Named players from both teams already imply the matchup.
    if (preGame && opposingPlayers.isNotEmpty) {
      return ' before the game$venueBit.';
    }
    if (postGame && opposingPlayers.isNotEmpty) {
      return ' after the game$venueBit.';
    }
    final subjectIsHome = _captionSubjectIsHome;
    final opp = subjectIsHome ? awayTeam : homeTeam;
    if (preGame) {
      return ' ${CaptionV2CaptionDomain.preGameOpponentJoiner} the $opp$venueBit.';
    }
    if (postGame) {
      return ' ${CaptionV2CaptionDomain.postGameOpponentJoiner} the $opp$venueBit.';
    }
    return ' against the $opp $timingCaptionClause$venueBit.';
  }

  /// Earliest EXIF/capture day among loaded folder files (layout / roster date).
  DateTime? earliestFolderCaptureDate() {
    DateTime? earliest;
    for (final captured in captureByPath.values) {
      if (earliest == null || captured.isBefore(earliest)) earliest = captured;
    }
    return earliest;
  }

  /// Location / venue / byline resolved the same way as [buildCaptionSentence].
  ///
  /// Date preference: focused file capture → IPTC/EXIF on that file → earliest
  /// folder capture → now.
  GameInfo currentGameInfoForCaption() {
    final path = currentPath;
    final capture = path == null ? null : captureByPath[path];
    final gameDate = capture ??
        _parseExifDate(_metaFirst(const [
              'DateTimeOriginal',
              'CreateDate',
              'ModifyDate',
            ]) ??
            '') ??
        earliestFolderCaptureDate() ??
        DateTime.now();

    final gameCity = city.trim().isNotEmpty
        ? city
        : (_metaFirst(const ['IPTC:City', 'City', 'XMP:City']) ?? '');
    final gameRegion = region.trim().isNotEmpty
        ? region
        : (_metaFirst(const [
              'IPTC:ProvinceState',
              'Province-State',
              'ProvinceState',
              'XMP:State',
            ]) ??
            '');
    final gameCountry = country.trim().isNotEmpty
        ? country
        : (_metaFirst(const [
              'IPTC:CountryPrimaryLocationName',
              'CountryPrimaryLocationName',
              'Country',
              'XMP:Country',
            ]) ??
            '');
    final gameCountryCode = countryCode.trim().isNotEmpty
        ? countryCode
        : (_metaFirst(const [
              'IPTC:CountryPrimaryLocationCode',
              'CountryPrimaryLocationCode',
              'CountryCode',
            ]) ??
            '');
    // IPTC Location / SubLocation wins over the session venue field (often
    // filled from the league API stadium name).
    final gameVenue = _metaFirst(CaptionFormulaRenderer.stadiumMetadataKeys) ??
        (venue.trim().isNotEmpty ? venue.trim() : '');

    return GameInfo(
      gameDate: gameDate,
      city: gameCity,
      region: gameRegion,
      country: gameCountry,
      countryCode: gameCountryCode,
      venue: gameVenue,
      photographerName: photographerName,
      agencyName: agencyName,
      iptcMetadata: currentIptcMeta,
    );
  }

  /// Getty USA vs International structure for the current game territory.
  CaptionTemplate captionTemplateForGame(GameInfo game) {
    final catalog = _captionStyleCatalog;
    if (catalog == null) return captionTemplate;
    return catalog.resolveGettyForGame(
      active: captionTemplate,
      game: game,
      activeToken: _activeCaptionStyleToken,
    );
  }

  /// IPTC fields the active caption style needs that are still empty.
  List<String> get missingCaptionIptcLabels {
    final game = currentGameInfoForCaption();
    return CaptionFormulaRenderer.missingCaptionIptcLabels(
      template: captionTemplateForGame(game),
      game: game,
    );
  }

  /// Player + action body that feeds [CaptionFormulaRenderer] (no location/credit).
  ///
  /// Builds as soon as a player is selected (even before a verb), so the
  /// configured caption style can still wrap date / venue / byline around a
  /// partial body — matching V1.
  ///
  /// Freeform (pill on): lead + matchup clause. Never auto-opens Freeform.
  String buildCaptionBody() {
    final connectorCustom = _connectorCustomActive;
    if (connectorCustom != null) return connectorCustom;
    if (freeformMode && !hasCaptionSubject) {
      if (freeformFrozen && manualCaptionOverride != null) {
        return manualCaptionOverride!.trim();
      }
      return _freeformCaptionBody();
    }
    if (!hasCaptionSubject) {
      return '';
    }
    final lead = hasTeamPlayersSubject
        ? _teamPlayersLead(captionTemplate)
        : _playerLead(captionTemplate);
    // Verb Index ghost: preview the focused match / burst memory in the caption.
    // Never let that ghost replace an active pin — pin is the armed verb.
    final ghost = _verbIndexResolve(verbGhostPreview);
    final pinHolds = pinnedVerb != null &&
        selectedVerb != null &&
        selectedVerb == pinnedVerb;
    // Burst memory only fills an empty verb: once you pick one (Firebar,
    // click), the remembered verb must not write over it. A Verb Index
    // hover still previews over the selection.
    final burstGhost = ghost != null &&
        burstMemoryVerb != null &&
        _verbIndexResolve(burstMemoryVerb)?.key == ghost.key;
    // No Verb Index on screen: nothing is being previewed, so a picked verb
    // always wins (Firebar follows the same rules as a clicked caption).
    final staleGhost = verbIndexPanelsShown == 0;
    final usingGhost = ghost != null &&
        !pinHolds &&
        (selectedVerb == null ||
            (selectedVerb != ghost.key && !burstGhost && !staleGhost)) &&
        customVerbPhrase.trim().isEmpty;
    late final String raw;
    if (!hasVerbSelection && !usingGhost) {
      raw = '$lead ${_incompleteContextPhrase()}'
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    } else if (customVerbPhrase.trim().isNotEmpty) {
      raw = '$lead ${_customActionPhrase()}'
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    } else if (usingGhost) {
      final saved = selectedVerb;
      selectedVerb = ghost.key;
      final action = _actionPhrase();
      selectedVerb = saved;
      raw = '$lead $action'.replaceAll(RegExp(r'\s+'), ' ').trim();
    } else {
      final action = _actionPhrase();
      raw = '$lead $action'.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    // e.g. "head coach Jim Hiller …" → "Head coach Jim Hiller …"
    return _capitalizeSentenceStart(raw);
  }

  /// Matchup timing clause naming both clubs (visitor first).
  String freeformMatchupClause() {
    return CaptionV2CaptionDomain.betweenTeamsTimingClause(
      timingPhrase: timingCaptionClause,
      awayTeam: awayTeam,
      homeTeam: homeTeam,
    ).trim();
  }

  /// Strip trailing spaces/punctuation from the freeform lead before joining.
  static String _stripLeadTrailing(String lead) {
    return lead.trimRight().replaceFirst(RegExp(r'[\s.,;:!?]+$'), '').trim();
  }

  /// Freeform body: lead + live matchup clause (not frozen).
  /// Keeps the lead's casing as typed — no forced sentence capital.
  String _freeformCaptionBody({String? leadOverride}) {
    final rawLead = (leadOverride ?? freeformLead).trim();
    final lead = _stripLeadTrailing(rawLead);
    final clause = freeformMatchupClause();
    if (lead.isNotEmpty) {
      if (clause.isEmpty) return lead;
      return '$lead $clause'.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    // Empty lead — body is just the clause; UI paints the placeholder.
    return clause;
  }

  /// Period token written to XMP-flofile:CaptionPeriod.
  String freeformPeriodToken() {
    if (preGame) return 'pre';
    if (postGame) return 'post';
    if (timingHalf == '1H') return '1H';
    if (timingHalf == '2H') return '2H';
    final max = timingRegulationCount;
    final s = sport.toLowerCase();
    if (isShootoutInning(inning)) return 'so';
    if (inning > max && s != 'baseball') {
      if (s == 'soccer') return 'et';
      return 'ot';
    }
    return '$inning';
  }

  void _applyFreeformPeriodToken(String token) {
    final t = token.trim().toLowerCase();
    if (t.isEmpty) return;
    if (t == 'pre') {
      setPre(true);
      return;
    }
    if (t == 'post') {
      setPost(true);
      return;
    }
    if (t == '1h') {
      setTimingHalf('1H');
      return;
    }
    if (t == '2h') {
      setTimingHalf('2H');
      return;
    }
    if (t == 'ot' || t == 'et' || t == 'so') {
      setPre(false);
      setPost(false);
      inning = t == 'so' && supportsShootout
          ? shootoutInning
          : timingRegulationCount + 1;
      timingHalf = null;
      timingPicked = true;
      notifyListeners();
      return;
    }
    final n = int.tryParse(t);
    if (n != null && n > 0) {
      setInning(n);
    }
  }

  /// Uppercase the first letter when a lowercase title opens the sentence.
  static String _capitalizeSentenceStart(String text) {
    if (text.isEmpty) return text;
    final i = text.indexOf(RegExp(r'[A-Za-z]'));
    if (i < 0) return text;
    final ch = text[i];
    if (ch != ch.toLowerCase()) return text;
    return '${text.substring(0, i)}${ch.toUpperCase()}${text.substring(i + 1)}';
  }

  /// Full caption using the user's saved caption style (Getty / Imagn / …).
  String buildCaptionSentence() {
    final manual = manualCaptionOverride;
    if (manual != null) return manual;
    var body = buildCaptionBody();
    if (body.isEmpty) {
      // No players yet — keep a light chip-friendly preview only.
      final parts = <String>[
        captionLeading.trim(),
        if (hasVerbSelection) verbChipLabel,
        if (rbi > 0) rbiChipLabel,
        if (baseChipLabel.isNotEmpty) baseChipLabel,
        captionTrailing.trim(),
      ];
      return parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    final game = currentGameInfoForCaption();
    final territoryTemplate = captionTemplateForGame(game);

    final editorsNoteText = resolvedGettyEditorsNoteText;
    final gettyWire = territoryTemplate.wireStyle == WireStyle.getty ||
        territoryTemplate.wireStyle == WireStyle.gettyInternational;
    if (gettyWire && editorsNoteText != null) {
      body = '$editorsNoteText $body';
    }

    final agency = _sampleAgencyFor(territoryTemplate);

    CaptionSessionContext.update(
      captionBody: body,
      gameInfo: game,
      previewPlayers: [
        for (final row in selectedPlayers)
          CaptionPreviewPlayer(
            row.isHome ? homeTeam : awayTeam,
            row.player.position ?? '',
            row.player.fullName,
            int.tryParse(row.player.jerseyNumber ?? '') ?? 0,
            row.isHome ? awayTeam : homeTeam,
          ),
      ],
      previewActions: [
        if (hasVerbSelection) _previewActionClause(),
      ],
    );

    var caption = CaptionFormulaRenderer.render(
      template: territoryTemplate,
      game: game,
      sampleAgency: agency,
      captionOverride: body,
      sport: sport,
      applyGettyNoteVariant: true,
      gettyNbaeNote: GettyNoteVariant.applies(
        enabled: gettyNoteIsNbae,
        wire: territoryTemplate.wireStyle,
        sport: sport,
      ),
    );
    if (territoryTemplate.removeDiacritics) {
      caption = CaptionTextNormalize.stripDiacritics(caption);
    }
    return caption;
  }

  static CreditSampleAgency _sampleAgencyFor(CaptionTemplate template) {
    switch (template.wireStyle) {
      case WireStyle.imagn:
        return CreditSampleAgency.imagn;
      case WireStyle.ap:
      case WireStyle.cp:
        return CreditSampleAgency.ap;
      case WireStyle.getty:
      case WireStyle.gettyInternational:
      case WireStyle.custom:
        return CreditSampleAgency.gettyImages;
    }
  }

  /// The current caption template's fixed text around its live slot, for
  /// drawing the dateline / venue / credit quieter than the live sentence.
  /// Works for any template (wire presets and custom Structure formulas).
  CaptionFrame? captionFrame() {
    try {
      final game = currentGameInfoForCaption();
      final template = captionTemplateForGame(game);
      return CaptionFrame.of(
        template: template,
        game: game,
        sampleAgency: _sampleAgencyFor(template),
        sport: sport,
        gettyNbaeNote: GettyNoteVariant.applies(
          enabled: gettyNoteIsNbae,
          wire: template.wireStyle,
          sport: sport,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// Opponent + timing clause used when players are selected but no verb yet.
  /// Venue / date / byline stay in the caption style renderer.
  String _incompleteContextPhrase() {
    if (!hasOpponentTeam) {
      if (preGame) return 'before the game';
      if (postGame) return 'after the game';
      return timingCaptionClause;
    }
    // Both teams' players selected: names imply the matchup — no against.
    if (preGame && opposingPlayers.isNotEmpty) {
      return 'before the game';
    }
    if (postGame && opposingPlayers.isNotEmpty) {
      return 'after the game';
    }
    final subjectIsHome = _captionSubjectIsHome;
    final opponentTeam = subjectIsHome ? awayTeam : homeTeam;
    final target = opposingPlayers.isEmpty
        ? 'the ${opponentTeam.trim()}'
        : _formatPlayersWithTeam(opposingPlayers, captionTemplate);

    if (preGame) {
      return '${CaptionV2CaptionDomain.preGameOpponentJoiner} $target';
    }
    if (postGame) {
      return '${CaptionV2CaptionDomain.postGameOpponentJoiner} $target';
    }
    return 'against $target $timingCaptionClause';
  }

  bool get hasCompleteCaption =>
      (hasCaptionSubject && hasVerbSelection) ||
      (freeformMode && hasFreeformUserContent);

  Map<String, String> captionValues() {
    final caption = buildCaptionSentence();
    final values = <String, String>{
      'IPTC:Caption-Abstract': caption,
      'Caption-Abstract': caption,
      'IPTC:Description': caption,
      'Description': caption,
      'XMP:Description': caption,
      // Photo Mechanic's caption field also lives in EXIF ImageDescription.
      'EXIF:ImageDescription': caption,
      'IPTC:Headline': headline,
      'Headline': headline,
      'XMP:Headline': headline,
    };
    // Keyword mode off → leave Keywords / Subject on the file alone (do not
    // clear or rewrite). When on, always include the keys so empty can clear.
    // Mobile has no Keywords editor — never stamp/clear Keywords on caption
    // save (template apply can still write them when the preset has values).
    if (showKeywordsField && !FloFileStorage.isMobilePlatform) {
      values['IPTC:Keywords'] = keywords;
      values['Keywords'] = keywords;
      values['XMP:Subject'] = keywords;
      values['XMP-dc:Subject'] = keywords;
    }
    // When Write to IPTC Personality is off, leave the file tag alone
    // (do not re-stamp Photo Mechanic placeholders). When on, always include
    // the key so an empty value can clear the tag on save.
    // Write ONE Getty tag only — bare Personality / XMP:Personality are
    // aliases for the same bag and would create duplicate rdf:li entries.
    if (showPersonalityField) {
      values['XMP-getty:Personality'] = _normalizeGettyPersonality(personality);
    }
    return values;
  }

  String _playerLead(CaptionTemplate template) {
    final rows = subjectPlayers.isEmpty
        ? [RosterHit(player: selectedPlayer!, isHome: selectedIsHome)]
        : subjectPlayers;
    // With-teammates verbs: first pick is the subject; later same-team picks
    // are named in a trailing "with …" clause.
    final leadRows =
        _verbUsesLeadWithTeammates(selectedVerb) ? [rows.first] : rows;
    var teamName = leadRows.first.isHome ? homeTeam : awayTeam;
    if (template.removeDiacritics) {
      teamName = CaptionTextNormalize.stripDiacritics(teamName);
    }
    final allStaff = leadRows.every((r) => StaffLine.isStaffPlayer(r.player));
    if (allStaff) {
      final subjectLead =
          _formatStaffRowsWithTeam(leadRows, template, teamName);
      if ((preGame || postGame) && opposingPlayers.isNotEmpty) {
        final oppLead = _formatPlayersWithTeam(opposingPlayers, template);
        if (oppLead.isNotEmpty) return '$subjectLead and $oppLead';
      }
      return subjectLead;
    }
    final playerLabels = leadRows.map((row) {
      return _captionFragmentForRosterHit(row, template);
    }).toList();
    // Teammates chip: fold into the lead like another named pick
    // ("Matthews #34 and teammates of the Leafs"), not a trailing clause —
    // except Celebrates-a-Goal-style verbs, which keep "with …".
    final foldTeammatesIntoLead =
        _captionIncludesTeammates && !_verbUsesLeadWithTeammates(selectedVerb);
    if (foldTeammatesIntoLead) {
      playerLabels.add('teammates');
    }
    final playersText = _joinNames(playerLabels);
    final subjectLead = switch (template.captionTeamOrder) {
      CaptionTeamOrder.teamAfter => '$playersText of the $teamName',
      CaptionTeamOrder.teamBefore => '$teamName $playersText',
    };
    // Pre/Post + opposing player(s): name both sides in the lead so the
    // matchup is clear without an "against …" joiner after the action.
    if ((preGame || postGame) && opposingPlayers.isNotEmpty) {
      final oppLead = _formatPlayersWithTeam(opposingPlayers, template);
      if (oppLead.isNotEmpty) return '$subjectLead and $oppLead';
    }
    return subjectLead;
  }

  /// Players / Teammates always read "Toronto Maple Leafs players" (team
  /// name first). Named athletes still follow [CaptionTemplate.captionTeamOrder].
  /// First-clicked side is the lead; second-clicked side joins for Pre/Post.
  String _teamPlayersLead(CaptionTemplate template) {
    final subjectLead = _teamGroupPhrase(
      template: template,
      isHome: teamPlayersIsHome!,
      kind: teamSubjectKind,
    );
    final opp = opposingTeamPlayersIsHome;
    if (opp == null) return subjectLead;
    // Pre/Post + both sides: name both groups in the lead (click order).
    if (preGame || postGame) {
      final oppLead = _teamGroupPhrase(
        template: template,
        isHome: opp,
        kind: opposingTeamSubjectKind,
      );
      return '$subjectLead and $oppLead';
    }
    return subjectLead;
  }

  String _teamGroupPhrase({
    required CaptionTemplate template,
    required bool isHome,
    required TeamSubjectKind kind,
  }) {
    var teamName = teamNameLabel(isHome: isHome);
    if (template.removeDiacritics) {
      teamName = CaptionTextNormalize.stripDiacritics(teamName);
    }
    return switch (kind) {
      TeamSubjectKind.players => '$teamName players',
      TeamSubjectKind.teammates => '$teamName teammates',
      TeamSubjectKind.name => teamName,
    };
  }

  /// Verbs where the first same-team pick is the action subject and later
  /// same-team picks are named in a trailing "with …" clause.
  bool _verbUsesLeadWithTeammates(String? verb) {
    if (verb == null || verb.trim().isEmpty) return false;
    if (_connectorLeadWith.contains(currentPath)) return true;
    return verbDefinition(verb)?.withTeammates ?? verb == 'Celebrates a Goal';
  }

  /// Action text for layout previews: the verb's written wording, not its title.
  String _previewActionClause() {
    if (customVerbPhrase.trim().isNotEmpty) return _customActionPhrase();
    if (selectedVerb != null) return _actionPhrase();
    return '';
  }

  String _actionPhrase() {
    final verb = selectedVerb!;
    final definition = verbDefinition(verb);
    final subjects = subjectPlayers;
    final subjectIsHome = _captionSubjectIsHome;
    final opponentTeam = subjectIsHome ? awayTeam : homeTeam;
    final withTeammates = _verbUsesLeadWithTeammates(verb);
    final genericTeammates = _captionIncludesTeammates;
    // The Players / Teammates buttons stand in for two or more athletes.
    // Named pick + Teammates chip also reads as plural in the lead.
    // Pre/Post with an opposing pick names both sides in the lead ("A … and
    // B …"), so the verb agrees with both.
    final bothSidesLead = (preGame || postGame) && opposingPlayers.isNotEmpty;
    final plural = _playersButtonIsGroup || bothSidesLead
        ? true
        : (withTeammates ? false : (subjects.length > 1 || genericTeammates));
    // Live captioning uses classic RBI / celebration controls. Authored
    // modifier phrases are edited in Admin → Verb authoring only for now.
    var action = CaptionV2CaptionDomain.actionCore(
      verb: verb,
      sport: sport,
      plural: plural,
      rbi: rbi,
      base: selectedBase,
      singularPhrase: definition?.singularPhrase,
      pluralPhrase: definition?.pluralPhrase,
      subOptions: definition?.subOptions,
    );
    action = _withCelebrationType(
      verb: verb,
      action: action,
      type: celebrationType,
      plural: plural,
      subOptions: definition?.subOptions,
    );

    // Celebrates-a-Goal-style: later picks / Teammates stay in a trailing
    // clause. Connector is [teammateJoiner] (default "with"; Passes uses "to").
    // Other verbs already folded Teammates into the lead.
    final mateJoiner = (definition?.teammateJoiner.trim().isNotEmpty == true)
        ? definition!.teammateJoiner.trim()
        : 'with';
    // Passes-style: joiner "to" (or any non-"with") targets a teammate.
    // No recipient → fall back to "against the [other team]"; with recipient
    // → skip the opposing-club clause.
    final isTeammateTargetVerb =
        withTeammates && mateJoiner.toLowerCase() != 'with';
    var hasTeammateRecipient = false;
    if (withTeammates && !_playersButtonIsGroup && subjects.length > 1) {
      final teammates = subjects.skip(1).toList(growable: false);
      // "to Pascal Siakam #43 of the Raptors" keeps team; "with Pascal" does not.
      var names = mateJoiner == 'with'
          ? _formatPlayerNamesOnly(teammates, captionTemplate)
          : _formatPlayersWithTeam(teammates, captionTemplate);
      if (genericTeammates && names.isNotEmpty) {
        names = '$names and teammates';
      }
      if (names.isNotEmpty) {
        action = '$action $mateJoiner $names';
        hasTeammateRecipient = true;
      } else if (genericTeammates) {
        action = '$action $mateJoiner teammates';
        hasTeammateRecipient = true;
      }
    } else if (withTeammates &&
        genericTeammates &&
        !_playersButtonIsGroup &&
        subjects.length <= 1) {
      action = '$action $mateJoiner teammates';
      hasTeammateRecipient = true;
    }

    final namedOpponents = _namedOpponentsForCaption();
    final hasNamedOpposingPlayers = namedOpponents.isNotEmpty;
    final wantsOpponent = definition?.wantsOpponent ?? true;
    final forceAgainstFallback =
        isTeammateTargetVerb && !hasTeammateRecipient && hasOpponentTeam;
    // Only Passes-style recipient verbs drop the opposing-club clause.
    // Celebrates a Goal keeps "with teammates" AND "against the other team".
    // A picked opposing player is named even when no opposing club is set.
    final includeOpponent = (hasOpponentTeam || hasNamedOpposingPlayers) &&
        !(isTeammateTargetVerb && hasTeammateRecipient) &&
        (wantsOpponent || hasNamedOpposingPlayers || forceAgainstFallback);
    final opponentName = hasOpponentTeam ? opponentTeam.trim() : '';
    final opponentTarget = hasNamedOpposingPlayers
        ? namedOpponents
        : (opponentName.isEmpty ? '' : 'the $opponentName');
    final isPostGameOutcome =
        verb == 'Post Game Win' || verb == 'Post Game Loss';
    // "their team" is an opposing-club stand-in for normal verbs. Post Game
    // Win/Loss keep that wording as authored English ("…after their team won")
    // and name the other club with the opponent joiner instead.
    if ((wantsOpponent || forceAgainstFallback) && !isPostGameOutcome) {
      action = CaptionV2CaptionDomain.fillTheirTeam(action, opponentTarget);
    }
    // Pre/Post + players from both teams: names are in the lead; skip against.
    final skipOpponentJoiner = (preGame || postGame) && hasNamedOpposingPlayers;
    if (includeOpponent && opponentTarget.isNotEmpty && !skipOpponentJoiner) {
      final lower = action.toLowerCase();
      final alreadyNamed = hasNamedOpposingPlayers &&
          lower.contains(namedOpponents.toLowerCase());
      final alreadyTeam = !hasNamedOpposingPlayers &&
          opponentName.isNotEmpty &&
          lower.contains(opponentName.toLowerCase());
      if (!alreadyNamed && !alreadyTeam) {
        // Passes-style no-recipient fallback uses "against" when the stored
        // opponent joiner was left blank (omitAgainst / empty).
        final storedJoiner = (definition?.opponentJoiner ?? '').trim();
        final joiner = forceAgainstFallback
            ? (storedJoiner.isEmpty ? 'against' : storedJoiner)
            : (definition?.opponentJoiner ?? 'against').trim();
        final omitAgainst = forceAgainstFallback
            ? false
            : (definition?.omitAgainst ?? joiner.isEmpty);
        // Post Game Win/Loss already carry outcome timing in the verb phrase;
        // keep the authored joiner (usually "against") instead of folding in
        // the Pre/Post "before/after playing against" connector.
        action = CaptionV2CaptionDomain.withOpponent(
          verb: verb,
          action: action,
          opponentTeam: opponentName,
          opposingPlayers: hasNamedOpposingPlayers ? namedOpponents : null,
          omitAgainst: omitAgainst,
          opponentJoiner: joiner,
          preGame: isPostGameOutcome
              ? false
              : CaptionV2CaptionDomain.usePreGameOpponentJoiner(
                  preGame: preGame,
                  hasNamedOpposingPlayers: hasNamedOpposingPlayers,
                ),
          postGame: isPostGameOutcome
              ? false
              : CaptionV2CaptionDomain.usePostGameOpponentJoiner(
                  postGame: postGame,
                  hasNamedOpposingPlayers: hasNamedOpposingPlayers,
                ),
        );
      }
    }

    if (verb == 'Post Game Win' || verb == 'Post Game Loss') {
      // Authored phrase owns the wording (e.g. "celebrates after their team
      // won") — do not append a second timing clause.
      return action;
    }
    if (preGame) {
      // Team-only Pre already folded timing into "before playing against …".
      final lower = action.toLowerCase();
      if (lower.contains('before the game') ||
          lower.contains('before playing')) {
        return action;
      }
      return '$action before the game';
    }
    if (postGame) {
      // Team-only Post already folded timing into "after playing against …".
      final lower = action.toLowerCase();
      if (lower.contains('after the game') || lower.contains('after playing')) {
        return action;
      }
      return '$action after the game';
    }
    return '$action $timingCaptionClause'.trim();
  }

  String _customActionPhrase() {
    var action = customVerbPhrase.trim();
    // Teammates already sits in the lead like a named pick for custom verbs.
    final subjectIsHome = _captionSubjectIsHome;
    final namedOpponents = _namedOpponentsForCaption();
    final hasNamedOpposingPlayers = namedOpponents.isNotEmpty;
    final opponentName =
        hasOpponentTeam ? (subjectIsHome ? awayTeam : homeTeam).trim() : '';
    final opponentTarget = hasNamedOpposingPlayers
        ? namedOpponents
        : (opponentName.isEmpty ? '' : 'the $opponentName');
    // "leave the ice after their team won" keeps "their team" as English
    // (subjects' club), same as Post Game Win. Incomplete stand-ins like
    // "celebrate after their team" still fill with the opposing club.
    final keepsTheirTeam =
        CaptionV2CaptionDomain.keepsAuthoredTheirTeam(action);
    if (!keepsTheirTeam) {
      action = CaptionV2CaptionDomain.fillTheirTeam(action, opponentTarget);
    }
    final skipOpponentJoiner = (preGame || postGame) && hasNamedOpposingPlayers;
    if (opponentTarget.isNotEmpty && !skipOpponentJoiner) {
      final lower = action.toLowerCase();
      final alreadyNamed = hasNamedOpposingPlayers &&
          lower.contains(namedOpponents.toLowerCase());
      final alreadyTeam = !hasNamedOpposingPlayers &&
          opponentName.isNotEmpty &&
          lower.contains(opponentName.toLowerCase());
      if (!alreadyNamed && !alreadyTeam) {
        final alreadyJoined =
            lower.contains(' against ') || lower.contains(' playing ');
        // Outcome customs already have timing ("after their team won") —
        // name the other club with plain "against", not "after the game against".
        action = alreadyJoined
            ? '$action ${hasNamedOpposingPlayers ? namedOpponents : 'the $opponentName'}'
            : CaptionV2CaptionDomain.withOpponent(
                verb: action,
                action: action,
                opponentTeam: opponentName,
                opposingPlayers:
                    hasNamedOpposingPlayers ? namedOpponents : null,
                preGame: keepsTheirTeam
                    ? false
                    : CaptionV2CaptionDomain.usePreGameOpponentJoiner(
                        preGame: preGame,
                        hasNamedOpposingPlayers: hasNamedOpposingPlayers,
                      ),
                postGame: keepsTheirTeam
                    ? false
                    : CaptionV2CaptionDomain.usePostGameOpponentJoiner(
                        postGame: postGame,
                        hasNamedOpposingPlayers: hasNamedOpposingPlayers,
                      ),
              );
      }
    }
    // Authored outcome / timing in the custom phrase owns the clause.
    if (CaptionV2CaptionDomain.ownsGameTiming(action)) {
      return action;
    }
    if (preGame) {
      // Team-only Pre already folded timing into "before playing against …".
      final lower = action.toLowerCase();
      if (lower.contains('before the game') ||
          lower.contains('before playing')) {
        return action;
      }
      return '$action before the game';
    }
    if (postGame) {
      // Team-only Post already folded timing into "after playing against …".
      final lower = action.toLowerCase();
      if (lower.contains('after the game') || lower.contains('after playing')) {
        return action;
      }
      return '$action after the game';
    }
    return '$action $timingCaptionClause'.trim();
  }

  String _withCelebrationType({
    required String verb,
    required String action,
    required String? type,
    required bool plural,
    required VerbSubOptions? subOptions,
  }) {
    final selected = type?.trim();
    if (selected == null || selected.isEmpty) return action;
    final options =
        subOptions ?? VerbSubOptions.defaultsFor(verb, sport: sport);
    final isReaction = options.reactionPhraseList.any(
          (phrase) => phrase.toLowerCase() == selected.toLowerCase(),
        ) ||
        selected.toLowerCase() == 'celebration';

    if (VerbSubOptions.isHitVerb(verb) || isReaction) {
      var reaction = selected.toLowerCase();
      if (reaction == 'celebration') {
        reaction = options.primaryReactionPhrase;
      }
      if (plural) {
        reaction = VerbCaptionWording.inferPluralFromSingular(reaction);
      }
      if (!VerbSubOptions.isHitVerb(verb)) {
        // Celebration verb + reaction phrase: lead with the reaction.
        return reaction;
      }
      final hit = RegExp(r'^hits? a ', caseSensitive: false);
      if (hit.hasMatch(action)) {
        return '$reaction after hitting a ${action.replaceFirst(hit, '')}';
      }
      return '$reaction after '
          '${VerbSubOptions.gerundPhraseFromSingular(action)}';
    }
    switch (selected) {
      case 'Scoring':
        return '$action scoring';
      case 'Single':
      case 'Double':
      case 'Triple':
        return '$action after hitting a ${selected.toLowerCase()}';
      case 'Home Run':
        return '$action after hitting a home run';
      case 'Strikeout':
        return '$action after a strikeout';
      case 'Goal':
        return '$action after a goal';
      case 'Win':
        return '$action after a win';
      case 'With Teammates':
        return '$action with teammates';
      default:
        return '$action after ${selected.toLowerCase()}';
    }
  }

  /// Names of selected opposing players, or the other side's Players/Team
  /// group when both docks are armed. First click stays the subject.
  String _namedOpponentsForCaption() {
    final oppSide = opposingTeamPlayersIsHome;
    if (oppSide != null) {
      return _teamGroupPhrase(
        template: captionTemplate,
        isHome: oppSide,
        kind: opposingTeamSubjectKind,
      );
    }
    if (opposingPlayers.isEmpty) return '';
    return _formatPlayersWithTeam(opposingPlayers, captionTemplate);
  }

  String _formatPlayersWithTeam(
    List<RosterHit> rows,
    CaptionTemplate template,
  ) {
    if (rows.isEmpty) return '';
    var team = rows.first.isHome ? homeTeam : awayTeam;
    if (template.removeDiacritics) {
      team = CaptionTextNormalize.stripDiacritics(team);
    }
    if (rows.every((r) => StaffLine.isStaffPlayer(r.player))) {
      return _formatStaffRowsWithTeam(rows, template, team);
    }
    final labels =
        rows.map((row) => _captionFragmentForRosterHit(row, template)).toList();
    final names = _joinNames(labels);
    if (team.trim().isEmpty) return names;
    return '$names of the $team';
  }

  /// Player names only (no team), for "with …" teammate clauses.
  String _formatPlayerNamesOnly(
    List<RosterHit> rows,
    CaptionTemplate template,
  ) {
    if (rows.isEmpty) return '';
    final labels =
        rows.map((row) => _captionFragmentForRosterHit(row, template)).toList();
    return _joinNames(labels);
  }

  String _captionFragmentForRosterHit(
    RosterHit row,
    CaptionTemplate template,
  ) {
    if (StaffLine.isStaffPlayer(row.player)) {
      return _staffCaptionFragment(row.player, template);
    }
    var name = row.player.fullName;
    if (template.removeDiacritics) {
      name = CaptionTextNormalize.stripDiacritics(name);
    }
    final jersey = row.player.jerseyNumber?.trim() ?? '';
    if (jersey.isEmpty) return name;
    return template.numberFormat == NumberFormatStyle.hash
        ? '$name #$jersey'
        : '$name ($jersey)';
  }

  String _staffRolePhrase(Player player) {
    final token = player.displayName.trim();
    final name = player.fullName.trim();
    if (token.length > name.length &&
        token.toLowerCase().startsWith(name.toLowerCase())) {
      final role = token.substring(name.length).trim().toLowerCase();
      if (role.isNotEmpty) return role;
    }
    final pos = player.position?.trim().toLowerCase() ?? '';
    switch (pos) {
      case 'mgr':
        return 'manager';
      case 'hc':
        return 'head coach';
      case 'pic':
        return 'pitching coach';
      case '1bc':
        return 'first base coach';
      case '3bc':
        return 'third base coach';
      default:
        return pos.isNotEmpty ? pos : 'coach';
    }
  }

  /// Always title before name, lowercase role (`head coach Jim Hiller`).
  String _staffCaptionFragment(Player player, CaptionTemplate template) {
    var name = player.fullName.trim();
    if (template.removeDiacritics) {
      name = CaptionTextNormalize.stripDiacritics(name);
    }
    return '${_staffRolePhrase(player)} $name';
  }

  String _formatStaffRowsWithTeam(
    List<RosterHit> rows,
    CaptionTemplate template,
    String team,
  ) {
    final labels =
        rows.map((row) => _staffCaptionFragment(row.player, template)).toList();
    final names = _joinNames(labels);
    if (team.trim().isEmpty) return names;
    // team-after / Getty: `head coach Jim Hiller of the Team`
    // team-before: `Team head coach Jim Hiller`
    return switch (template.captionTeamOrder) {
      CaptionTeamOrder.teamAfter => '$names of the $team',
      CaptionTeamOrder.teamBefore => '$team $names',
    };
  }

  static String _joinNames(List<String> names) {
    if (names.isEmpty) return '';
    if (names.length == 1) return names.first;
    if (names.length == 2) return '${names.first} and ${names.last}';
    return '${names.sublist(0, names.length - 1).join(', ')}, '
        'and ${names.last}';
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> bootstrap() async {
    _prefs = await PreferencesService.getInstance();
    _verbRepository = EffectiveVerbRepository(_prefs!);
    sport = await _prefs!.getCurrentSport();
    // Always open A–Z; usage counts + custom verbOrder still persist.
    verbSortMode = VerbSortMode.alphabetical;
    await _prefs!.saveVerbSortMode(VerbSortMode.alphabetical);
    verbCascadeLimit = await _prefs!.getVerbCascadeLimit();
    verbListAll = await _prefs!.getVerbListAll();
    verbFontStep = (await _prefs!.getVerbFontStep())
        .clamp(verbFontStepMin, verbFontStepMax);
    verbIndexFontSize = await _prefs!.getVerbIndexFontSize();
    verbIndexSortByCategory = (await _prefs!.getVerbIndexSort()) == 'category';
    verbIndexShowSuggestions = await _prefs!.getVerbIndexShowSuggestions();
    verbIndexArrange = await _prefs!.getVerbIndexArrange();
    verbIndexFilterMode = VerbIndexFilterModeStorage.fromStorage(
      await _prefs!.getVerbIndexFilterMode(),
    );
    verbIndexHideOthers = await _prefs!.getVerbIndexHideOthers();
    verbIndexHistoryLimit = await _prefs!.getVerbIndexHistoryLimit();
    verbIndexShowHistory = await _prefs!.getVerbIndexShowHistory();
    verbIndexHistory = await _prefs!.getVerbIndexHistory();
    quickVerbKeys = await _prefs!.getQuickVerbs(sport: sport);
    await _loadWheelCategories();
    _verbUsageCounts = await _prefs!.getVerbUsageCountsForSport(sport);
    await _loadVerbCatalog();
    await _loadFavoritePlayers();
    captionTemplate = await _prefs!.getCaptionTemplate();
    gettyNoteIsNbae = await _prefs!.getGettyNoteIsNbae();
    mlbTimestampEnabled = await _prefs!.getMlbInningFromClockEnabled();
    showKeywordsField = await _prefs!.getShowKeywordsField();
    showPersonalityField = await _prefs!.getShowPersonalityField();
    applyVerbKeywords = await _prefs!.getApplyVerbKeywords();
    applyPlayerNamesToKeywords = await _prefs!.getApplyPlayerNamesToKeywords();
    await reloadApplicationModes();
    await _refreshJerseyOcrEnabled();
    _prefs!.captionFieldVisibilityRevision.addListener(
      _onCaptionFieldVisibilityChanged,
    );
    _prefs!.ftpProfilesRevision.addListener(_onFtpProfilesChanged);
    _prefs!.jerseyOcrRevision.addListener(_onJerseyOcrPreferenceChanged);
    _prefs!.applicationModesRevision.addListener(_onApplicationModesChanged);
    final syncId = await _prefs!.getSyncAccountId();
    mlbTimestampAvailable = MlbInningFeatureGate.isEnabled(syncId);
    final previous = await _prefs!.getLastSavedMetadata();
    previousCaption = previous == null
        ? null
        : CaptionTransferPayload.decode(jsonEncode(previous));
    await _loadCaptionStyleCatalog();
    await _refreshFtpDestination();
    await _loadFtpHistory();
    // Caption history is folder-scoped — loaded in [loadFolder], not here.
    captionHistory.clear();
    CrashReportingService.updateSessionContext(
      league: sport,
      wire: captionTemplate.wireStyle.name,
    );
    await CrashReportingService.syncIptcModeFromPrefs(_prefs!);
    notifyListeners();
  }

  Future<void> _loadCaptionStyleCatalog() async {
    final prefs = _prefs;
    if (prefs == null) return;
    // Always re-read the active template. Bootstrap may have loaded an older
    // copy before the startup Edit/Done path wrote Custom to prefs — without
    // this, Go Time kept the stale in-memory template.
    captionTemplate = await prefs.getCaptionTemplate();
    gettyNoteIsNbae = await prefs.getGettyNoteIsNbae();
    final catalog = await CaptionStyleCatalog.load(prefs, sport: sport);
    _captionStyleCatalog = catalog;
    _activeCaptionStyleToken = catalog.activeToken;

    // Keep the persisted working template. Resolving wire tokens via the catalog
    // returns the wire master and was wiping named-style / custom free-text after
    // Save as… or closing the layout editor. Only re-hydrate from the library
    // entry when that is the active menu selection (so library edits apply).
    if (catalog.activeToken.startsWith('saved:')) {
      captionTemplate = catalog.resolve(
        catalog.activeToken,
        refForCustom: captionTemplate,
      );
    } else {
      // Wire layouts: strip leftover factory league phrases. Named / custom
      // styles keep authored Structure free-text.
      captionTemplate = CaptionTemplate.withSportGameIdentifierDefault(
        captionTemplate,
        sport,
        replaceKnownDefaults: !captionTemplate.isUserAuthoredCaptionStyle,
      );
    }
  }

  Future<void> _loadVerbCatalog() async {
    final repository = _verbRepository;
    if (repository == null) return;
    final token = _verbPreviewToken;
    final catalog = await repository.load(sport);
    if (token != _verbPreviewToken) return;
    _verbCatalog = catalog;
    final prefs = _prefs;
    if (prefs != null) {
      _verbUsageCounts = await prefs.getVerbUsageCountsForSport(sport);
    }
    if (token != _verbPreviewToken) return;
    if (!_verbCatalog.verbsByCategory.containsKey(verbCategory)) {
      verbCategory = _verbCatalog.categoryOrder.isEmpty
          ? null
          : _verbCatalog.categoryOrder.first;
    }
    if (selectedVerb != null && !_verbCatalog.byKey.containsKey(selectedVerb)) {
      selectedVerb = null;
    }
    if (pinnedVerb != null && !_verbCatalog.byKey.containsKey(pinnedVerb)) {
      pinnedVerb = null;
    }
  }

  Future<void> reloadCaptionStyle() async {
    final prefs = _prefs;
    if (prefs == null) return;
    captionTemplate = await prefs.getCaptionTemplate();
    await _loadCaptionStyleCatalog();
    manualCaptionOverride = null;
    notifyListeners();
  }

  Future<void> setCaptionStyle(String token) async {
    final catalog = _captionStyleCatalog;
    final prefs = _prefs;
    if (catalog == null || prefs == null || token == _activeCaptionStyleToken) {
      return;
    }
    captionTemplate = catalog.resolve(token, refForCustom: captionTemplate);
    _activeCaptionStyleToken = token;
    notifyListeners();
    await prefs.saveCaptionTemplate(captionTemplate);
  }

  /// When false, captions omit the inning/period/quarter clause and the timing
  /// bar is greyed out. Persists on the working caption template.
  Future<void> setFtpModeEnabled(bool enabled) async {
    if (enabled == ftpModeEnabled) return;
    ftpModeEnabled = enabled;
    notifyListeners();
    await _prefs?.saveFtpModeEnabled(enabled);
  }

  Future<void> setFileRenamingEnabled(bool enabled) async {
    if (enabled == fileRenamingEnabled) return;
    fileRenamingEnabled = enabled;
    notifyListeners();
    await _prefs?.saveFileRenamingEnabled(enabled);
  }

  /// Prefer [setFirebarEnabled] from UI — [hidden] is the stored preference.
  Future<void> setHideFirebar(bool hidden) async {
    if (hidden == hideFirebar) return;
    hideFirebar = hidden;
    if (hidden && searchOpen) setSearchOpen(false);
    notifyListeners();
    await _prefs?.saveHideFirebar(hidden);
  }

  /// Positive Firebar on/off (inverse of [hideFirebar]).
  Future<void> setFirebarEnabled(bool enabled) => setHideFirebar(!enabled);

  Future<void> setSerialBylinesEnabled(bool enabled) async {
    if (enabled == serialBylinesEnabled) return;
    serialBylinesEnabled = enabled;
    if (!enabled) _releaseSerialBylinesGate();
    notifyListeners();
    await _prefs?.saveSerialNumberBylines(enabled);
  }

  Future<void> setBurstDetectionEnabled(bool enabled) async {
    if (enabled == burstDetectionEnabled) return;
    burstDetectionEnabled = enabled;
    notifyListeners();
    await _prefs?.saveBurstDetectionEnabled(enabled);
  }

  /// Re-read Application mode toggles (FTP / serial / burst / OCR) from prefs.
  Future<void> reloadApplicationModes() async {
    final prefs = _prefs ?? await PreferencesService.getInstance();
    _prefs = prefs;
    ftpModeEnabled = await prefs.getFtpModeEnabled();
    fileRenamingEnabled = await prefs.getFileRenamingEnabled();
    hideFirebar = await prefs.getHideFirebar();
    autoAdvanceTabs = await prefs.getAutoAdvanceTabs();
    serialBylinesEnabled = await prefs.getSerialNumberBylines();
    if (!serialBylinesEnabled) _releaseSerialBylinesGate();
    burstDetectionEnabled = await prefs.getBurstDetectionEnabled();
    photoVerbSuggestionsEnabled =
        kVerbSuggestionsEnabled && await prefs.getPhotoVerbSuggestions();
    _listenForClaudeConnector();
    ClaudeConnectorServer.enabled.value = await prefs.getClaudeConnector();
    await _applyClaudeConnector(ClaudeConnectorServer.enabled.value);
    await _loadAiMode();
    resolutionWarningThreshold = await prefs.getResolutionWarningThreshold();
    await _refreshJerseyOcrEnabled();
    if (currentPath != null) unawaited(_refreshFrameIptc());
    notifyListeners();
  }

  /// Apply startup choices, then load rosters via API and images from folder.
  /// Burst grouping is always detected from capture times in the loaded folder.
  Future<void> applyStartup({
    required String sport,
    required String homeTeam,
    required String awayTeam,
    required String folderPath,
    List<Player>? homeRosterOverride,
    List<Player>? awayRosterOverride,
    bool singleTeamMode = false,
    String venue = '',
    String city = '',
    String region = '',
    String country = '',
    String countryCode = '',
    bool? homeWearsDark,
    bool homeWearsDarkAnswered = false,
    Future<bool> Function(String gameDate, List<OlderRosterTeam> teams)?
        chooseOlderRoster,
  }) async {
    sessionGeneration++;
    ftpSessionId = '${DateTime.now().microsecondsSinceEpoch}';
    ftpSessionStartedAt = DateTime.now();
    _ftpDestinationConfirmedThisSession = false;
    unawaited(NumberSequenceService.instance.resetForNewSession());
    _jerseyOcrPrescanStop = false;
    _jerseyOcrStopSignal = Completer<void>();
    _serialBylinesHandled.clear();
    _serialBylinesPromptDismissed.clear();
    _releaseSerialBylinesGate();
    _scanSerialsOnArrival = false;
    _deferSerialBylinesUi = true;
    this.sport = sport;
    this.homeTeam = homeTeam;
    this.singleTeamMode = singleTeamMode;
    this.awayTeam = singleTeamMode ? '' : awayTeam;
    this.venue = venue;
    this.city = city;
    this.region = region;
    this.country = country;
    this.countryCode = countryCode;
    CrashReportingService.updateSessionContext(
      league: sport,
      wire: captionTemplate.wireStyle.name,
    );
    pinnedVerb = null;
    pinnedPlayer = null;
    customVerbPhrase = '';
    lastCustomVerbPhrase = '';
    customVerbPinned = false;
    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
    sessionTemplateCaption = '';
    taughtBoilerplateLoose.clear();
    captionClassByPath.clear();
    fileCaptionByPath.clear();
    floCaptionMetaByPath.clear();
    openedCaptionPaths.clear();
    externalFileCaptionBaseline = null;
    externalCaptionEdited = false;
    lastCustomPlayerName = '';
    lastCustomPlayerJersey = '';
    captionSelectionStarted = false;
    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    selectedIsHome = true;
    selectedVerb = null;
    celebrationType = null;
    personality = '';
    manualCaptionOverride = null;
    rbi = 0;
    selectedBase = null;
    inning = 1;
    timingPicked = false;
    timingByQuarter = false;
    timingHalf = supportsTimingHalves ? '1H' : null;
    preGame = false;
    postGame = false;
    _recentPicks.clear();
    _homeDarkVotes = 0;
    _resetTeamColors();
    homeWearsDarkOverride = homeWearsDark;
    _homeWearsDarkAnswered = homeWearsDarkAnswered;
    rosterHistoryCanSwitch = false;
    usingGameDateRoster = false;
    _homeRosterPasted = homeRosterOverride != null;
    _awayRosterPasted = singleTeamMode || awayRosterOverride != null;
    _rosterHistoryGameDate = null;
    _rosterHistoryApplied = false;
    // Keep the settings backup off the main thread's back while the
    // loading animation plays (released shortly after the session opens).
    UserPreferencesFirestoreService.holdUploadsFor(
      const Duration(seconds: 30),
    );
    sessionLoading = true;
    sessionLoadingLabel = 'Loading team rosters…';
    sessionReady = false;
    _resetSessionLoadProgress();
    _beginLoadStage(0.0, 0.10);
    notifyListeners();

    _api.setSport(sport);
    await _prefs?.saveCurrentSport(sport);
    await reloadApplicationModes();
    await _loadVerbCatalog();
    quickVerbKeys = await _prefs?.getQuickVerbs(sport: sport) ?? const [];
    await _loadWheelCategories();
    await _loadFavoritePlayers();
    await _loadCaptionStyleCatalog();

    await loadRosters(
      homeOverride: homeRosterOverride,
      awayOverride: singleTeamMode ? const <Player>[] : awayRosterOverride,
    );
    _setLoadStageFraction(1.0);
    sessionLoadingLabel = 'Opening the photo folder…';
    notifyListeners();
    await loadFolder(folderPath);
    await _checkSerialBylinesBeforeSession();

    // loadFolder awaits saved/uploaded marks + preview EXIF before returning.
    // Warm only what the first screen needs; the rest of the strip finishes
    // after open so big folders don't sit on "Preparing session".
    await _refreshJerseyOcrEnabled();
    await _preloadSessionDuringLoad();
    await applyDatedRosterHistory(chooseOlderRoster: chooseOlderRoster);
    await _prescanAllDuringLoad();
    await _aiCaptionDuringLoad();

    UserPreferencesFirestoreService.holdUploadsFor(
      const Duration(seconds: 4),
    );
    _completeSessionLoadProgress();
    sessionLoading = false;
    sessionLoadingLabel = null;
    sessionReady = true;
    notifyListeners();
    // First-wave thumbs + preview already warm; finish the strip / OCR after.
    _schedulePreviewWarmup();
    _scheduleThumbWarmup();
    if (_jerseyOcrPrescanned.length < imagePaths.length) {
      _kickJerseyOcrPrescan();
    }
  }

  /// Every photo's jersey numbers read on the loading screen, four at a
  /// time, so the workspace (and the AI) open with them ready. Stop on the
  /// loading screen opens with what's read; the rest isn't read later.
  Future<void> _prescanAllDuringLoad() async {
    if (!jerseyOcrEnabled || imagePaths.isEmpty || !sessionLoading) return;
    if (_jerseyOcrPrescanStop) return;
    _beginLoadStage(_loadScanStart, 0.99);
    _setSessionLoadingLabel('Reading jersey numbers…');
    // A scan left over from the folder before moves on to this one's photos.
    final running = _jerseyOcrPrescanRun;
    if (running != null) await running;
    if (!sessionLoading ||
        _jerseyOcrPrescanStop ||
        _nextJerseyOcrPrescanPath() == null) {
      return;
    }
    await _runJerseyOcrPrescan();
  }

  /// Where the jersey scan starts on the loading bar. Reading every photo
  /// is the longest part of a load, so it gets the biggest share.
  static const double _loadScanStart = 0.55;

  /// Blocking warm while [sessionLoading] is true — first-wave thumbs, the
  /// current preview, optional jersey pick, and OCR for the opening frame.
  Future<void> _preloadSessionDuringLoad() async {
    if (imagePaths.isEmpty || !sessionLoading) return;
    final generation = sessionGeneration;

    // 1) Enough strip thumbs that the filmstrip isn't all spinners.
    // With the jersey scan on, these make room for it on the bar.
    final scan = jerseyOcrEnabled && !_jerseyOcrPrescanStop;
    _beginLoadStage(0.40, scan ? 0.50 : 0.82);
    await _preloadThumbsDuringLoad(generation);
    if (generation != sessionGeneration || !sessionLoading) return;

    // 2) Current + neighbor main previews. Cap wait so a slow decode can't
    // hang session open (and the Bluetooth remote) forever.
    _beginLoadStage(scan ? 0.50 : 0.82, scan ? 0.53 : 0.92);
    _setSessionLoadingLabel('Getting the first photo ready…');
    final previewGen = ++_previewWarmGeneration;
    try {
      await _warmPreviews(previewGen).timeout(const Duration(seconds: 8));
    } on TimeoutException {
      // Continue opening; background warm keeps going via [_schedulePreviewWarmup].
    }
    _setLoadStageFraction(1.0);
    if (generation != sessionGeneration || !sessionLoading) return;

    // 3) Text recognition for the frame they'll see first. The rest of the
    // folder follows in [_prescanAllDuringLoad].
    if (scan) {
      _beginLoadStage(0.53, _loadScanStart);
      await _prescanJerseyOcrDuringLoad(generation);
      _setLoadStageFraction(1.0);
    } else {
      sessionLoadProgress = math.max(sessionLoadProgress, 0.99);
      sessionLoadStageEnd = 0.99;
      notifyListeners();
    }
  }

  /// Thumbs decoded on the loading screen before the session UI opens.
  /// Remainder continues via [_scheduleThumbWarmup] after [sessionReady].
  static const int _loadThumbBudget = 48;

  Future<void> _preloadThumbsDuringLoad(int generation) async {
    final paths = List<String>.from(imagePaths);
    if (paths.isEmpty) return;
    final index = currentIndex.clamp(0, paths.length - 1);
    final ordered = <String>[
      ...paths.sublist(index),
      ...paths.sublist(0, index),
    ];
    final thumbGen = ++_thumbWarmGeneration;
    final budget =
        ordered.length < _loadThumbBudget ? ordered.length : _loadThumbBudget;
    _setSessionLoadingLabel('Building thumbnails…');
    _setLoadStageFraction(0);

    if (generation != sessionGeneration ||
        thumbGen != _thumbWarmGeneration ||
        !sessionLoading) {
      return;
    }
    await OrientedImageBytes.prefetchAll(
      [
        for (final path in ordered.take(budget))
          OrientedPrefetchJob(
            path: path,
            maxWidth: OrientedImageBytes.thumbMaxWidth,
          ),
      ],
      isCurrent: () =>
          generation == sessionGeneration &&
          thumbGen == _thumbWarmGeneration &&
          sessionLoading,
      onProgress: (done, total) {
        if (generation != sessionGeneration ||
            thumbGen != _thumbWarmGeneration ||
            !sessionLoading) {
          return;
        }
        _setLoadStageFraction(total == 0 ? 1.0 : done / total);
        _setSessionLoadingLabel('Building thumbnails · $done of $total');
      },
    );
  }

  /// One frame on the loading screen. A stuck Vision pass must not hold the
  /// session shut — the background pre-scan picks up anything left unread.
  static const Duration _loadOcrTimeout = Duration(seconds: 12);

  Future<void> _prescanJerseyOcrDuringLoad(int generation) async {
    if (!jerseyOcrEnabled || imagePaths.isEmpty) return;
    if (_jerseyOcrPrescanRunning) return;
    _jerseyOcrPrescanRunning = true;
    final customWords = _ocrCustomWords();
    final sportKey = sport.trim().toLowerCase();
    try {
      if (generation != sessionGeneration ||
          !jerseyOcrEnabled ||
          !sessionLoading ||
          _jerseyOcrPrescanStop) {
        return;
      }
      final path = currentPath;
      if (path == null) return;
      _setSessionLoadingLabel('Reading jersey numbers…');

      int mtimeMs = 0;
      try {
        mtimeMs = (await File(path).lastModified()).millisecondsSinceEpoch;
      } catch (_) {
        return;
      }

      final key = _jerseyOcrCacheKey(
        path: path,
        mtimeMs: mtimeMs,
        roiKey: 'full',
        sportKey: sportKey,
        customWords: customWords,
      );
      if (!_jerseyOcrCache.containsKey(key) &&
          !_jerseyOcrPrescanned.contains(path)) {
        List<JerseyOcrHit> hits;
        try {
          hits = await JerseyOcrChannel.recognize(
            path: path,
            customWords: customWords,
            sport: sportKey,
            prescan: true,
          ).timeout(_loadOcrTimeout);
        } on TimeoutException {
          // Leave it unscanned so the background pass retries it.
          unawaited(JerseyOcrChannel.cancelPrescan());
          return;
        }
        if (generation != sessionGeneration ||
            !jerseyOcrEnabled ||
            _jerseyOcrPrescanStop) {
          return;
        }
        _putJerseyOcrCache(key, hits);
      }
      _jerseyOcrPrescanned.add(path);
      jerseyOcrPrescanDone = _jerseyOcrPrescanned.length;
      jerseyOcrPrescanTotal = imagePaths.length;

      if (generation == sessionGeneration &&
          jerseyOcrEnabled &&
          !_jerseyOcrPrescanStop) {
        await runOcrTestScan(force: false);
      }
    } finally {
      _jerseyOcrPrescanRunning = false;
    }
  }

  /// Apply roster / team-name edits from [showRosterImportDialog] without
  /// restarting the session.
  void applyRosterEdits({
    String? homeTeamName,
    List<Player>? homePlayers,
    String? awayTeamName,
    List<Player>? awayPlayers,
  }) {
    var homeNameChanged = false;
    var awayNameChanged = false;
    if (homePlayers != null) {
      homeRoster = _sortPlayers(homePlayers);
    }
    if (homeTeamName != null && homeTeamName.trim().isNotEmpty) {
      final next = homeTeamName.trim();
      homeNameChanged = next != homeTeam;
      homeTeam = next;
    }

    if (awayPlayers != null) {
      awayRoster = _sortPlayers(awayPlayers);
      singleTeamMode = false;
      if (awayTeamName != null && awayTeamName.trim().isNotEmpty) {
        final next = awayTeamName.trim();
        awayNameChanged = next != awayTeam;
        awayTeam = next;
      }
    } else if (awayTeamName != null && awayTeamName.trim().isNotEmpty) {
      final next = awayTeamName.trim();
      awayNameChanged = next != awayTeam;
      awayTeam = next;
      singleTeamMode = false;
    } else if (homePlayers != null && awayPlayers == null) {
      singleTeamMode = true;
      awayTeam = '';
      awayRoster = const [];
      awayStaff = const [];
    }

    _reconcileSelectedPlayersAfterRosterChange();
    notifyListeners();
    if (homeNameChanged || awayNameChanged) {
      unawaited(_reloadStaffAfterTeamRename(
        reloadHome: homeNameChanged,
        reloadAway: awayNameChanged,
      ));
    }
  }

  Future<void> _reloadStaffAfterTeamRename({
    required bool reloadHome,
    required bool reloadAway,
  }) async {
    _api.setSport(sport);
    if (reloadHome) {
      homeStaff = await _loadStaffLines(homeTeam);
    }
    if (reloadAway && !singleTeamMode && hasOpponentTeam) {
      awayStaff = await _loadStaffLines(awayTeam);
    }
    _reconcileSelectedPlayersAfterRosterChange();
    notifyListeners();
  }

  void _reconcileSelectedPlayersAfterRosterChange() {
    // Refresh the pinned Player object from roster when possible — never
    // clear the pin just because the resolve missed (that was wiping pins
    // after save / roster reloads).
    final resolvedPin = _resolvePinnedPlayer();
    if (resolvedPin != null) pinnedPlayer = resolvedPin;
    if (selectedPlayers.isEmpty) {
      _syncPrimaryPlayer();
      return;
    }
    final kept = <RosterHit>[];
    for (final row in selectedPlayers) {
      if (StaffLine.isStaffPlayer(row.player)) {
        final staff = row.isHome ? homeStaff : awayStaff;
        final stillThere = staff.any(
          (line) => line.playerId == row.player.playerId,
        );
        if (stillThere) kept.add(row);
        continue;
      }
      final match = _findRosterPlayer(row.player, isHome: row.isHome);
      if (match != null) {
        kept.add(row.copyWith(player: match));
      }
    }
    selectedPlayers
      ..clear()
      ..addAll(kept);
    if (selectedPlayers.isEmpty) {
      selectedPlayer = null;
    }
    _syncPrimaryPlayer();
    _syncPersonality();
    _syncKeywords();
  }

  Player? _findRosterPlayer(Player player, {required bool isHome}) {
    final roster = isHome ? homeRoster : awayRoster;
    for (final candidate in roster) {
      if (_samePlayer(candidate, player)) return candidate;
    }
    return null;
  }

  RosterHit? _resolvePinnedPlayer() {
    final pinned = pinnedPlayer;
    if (pinned == null) return null;
    final match = _findRosterPlayer(pinned.player, isHome: pinned.isHome);
    if (match == null) return null;
    return pinned.copyWith(player: match);
  }

  void resetToStartup() {
    _folderWatchGeneration++;
    ftpSessionId = null;
    ftpSessionStartedAt = null;
    _ftpDestinationConfirmedThisSession = false;
    _stopFolderWatch();
    unawaited(NumberSequenceService.instance.resetForNewSession());
    _scanSerialsOnArrival = false;
    _deferSerialBylinesUi = false;
    _releaseSerialBylinesGate();
    sessionReady = false;
    sessionLoading = false;
    sessionLoadingLabel = null;
    _resetSessionLoadProgress();
    imagePaths = [];
    currentIndex = 0;
    selectedImagePaths.clear();
    homeRoster = const [];
    awayRoster = const [];
    homeStaff = const [];
    awayStaff = const [];
    _clearJerseyOcrState(clearCache: true);
    _resetTeamColors();
    singleTeamMode = false;
    captionSelectionStarted = false;
    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    selectedVerb = null;
    pinnedVerb = null;
    pinnedPlayer = null;
    customVerbPhrase = '';
    lastCustomVerbPhrase = '';
    customVerbPinned = false;
    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
    externalFileCaptionBaseline = null;
    externalCaptionEdited = false;
    lastCustomPlayerName = '';
    lastCustomPlayerJersey = '';
    personality = '';
    manualCaptionOverride = null;
    notifyListeners();
    unawaited(reloadCaptionStyle());
  }

  Future<void> loadRosters({
    List<Player>? homeOverride,
    List<Player>? awayOverride,
  }) async {
    rostersLoading = true;
    rosterError = null;
    rosterSourceLabel = '';
    notifyListeners();
    try {
      _api.setSport(sport);
      final isAdmin = await AdminService.isCurrentUserAdmin();
      final useOfficial =
          isAdmin && (await _prefs?.getUseOfficialLeagueApis() ?? false);
      final useTank01Fb = tank01SupportsSport(sport) && !useOfficial;
      final apiSource = _rosterSourceFor(sport, useTank01Fb);
      if (singleTeamMode || !hasOpponentTeam) {
        rosterSourceLabel = homeOverride != null ? 'Pasted roster' : apiSource;
        final results = await Future.wait([
          homeOverride == null
              ? _api.fetchTeamRoster(homeTeam)
              : Future.value(homeOverride),
          _loadStaffLines(homeTeam),
        ]);
        homeRoster = _sortPlayers(results[0] as List<Player>);
        homeStaff = results[1] as List<StaffLine>;
        awayRoster = const [];
        awayStaff = const [];
        _staffFetchedHomeTeam = homeTeam.trim();
        _staffFetchedAwayTeam = null;
      } else {
        rosterSourceLabel = homeOverride != null && awayOverride != null
            ? 'Pasted rosters'
            : homeOverride != null || awayOverride != null
                ? '$apiSource + pasted roster'
                : apiSource;
        final results = await Future.wait([
          homeOverride == null
              ? _api.fetchTeamRoster(homeTeam)
              : Future.value(homeOverride),
          awayOverride == null
              ? _api.fetchTeamRoster(awayTeam)
              : Future.value(awayOverride),
          _loadStaffLines(homeTeam),
          _loadStaffLines(awayTeam),
        ]);
        homeRoster = _sortPlayers(results[0] as List<Player>);
        awayRoster = _sortPlayers(results[1] as List<Player>);
        homeStaff = results[2] as List<StaffLine>;
        awayStaff = results[3] as List<StaffLine>;
        _staffFetchedHomeTeam = homeTeam.trim();
        _staffFetchedAwayTeam = awayTeam.trim();
      }
    } catch (e) {
      rosterError = e.toString();
      // Keep empty rosters on failure — never invent players from another sport.
      homeRoster = homeOverride == null ? const [] : _sortPlayers(homeOverride);
      homeStaff = const [];
      _staffFetchedHomeTeam = null;
      if (singleTeamMode || !hasOpponentTeam) {
        awayRoster = const [];
        awayStaff = const [];
        _staffFetchedAwayTeam = null;
      } else {
        awayRoster =
            awayOverride == null ? const [] : _sortPlayers(awayOverride);
        awayStaff = const [];
        _staffFetchedAwayTeam = null;
      }
    } finally {
      rostersLoading = false;
      notifyListeners();
      _scheduleJerseyOcr();
    }
  }

  Future<List<StaffLine>> _loadStaffLines(String teamName) async {
    final name = teamName.trim();
    if (name.isEmpty) return const [];
    try {
      final staff = await _api.fetchTeamStaff(name);
      return StaffLine.fromStaffMap(staff, sport);
    } catch (e) {
      print('CaptionV2: staff load failed for "$name": $e');
      return const [];
    }
  }

  String? _staffFetchedHomeTeam;
  String? _staffFetchedAwayTeam;

  /// Reloads coaching staff when missing after a hot reload / team rename.
  Future<void> ensureStaffLoaded() async {
    if (!sessionReady) return;
    _api.setSport(sport);
    var changed = false;
    final homeKey = homeTeam.trim();
    if (homeKey.isNotEmpty && _staffFetchedHomeTeam != homeKey) {
      homeStaff = await _loadStaffLines(homeKey);
      _staffFetchedHomeTeam = homeKey;
      changed = true;
    }
    if (!singleTeamMode && hasOpponentTeam) {
      final awayKey = awayTeam.trim();
      if (awayKey.isNotEmpty && _staffFetchedAwayTeam != awayKey) {
        awayStaff = await _loadStaffLines(awayKey);
        _staffFetchedAwayTeam = awayKey;
        changed = true;
      }
    } else if (awayStaff.isNotEmpty || _staffFetchedAwayTeam != null) {
      awayStaff = const [];
      _staffFetchedAwayTeam = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  String? _sessionGameDateYmd() {
    DateTime? earliest;
    for (final captured in captureByPath.values) {
      if (earliest == null || captured.isBefore(earliest)) earliest = captured;
    }
    return RosterHistoryService.calendarDate(earliest);
  }

  /// One Firestore history pass per session, after photo dates are known.
  /// Tank01 sessions return before any rosterDays read.
  Future<void> applyDatedRosterHistory({
    Future<bool> Function(String gameDate, List<OlderRosterTeam> teams)?
        chooseOlderRoster,
  }) async {
    if (_rosterHistoryApplied) return;
    _rosterHistoryApplied = true;
    final gameDate = _sessionGameDateYmd();
    if (gameDate == null) return;
    if (await RosterHistoryService.servedByTank01(sport)) return;
    if (!await RosterHistoryService.useRosterHistory()) return;

    final homeSide = _homeRosterPasted
        ? null
        : await RosterHistoryService.loadTeam(
            sportId: sport,
            teamName: homeTeam,
            gameDate: gameDate,
            liveToday: false,
          );
    final awaySide = _awayRosterPasted || !hasOpponentTeam
        ? null
        : await RosterHistoryService.loadTeam(
            sportId: sport,
            teamName: awayTeam,
            gameDate: gameDate,
            liveToday: false,
          );

    final older = <OlderRosterTeam>[];
    void collect(SideHistory? side) {
      if (side == null || side.useExistingPath || !side.differsFromLatest) {
        return;
      }
      final on = side.effectiveOn;
      if (on == null || on.isEmpty) return;
      older.add(OlderRosterTeam(teamName: side.teamName, effectiveOn: on));
    }

    collect(homeSide);
    collect(awaySide);

    var useGameDate = true;
    if (older.isNotEmpty && chooseOlderRoster != null) {
      useGameDate = await chooseOlderRoster(gameDate, older);
    }
    usingGameDateRoster = useGameDate;
    rosterHistoryCanSwitch = older.isNotEmpty;
    _rosterHistoryGameDate = gameDate;

    if (older.isNotEmpty && !useGameDate) {
      await _loadLiveHistoryRosters();
      return;
    }
    _applyHistorySide(homeSide, isHome: true);
    _applyHistorySide(awaySide, isHome: false);
    notifyListeners();
    _scheduleJerseyOcr();
  }

  void _applyHistorySide(SideHistory? side, {required bool isHome}) {
    if (side == null || side.useExistingPath) return;
    if (isHome) {
      homeRoster = _sortPlayers(side.players);
    } else {
      awayRoster = _sortPlayers(side.players);
    }
  }

  Future<void> _loadLiveHistoryRosters() async {
    final gameDate = _rosterHistoryGameDate;
    if (gameDate == null) return;
    if (!_homeRosterPasted) {
      final side = await RosterHistoryService.loadTeam(
        sportId: sport,
        teamName: homeTeam,
        gameDate: gameDate,
        liveToday: true,
      );
      if (!side.useExistingPath && side.players.isNotEmpty) {
        homeRoster = _sortPlayers(side.players);
      }
    }
    if (!_awayRosterPasted && hasOpponentTeam) {
      final side = await RosterHistoryService.loadTeam(
        sportId: sport,
        teamName: awayTeam,
        gameDate: gameDate,
        liveToday: true,
      );
      if (!side.useExistingPath && side.players.isNotEmpty) {
        awayRoster = _sortPlayers(side.players);
      }
    }
    notifyListeners();
    _scheduleJerseyOcr();
  }

  /// Reloads both teams once from Firestore. Photos do not call this.
  Future<void> switchRosterHistorySource() async {
    if (!rosterHistoryCanSwitch || _rosterHistoryGameDate == null) return;
    usingGameDateRoster = !usingGameDateRoster;
    if (!usingGameDateRoster) {
      await _loadLiveHistoryRosters();
      return;
    }
    final gameDate = _rosterHistoryGameDate!;
    if (!_homeRosterPasted) {
      final side = await RosterHistoryService.loadTeam(
        sportId: sport,
        teamName: homeTeam,
        gameDate: gameDate,
        liveToday: false,
      );
      _applyHistorySide(side, isHome: true);
    }
    if (!_awayRosterPasted && hasOpponentTeam) {
      final side = await RosterHistoryService.loadTeam(
        sportId: sport,
        teamName: awayTeam,
        gameDate: gameDate,
        liveToday: false,
      );
      _applyHistorySide(side, isHome: false);
    }
    notifyListeners();
    _scheduleJerseyOcr();
  }

  /// Replaces a loaded roster after the user decides how to handle duplicates.
  void replaceLoadedRosters({List<Player>? home, List<Player>? away}) {
    if (home != null) homeRoster = _sortPlayers(home);
    if (away != null) awayRoster = _sortPlayers(away);
    notifyListeners();
    _scheduleJerseyOcr();
  }

  static String _rosterSourceFor(String sport, bool useTank01Firebase) {
    switch (sport.toLowerCase()) {
      case 'baseball':
        return useTank01Firebase ? 'Tank01 Firebase (MLB)' : 'MLB API';
      case 'hockey':
        return useTank01Firebase ? 'Tank01 Firebase (NHL)' : 'NHL API';
      case 'basketball':
        return useTank01Firebase ? 'Tank01 Firebase (NBA)' : 'ESPN NBA';
      case 'wnba':
        return useTank01Firebase ? 'Tank01 Firebase (WNBA)' : 'ESPN WNBA';
      case 'soccer':
        return 'ESPN MLS';
      default:
        return '';
    }
  }

  Future<void> pickImageFolder() async {
    final dir = await NativeFilePicker.pickDirectory();
    if (dir == null) return;
    await loadFolder(dir);
  }

  /// True when the frame was camera/PM tagged, protected, or star-rated.
  bool isFlagged(String path) {
    final flags = pickFlagsByPath[path];
    if (flags != null) return flags.isPick;
    return false;
  }

  bool isFromCard(String path) => cardIngestedImages.contains(path);

  /// First session index among [cardIngestLastCopied], or null if none remain.
  int? firstCardIngestNewIndex() {
    for (final path in cardIngestLastCopied) {
      final index = imagePaths.indexOf(path);
      if (index >= 0) return index;
    }
    return null;
  }

  void acknowledgeCardIngestUnseen() {
    if (cardIngestUnseen == 0) return;
    cardIngestUnseen = 0;
    notifyListeners();
  }

  void dismissFtpFailures() {
    if (ftpUnresolvedFailedPaths.isEmpty) return;
    for (final path in ftpUnresolvedFailedPaths) {
      ftpFailureReasons.remove(path);
    }
    ftpUnresolvedFailedPaths = [];
    notifyListeners();
  }

  void clearFtpJustSent() {
    if (ftpJustSentAt == null && ftpJustSentCount == 0) return;
    ftpJustSentAt = null;
    ftpJustSentCount = 0;
    notifyListeners();
  }

  /// Clears the gold "Stopped" pill (opening the sheet or starting a new send).
  void acknowledgeFtpStopped() {
    if (!ftpStoppedPending) return;
    ftpStoppedPending = false;
    notifyListeners();
  }

  /// Paths in the open FTP batch, ordered sent → sending → waiting.
  List<String> get ftpSessionBatchPaths =>
      List<String>.unmodifiable(_ftpSessionBatchPaths);

  List<String> get ftpSessionSucceededPaths =>
      List<String>.unmodifiable(_ftpSessionSucceededPaths);

  int get ftpSessionDoneCount => _ftpSessionOk;

  int get ftpSessionTotalCount =>
      transmitting ? _ftpSessionTotal : ftpStoppedTotal;

  /// Remove a waiting job from the queue. Cannot remove the file on the wire.
  bool removeQueuedFtp(String path) {
    if (ftpActiveProgress.containsKey(path)) return false;
    final index = _ftpWait.indexWhere((job) => job.path == path);
    if (index < 0) return false;
    _ftpLastRemovedJob = _ftpWait.removeAt(index);
    _ftpSessionBatchPaths.remove(path);
    if (_ftpSessionTotal > 0) _ftpSessionTotal--;
    queuedCount = _ftpWait.length;
    _publishFtpProgress(force: true);
    notifyListeners();
    return true;
  }

  /// Undo a [removeQueuedFtp] by putting the job back at the end of the queue.
  bool undoRemoveQueuedFtp() {
    final job = _ftpLastRemovedJob;
    if (job == null) return false;
    if (_ftpWait.any((j) => j.path == job.path) ||
        ftpActiveProgress.containsKey(job.path)) {
      _ftpLastRemovedJob = null;
      return false;
    }
    _ftpLastRemovedJob = null;
    if (!_ftpSessionOpen) {
      // Session already finished — re-queue through the normal path.
      unawaited(transmitPaths([job.path]));
      return true;
    }
    _ftpWait.add(job);
    if (!_ftpSessionBatchPaths.contains(job.path)) {
      _ftpSessionBatchPaths.add(job.path);
    }
    _ftpSessionTotal++;
    queuedCount = _ftpWait.length;
    _publishFtpProgress(force: true);
    unawaited(_ensureFtpDrain());
    notifyListeners();
    return true;
  }

  /// Short user-built caption line for the FTP sheet (players + verb).
  ({String body, String verb}) ftpCaptionLineFor(String path) {
    for (final entry in captionHistory) {
      if (entry.imagePath == path && entry.body.trim().isNotEmpty) {
        return (body: entry.body.trim(), verb: entry.verbText.trim());
      }
    }
    if (path == currentPath) {
      final body = buildCaptionBody().trim();
      if (body.isNotEmpty) {
        return (body: body, verb: _captionHistoryVerbText().trim());
      }
      final manual = manualCaptionOverride?.trim();
      if (manual != null && manual.isNotEmpty) {
        return (body: manual, verb: '');
      }
    }
    final clicks = _clicksByPath[path];
    if (clicks != null && clicks.hasButtons) {
      final names = [
        for (final player in clicks.players)
          [
            player.fullName,
            if (player.jerseyNumber != null && player.jerseyNumber!.isNotEmpty)
              '#${player.jerseyNumber}',
          ].join(' '),
      ].where((s) => s.trim().isNotEmpty).join('; ');
      final verb = (clicks.customVerb.trim().isNotEmpty
              ? clicks.customVerb.trim()
              : (clicks.verb?.trim() ?? ''))
          .trim();
      final body = [
        if (names.isNotEmpty) names,
        if (verb.isNotEmpty) verb,
      ].join(' ');
      if (body.isNotEmpty) return (body: body, verb: verb);
    }
    return (body: '', verb: '');
  }

  /// Copy externally opened / AirDropped images into the open session folder.
  ///
  /// Unlike [ingestFromCard], every supported image is copied (no pick-flag
  /// filter). Same basename already in the session is skipped.
  Future<CardIngestResult> ingestExternalFiles(
    List<String> sourcePaths, {
    CardIngestProgress? onProgress,
  }) async {
    final folder = _openFolderPath;
    if (folder == null || folder.isEmpty) {
      return const CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: [],
        skippedExisting: 0,
        error: 'Open a session folder before importing photos',
      );
    }
    if (sourcePaths.isEmpty) {
      return const CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: [],
        skippedExisting: 0,
      );
    }

    cardIngestBusy = true;
    cardIngestStatus = 'Importing photos…';
    notifyListeners();

    try {
      final dest = Directory(folder);
      if (!await dest.exists()) {
        await dest.create(recursive: true);
      }

      var scanned = 0;
      var matched = 0;
      var skippedExisting = 0;
      final copied = <String>[];

      for (final srcPath in sourcePaths) {
        scanned++;
        final name = p.basename(srcPath);
        final ext = p.extension(srcPath).toLowerCase();
        onProgress?.call(
          scanned: scanned,
          matched: matched,
          copied: copied.length,
          currentName: name,
        );
        cardIngestStatus = 'Importing… $name';
        notifyListeners();

        if (!_sessionImageExtensions.contains(ext)) continue;
        final src = File(srcPath);
        if (!await src.exists()) continue;
        matched++;

        final destPath = p.join(folder, name);
        if (await File(destPath).exists()) {
          skippedExisting++;
          continue;
        }

        try {
          await src.copy(destPath);
          copied.add(destPath);
          onProgress?.call(
            scanned: scanned,
            matched: matched,
            copied: copied.length,
            currentName: name,
          );
        } catch (_) {
          // Skip unreadable / busy sources (AirDrop inbox races).
        }
      }

      for (final path in copied) {
        cardIngestedImages.add(path);
        try {
          pickFlagsByPath[path] = await JpegPickFlagsReader.readFile(path);
        } catch (_) {
          pickFlagsByPath[path] = const JpegPickFlags(tagged: true);
        }
      }

      if (copied.isNotEmpty) {
        cardIngestStatus =
            'Imported ${copied.length} photo${copied.length == 1 ? '' : 's'}';
        await refreshOpenFolder();
      } else if (matched == 0) {
        cardIngestStatus = 'No supported photos to import';
      } else {
        cardIngestStatus =
            'Nothing new to import ($matched already in session)';
      }

      return CardIngestResult(
        scanned: scanned,
        matched: matched,
        copiedPaths: copied,
        skippedExisting: skippedExisting,
      );
    } catch (e) {
      cardIngestStatus = e.toString();
      return CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: const [],
        skippedExisting: 0,
        error: e.toString(),
      );
    } finally {
      cardIngestBusy = false;
      notifyListeners();
    }
  }

  /// USB/SD card ingest for mobile. On iOS the Files picker must grant the
  /// card (Locations → card folder → Open). Only locked photos are copied.
  Future<CardIngestResult?> ingestFromCard({
    CardIngestProgress? onProgress,
    bool forcePicker = false,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    final folder = _openFolderPath;
    if (folder == null || folder.isEmpty) {
      return const CardIngestResult(
        scanned: 0,
        matched: 0,
        copiedPaths: [],
        skippedExisting: 0,
        error: 'Open a session folder before importing from a card',
      );
    }
    return _runCardIngest(
      folder: folder,
      intoSession: true,
      onProgress: onProgress,
      forcePicker: forcePicker,
      review: review,
      alwaysReview: alwaysReview,
    );
  }

  /// Why Tag → FTP can't send right now (no / incomplete FTP profile), or
  /// null when the current profile is ready.
  Future<String?> tagToFtpProblem() async {
    final prefs = _prefs;
    if (prefs == null) return 'Settings are still loading — try again';
    final profileName = await prefs.getCurrentFtpProfile();
    final profiles = await prefs.getFtpProfiles();
    final profile = profileName == null ? null : profiles[profileName];
    if (profile == null) {
      return 'Set up an FTP profile first (Settings → FTP)';
    }
    final host = profile['host']?.toString() ?? '';
    final user = profile['username']?.toString() ?? '';
    final pass = profile['password']?.toString() ?? '';
    if (host.isEmpty || user.isEmpty || pass.isEmpty) {
      return 'The FTP profile "$profileName" is missing a host, user or password';
    }
    return null;
  }

  /// Tag → FTP: copy only locked (tagged) photos off the card into
  /// [destFolder] — not the caption session — then FTP every new copy with
  /// the current profile. Runs even when FTP mode is switched off.
  ///
  /// The card ledger lives in [destFolder], so running it again on the same
  /// folder only copies and sends photos that are new since last time.
  Future<CardIngestResult?> ingestTagsAndFtp({
    required String destFolder,
    bool forcePicker = false,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    // The copy keeps going when the user switches apps (the FTP session
    // takes its own hold once sending starts).
    BackgroundTaskBridge.begin();
    tagToFtpRunning = true;
    tagToFtpLastResult = null;
    tagToFtpLastFolder = destFolder;
    try {
      final result = await _runCardIngest(
        folder: destFolder,
        intoSession: p.equals(destFolder, _openFolderPath ?? ''),
        forcePicker: forcePicker,
        review: review,
        alwaysReview: alwaysReview,
      );
      if (result == null || result.cancelled || result.error != null) {
        return result;
      }
      tagToFtpLastResult = result;
      tagToFtpLastFolder = destFolder;
      if (result.copiedPaths.isNotEmpty) {
        await _transmitPaths(
          result.copiedPaths,
          ignoreFtpMode: true,
          concurrency: tagToFtpConcurrency,
        );
      }
      return result;
    } finally {
      tagToFtpRunning = false;
      BackgroundTaskBridge.end();
      notifyListeners();
    }
  }

  /// A Tag → FTP copy is under way (it carries on if the page is closed).
  bool tagToFtpRunning = false;

  /// Last Tag → FTP batch, so reopening the page shows its progress after
  /// the user backed out while it was still sending.
  CardIngestResult? tagToFtpLastResult;
  String? tagToFtpLastFolder;

  /// Resend Tag → FTP photos that failed (or were stopped) last batch.
  Future<void> retryTagToFtp(List<String> paths) => _transmitPaths(
        paths,
        ignoreFtpMode: true,
        concurrency: tagToFtpConcurrency,
      );

  Future<CardIngestResult?> _runCardIngest({
    required String folder,
    required bool intoSession,
    CardIngestProgress? onProgress,
    bool forcePicker = false,
    CardIngestReview? review,
    bool alwaysReview = false,
  }) async {
    if (cardIngestBusy) return null;

    cardIngestBusy = true;
    cardIngestStatus = 'Looking for a camera or card…';
    cardIngestScanned = 0;
    cardIngestMatched = 0;
    cardIngestCopied = 0;
    cardIngestItems.clear();
    cardIngestSourceName = null;
    notifyListeners();

    try {
      final result = await CardIngestService.ingestAttachedCard(
        destFolder: folder,
        forcePicker: forcePicker,
        review: review,
        alwaysReview: alwaysReview,
        onCamera: (name) {
          cardIngestSourceName = name;
          cardIngestStatus = 'Reading locked photos on $name…';
          notifyListeners();
        },
        onVolumeReady: () {
          if (cardIngestSourceName == null) {
            cardIngestStatus = 'Reading locked photos…';
          }
          notifyListeners();
        },
        onItem: (item) {
          final index = cardIngestItems.indexWhere(
            (e) => e.sourcePath == item.sourcePath,
          );
          if (index >= 0) {
            cardIngestItems[index] = item;
          } else {
            cardIngestItems.add(item);
          }
          notifyListeners();
        },
        onProgress: ({
          required int scanned,
          required int matched,
          required int copied,
          required String? currentName,
        }) {
          cardIngestScanned = scanned;
          cardIngestMatched = matched;
          cardIngestCopied = copied;
          cardIngestStatus = currentName == null
              ? 'Reading locked photos…'
              : 'Importing locked photos… $copied copied';
          onProgress?.call(
            scanned: scanned,
            matched: matched,
            copied: copied,
            currentName: currentName,
          );
          notifyListeners();
        },
      );

      if (result.cancelled) {
        cardIngestStatus = null;
        return result;
      }
      if (result.error != null) {
        cardIngestStatus = result.error;
        return result;
      }

      if (intoSession) {
        for (final path in result.copiedPaths) {
          cardIngestedImages.add(path);
          try {
            pickFlagsByPath[path] = await JpegPickFlagsReader.readFile(path);
          } catch (_) {
            pickFlagsByPath[path] = const JpegPickFlags(tagged: true);
          }
        }
      }

      // Folder watch / poll will pick up copies; nudge a scan so they appear now.
      if (result.copiedPaths.isNotEmpty) {
        cardIngestStatus =
            'Imported ${result.copied} locked photo${result.copied == 1 ? '' : 's'}';
        if (intoSession) {
          cardIngestLastCopied = List<String>.from(result.copiedPaths);
          cardIngestUnseen = result.copied;
          await refreshOpenFolder();
        }
      } else if (result.matched == 0) {
        cardIngestStatus =
            'No locked photos on this card (${result.scanned} scanned)';
      } else if (result.declined > 0) {
        cardIngestStatus =
            'Nothing new to import (${result.declined} declined)';
      } else {
        cardIngestStatus =
            'Nothing new to import (${result.matched} locked already in session)';
      }
      return result;
    } finally {
      cardIngestBusy = false;
      cardIngestScanned = 0;
      cardIngestMatched = 0;
      cardIngestCopied = 0;
      notifyListeners();
    }
  }

  void _setSessionLoadingLabel(String label) {
    if (!sessionLoading) return;
    if (sessionLoadingLabel == label) return;
    sessionLoadingLabel = label;
    notifyListeners();
  }

  void _resetSessionLoadProgress() {
    sessionLoadProgress = 0;
    sessionLoadStageEnd = 0;
    _sessionLoadStageStart = 0;
    _sessionLoadNotifyTimer?.cancel();
    _sessionLoadNotifyTimer = null;
    _sessionLoadNotifyAt = null;
  }

  void _completeSessionLoadProgress() {
    sessionLoadProgress = 1.0;
    sessionLoadStageEnd = 1.0;
    _sessionLoadStageStart = 1.0;
    _sessionLoadNotifyTimer?.cancel();
    _sessionLoadNotifyTimer = null;
    _sessionLoadNotifyAt = DateTime.now();
  }

  /// Starts a progress stage. Always notifies (not throttled).
  void _beginLoadStage(double start, double end) {
    sessionLoadProgress = math.max(sessionLoadProgress, start);
    sessionLoadStageEnd = end;
    _sessionLoadStageStart = start;
    _sessionLoadNotifyTimer?.cancel();
    _sessionLoadNotifyTimer = null;
    _sessionLoadNotifyAt = DateTime.now();
    notifyListeners();
  }

  /// Advances fraction within the current stage. Notifies ≤ every 100 ms.
  void _setLoadStageFraction(double f) {
    final start = _sessionLoadStageStart;
    final end = sessionLoadStageEnd;
    final next = math.max(
      sessionLoadProgress,
      start + (end - start) * f.clamp(0.0, 1.0),
    );
    if (next == sessionLoadProgress) return;
    sessionLoadProgress = next;
    final now = DateTime.now();
    final last = _sessionLoadNotifyAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 100)) {
      _sessionLoadNotifyTimer ??= Timer(const Duration(milliseconds: 100), () {
        _sessionLoadNotifyTimer = null;
        if (!sessionLoading) return;
        _sessionLoadNotifyAt = DateTime.now();
        notifyListeners();
      });
      return;
    }
    _sessionLoadNotifyTimer?.cancel();
    _sessionLoadNotifyTimer = null;
    _sessionLoadNotifyAt = now;
    notifyListeners();
  }

  Future<void> loadFolder(String dirPath) async {
    final blockingLoad = sessionReady;
    // Startup applyStartup owns progress bands; mid-session blockingLoad uses
    // its own 0→1 bands.
    final startupLoad = !sessionReady && sessionLoading;
    loadingImages = true;
    // Drop prior shoot's captions immediately; restore after scan if this
    // folder already has saved history.
    captionHistory.clear();
    if (blockingLoad) {
      sessionLoading = true;
      sessionLoadingLabel = 'Opening the photo folder…';
      _resetSessionLoadProgress();
      _beginLoadStage(0.0, 0.25);
    } else if (startupLoad) {
      _beginLoadStage(0.10, 0.20);
    }
    notifyListeners();
    final generation = ++_folderWatchGeneration;
    _previewWarmGeneration++; // cancel neighbor preview warm for prior folder
    _thumbWarmGeneration++; // cancel full-folder thumb warm for prior folder
    // Prior shoot's JPEG bytes must not sit until LRU fills — phone Jetsam.
    OrientedImageBytes.clear();
    _stopFolderWatch();
    try {
      await NativeFilePicker.ensureMediaReadPermission();
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        imagePaths = [];
        currentIndex = 0;
        return;
      }
      _setSessionLoadingLabel('Finding photos in the folder…');
      final listed = await _listSessionImages(dirPath);
      if (generation != _folderWatchGeneration) return;
      final ready = <String>[];
      final pending = <String>[];
      final recentCutoff = DateTime.now().subtract(const Duration(minutes: 2));
      final listedCount = listed.length;
      var checked = 0;
      for (final path in listed) {
        var includeNow = true;
        try {
          final modified = await File(path).lastModified();
          if (modified.isAfter(recentCutoff)) {
            includeNow = await isImageFileComplete(path);
          }
        } catch (_) {
          includeNow = false;
        }
        if (includeNow) {
          ready.add(path);
        } else {
          pending.add(path);
        }
        checked++;
        if (blockingLoad || startupLoad) {
          _setLoadStageFraction(
            listedCount == 0 ? 1.0 : checked / listedCount,
          );
        }
      }
      if (blockingLoad || startupLoad) {
        _setLoadStageFraction(1.0);
      }
      if (generation != _folderWatchGeneration) return;
      ready.sort();
      imagePaths = ready;
      _resetJerseyOcrPrescan();
      currentIndex = 0;
      selectedImagePaths.clear();
      savedImages.clear();
      captionedImages.clear();
      sentImages.clear();
      cardIngestedImages.clear();
      cardIngestLastCopied = [];
      cardIngestUnseen = 0;
      cardIngestScanned = 0;
      cardIngestMatched = 0;
      cardIngestCopied = 0;
      pickFlagsByPath.clear();
      captureByPath.clear();
      currentIptcMeta = {};
      _imageContentStamp.clear();
      _fileLength.clear();
      _fileModifiedMs.clear();
      _fileChangedMs.clear();
      await _restoreJerseyScans(dirPath, generation);
      if (generation != _folderWatchGeneration) return;
      _startFolderWatch(dirPath, generation);
      // Wait for saved/uploaded marks + preview EXIF before revealing the UI,
      // so header/footer and status icons don't pop in later.
      if (blockingLoad) {
        _beginLoadStage(0.25, jerseyOcrEnabled ? _loadScanStart : 0.85);
      } else if (startupLoad) {
        _beginLoadStage(0.20, 0.40);
      }
      await _finishFolderMetadata(dirPath, generation);
      if (generation != _folderWatchGeneration) return;
      await _loadCaptionHistoryForFolder(dirPath);
      await _loadCaptionStoryForFolder(dirPath);
      if (blockingLoad || startupLoad) {
        _setLoadStageFraction(1.0);
      }
      if (generation != _folderWatchGeneration) return;
      if (blockingLoad) {
        await _prescanAllDuringLoad();
        if (generation != _folderWatchGeneration) return;
        _beginLoadStage(0.99, 1.0);
        _setLoadStageFraction(1.0);
      }
      unawaited(_ingestFolderAdditions(generation));
      for (final path in pending) {
        unawaited(_addImageWhenReady(path, generation));
      }
    } finally {
      if (generation == _folderWatchGeneration) {
        loadingImages = false;
        if (blockingLoad) {
          _completeSessionLoadProgress();
          sessionLoading = false;
          sessionLoadingLabel = null;
        }
        notifyListeners();
        // Startup keeps [sessionLoading] true and awaits blocking preload in
        // [applyStartup]. Mid-session folder reloads warm in the background.
        if (!sessionLoading) {
          _schedulePreviewWarmup();
          _scheduleThumbWarmup();
          _scheduleJerseyOcr();
          _kickJerseyOcrPrescan();
        }
      }
    }
  }

  /// Capture times, saved/uploaded marks, on-import IPTC, and current-frame
  /// EXIF for the preview header/footer. Awaited before the session UI opens.
  Future<void> _finishFolderMetadata(String dirPath, int generation) async {
    if (generation != _folderWatchGeneration) return;
    if (imagePaths.isEmpty) {
      currentIptcMeta = {};
      notifyListeners();
      return;
    }

    // Four equal bumps across metadata + caption history (caller finishes #4).
    const metaSteps = 4;
    var step = 0;
    void bumpMeta() {
      step++;
      if (sessionLoading) _setLoadStageFraction(step / metaSteps);
    }

    _setSessionLoadingLabel(
      'Sorting ${imagePaths.length} photos by capture time…',
    );
    await _loadCaptureTimes();
    bumpMeta();
    if (generation != _folderWatchGeneration) return;
    // [_loadCaptureTimes] re-sorts by capture time. Always keep the first
    // frame selected — restoring the pre-sort path jumped into the middle
    // when the alphabetically-first file wasn't the earliest capture.
    currentIndex = 0;
    notifyListeners();

    _setSessionLoadingLabel('Checking what’s already captioned and sent…');
    final floMeta =
        await FloCaptionMark.readMeta(List<String>.from(imagePaths));
    bumpMeta();
    if (generation != _folderWatchGeneration) return;
    floCaptionMetaByPath
      ..clear()
      ..addAll(floMeta);
    aiCaptionNeedsReview.clear();
    _adoptAiReviewMarks(floMeta);
    final marked = {
      for (final e in floMeta.entries)
        if (e.value.saved) e.key,
    };
    savedImages.addAll(marked);
    captionedImages.addAll(marked);
    // Chirp after saved status is known so already-captioned bursts stay quiet.
    _maybePlayBurstDetectionSound(null);
    await _restoreSavedPrefs(dirPath);
    await _restoreTaughtBoilerplate(dirPath);
    _restoreSentFromFtpHistory();
    await _hydrateSessionTemplateCaption();
    await _applyIptcTemplateOnImportIfEnabled();
    if (generation != _folderWatchGeneration) return;

    _setSessionLoadingLabel('Reading existing captions…');
    await _classifyFolderCaptions(paths: List<String>.from(imagePaths));
    if (generation != _folderWatchGeneration) return;

    _setSessionLoadingLabel('Reading photo details…');
    await _refreshFrameIptc();
    bumpMeta();
    _applyOpenFrameCaptionPolicy();
    // Offer to AI-caption the folder's uncaptioned photos (the screen shows
    // it to admins).
    aiFolderTimeline = null;
    if (aiMode == AiMode.api && !aiCaptioner.running) {
      final n = uncaptionedCount();
      if (n > 0 && aiCaptionFolderOnOpen) {
        // Quick scan before the AI starts: no AI calls, only what the files
        // already say (captions and capture times).
        final scan = aiQuickScan();
        aiFolderTimeline = scan.timeline;
        _setSessionLoadingLabel(scan.summary);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (generation != _folderWatchGeneration) return;
      }
      if (n > 0 && aiCaptionFolderOnOpen && sessionLoading) {
        // Captioned on the loading screen before the workspace opens
        // ([_aiCaptionDuringLoad]). Jersey numbers get a head start.
        _aiRunOnLoad = true;
      } else if (n > 0) {
        aiFolderOfferCount = n;
        aiFolderAutoStart = aiCaptionFolderOnOpen;
        aiFolderOfferId++;
      }
    }
    aiCaptionFolderOnOpen = false;
    notifyListeners();
  }

  /// Shooting timeline from the quick scan, handed to the AI with the
  /// photographer's instructions. Null when no scan ran.
  String? aiFolderTimeline;

  /// Gap between shots that starts a new shooting block (intermission,
  /// halftime, a break).
  static const aiScanBlockGap = Duration(minutes: 10);

  /// Counts captioned photos and splits the shoot into blocks by capture
  /// time. Reads nothing new: captions and capture times are already loaded.
  ({String summary, String? timeline}) aiQuickScan() {
    final total = imagePaths.length;
    final todo = uncaptionedCount();
    final timed = [
      for (final p in imagePaths)
        if (captureByPath[p] != null) p,
    ]..sort((a, b) => captureByPath[a]!.compareTo(captureByPath[b]!));
    final blocks = <List<String>>[];
    for (final p in timed) {
      if (blocks.isEmpty ||
          captureByPath[p]!.difference(captureByPath[blocks.last.last]!) >=
              aiScanBlockGap) {
        blocks.add([p]);
      } else {
        blocks.last.add(p);
      }
    }
    String hm(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    String photos(int n) => n == 1 ? '1 photo' : '$n photos';
    final summary = [
      photos(total),
      if (total - todo > 0) '${total - todo} already captioned',
      if (blocks.length > 1) '${blocks.length} shooting blocks',
      'AI starting on $todo',
    ].join(' · ');
    if (blocks.isEmpty) return (summary: summary, timeline: null);
    final lines = <String>[];
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (i > 0) {
        final gap = captureByPath[b.first]!
            .difference(captureByPath[blocks[i - 1].last]!)
            .inMinutes;
        lines.add('  ($gap minute gap)');
      }
      final open = b.where((p) => !_connectorSaved(p)).length;
      lines.add(
        '- Block ${i + 1}: ${hm(captureByPath[b.first]!)}–'
        '${hm(captureByPath[b.last]!)}, ${photos(b.length)} '
        '(${p.basename(b.first)} to ${p.basename(b.last)})'
        '${open < b.length ? ', ${b.length - open} saved' : ''}',
      );
    }
    final timeline = 'Shooting timeline from capture times, in time order:\n'
        '${lines.join('\n')}\n'
        'Gaps of ${aiScanBlockGap.inMinutes} minutes or more are usually '
        'intermissions or breaks: photos in one block share a period, and '
        'the next block is the next period. A block well before the rest is '
        'often warm-ups (pre-game). Check the photo itself before setting a '
        'timing from this.';
    return (summary: summary, timeline: timeline);
  }

  /// Bumped when a folder opens with photos to AI-caption; the screen
  /// offers a whole-folder run once per bump.
  int aiFolderOfferId = 0;

  /// The folder's AI pass runs on the loading screen once it is ready.
  bool _aiRunOnLoad = false;

  /// The whole AI pass while the loading screen is up: the photographer
  /// comes in to captions to check. Stop keeps what's done and opens.
  Future<void> _aiCaptionDuringLoad() async {
    if (!_aiRunOnLoad) return;
    _aiRunOnLoad = false;
    final options = await AiFolderOptions.load();
    if (options.connect || aiMode != AiMode.api) return;
    void progress() {
      final ai = aiCaptioner;
      if (!ai.running) return;
      _setSessionLoadingLabel(ai.stopping
          ? 'Stopping the AI…'
          : 'AI captioning · ${ai.photos} of ${ai.total} · ${ai.summary}');
    }

    _setSessionLoadingLabel('AI captioning · starting…');
    aiCaptioner.addListener(progress);
    try {
      await startAiCaptioning(
        wholeFolder: true,
        instructions: [
          if (options.instructions != null) options.instructions!,
          if (aiFolderTimeline != null) aiFolderTimeline!,
        ].join('\n\n'),
      );
    } finally {
      aiCaptioner.removeListener(progress);
    }
    // Open on the first photo of the folder, captions ready to check.
    if (imagePaths.isNotEmpty) goToIndex(0);
  }

  int aiFolderOfferCount = 0;

  /// The latest offer is to run straight away: the photographer ticked
  /// "AI-caption whole folder" before Go time.
  bool aiFolderAutoStart = false;

  /// Set by the setup page's "AI-caption whole folder" switch; the next
  /// folder to finish loading starts the run, then it clears.
  static bool aiCaptionFolderOnOpen = false;

  static const keyAiCaptionFolderOnOpen = 'ai_caption_folder_on_open';

  Future<void> _hydrateSessionTemplateCaption() async {
    final preset = await _loadSelectedIptcPreset();
    sessionTemplateCaption =
        IptcTemplateApplyService.lookupValue(preset, 'Caption')?.trim() ??
            preset['Caption']?.trim() ??
            preset['IPTC:Caption-Abstract']?.trim() ??
            preset['Caption-Abstract']?.trim() ??
            '';
  }

  Future<void> _restoreTaughtBoilerplate(String folder) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list =
          prefs.getStringList('caption_v2_taught_bp_${folder.hashCode}') ??
              const [];
      taughtBoilerplateLoose
        ..clear()
        ..addAll(list);
    } catch (_) {}
  }

  Future<void> _persistTaughtBoilerplate() async {
    if (imagePaths.isEmpty) return;
    final folder = p.dirname(imagePaths.first);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'caption_v2_taught_bp_${folder.hashCode}',
        taughtBoilerplateLoose,
      );
    } catch (_) {}
  }

  /// Classify captions for [paths] (full folder or a new ingest batch).
  Future<void> _classifyFolderCaptions({
    required List<String> paths,
    bool onlyNeverOpened = false,
  }) async {
    final targets = onlyNeverOpened
        ? [
            for (final path in paths)
              if (!openedCaptionPaths.contains(path) &&
                  !_clicksByPath.containsKey(path))
                path,
          ]
        : List<String>.from(paths);
    if (targets.isEmpty) return;

    final captions = Map<String, String>.from(
      await _captionsEmbeddedInPaths(targets),
    );
    // Refresh Flo meta for targets that may be new.
    final missingMeta = [
      for (final path in targets)
        if (!floCaptionMetaByPath.containsKey(path)) path,
    ];
    if (missingMeta.isNotEmpty) {
      final readMeta = await FloCaptionMark.readMeta(missingMeta);
      floCaptionMetaByPath.addAll(readMeta);
      _adoptAiReviewMarks(readMeta);
    }

    // Shared-boilerplate step needs the full never-opened pool.
    final peerPaths = onlyNeverOpened
        ? [
            for (final path in imagePaths)
              if (!openedCaptionPaths.contains(path)) path,
          ]
        : targets;
    if (onlyNeverOpened && peerPaths.length > targets.length) {
      captions.addAll(
        await _captionsEmbeddedInPaths([
          for (final path in peerPaths)
            if (!captions.containsKey(path)) path,
        ]),
      );
    }

    final probePaths = onlyNeverOpened ? peerPaths : targets;
    final probes = <CaptionFileProbe>[
      for (final path in probePaths)
        CaptionFileProbe(
          path: path,
          caption: captions[path] ?? '',
          captionSaved: floCaptionMetaByPath[path]?.saved ?? false,
          captionHash: floCaptionMetaByPath[path]?.hash ?? '',
          captionMode: floCaptionMetaByPath[path]?.mode ?? '',
          captionLead: floCaptionMetaByPath[path]?.lead ?? '',
          captionPeriod: floCaptionMetaByPath[path]?.period ?? '',
          captureTime: captureByPath[path],
        ),
    ];

    final classified = classifyCaptionFiles(
      probes: probes,
      sessionTemplateCaption: sessionTemplateCaption,
      taughtBoilerplateLoose: taughtBoilerplateLoose,
    );
    for (final path in targets) {
      final cls = classified[path];
      if (cls != null) captionClassByPath[path] = cls;
      fileCaptionByPath[path] = captions[path] ?? '';
    }

    // CAPTIONED only when class is FLO_SAVED. Clear prefs/FTP leftovers so
    // EXTERNAL / blank / boilerplate still show under Needs caption.
    for (final path in targets) {
      final cls = captionClassByPath[path];
      if (cls == CaptionFileClass.floSaved) {
        captionedImages.add(path);
        savedImages.add(path);
      } else {
        captionedImages.remove(path);
      }
    }
    unawaited(_persistSaved());
  }

  Future<void> _reclassifyNeverOpenedFrames() async {
    await _classifyFolderCaptions(
      paths: List<String>.from(imagePaths),
      onlyNeverOpened: true,
    );
  }

  /// Re-run folder classification (e.g. after select-all demotion rules change).
  Future<void> reclassifyAllFolderCaptions() async {
    if (imagePaths.isEmpty) return;
    await _classifyFolderCaptions(paths: List<String>.from(imagePaths));
    notifyListeners();
  }

  /// Lightweight caption-only read for folder boilerplate detection.
  Future<Map<String, String>> _captionsEmbeddedInPaths(
    List<String> paths,
  ) async {
    if (paths.isEmpty) return const {};
    if (FloFileStorage.isMobilePlatform) {
      final out = <String, String>{};
      for (final path in paths) {
        final meta = await DartJpegMetadataReader.readFile(path);
        if (meta == null) continue;
        final caption = _captionFromMetaMap(meta);
        if (caption != null) out[path] = caption;
      }
      return out;
    }
    final out = <String, String>{};
    const chunk = 40;
    for (var i = 0; i < paths.length; i += chunk) {
      final end = i + chunk > paths.length ? paths.length : i + chunk;
      final slice = paths.sublist(i, end);
      try {
        final proc = await ExiftoolHelper.run([
          '-j',
          '-Caption-Abstract',
          '-IPTC:Caption-Abstract',
          '-Description',
          '-IPTC:Description',
          '-XMP:Description',
          '-ImageDescription',
          ...slice,
        ]);
        if (!proc.isSuccess || proc.stdoutText.trim().isEmpty) continue;
        final decoded = jsonDecode(proc.stdoutText);
        if (decoded is! List) continue;
        for (var j = 0; j < decoded.length; j++) {
          final item = decoded[j];
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final source = map['SourceFile']?.toString();
          final path = (source != null && source.isNotEmpty)
              ? source
              : (j < slice.length ? slice[j] : null);
          if (path == null || path.isEmpty) continue;
          final caption = _captionFromMetaMap(map);
          if (caption != null) out[path] = caption;
          if (j < slice.length) out[slice[j]] = caption ?? '';
        }
      } catch (_) {}
    }
    return out;
  }

  static String? _captionFromMetaMap(Map<String, dynamic> meta) {
    for (final key in const [
      // Caption-Abstract is the IPTC caption Photo Mechanic / wires write.
      'IPTC:Caption-Abstract',
      'Caption-Abstract',
      'IPTC:Description',
      'Description',
      'ImageDescription',
      'XMP:Description',
    ]) {
      final value = meta[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  /// Re-apply successful FTP history onto [sentImages] for this folder.
  void _restoreSentFromFtpHistory() {
    if (imagePaths.isEmpty || ftpHistory.isEmpty) return;
    final inFolder = imagePaths.toSet();
    for (final entry in ftpHistory) {
      if (!entry.success) continue;
      if (!inFolder.contains(entry.path)) continue;
      sentImages.add(entry.path);
      savedImages.add(entry.path);
      // Do not touch captionedImages — Flo-saved vs EXTERNAL is decided by
      // [_classifyFolderCaptions]. FTP alone must not hide Needs caption.
    }
  }

  /// Decode nearby main previews into [OrientedImageBytes] (preview budget).
  /// Safe to call on every frame change — does **not** cancel thumb preload.
  void _schedulePreviewWarmup() {
    if (imagePaths.isEmpty) return;
    final gen = ++_previewWarmGeneration;
    unawaited(_warmPreviews(gen));
  }

  /// Decode every grid thumb into the thumb budget. Only cancelled when the
  /// folder changes — frame navigation leaves it running so the strip stays
  /// snappy all the way to the bottom.
  void _scheduleThumbWarmup() {
    if (imagePaths.isEmpty) return;
    final gen = ++_thumbWarmGeneration;
    unawaited(_warmThumbs(gen));
  }

  Future<void> _warmPreviews(int gen) async {
    final paths = List<String>.from(imagePaths);
    if (paths.isEmpty) return;
    final index = currentIndex.clamp(0, paths.length - 1);
    final jobs = <OrientedPrefetchJob>[];
    final seen = <String>{};

    void addJob(String path, int maxWidth) {
      final key = '$path|$maxWidth';
      if (!seen.add(key)) return;
      jobs.add(OrientedPrefetchJob(path: path, maxWidth: maxWidth));
    }

    // Current + neighbors at the layout's preview size (phone band or desktop).
    final warmWidth = previewWarmMaxWidth;
    final phone = warmWidth == OrientedImageBytes.mobilePreviewMaxWidth;
    final neighborOffsets =
        phone ? const [0, 1, -1, 2] : const [0, 1, -1, 2, 3];
    for (final offset in neighborOffsets) {
      final i = index + offset;
      if (i < 0 || i >= paths.length) continue;
      addJob(paths[i], warmWidth);
    }

    // Phone: warm fullscreen for the current frame only (neighbors stay at
    // band size) so we don't double-cache every neighbor at 1080 + 1600.
    if (phone) {
      addJob(paths[index], OrientedImageBytes.mobileFullscreenMaxWidth);
    }

    await OrientedImageBytes.prefetchAll(
      jobs,
      isCurrent: () => gen == _previewWarmGeneration,
      // Jump ahead of the whole-folder thumb warm so the next frame is ready.
      priority: true,
    );
  }

  Future<void> _warmThumbs(int gen) async {
    final paths = List<String>.from(imagePaths);
    if (paths.isEmpty) return;
    final index = currentIndex.clamp(0, paths.length - 1);
    final phone =
        previewWarmMaxWidth == OrientedImageBytes.mobilePreviewMaxWidth;

    late final List<String> ordered;
    if (phone) {
      // Phone: warm a window around the current frame. Scroll-ahead continues
      // via [warmThumbnailPaths]; whole-folder warmup blew Jetsam budgets.
      const radius = 48;
      final start = (index - radius).clamp(0, paths.length);
      final end = (index + radius + 1).clamp(0, paths.length);
      final window = paths.sublist(start, end);
      final local = (index - start).clamp(0, window.length);
      ordered = [
        ...window.sublist(local),
        ...window.sublist(0, local),
      ];
    } else {
      // Desktop: from the current frame forward, then wrap.
      ordered = [
        ...paths.sublist(index),
        ...paths.sublist(0, index),
      ];
    }
    final jobs = <OrientedPrefetchJob>[
      for (final path in ordered)
        OrientedPrefetchJob(
          path: path,
          maxWidth: OrientedImageBytes.thumbMaxWidth,
        ),
    ];
    await OrientedImageBytes.prefetchAll(
      jobs,
      isCurrent: () => gen == _thumbWarmGeneration,
    );
  }

  /// Warm grid thumbs for [paths] (scroll-ahead). Safe to call often.
  void warmThumbnailPaths(Iterable<String> paths) {
    final gen = _thumbWarmGeneration;
    final jobs = <OrientedPrefetchJob>[
      for (final path in paths)
        if (!OrientedImageBytes.isCached(
          path,
          maxWidth: OrientedImageBytes.thumbMaxWidth,
        ))
          OrientedPrefetchJob(
            path: path,
            maxWidth: OrientedImageBytes.thumbMaxWidth,
          ),
    ];
    if (jobs.isEmpty) return;
    unawaited(
      OrientedImageBytes.prefetchAll(
        jobs,
        isCurrent: () => gen == _thumbWarmGeneration,
      ),
    );
  }

  bool _isSessionImagePath(String path) {
    final name = p.basename(path);
    if (name.startsWith('.') || name.startsWith('._')) return false;
    final lower = name.toLowerCase();
    if (lower.startsWith('tmp.') || lower.endsWith('.tmp')) return false;
    return _sessionImageExtensions.contains(p.extension(lower));
  }

  Future<List<String>> _listSessionImages(String dirPath) async {
    final files = <String>[];
    await for (final entity in Directory(dirPath).list(followLinks: false)) {
      if (entity is! File) continue;
      if (_isSessionImagePath(entity.path)) files.add(entity.path);
    }
    return files;
  }

  /// Keeps the open folder in sync: new photos are added, and a file saved
  /// over an existing name is redrawn. Uses the same scan as [refreshOpenFolder].
  void ensureLiveFolderRefresh() {
    if (_openFolderPath == null) return;
    _watchedFolder ??= _openFolderPath;
    if (_folderPollTimer != null) return;
    _folderPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_scanOpenFolder(announce: false));
    });
  }

  String? get _openFolderPath {
    final watched = _watchedFolder?.trim();
    if (watched != null && watched.isNotEmpty) {
      return _normalizeDir(watched);
    }
    if (imagePaths.isEmpty) return null;
    return _normalizeDir(p.dirname(imagePaths.first));
  }

  String _normalizeDir(String path) {
    var normalized = p.normalize(path);
    if (normalized.length > 1 && normalized.endsWith(p.separator)) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// Reloads the open folder: new photos are added, and existing thumbnails
  /// are drawn again from disk so a save-over shows up.
  Future<void> refreshOpenFolder() => _scanOpenFolder(announce: true);

  Future<void> _scanOpenFolder({required bool announce}) async {
    if (_folderScanInFlight) {
      if (!announce) return;
      _folderScanAgain = true;
      return;
    }
    final folder = _openFolderPath;
    if (folder == null) {
      if (announce) {
        statusMessage = 'Open a photo folder first';
        notifyListeners();
      }
      return;
    }
    _watchedFolder = folder;
    _folderScanInFlight = true;
    if (announce) {
      refreshingFolder = true;
      notifyListeners();
    }
    var added = 0;
    var updated = 0;
    var removed = 0;
    try {
      final listed = await _listSessionImages(folder);
      final current = currentPath;
      removed = await _dropImagesMissingFrom(listed);
      // O(1) membership: `imagePaths.contains` per listed file was O(n²) on
      // the UI isolate every 2s poll (thousands of photos → visible jank).
      final known = imagePaths.toSet();
      var currentChanged = false;
      const batchSize = 32;
      for (var start = 0; start < listed.length; start += batchSize) {
        final end = start + batchSize > listed.length
            ? listed.length
            : start + batchSize;
        final stats = await Future.wait(
          listed.sublist(start, end).map((path) async {
            try {
              return MapEntry<String, FileStat?>(path, await File(path).stat());
            } catch (_) {
              return MapEntry<String, FileStat?>(path, null);
            }
          }),
        );
        for (final entry in stats) {
          final path = entry.key;
          final stat = entry.value;
          if (stat == null) continue;
          if (!known.contains(path) && !imagePaths.contains(path)) {
            if (!await isImageFileComplete(path)) continue;
            await _insertCompletedImage(path);
            known.add(path);
            _rememberFileSig(path, stat);
            added++;
            continue;
          }
          final hadSig = _fileLength.containsKey(path);
          final modifiedMs = stat.modified.millisecondsSinceEpoch;
          // Caption writes keep the original clock (-P) and only change
          // size. A new picture from Photo Mechanic changes the clock.
          // Reloading on size alone re-decodes every photo you just saved.
          final mtimeChanged = hadSig && _fileModifiedMs[path] != modifiedMs;
          final sizeChanged = hadSig && _fileLength[path] != stat.size;
          final pixelsChanged = mtimeChanged || (announce && sizeChanged);
          _rememberFileSig(path, stat);
          if (!pixelsChanged) continue;
          _imageContentStamp[path] = imageContentStamp(path) + 1;
          updated++;
          if (path == current) currentChanged = true;
        }
      }
      if (current != null) {
        final index = imagePaths.indexOf(current);
        if (index >= 0) currentIndex = index;
        if (announce || currentChanged || removed > 0) {
          await _refreshFrameIptc();
        }
        // Re-OCR only on an explicit Refresh — not on every mtime/IPTC churn
        // while shooting. Brand-new files are scanned in [_insertCompletedImage].
        if (announce && currentChanged) {
          _invalidateJerseyOcrCacheFor(current);
          _scheduleJerseyOcr();
        }
      }
      if (announce) {
        statusMessage = added == 0
            ? (removed == 0
                ? 'Photos refreshed'
                : 'Removed $removed photo${removed == 1 ? '' : 's'}')
            : 'Added $added photo${added == 1 ? '' : 's'}';
      }
    } catch (_) {
      if (announce) statusMessage = 'Could not refresh photos';
    } finally {
      _folderScanInFlight = false;
      if (announce) refreshingFolder = false;
      if (announce || added > 0 || updated > 0 || removed > 0)
        notifyListeners();
      if (_folderScanAgain) {
        _folderScanAgain = false;
        unawaited(_scanOpenFolder(announce: announce));
      }
    }
  }

  /// Drops session photos that Photo Mechanic (or Finder) removed from the
  /// folder, so the filmstrip does not keep a blank frame.
  Future<int> _dropImagesMissingFrom(List<String> listed) async {
    final present = listed.toSet();
    final gone = <String>[];
    for (final path in imagePaths) {
      if (present.contains(path)) continue;
      if (await File(path).exists()) continue;
      gone.add(path);
    }
    if (gone.isEmpty) return 0;
    for (final path in gone) {
      _forgetImage(path);
    }
    await _persistSaved();
    return gone.length;
  }

  void _forgetImage(String path) {
    final removedIndex = imagePaths.indexOf(path);
    imagePaths.remove(path);
    captureByPath.remove(path);
    _imageContentStamp.remove(path);
    _fileLength.remove(path);
    _fileModifiedMs.remove(path);
    _fileChangedMs.remove(path);
    _pendingIngest.remove(path);
    savedImages.remove(path);
    _clicksByPath.remove(path);
    _restoreClicksOnOpen.remove(path);
    captionedImages.remove(path);
    sentImages.remove(path);
    selectedImagePaths.remove(path);
    if (imagePaths.isEmpty) {
      currentIndex = 0;
    } else if (removedIndex >= 0 && removedIndex < currentIndex) {
      currentIndex--;
    } else if (currentIndex >= imagePaths.length) {
      currentIndex = imagePaths.length - 1;
    }
  }

  int imageContentStamp(String path) => _imageContentStamp[path] ?? 0;

  void _startFolderWatch(String dirPath, int generation) {
    _folderWatch?.cancel();
    _folderPollTimer?.cancel();
    _watchedFolder = dirPath;
    try {
      _folderWatch = Directory(dirPath).watch().listen(
        (_) {
          if (generation != _folderWatchGeneration) return;
          _scheduleFolderIngest(generation);
        },
        onError: (_) {},
      );
    } catch (_) {
      _folderWatch = null;
    }
    // External volumes often drop file-system events. The same scan as the
    // Refresh button runs on a timer so new and replaced photos show up.
    ensureLiveFolderRefresh();
  }

  void _stopFolderWatch() {
    _folderIngestTimer?.cancel();
    _folderIngestTimer = null;
    _folderPollTimer?.cancel();
    _folderPollTimer = null;
    _folderWatch?.cancel();
    _folderWatch = null;
    _watchedFolder = null;
    _pendingIngest.clear();
  }

  void _scheduleFolderIngest(int generation) {
    _folderIngestTimer?.cancel();
    _folderIngestTimer = Timer(const Duration(milliseconds: 400), () {
      if (generation != _folderWatchGeneration) return;
      unawaited(_scanOpenFolder(announce: false));
    });
  }

  /// Adds pictures saved into the open folder without replacing the list.
  /// Files still being written stay out until the image container is complete.
  Future<void> _ingestFolderAdditions(int generation) async {
    final folder = _watchedFolder;
    if (folder == null || generation != _folderWatchGeneration) return;
    List<String> listed;
    try {
      listed = await _listSessionImages(folder);
    } catch (_) {
      return;
    }
    if (generation != _folderWatchGeneration) return;
    for (final path in listed) {
      if (!imagePaths.contains(path)) {
        if (_pendingIngest.contains(path)) continue;
        unawaited(_addImageWhenReady(path, generation));
        continue;
      }
      unawaited(_refreshIfReplaced(path, generation));
    }
  }

  Future<void> _refreshIfReplaced(String path, int generation) async {
    if (generation != _folderWatchGeneration) return;
    if (_pendingIngest.contains(path)) return;
    FileStat stat;
    try {
      stat = await File(path).stat();
    } catch (_) {
      return;
    }
    if (generation != _folderWatchGeneration) return;
    final modifiedMs = stat.modified.millisecondsSinceEpoch;
    final known = _fileLength.containsKey(path);
    if (!known) {
      _fileLength[path] = stat.size;
      _fileModifiedMs[path] = modifiedMs;
      return;
    }
    if (_fileModifiedMs[path] == modifiedMs) {
      _fileLength[path] = stat.size;
      return;
    }
    if (!_pendingIngest.add(path)) return;
    try {
      final ready = await waitForImageFileReady(path);
      if (!ready || generation != _folderWatchGeneration) return;
      if (!imagePaths.contains(path)) return;
      final after = await File(path).stat();
      _fileLength[path] = after.size;
      _fileModifiedMs[path] = after.modified.millisecondsSinceEpoch;
      _imageContentStamp[path] = imageContentStamp(path) + 1;
      notifyListeners();
      if (path == currentPath) unawaited(_refreshFrameIptc());
    } catch (_) {
    } finally {
      if (generation == _folderWatchGeneration) {
        _pendingIngest.remove(path);
      }
    }
  }

  Future<void> _addImageWhenReady(String path, int generation) async {
    if (imagePaths.contains(path) || !_pendingIngest.add(path)) return;
    try {
      final ready = await waitForImageFileReady(path);
      if (!ready || generation != _folderWatchGeneration) return;
      if (imagePaths.contains(path)) return;
      final folder = _watchedFolder;
      if (folder == null || p.dirname(path) != folder) return;
      await _insertCompletedImage(path);
    } finally {
      if (generation == _folderWatchGeneration) {
        _pendingIngest.remove(path);
      }
    }
  }

  Future<void> _insertCompletedImage(String path) async {
    final current = currentPath;
    await _recordCaptureTime(path);
    if (imagePaths.contains(path)) return;
    imagePaths.add(path);
    _sortImagePathsByCapture();
    if (current != null) {
      final index = imagePaths.indexOf(current);
      if (index >= 0) currentIndex = index;
    }
    try {
      final stat = await File(path).stat();
      _fileLength[path] = stat.size;
      _fileModifiedMs[path] = stat.modified.millisecondsSinceEpoch;
      _fileChangedMs[path] = stat.changed.millisecondsSinceEpoch;
    } catch (_) {}
    notifyListeners();
    if (_scanSerialsOnArrival) {
      unawaited(_checkArrivingSerial(path));
    }
    // Scan the new frame as soon as it lands — thumb + OCR (if on).
    warmThumbnailPaths([path]);
    _ocrScanOnArrival(path);
    unawaited(() async {
      final readMeta = await FloCaptionMark.readMeta([path]);
      floCaptionMetaByPath.addAll(readMeta);
      _adoptAiReviewMarks(readMeta);
      await _applyIptcTemplateOnImportToPath(path);
      // Reclassify never-opened frames so shared-boilerplate can update.
      await _classifyFolderCaptions(
        paths: List<String>.from(imagePaths),
        onlyNeverOpened: true,
      );
      notifyListeners();
    }());
  }

  Future<void> _applyIptcTemplateOnImportToPath(String imagePath) async {
    if (_prefs == null || !imagePaths.contains(imagePath)) return;
    try {
      final mode = await _prefs!.getIptcApplyMode();
      if (!mode.appliesOnLoad) return;
      final preset = await _loadSelectedIptcPreset();
      if (preset.isEmpty) return;
      final index = imagePaths.indexOf(imagePath);
      final cleared = await _loadIptcClearedFields();
      final fillGaps = await _prefs!.getIptcFillGapsOnly();
      final result = await IptcTemplateApplyService.applyToImage(
        imagePath,
        preset,
        imageIndex: index >= 0 ? index : null,
        replaceExisting: !fillGaps,
        preserveOnLoad: true,
        fillEmptyOnly: fillGaps,
        keepCaptionedPersonality: true,
        fieldsToClear: (!fillGaps && cleared.isNotEmpty) ? cleared : null,
      );
      if (result.success && !result.skipped) {
        captionedImages.remove(imagePath);
        savedImages.remove(imagePath);
        notifyListeners();
      }
      await _syncFileSig(imagePath);
    } catch (_) {}
  }

  Future<Map<String, String>> _loadSelectedIptcPreset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('selected_metadata_preset');
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, String>{};
      decoded.forEach((k, v) {
        final s = v?.toString().trim() ?? '';
        if (s.isNotEmpty) out[k.toString()] = s;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<Set<String>> _loadIptcClearedFields() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list =
          prefs.getStringList('selected_metadata_preset_cleared_fields');
      // Caption / Personality / Keywords stay on photos — blank template slots
      // must not wipe them on import, save, or FTP (stale prefs may still list
      // them from older builds).
      return FloCaptionMark.withoutProtectedClears(list?.toSet() ?? {});
    } catch (_) {
      return {};
    }
  }

  Future<void> _applyIptcTemplateOnImportIfEnabled() async {
    if (imagePaths.isEmpty || _prefs == null) return;
    try {
      final mode = await _prefs!.getIptcApplyMode();
      if (!mode.appliesOnLoad) return;
      final preset = await _loadSelectedIptcPreset();
      if (preset.isEmpty) return;
      final total = imagePaths.length;
      final cleared = await _loadIptcClearedFields();
      final fillGaps = await _prefs!.getIptcFillGapsOnly();
      var i = 0;
      for (final path in imagePaths) {
        final label = 'Applying your IPTC template · ${i + 1} of $total';
        if (sessionLoading) {
          _setSessionLoadingLabel(label);
        } else {
          statusMessage = label;
          notifyListeners();
        }
        final result = await IptcTemplateApplyService.applyToImage(
          path,
          preset,
          imageIndex: i,
          replaceExisting: !fillGaps,
          preserveOnLoad: true,
          fillEmptyOnly: fillGaps,
          keepCaptionedPersonality: true,
          fieldsToClear: (!fillGaps && cleared.isNotEmpty) ? cleared : null,
        );
        if (result.success && !result.skipped) {
          captionedImages.remove(path);
          savedImages.remove(path);
        }
        await _syncFileSig(path);
        i++;
      }
    } catch (e) {
      statusMessage = 'IPTC on import failed: $e';
    }
  }

  /// Applies the IPTC template when Apply-on-save is on.
  ///
  /// Returns true only when a template was actually written. Skipped modes
  /// (off / empty preset) return false so callers do not treat them as writes.
  Future<bool> _applyIptcTemplateOnSaveIfEnabled(String imagePath) async {
    if (_prefs == null) return false;
    try {
      if (!(await _prefs!.getIptcApplyMode()).appliesOnSave) {
        return false;
      }
      final preset = await _loadSelectedIptcPreset();
      final cleared = await _loadIptcClearedFields();
      if (preset.isEmpty && cleared.isEmpty) return false;
      final index = imagePaths.indexOf(imagePath);
      final result = await IptcTemplateApplyService.applyToImage(
        imagePath,
        preset,
        imageIndex: index >= 0 ? index : null,
        fieldsToClear: cleared.isNotEmpty ? cleared : null,
        keepCaptionedPersonality: true,
      );
      if (result.success) await _syncFileSig(imagePath);
      return result.success;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _applyIptcTemplateOnFtpIfEnabled(String imagePath) async {
    if (_prefs == null) return true;
    try {
      if (!(await _prefs!.getIptcApplyMode()).appliesOnFtp) {
        return true;
      }
      final preset = await _loadSelectedIptcPreset();
      final cleared = await _loadIptcClearedFields();
      if (preset.isEmpty && cleared.isEmpty) return true;
      final index = imagePaths.indexOf(imagePath);
      final result = await IptcTemplateApplyService.applyToImage(
        imagePath,
        preset,
        imageIndex: index >= 0 ? index : null,
        fieldsToClear: cleared.isNotEmpty ? cleared : null,
        keepCaptionedPersonality: true,
      );
      if (result.success) await _syncFileSig(imagePath);
      return result.success;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadCaptureTimes() async {
    final paths = List<String>.from(imagePaths);
    const chunk = 40;
    final total = paths.length;
    for (var i = 0; i < paths.length; i += chunk) {
      final end = i + chunk > paths.length ? paths.length : i + chunk;
      final slice = paths.sublist(i, end);
      final parsed = await _captureTimesFor(slice);
      for (final path in slice) {
        final captured = parsed[path];
        if (captured != null) {
          captureByPath[path] = captured;
          continue;
        }
        try {
          captureByPath[path] = await File(path).lastModified();
        } catch (_) {}
      }
      // Count only after the chunk finishes — never preview the next half.
      _setSessionLoadingLabel(
          'Sorting photos by capture time · $end of $total');
    }
    // Re-sort by capture time when available.
    _sortImagePathsByCapture();
  }

  /// Capture time first; equal times break ties by filename so a same-second
  /// burst stays in shot order (unstable equal-time sorts used to put the
  /// "last" burst frame immediately after the prior photo).
  void _sortImagePathsByCapture() {
    imagePaths.sort(_compareImagePathsByCapture);
  }

  int _compareImagePathsByCapture(String a, String b) {
    final ta = captureByPath[a];
    final tb = captureByPath[b];
    if (ta != null && tb != null) {
      final byTime = ta.compareTo(tb);
      if (byTime != 0) return byTime;
    } else if (ta != null) {
      return -1;
    } else if (tb != null) {
      return 1;
    }
    final byName =
        p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase());
    if (byName != 0) return byName;
    return a.compareTo(b);
  }

  /// One ExifTool process reads capture times for a batch of photos.
  Future<Map<String, DateTime>> _captureTimesFor(List<String> paths) async {
    if (paths.isEmpty) return const {};
    try {
      final proc = await ExiftoolHelper.run([
        '-j',
        '-DateTimeOriginal',
        '-SubSecTimeOriginal',
        '-d',
        '%Y:%m:%d %H:%M:%S',
        ...paths,
      ]);
      if (!proc.isSuccess || proc.stdoutText.trim().isEmpty) return const {};
      final decoded = jsonDecode(proc.stdoutText);
      if (decoded is! List) return const {};
      final found = <String, DateTime>{};
      for (final item in decoded) {
        if (item is! Map) continue;
        final source = item['SourceFile']?.toString();
        final parsed = _parseExifDate(
          item['DateTimeOriginal']?.toString() ?? '',
          subSec: item['SubSecTimeOriginal']?.toString(),
        );
        if (source == null || source.isEmpty || parsed == null) continue;
        found[source] = parsed;
      }
      return found;
    } catch (_) {
      return const {};
    }
  }

  void _rememberFileSig(String path, FileStat stat) {
    _fileLength[path] = stat.size;
    _fileModifiedMs[path] = stat.modified.millisecondsSinceEpoch;
    _fileChangedMs[path] = stat.changed.millisecondsSinceEpoch;
  }

  /// Sync length/mtime after *our* writes (IPTC, captions) so the folder
  /// watcher does not treat the change as a new picture and re-OCR.
  Future<void> _syncFileSig(String path) async {
    try {
      _rememberFileSig(path, await File(path).stat());
    } catch (_) {}
  }

  /// A graded JPEG replaced [path]. Drop cached previews and don't re-ingest.
  Future<void> noteImageFileReplaced(String path) async {
    OrientedImageBytes.evict(path);
    _imageContentStamp[path] = imageContentStamp(path) + 1;
    await _syncFileSig(path);
    notifyListeners();
    if (path == currentPath) unawaited(_refreshFrameIptc());
  }

  Future<void> _recordCaptureTime(String path) async {
    try {
      final proc = await ExiftoolHelper.run([
        '-j',
        '-DateTimeOriginal',
        '-SubSecTimeOriginal',
        '-d',
        '%Y:%m:%d %H:%M:%S',
        path,
      ]);
      if (proc.isSuccess && proc.stdoutText.trim().isNotEmpty) {
        final decoded = jsonDecode(proc.stdoutText);
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          final item = decoded.first as Map;
          final parsed = _parseExifDate(
            item['DateTimeOriginal']?.toString() ?? '',
            subSec: item['SubSecTimeOriginal']?.toString(),
          );
          if (parsed != null) {
            captureByPath[path] = parsed;
            return;
          }
        }
      }
    } catch (_) {}
    try {
      captureByPath[path] = await File(path).lastModified();
    } catch (_) {}
  }

  DateTime? _parseExifDate(String raw, {String? subSec}) {
    // 2024:06:09 19:08:56 — optional SubSecTimeOriginal for burst order.
    final m = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})')
        .firstMatch(raw);
    if (m == null) return null;
    var micro = 0;
    final sub = subSec?.trim() ?? '';
    if (sub.isNotEmpty && RegExp(r'^\d+$').hasMatch(sub)) {
      final padded =
          (sub.length >= 6 ? sub.substring(0, 6) : sub.padRight(6, '0'));
      micro = int.tryParse(padded) ?? 0;
    }
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
      0,
      micro,
    );
  }

  Future<void> _restoreSavedPrefs(String folder) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'caption_v2_saved_${folder.hashCode}';
    final list = prefs.getStringList(key) ?? const [];
    savedImages.addAll(list);
    final captionedKey = 'caption_v2_captioned_${folder.hashCode}';
    final captionedList = prefs.getStringList(captionedKey) ?? const [];
    captionedImages.addAll(captionedList);
  }

  Future<void> _persistSaved() async {
    if (imagePaths.isEmpty) return;
    final folder = p.dirname(imagePaths.first);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'caption_v2_saved_${folder.hashCode}',
      savedImages.toList(),
    );
    await prefs.setStringList(
      'caption_v2_captioned_${folder.hashCode}',
      captionedImages.toList(),
    );
  }

  /// Mark [paths] as saved (and optionally captioned) in session + on disk.
  /// Used after multi-photo caption apply / paste so thumbs and filters update.
  /// The latest FloFile-mark write; rename on save waits for it so the mark
  /// lands in the file before it moves.
  Future<void> _lastMarkWrite = Future<void>.value();

  Future<void> markPathsSaved(
    Iterable<String> paths, {
    bool captioned = true,
    String? captionHash,
    String? captionMode,
    String? captionLead,
    String? captionPeriod,
    bool clearFreeformFields = false,
  }) async {
    final targets = <String>[
      for (final path in paths)
        if (imagePaths.contains(path)) path,
    ];
    if (targets.isEmpty) return;
    savedImages.addAll(targets);
    _connectorDirty.removeAll(targets);
    if (captioned) {
      captionedImages.addAll(targets);
      _lastMarkWrite = FloCaptionMark.markSaved(
        targets,
        captionHash: captionHash,
        captionMode: captionMode,
        captionLead: captionLead,
        captionPeriod: captionPeriod,
        clearFreeformFields: clearFreeformFields,
      );
      unawaited(_lastMarkWrite.catchError((_) {}));
      for (final path in targets) {
        captionClassByPath[path] = CaptionFileClass.floSaved;
        floCaptionMetaByPath[path] = FloCaptionFileMeta(
          saved: true,
          hash: captionHash ?? '',
          mode: captionMode ?? '',
          lead: captionLead ?? '',
          period: captionPeriod ?? '',
        );
      }
    }
    await _persistSaved();
    notifyListeners();
  }

  /// Right-click Clear Caption: wipe Caption + Personality on disk and in the
  /// preview, and drop the FloFile captioned mark so thumbs show Needs caption.
  Future<int> clearCaptionsOnPaths(Iterable<String> paths) async {
    final targets = <String>[
      for (final path in paths)
        if (imagePaths.contains(path)) path,
    ];
    if (targets.isEmpty) return 0;

    final cleared = <String>[];
    for (final path in targets) {
      final ok = await writeIptcPanelValues(
        path,
        const {},
        fieldsToClear: const {'Caption', 'Personality'},
      );
      if (!ok) continue;
      cleared.add(path);
      _forgetCaption(path);
    }
    if (cleared.isEmpty) return 0;

    unawaited(FloCaptionMark.clearSaved(cleared));
    await _persistSaved();

    final current = currentPath;
    if (current != null && cleared.contains(current)) {
      clearFrameCaption();
    } else {
      notifyListeners();
    }
    return cleared.length;
  }

  /// Admin test helper: wipe Caption, Personality and Keywords from every
  /// photo in the set (on disk) and mark them all Needs caption / unsaved,
  /// so a set can be captioned again from scratch. FTP sent marks are kept.
  /// [onProgress] gets (photos done, total) after each photo. Returns how
  /// many photos were wiped.
  Future<int> adminWipeAllCaptions({
    void Function(int done, int total)? onProgress,
  }) async {
    final targets = List<String>.of(imagePaths);
    if (targets.isEmpty) return 0;
    final cleared = <String>[];
    for (var i = 0; i < targets.length; i++) {
      final path = targets[i];
      try {
        // An empty list clears IPTC Keywords and the XMP Subject aliases.
        await IptcTemplateApplyService.applyKeywords(path, '');
        final ok = await writeIptcPanelValues(
          path,
          const {},
          fieldsToClear: const {'Caption', 'Personality'},
        );
        if (ok) {
          cleared.add(path);
          _forgetCaption(path);
        }
      } catch (_) {}
      onProgress?.call(i + 1, targets.length);
    }
    if (cleared.isNotEmpty) {
      unawaited(FloCaptionMark.clearSaved(cleared));
      await _persistSaved();
    }
    final current = currentPath;
    if (current != null && cleared.contains(current)) {
      clearFrameCaption();
    } else {
      notifyListeners();
    }
    return cleared.length;
  }

  /// Mark As → Needs Caption: checked means uncaptioned; toggling writes the
  /// FloFile captioned mark without changing Caption / Personality text.
  Future<void> setPathsNeedsCaption(
    Iterable<String> paths, {
    required bool needsCaption,
  }) async {
    final targets = <String>[
      for (final path in paths)
        if (imagePaths.contains(path)) path,
    ];
    if (targets.isEmpty) return;

    if (needsCaption) {
      final removed = <String>[
        for (final path in targets)
          if (captionedImages.remove(path)) path,
      ];
      if (removed.isEmpty) return;
      unawaited(FloCaptionMark.clearSaved(removed));
    } else {
      final newly = <String>[
        for (final path in targets)
          if (captionedImages.add(path)) path,
      ];
      savedImages.addAll(targets);
      if (newly.isEmpty) return;
      unawaited(FloCaptionMark.markSaved(newly));
    }
    await _persistSaved();
    notifyListeners();
  }

  /// Mark As → Needs FTP: checked means not yet sent; toggling only the session
  /// FTP badge (does not upload or delete FTP history).
  void setPathsNeedsFtp(
    Iterable<String> paths, {
    required bool needsFtp,
  }) {
    final targets = <String>[
      for (final path in paths)
        if (imagePaths.contains(path)) path,
    ];
    if (targets.isEmpty) return;

    var changed = false;
    if (needsFtp) {
      for (final path in targets) {
        changed = sentImages.remove(path) || changed;
      }
    } else {
      final before = sentImages.length;
      sentImages.addAll(targets);
      savedImages.addAll(targets);
      changed = sentImages.length != before;
    }
    if (!changed) return;
    queuedCount = savedNotSentCount;
    notifyListeners();
  }

  Future<void> _refreshFtpDestination() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final previous = ftpProfileName;
    final current = await prefs.getCurrentFtpProfile();
    if (current != null && current.isNotEmpty) {
      ftpProfileName = current;
      destinationLabel = '$current · FTP';
    } else {
      ftpProfileName = null;
      destinationLabel = 'Photoshelter · FTP';
    }
    // Profile switched mid-session — ask again on the next send.
    if (ftpProfileName != previous) {
      _ftpDestinationConfirmedThisSession = false;
    }
  }

  void _onFtpProfilesChanged() {
    unawaited(() async {
      await _refreshFtpDestination();
      notifyListeners();
    }());
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  void selectPlayer(
    Player player, {
    required bool isHome,
    PlayerInputSource source = PlayerInputSource.user,
    String? recognitionDetail,
    bool advanceTab = true,
  }) {
    if (source == PlayerInputSource.user &&
        _consumePinModePlayer(player, isHome: isHome)) {
      return;
    }
    captionSelectionStarted = true;
    _clearTeamPlayersSubject();
    final hadVerb = hasVerbSelection;
    final existingIndex = selectedPlayers.indexWhere(
      (row) => row.isHome == isHome && _samePlayer(row.player, player),
    );
    final removed = existingIndex >= 0;
    if (removed) {
      selectedPlayers.removeAt(existingIndex);
    } else {
      selectedPlayers.add(RosterHit(
        player: player,
        isHome: isHome,
        source: source,
        recognitionDetail: recognitionDetail,
      ));
      if (!StaffLine.isStaffPlayer(player) && _autoCaptionWriting != true) {
        _rememberRecentPick(player, isHome: isHome);
        _learnJerseyToneFromPick(player, isHome: isHome);
      }
    }
    // Player caption turns Freeform off.
    if (selectedPlayers.isNotEmpty && freeformMode) {
      pendingFreeformPlayerUndo = _captureCaptionUndoSnapshot();
      _turnFreeformOff(notify: false);
    }
    manualCaptionOverride = null;
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();
    _syncKeywords();
    if (removed) _restoreFloClicksAfterUnclick(player, isHome: isHome);
    if (advanceTab && autoAdvanceTabs && !removed && !hadVerb) {
      // Player first, no verb yet → Verbs tab (same order as desktop columns).
      columnFocus = 1;
    }
    notifyListeners();
  }

  /// Toggle a coaching-staff line into [selectedPlayers] (synthetic [Player]).
  void toggleStaffLine(
    StaffLine line, {
    required bool isHome,
    bool advanceTab = true,
  }) {
    selectPlayer(
      line.toSyntheticPlayer(),
      isHome: isHome,
      advanceTab: advanceTab,
    );
  }

  bool isStaffSelected(StaffLine line, {required bool isHome}) {
    return isPlayerSelected(line.toSyntheticPlayer(), isHome: isHome);
  }

  List<StaffLine> staffForSide({required bool isHome}) =>
      isHome ? homeStaff : awayStaff;

  static String _ocrPlayerKey(Player player, {required bool isHome}) =>
      '${isHome ? 'h' : 'a'}|${player.playerId ?? player.fullName}|'
      '${player.jerseyNumber ?? ''}';

  void _rememberRecentPick(Player player, {required bool isHome}) {
    final path = currentPath;
    if (path == null) return;
    final key = _ocrPlayerKey(player, isHome: isHome);
    _playerPickFrames.putIfAbsent(key, () => <String>{}).add(path);
    _lastPickedPlayerKey = key;
    _recentPicks.removeWhere((p) => p.playerKey == key);
    _recentPicks.add(_RecentPick(
      playerKey: key,
      isHome: isHome,
      capturedAt: captureByPath[path],
      frameIndex: currentIndex,
    ));
    while (_recentPicks.length > 40) {
      _recentPicks.removeAt(0);
    }
  }

  /// A pick that agrees with an OCR jersey read tells us which bench is dark.
  void _learnJerseyToneFromPick(Player player, {required bool isHome}) {
    if (homeWearsDarkOverride != null) return;
    final key = _ocrPlayerKey(player, isHome: isHome);
    final jersey = _normalizeJerseyKey(player.jerseyNumber);
    String? tone;
    for (final s in jerseySuggestions) {
      if (s.jerseyTone == null) continue;
      if (_ocrPlayerKey(s.player, isHome: s.isHome) == key) {
        tone = s.jerseyTone;
        break;
      }
      // Same number read on the other bench — the user corrected the side,
      // so the tone belongs to the picked side.
      if (jersey != null &&
          s.matchKind == JerseyOcrMatchKind.jersey &&
          _normalizeJerseyKey(s.jersey) == jersey) {
        tone = s.jerseyTone;
      }
    }
    if (tone == null) return;
    final saysHomeDark = (tone == 'dark') == isHome;
    _homeDarkVotes = (_homeDarkVotes + (saysHomeDark ? 1 : -1)).clamp(-6, 6);
  }

  /// Shift continuity: how strongly recent frames vouch for [playerKey].
  double _recentPickBoost(String playerKey) {
    final path = currentPath;
    if (path == null || _recentPicks.isEmpty) return 0;
    final now = captureByPath[path];
    var best = 0.0;
    for (final pick in _recentPicks) {
      if (pick.playerKey != playerKey) continue;
      double boost;
      if (now != null && pick.capturedAt != null) {
        final gap = now.difference(pick.capturedAt!).inMilliseconds.abs();
        if (gap <= 6000) {
          boost = 0.12;
        } else if (gap <= 25000) {
          boost = 0.07;
        } else if (gap <= 90000) {
          boost = 0.03;
        } else {
          boost = 0;
        }
      } else {
        final frames = (pick.frameIndex - currentIndex).abs();
        boost = frames <= 2 ? 0.10 : (frames <= 6 ? 0.05 : 0);
      }
      if (boost > best) best = boost;
    }
    return best;
  }

  /// Which bench the user has been working lately (−1 away … +1 home).
  double _recentSideLean() {
    final path = currentPath;
    if (path == null || _recentPicks.isEmpty) return 0;
    final now = captureByPath[path];
    var home = 0, away = 0;
    for (final pick in _recentPicks.reversed.take(8)) {
      if (now != null && pick.capturedAt != null) {
        if (now.difference(pick.capturedAt!).inMilliseconds.abs() > 180000) {
          continue;
        }
      } else if ((pick.frameIndex - currentIndex).abs() > 12) {
        continue;
      }
      if (pick.isHome) {
        home++;
      } else {
        away++;
      }
    }
    final total = home + away;
    if (total == 0) return 0;
    return (home - away) / total;
  }

  /// Names and verb labels the speech recognizer should favour (last names
  /// first; Apple uses at most 100).
  List<String> get voicePickHints {
    // Game timing first, so it always fits under the 100-hint limit.
    final out = <String>{
      'pregame',
      'postgame',
      'overtime',
      timingUnitNoun,
      'first $timingUnitNoun',
      'second $timingUnitNoun',
      'third $timingUnitNoun',
    };
    final rosters = [homeRoster, if (!singleTeamMode) awayRoster];
    for (final roster in rosters) {
      for (final p in roster) {
        final first = p.firstName.trim();
        final full = p.fullName.trim();
        final last = first.isNotEmpty && full.startsWith('$first ')
            ? full.substring(first.length + 1).trim()
            : full;
        if (last.isNotEmpty) out.add(last);
      }
    }
    for (final verb in _verbCatalog.byKey.values) {
      if (verb.label.trim().isNotEmpty) out.add(verb.label.trim());
    }
    return out.take(100).toList();
  }

  /// Read a spoken line ("home 34 Matthews scores") against this game's
  /// rosters and verbs.
  VoicePickResult parseVoicePick(String transcript) {
    return VoicePickParser.parse(
      transcript,
      homeRoster: homeRoster,
      awayRoster: singleTeamMode ? const [] : awayRoster,
      verbs: [
        for (final v in _verbCatalog.byKey.values)
          VoiceVerbOption(
            key: v.key,
            phrases: [v.label, v.singularPhrase, v.pluralPhrase, v.ingPhrase],
          ),
      ],
      homeTeam: homeTeam,
      awayTeam: awayTeam,
      sport: sport,
    );
  }

  /// Switch pre / in / post game or the period, inning, quarter or half.
  /// Returns a short label for what changed, or null with a note added.
  String? _applyVoiceTiming(VoiceTiming timing, List<String> notes) {
    final s = sport.toLowerCase();
    switch (timing.kind) {
      case VoiceTimingKind.pre:
        if (!preGame) setPre(true);
        return 'Pre-game';
      case VoiceTimingKind.post:
        if (!postGame) setPost(true);
        return 'Post-game';
      case VoiceTimingKind.game:
        activateInning();
        return 'Game';
      case VoiceTimingKind.overtime:
        final n = s == 'baseball'
            ? math.max(inning, timingRegulationCount) + 1
            : timingRegulationCount + 1;
        setInning(n.clamp(1, timingMaxInning));
        return inningLabel;
      case VoiceTimingKind.half:
        final n = timing.number ?? 1;
        if (n < 1 || n > 2) {
          notes.add('No ${timing.heard} in this sport');
          return null;
        }
        if (supportsTimingHalves) {
          setTimingHalf('${n}H');
          return '${n}H';
        }
        if (s == 'soccer') {
          setInning(n);
          return inningLabel;
        }
        notes.add('This sport has no halves');
        return null;
      case VoiceTimingKind.period:
        final n = timing.number ?? 1;
        if (n < 1 || n > timingMaxInning) {
          notes.add('No ${timing.heard} in this game');
          return null;
        }
        if (supportsTimingHalves && !timingByQuarter) {
          setTimingByQuarter(true);
        }
        setInning(n);
        return inningLabel;
    }
  }

  /// Select what was heard. Players already selected stay selected (never
  /// toggled off); the verb replaces the current one.
  VoicePickResult applyVoicePick(String transcript) {
    final result = parseVoicePick(transcript);
    final notes = [...result.notes];
    // Naming the players replaces an unverified auto-caption.
    if (result.players.isNotEmpty && autoCaptionNeedsCheck) undoAutoCaption();
    final timing = result.timing;
    // Timing first: switching to pre / post game can drop a verb that
    // doesn't fit, and the spoken verb should win.
    final timingLabel =
        timing == null ? null : _applyVoiceTiming(timing, notes);
    // With the Firebar open (its layout has the mic built in), spoken picks
    // are the bar's picks too: same chips, same ⌘Z.
    final intoFirebar =
        searchOpen && (result.players.isNotEmpty || result.verbKey != null);
    if (intoFirebar) {
      _pushFirebarUndoSnapshot();
      _adoptFirebarCaptionPlayers();
    }
    for (final pick in result.players) {
      if (isPlayerSelected(pick.player, isHome: pick.isHome)) continue;
      selectPlayer(
        pick.player,
        isHome: pick.isHome,
        source: PlayerInputSource.voice,
        recognitionDetail: 'Heard ${pick.heard} in “${transcript.trim()}”',
        advanceTab: false,
      );
    }
    final verb = result.verbKey;
    // "National anthem" with no timing said, while the photo is set to the
    // game: a pre- or post-game-only verb sets that timing first, as the
    // Claude connector does, instead of being turned away.
    var timingSet = timingLabel;
    if (verb != null && timing == null && !verbFitsTiming(verb)) {
      final def = verbDefinition(verb) ?? _verbIndexResolve(verb);
      if (def != null && def.fitsPhase(GamePhase.pre)) {
        setPre(true);
        timingSet = 'Pre-game';
      } else if (def != null && def.fitsPhase(GamePhase.post)) {
        setPost(true);
        timingSet = 'Post-game';
      }
    }
    if (verb != null && selectedVerb != verb) {
      selectVerb(verb);
    }
    // Still not picked (it can't be used at the timing that was said): say
    // why on the bar rather than ticking the words as if it worked.
    final verbTaken = verb == null || selectedVerb == verb;
    if (!verbTaken) notes.add(verbTimingBlockedMessage(verb));
    if (intoFirebar) {
      _clearFirebarOptions();
      _syncFirebarToSelection();
    }
    final bits = <String>[
      if (timingSet != null) timingSet,
      for (final p in result.players)
        '${p.player.jerseyNumber ?? ''} ${p.player.fullName}'.trim(),
      if (verb != null && verbTaken) verbDefinition(verb)?.label ?? verb,
    ];
    final heard = transcript.trim();
    if (heard.isEmpty) {
      statusMessage = 'Voice: nothing heard';
    } else if (bits.isEmpty) {
      statusMessage = 'Voice: “$heard” — no match'
          '${notes.isEmpty ? '' : ' (${notes.join('; ')})'}';
    } else {
      statusMessage = 'Voice: ${bits.join(' · ')}'
          '${notes.isEmpty ? '' : ' (${notes.join('; ')})'}';
    }
    notifyListeners();
    return VoicePickResult(
      transcript: result.transcript,
      players: result.players,
      verbKey: verbTaken ? result.verbKey : null,
      verbHeard: verbTaken ? result.verbHeard : null,
      timing: timingLabel == null ? null : timing,
      notes: notes,
      unusedWords: result.unusedWords,
      ambiguousNumbers: result.ambiguousNumbers,
    );
  }

  /// Select from an OCR / text-recognition suggestion.
  void selectPlayerFromTextRecognition(JerseyOcrSuggestion match) {
    final detail = match.matchKind == JerseyOcrMatchKind.jersey
        ? 'Jersey #${match.matchedText.trim()}'
        : 'Name “${match.matchedText.trim()}”';
    selectPlayer(
      match.player,
      isHome: match.isHome,
      source: PlayerInputSource.textRecognition,
      recognitionDetail: detail,
    );
  }

  bool get canUseLastCustomPlayer => lastCustomPlayerName.trim().isNotEmpty;

  void rememberLastCustomPlayer({
    required String fullName,
    String? jerseyNumber,
  }) {
    final name = fullName.trim();
    if (name.isEmpty) return;
    lastCustomPlayerName = name;
    lastCustomPlayerJersey = jerseyNumber?.trim() ?? '';
  }

  Player? findRosterPlayer({
    required bool isHome,
    required String fullName,
    String? jerseyNumber,
  }) {
    final name = fullName.trim();
    if (name.isEmpty) return null;
    final jersey = jerseyNumber?.trim();
    final jerseyKey = (jersey == null || jersey.isEmpty) ? null : jersey;
    final roster = isHome ? homeRoster : awayRoster;
    for (final player in roster) {
      if (player.fullName.trim() != name) continue;
      final playerJersey = (player.jerseyNumber ?? '').trim();
      final playerKey = playerJersey.isEmpty ? null : playerJersey;
      if (playerKey == jerseyKey) return player;
    }
    return null;
  }

  /// Adds a typed custom name to the home/away roster and selects it.
  /// Returns an error message on jersey conflict; null on success.
  String? addCustomPlayer({
    required bool isHome,
    required String fullName,
    String? jerseyNumber,
    String? position,
  }) {
    final name = fullName.trim();
    if (name.isEmpty) return 'Enter a player name.';
    final jersey = jerseyNumber?.trim();
    final jerseyKey = (jersey == null || jersey.isEmpty) ? null : jersey;
    final roster = isHome ? homeRoster : awayRoster;
    final existing = findRosterPlayer(
      isHome: isHome,
      fullName: name,
      jerseyNumber: jerseyKey,
    );
    if (existing != null) {
      rememberLastCustomPlayer(fullName: name, jerseyNumber: jerseyKey);
      if (!isPlayerSelected(existing, isHome: isHome)) {
        selectPlayer(
          existing,
          isHome: isHome,
          source: PlayerInputSource.typed,
        );
      } else {
        notifyListeners();
      }
      return null;
    }
    if (jerseyKey != null) {
      final taken = roster.any(
        (p) => (p.jerseyNumber ?? '').trim() == jerseyKey,
      );
      if (taken) return 'Jersey #$jerseyKey is already on this team.';
    }
    final player = Player(
      fullName: name,
      firstName: name.split(RegExp(r'\s+')).first,
      jerseyNumber: jerseyKey,
      displayName: jerseyKey == null ? name : '$name #$jerseyKey',
      position: position?.trim().isEmpty ?? true ? null : position!.trim(),
    );
    final next = _sortPlayers([...roster, player]);
    if (isHome) {
      homeRoster = next;
    } else {
      awayRoster = next;
    }
    rememberLastCustomPlayer(fullName: name, jerseyNumber: jerseyKey);
    // Always select the new custom name (don't toggle off if somehow present).
    final already = selectedPlayers.any(
      (row) => row.isHome == isHome && _samePlayer(row.player, player),
    );
    if (!already) {
      selectPlayer(
        player,
        isHome: isHome,
        source: PlayerInputSource.typed,
      );
    } else {
      notifyListeners();
    }
    _scheduleJerseyOcr();
    return null;
  }

  /// Adds/selects a typed custom player. When [pin] is true, also pins them.
  String? commitCustomPlayer({
    required bool isHome,
    required String fullName,
    String? jerseyNumber,
    bool pin = false,
  }) {
    final error = addCustomPlayer(
      isHome: isHome,
      fullName: fullName,
      jerseyNumber: jerseyNumber,
    );
    if (error != null) return error;
    if (!pin) return null;
    final player = findRosterPlayer(
      isHome: isHome,
      fullName: fullName,
      jerseyNumber: jerseyNumber,
    );
    if (player == null) return null;
    if (!isPlayerPinned(player, isHome: isHome)) {
      pinnedPlayer = RosterHit(player: player, isHome: isHome);
      notifyListeners();
    }
    return null;
  }

  /// Toggle pin for the typed custom player (commits first if needed).
  String? toggleCustomPlayerPin({
    required bool isHome,
    required String fullName,
    String? jerseyNumber,
  }) {
    final name = fullName.trim();
    if (name.isEmpty && lastCustomPlayerName.isEmpty) return null;
    final effectiveName = name.isEmpty ? lastCustomPlayerName : name;
    final effectiveJersey = name.isEmpty
        ? (lastCustomPlayerJersey.isEmpty ? null : lastCustomPlayerJersey)
        : jerseyNumber;
    final existing = findRosterPlayer(
      isHome: isHome,
      fullName: effectiveName,
      jerseyNumber: effectiveJersey,
    );
    if (existing != null && isPlayerPinned(existing, isHome: isHome)) {
      unpinPlayer();
      return null;
    }
    return commitCustomPlayer(
      isHome: isHome,
      fullName: effectiveName,
      jerseyNumber: effectiveJersey,
      pin: true,
    );
  }

  /// Replaces [original] on the home or away roster. Jersey conflicts with a
  /// different player are rejected. Selection follows the renamed player.
  String? updatePlayer({
    required bool isHome,
    required Player original,
    required String fullName,
    String? jerseyNumber,
  }) {
    final name = fullName.trim();
    if (name.isEmpty) return 'Enter a player name.';
    final jerseyKey = _normalizeJerseyKey(jerseyNumber);
    final roster = isHome ? homeRoster : awayRoster;
    if (jerseyKey != null) {
      final taken = roster.any(
        (player) =>
            (player.jerseyNumber ?? '').trim() == jerseyKey &&
            !_samePlayer(player, original),
      );
      if (taken) return 'Jersey #$jerseyKey is already on this team.';
    }
    final updated = Player(
      fullName: name,
      firstName: name.split(RegExp(r'\s+')).first,
      jerseyNumber: jerseyKey,
      displayName: jerseyKey == null ? name : '$name #$jerseyKey',
      playerId: original.playerId,
      position: original.position,
    );
    final next = _sortPlayers([
      for (final player in roster)
        _samePlayer(player, original) ? updated : player,
    ]);
    if (isHome) {
      homeRoster = next;
    } else {
      awayRoster = next;
    }
    for (var i = 0; i < selectedPlayers.length; i++) {
      final row = selectedPlayers[i];
      if (row.isHome == isHome && _samePlayer(row.player, original)) {
        selectedPlayers[i] = row.copyWith(player: updated);
      }
    }
    if (pinnedPlayer != null &&
        pinnedPlayer!.isHome == isHome &&
        _samePlayer(pinnedPlayer!.player, original)) {
      pinnedPlayer = pinnedPlayer!.copyWith(player: updated);
    }
    _syncPrimaryPlayer();
    manualCaptionOverride = null;
    notifyListeners();
    return null;
  }

  /// Drops [player] from the home or away roster for this session.
  ///
  /// A player with no jersey lives in the number view's "No number" band.
  /// Removing one clears every unnumbered player on that team, so the band
  /// goes away with them.
  void removePlayer({
    required bool isHome,
    required Player player,
  }) {
    final clearUnnumbered = !_hasRosterJersey(player);
    bool drop(Player candidate) {
      if (clearUnnumbered && !_hasRosterJersey(candidate)) return true;
      return _samePlayer(candidate, player);
    }

    final roster = isHome ? homeRoster : awayRoster;
    final next = [
      for (final item in roster)
        if (!drop(item)) item
    ];
    if (isHome) {
      homeRoster = next;
    } else {
      awayRoster = next;
    }
    selectedPlayers.removeWhere(
      (row) => row.isHome == isHome && drop(row.player),
    );
    final pinned = pinnedPlayer;
    if (pinned != null && pinned.isHome == isHome && drop(pinned.player)) {
      pinnedPlayer = null;
    }
    manualCaptionOverride = null;
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();
    _syncKeywords();
    notifyListeners();
  }

  /// Jersey the number grid can place in a numbered row (0–99).
  bool _hasRosterJersey(Player player) {
    var raw = player.jerseyNumber?.trim() ?? '';
    while (raw.startsWith('#')) {
      raw = raw.substring(1).trim();
    }
    final number = int.tryParse(raw);
    return number != null && number >= 0 && number <= 99;
  }

  void _syncPrimaryPlayer() {
    if (selectedPlayers.isEmpty) {
      selectedPlayer = null;
      _syncPersonality();
      return;
    }
    selectedPlayer = selectedPlayers.first.player;
    selectedIsHome = selectedPlayers.first.isHome;
    _syncPersonality();
  }

  void _syncPersonality() {
    if (!showPersonalityField) return;
    final merged = <String>[];
    final seen = <String>{};
    void add(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty || !seen.add(trimmed.toLowerCase())) return;
      merged.add(trimmed);
    }

    // Pin-only (session default, not this frame's clicks): keep embedded IPTC
    // Personality. Fall through to selected players only when the file had none.
    if (!_frameHasUserClicks && !hasTeamPlayersSubject) {
      if (_basePersonalityNames.isNotEmpty) {
        for (final name in _basePersonalityNames) {
          add(name);
        }
        personality = _normalizeGettyPersonality(merged.join(';'));
        return;
      }
    }

    // Once FloFile captioning is active, Personality is the selected players
    // only — same as classic V1. Do not keep IPTC leftovers such as Photo
    // Mechanic's "PLAYERS IN FRAME" reminder text.
    if (captionSelectionStarted || selectedPlayers.isNotEmpty) {
      _basePersonalityNames.clear();
      for (final row in selectedPlayers) {
        add(row.player.fullName);
      }
      personality = _normalizeGettyPersonality(merged.join(';'));
      return;
    }

    for (final name in _basePersonalityNames) {
      add(name);
    }
    personality = _normalizeGettyPersonality(merged.join(';'));
  }

  void setSelectedPlayers(Iterable<RosterHit> players) {
    captionSelectionStarted = true;
    _clearTeamPlayersSubject();
    selectedPlayers.clear();
    for (final row in players) {
      if (!isPlayerSelected(row.player, isHome: row.isHome)) {
        selectedPlayers.add(row);
      }
    }
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();
    notifyListeners();
  }

  void setPersonality(String value) {
    personality = _normalizeGettyPersonality(value);
    _basePersonalityNames
      ..clear()
      ..addAll(_parseMetadataList(personality).where(
        (name) => !selectedPlayers.any(
          (row) => row.player.fullName.toLowerCase() == name.toLowerCase(),
        ),
      ));
    notifyListeners();
  }

  void setHeadline(String value) {
    headline = value;
    metadataDirty = true;
    notifyListeners();
  }

  void setKeywords(String value) {
    keywords = _dedupeMetadataList(value, separator: ', ');
    _baseKeywordKeys
      ..clear()
      ..addAll(_parseMetadataList(keywords).map((e) => e.toLowerCase()));
    _managedKeywordKeys.clear();
    metadataDirty = true;
    notifyListeners();
  }

  /// Jersey shorthand typed in the caption box: `h34 `, `v88 `, `hh27 `.
  static final RegExp _captionJerseyTokenPattern = RegExp(
    r'(?:^|(?<=\s))([hH]{1,2}|[vV]{1,2})(\d{1,3}) ',
  );

  /// True when [value] is only home/visitor jersey codes (no free text).
  static final RegExp _captionJerseyOnlyPattern = RegExp(
    r'^([hv]{1,2}\d{1,3}\s*)+$',
    caseSensitive: false,
  );

  /// Sets the typed caption override.
  ///
  /// Pass [notify]: false while the caption field is focused so each keystroke
  /// does not rebuild the whole Caption V2 tree (rosters, verbs, photo column).
  /// Call [commitManualCaptionEdits] on focus loss to refresh provenance UI.
  /// Jersey-token expansion always notifies so roster selection stays in sync.
  ///
  /// In Freeform (not frozen): keep lead live while the text still ends with
  /// (" " + matchupClause + templateTail). Otherwise freeze.
  void setManualCaption(String? value, {bool notify = true}) {
    if (value == null) {
      if (manualCaptionOverride == null &&
          freeformLead.isEmpty &&
          !freeformMode) {
        if (notify) notifyListeners();
        return;
      }
      manualCaptionOverride = null;
      freeformLead = '';
      freeformFrozen = false;
      if (notify) notifyListeners();
      return;
    }

    final expanded = _expandCaptionJerseyTokens(value);
    if (expanded != null) {
      for (final hit in expanded.players) {
        _ensurePlayerSelected(hit.player, isHome: hit.isHome);
      }
      captionSelectionStarted = true;
      _turnFreeformOff(notify: false);
      if (expanded.clearManual) {
        manualCaptionOverride = null;
      } else {
        manualCaptionOverride = expanded.text;
      }
      _syncPrimaryPlayer();
      _syncKeywords();
      notifyListeners();
      return;
    }

    if (freeformMode && !hasCaptionSubject) {
      if (value.trim().isEmpty) {
        freeformLead = '';
        freeformFrozen = false;
        manualCaptionOverride = null;
        captionSelectionStarted = true;
        if (notify) notifyListeners();
        return;
      }
      if (!freeformFrozen && _applyFreeformCaptionEdit(value)) {
        manualCaptionOverride = null;
        captionSelectionStarted = hasFreeformLead;
        if (notify) notifyListeners();
        return;
      }
      // Freeze: keep exact typed text.
      freeformFrozen = true;
      manualCaptionOverride = value;
      captionSelectionStarted = value.trim().isNotEmpty;
      if (notify) notifyListeners();
      return;
    }

    if (currentCaptionClass == CaptionFileClass.external) {
      externalCaptionEdited = true;
    }

    if (manualCaptionOverride == value) {
      if (notify) notifyListeners();
      return;
    }
    manualCaptionOverride = value;
    if (notify) notifyListeners();
  }

  /// Pulls [freeformLead] when the caption still ends with the live clause+tail.
  bool _applyFreeformCaptionEdit(String edited) {
    final clause = freeformMatchupClause();
    if (clause.isEmpty) return false;

    final savedLead = freeformLead;
    freeformLead = '';
    final emptyFull = buildCaptionSentence();
    freeformLead = savedLead;

    final clauseLower = clause.toLowerCase();
    final emptyLower = emptyFull.toLowerCase();
    final emptyClauseIdx = emptyLower.indexOf(clauseLower);
    if (emptyClauseIdx < 0) return false;

    final expectedFromClause = emptyFull.substring(emptyClauseIdx);
    final editedLower = edited.toLowerCase();
    final editedClauseIdx = editedLower.indexOf(clauseLower);
    if (editedClauseIdx < 0) return false;

    String norm(String s) =>
        s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    if (norm(edited.substring(editedClauseIdx)) != norm(expectedFromClause)) {
      return false;
    }

    final emptyPrefix = emptyFull.substring(0, emptyClauseIdx);
    final editedPrefix = edited.substring(0, editedClauseIdx);
    if (emptyPrefix.trim().isEmpty) {
      freeformLead = editedPrefix.trim();
      return true;
    }
    if (editedPrefix.toLowerCase().startsWith(emptyPrefix.toLowerCase())) {
      freeformLead = editedPrefix.substring(emptyPrefix.length).trim();
      return true;
    }
    return false;
  }

  /// Flushes caption-presentation listeners after silent typing (focus loss).
  void commitManualCaptionEdits() {
    if (hasFreeformLead && !freeformFrozen) {
      freeformLead = freeformLead.trim();
    }
    notifyListeners();
  }

  /// Expands completed `h34 ` / `v88 ` tokens in caption text.
  ///
  /// Returns null when nothing resolved. [clearManual] is true when the input
  /// was only jersey codes so the formula caption can take over.
  _CaptionJerseyExpansion? _expandCaptionJerseyTokens(String value) {
    final matches = _captionJerseyTokenPattern.allMatches(value).toList();
    if (matches.isEmpty) return null;

    final players = <RosterHit>[];
    final buffer = StringBuffer();
    var cursor = 0;
    var anyResolved = false;
    String? missingJersey;

    for (final match in matches) {
      buffer.write(value.substring(cursor, match.start));
      final prefix = match.group(1)!.toLowerCase();
      final jersey = match.group(2)!;
      final isHome = prefix.startsWith('h');
      final roster = isHome ? homeRoster : awayRoster;
      Player? found;
      for (final player in roster) {
        if ((player.jerseyNumber ?? '').trim() == jersey) {
          found = player;
          break;
        }
      }
      if (found != null) {
        anyResolved = true;
        players.add(RosterHit(player: found, isHome: isHome));
        buffer.write('${found.fullName} ');
      } else {
        missingJersey = jersey;
        buffer.write(value.substring(match.start, match.end));
      }
      cursor = match.end;
    }
    buffer.write(value.substring(cursor));

    if (!anyResolved) {
      if (missingJersey != null) {
        statusMessage = 'No player wearing #$missingJersey';
      }
      return null;
    }

    return _CaptionJerseyExpansion(
      text: buffer.toString(),
      players: players,
      clearManual: _captionJerseyOnlyPattern.hasMatch(value.trim()),
    );
  }

  void _ensurePlayerSelected(Player player, {required bool isHome}) {
    final exists = selectedPlayers.any(
      (row) => row.isHome == isHome && _samePlayer(row.player, player),
    );
    if (!exists) {
      selectedPlayers.add(RosterHit(player: player, isHome: isHome));
    }
  }

  /// Removes the most recently added selected player (codes or clicks).
  ///
  /// Returns true when a player was removed.
  bool removeLastSelectedPlayer() {
    if (selectedPlayers.isEmpty) return false;
    selectedPlayers.removeLast();
    manualCaptionOverride = null;
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();
    _syncKeywords();
    if (selectedPlayers.isEmpty && !hasVerbSelection) {
      captionSelectionStarted = false;
    }
    notifyListeners();
    return true;
  }

  /// Keyboard / caption player codes: `h34`, `v88`, `hh27`, `vv15`.
  ///
  /// Selects the matching roster player without toggling off. Returns true
  /// when a player was found.
  bool selectPlayerByCode(String code) {
    final match = RegExp(
      r'^([hv])\1?(\d{1,3})$',
      caseSensitive: false,
    ).firstMatch(code.trim());
    if (match == null) return false;
    final isHome = match.group(1)!.toLowerCase() == 'h';
    if (singleTeamMode && !isHome) return false;
    final jersey = match.group(2)!;
    final roster = isHome ? homeRoster : awayRoster;
    Player? found;
    for (final player in roster) {
      if ((player.jerseyNumber ?? '').trim() == jersey) {
        found = player;
        break;
      }
    }
    if (found == null) {
      statusMessage = 'No player wearing #$jersey';
      notifyListeners();
      return false;
    }
    _ensurePlayerSelected(found, isHome: isHome);
    captionSelectionStarted = true;
    manualCaptionOverride = null;
    _clearTeamPlayersSubject();
    _rememberRecentPick(found, isHome: isHome);
    _syncPrimaryPlayer();
    _syncKeywords();
    statusMessage = null;
    notifyListeners();
    return true;
  }

  Future<void> applyTransferredCaption(CaptionTransferPayload payload) async {
    // Paste replays the buttons that built the caption when they still match
    // this roster. Otherwise the copied text stays as a manual caption.
    // The copied byline names the source photographer — swap in this frame's
    // IPTC photographer so a shared moment keeps the right credit.
    final path = currentPath;
    // Prefer already-loaded Creator so paste is not blocked on another ExifTool
    // pass (that read was racing the preview decode and felt like a hang).
    var destinationPhotographer = photographerName.trim();
    if (destinationPhotographer.isEmpty) {
      destinationPhotographer =
          photographerNameFromMetadata(currentIptcMeta).trim();
    }
    if (destinationPhotographer.isEmpty && path != null) {
      destinationPhotographer = (await photographerNameForPath(path)).trim();
    }
    if (destinationPhotographer.isNotEmpty) {
      photographerName = destinationPhotographer;
      _photographerProvenance = _BylineProvenance.iptc;
    }
    final sourcePhotographer = payload.photographerName.trim().isNotEmpty
        ? payload.photographerName.trim()
        : (CaptionTransferPayload.photographerFromCaptionCredit(
                payload.caption) ??
            '');
    final clicks = payload.clicks;
    var applied = clicks != null && applyCaptionClicks(clicks);
    // Buttons alone may not rebuild the copied text (e.g. the source frame
    // was showing its file caption, so only a pinned verb came along). Then
    // this frame kept its own file caption and Paste looked like a no-op —
    // fall back to the copied words.
    if (applied &&
        payload.caption.trim().isNotEmpty &&
        (showsFileCaption || displayedCaption.trim().isEmpty)) {
      applied = false;
    }
    if (!applied) {
      manualCaptionOverride =
          CaptionTransferPayload.captionForDestinationPhotographer(
        caption: payload.caption,
        sourcePhotographer: sourcePhotographer,
        destinationPhotographer: photographerName,
        removeDiacritics: captionTemplate.removeDiacritics,
      );
      personality = _normalizeGettyPersonality(payload.personality);
      if (payload.keywords.isNotEmpty || showKeywordsField) {
        keywords = payload.keywords;
        _baseKeywordKeys
          ..clear()
          ..addAll(_parseMetadataList(keywords).map((e) => e.toLowerCase()));
        _managedKeywordKeys.clear();
      }
    } else if (sourcePhotographer.isNotEmpty &&
        photographerName.trim().isNotEmpty) {
      // Buttons rebuilt the caption with this frame's Creator. If a stale
      // byline somehow still names the source shooter, swap it in place.
      final live = buildCaptionSentence();
      final swapped = CaptionTransferPayload.captionForDestinationPhotographer(
        caption: live,
        sourcePhotographer: sourcePhotographer,
        destinationPhotographer: photographerName,
        removeDiacritics: captionTemplate.removeDiacritics,
      );
      if (swapped != live) {
        manualCaptionOverride = swapped;
      }
    }
    if (payload.headline.isNotEmpty || showHeadlineField) {
      headline = payload.headline;
    }
    metadataDirty = true;
    captionSelectionStarted = true;
    if (path != null) {
      if (applied && clicks != null) {
        _clicksByPath[path] = clicks;
        _restoreClicksOnOpen.add(path);
      } else {
        _clicksByPath.remove(path);
        _restoreClicksOnOpen.remove(path);
      }
    }
    notifyListeners();
  }

  /// Buttons behind the caption on [path]. The open picture uses the live
  /// buttons; other pictures use the clicks saved when you left them or pasted.
  CaptionClickSnapshot? clicksForTransfer(String path) {
    if (path == currentPath) {
      if (manualCaptionOverride != null) return null;
      // Showing the file's caption: the live buttons don't describe it.
      if (showsFileCaption) return null;
      return captionClicksForTransfer() ?? _clicksByPath[path];
    }
    return _clicksByPath[path];
  }

  /// Buttons behind [path]'s caption for the Story view: the live buttons on
  /// the open picture, otherwise the clicks remembered when you left it.
  /// Null when the caption wasn't built from buttons (typed, pasted text, or
  /// captioned before this session).
  CaptionClickSnapshot? storyClicksFor(String path) {
    if (path == currentPath) {
      if (manualCaptionOverride != null || showsFileCaption) {
        return _clicksByPath[path] ?? _storyClicks[path];
      }
      final live = captionClicksForTransfer();
      if (live != null && live.hasButtons) return live;
    }
    return _clicksByPath[path] ?? _storyClicks[path];
  }

  /// Timing tag of the caption being built now (the Pre / 1 / 2 / OT chip),
  /// or null when the caption style leaves timing out.
  String? get liveTimingTag {
    final snap = _captionClicksSnapshot();
    return snap == null ? null : timingTagFor(snap);
  }

  /// Verbs on this game's button-built captions: every verb used, and the
  /// ones you used under timing tag [tag], most used first. Only counts
  /// captions already made (not the one being built on the open photo).
  ({Set<String> used, List<String> forTag}) verbUsageThisGame(
    String? tag, {
    int max = 4,
  }) {
    final used = <String>{};
    final counts = <String, int>{};
    final lastSeen = <String, int>{};
    var order = 0;
    for (final path in imagePaths) {
      order++;
      final clicks = _clicksByPath[path] ?? _storyClicks[path];
      final verb = clicks?.verb;
      if (clicks == null || verb == null || verb.isEmpty) continue;
      used.add(verb);
      if (tag != null && timingTagFor(clicks) == tag) {
        counts[verb] = (counts[verb] ?? 0) + 1;
        lastSeen[verb] = order;
      }
    }
    final ranked = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : lastSeen[b]!.compareTo(lastSeen[a]!);
      });
    return (used: used, forTag: ranked.take(max).toList());
  }

  /// Short timing tag (PRE, 1ST, OT, Q2, 1H...) for a caption's buttons, or
  /// null when the caption style leaves timing out. It repeats what the
  /// caption says; it is never a guess at when the photo was taken.
  String? timingTagFor(CaptionClickSnapshot clicks) => _timingTag(
        preGame: clicks.preGame,
        postGame: clicks.postGame,
        half: clicks.timingHalf,
        inning: clicks.inning,
      );

  /// Pick the period buttons that write [tag] (the inverse of
  /// [timingTagFor]): the one-tap fix for a timing-order conflict.
  void applyTimingTag(String tag) {
    switch (tag) {
      case 'PRE':
        setPre(true);
        return;
      case 'POST':
        setPost(true);
        return;
      case 'SO':
        if (supportsShootout) setInning(shootoutInning);
        return;
      case 'OT':
      case 'ET':
        if (supportsTimingHalves && !timingByQuarter) {
          setTimingByQuarter(true);
        }
        setInning(timingRegulationCount + 1);
        return;
      case '1H':
      case '2H':
        if (supportsTimingHalves) {
          setTimingHalf(tag);
        } else {
          setInning(tag == '1H' ? 1 : 2);
        }
        return;
    }
    final n = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), ''));
    if (n == null || n <= 0) return;
    if (supportsTimingHalves && !timingByQuarter) setTimingByQuarter(true);
    setInning(n);
  }

  String? _timingTag({
    required bool preGame,
    required bool postGame,
    required String? half,
    required int? inning,
  }) {
    if (preGame) return 'PRE';
    if (postGame) return 'POST';
    if (half == '1H' || half == '2H') return half;
    final n = inning;
    if (n == null || n <= 0) return null;
    final s = sport.toLowerCase();
    if (isShootoutInning(n)) return 'SO';
    if (n > timingRegulationCount) {
      switch (s) {
        case 'soccer':
          return 'ET';
        case 'baseball':
          return _ordinal(n).toUpperCase();
        default:
          return 'OT';
      }
    }
    if (s == 'soccer') return n == 1 ? '1H' : '2H';
    if (s == 'basketball' || s == 'wnba') return 'Q$n';
    return _ordinal(n).toUpperCase();
  }

  static const _timingOrdinalWords = {
    'first': 1,
    'second': 2,
    'third': 3,
    'fourth': 4,
    'fifth': 5,
    'sixth': 6,
    'seventh': 7,
    'eighth': 8,
    'ninth': 9,
    'tenth': 10,
    'eleventh': 11,
    'twelfth': 12,
  };

  static final _timingUnitPattern = RegExp(
    r'\b(?:during|in) the (first|second|third|fourth|fifth|sixth|seventh|'
    r'eighth|ninth|tenth|eleventh|twelfth|\d{1,2}(?:st|nd|rd|th)) '
    r'(period|quarter|inning|half)\b',
  );

  /// Timing tag read from a caption's own wording ("before the game",
  /// "during the third period", "during overtime"). Null when the caption
  /// doesn't say.
  String? timingTagFromCaptionText(String text) {
    final t = text.toLowerCase();
    if (t.isEmpty) return null;
    if (t.contains('before the game') || t.contains('before playing')) {
      return 'PRE';
    }
    if (t.contains('after the game') || t.contains('after playing')) {
      return 'POST';
    }
    if (t.contains('during the shootout')) return 'SO';
    if (t.contains('during overtime') || t.contains('in overtime')) {
      return 'OT';
    }
    if (t.contains('during extra time')) return 'ET';
    final m = _timingUnitPattern.firstMatch(t);
    if (m == null) return null;
    final word = m.group(1)!;
    final n = _timingOrdinalWords[word] ??
        int.tryParse(word.replaceAll(RegExp(r'[a-z]'), ''));
    if (n == null || n <= 0) return null;
    switch (m.group(2)) {
      case 'half':
        return n == 1 ? '1H' : '2H';
      case 'quarter':
        return 'Q$n';
      default:
        return _ordinal(n).toUpperCase();
    }
  }

  /// The game timing [path]'s caption states: from the buttons that built it
  /// when known, otherwise from the caption text saved in the file.
  String? photoTimingTag(String path) {
    final clicks = storyClicksFor(path);
    if (clicks != null && clicks.hasButtons) {
      final tag = timingTagFor(clicks);
      if (tag != null) return tag;
    }
    final text = fileCaptionByPath[path];
    if (text == null || text.trim().isEmpty) return null;
    return timingTagFromCaptionText(text);
  }

  /// Where a timing tag falls in a game: PRE first, POST last, periods,
  /// quarters, halves and innings by number, overtime after regulation.
  static int _timingRank(String tag) {
    switch (tag) {
      case 'PRE':
        return 0;
      case 'POST':
        return 100000;
      case 'OT':
      case 'ET':
        return 10000;
      case 'SO':
        return 10001;
      case '1H':
        return 1;
      case '2H':
        return 2;
    }
    final n = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), ''));
    return n ?? 5000;
  }

  /// Timing tags of photos in shooting order, bent into game order: a game
  /// never goes back a period, so a stray caption (a 3rd among 2nds, or two
  /// cameras whose clocks disagree) is outvoted by the photos around it
  /// instead of splitting the run into slivers. Keeps as many captions'
  /// own timing as possible; untagged photos stay null.
  static List<String?> monotoneTimingTags(List<String?> tags) {
    final idx = <int>[
      for (var i = 0; i < tags.length; i++)
        if (tags[i] != null) i,
    ];
    if (idx.length < 2) return tags;
    final levels = {for (final i in idx) tags[i]!}.toList()
      ..sort((a, b) => _timingRank(a).compareTo(_timingRank(b)));
    final k = levels.length;
    if (k < 2) return tags;
    final own = [for (final i in idx) levels.indexOf(tags[i]!)];
    final m = idx.length;
    // best[j][l]: fewest overruled captions for the first j+1 tagged photos
    // with photo j placed in level l.
    final best = List.generate(m, (_) => List<int>.filled(k, 0));
    for (var l = 0; l < k; l++) {
      best[0][l] = own[0] == l ? 0 : 1;
    }
    for (var j = 1; j < m; j++) {
      var runMin = 1 << 30;
      for (var l = 0; l < k; l++) {
        runMin = math.min(runMin, best[j - 1][l]);
        best[j][l] = runMin + (own[j] == l ? 0 : 1);
      }
    }
    // Walk back, preferring each photo's own tag, then the nearest level.
    final out = List<String?>.of(tags);
    var cap = k - 1;
    for (var j = m - 1; j >= 0; j--) {
      var pick = -1;
      for (var l = cap; l >= 0; l--) {
        if (pick < 0 ||
            best[j][l] < best[j][pick] ||
            (best[j][l] == best[j][pick] && l == own[j])) {
          pick = l;
        }
      }
      out[idx[j]] = levels[pick];
      cap = pick;
    }
    return out;
  }

  /// Photos whose caption states a game timing that can't be right where
  /// they were shot (a 3rd-period caption between 2nd-period ones), mapped
  /// to the timing the photos around them agree on.
  Map<String, String> timingOrderConflicts() {
    final timed = [
      for (final path in imagePaths)
        if (captureByPath[path] != null) path,
    ]..sort((a, b) => captureByPath[a]!.compareTo(captureByPath[b]!));
    final own = [for (final path in timed) photoTimingTag(path)];
    final fixed = monotoneTimingTags(own);
    return {
      for (var i = 0; i < timed.length; i++)
        if (own[i] != null && own[i] != fixed[i]) timed[i]: fixed[i]!,
    };
  }

  /// The timing [path] was most likely shot in, from the captions of the
  /// photos shot before and after it (in game order, so a stray caption is
  /// outvoted): the same on both sides, before the first pre-game photo or
  /// after the last post-game one. Null when its neighbours disagree (it
  /// may be an intermission) or none have a timing.
  String? inferredTimingTag(String path) {
    if (captureByPath[path] == null) return null;
    final timed = [
      for (final p in imagePaths)
        if (captureByPath[p] != null) p,
    ]..sort((a, b) => captureByPath[a]!.compareTo(captureByPath[b]!));
    final i = timed.indexOf(path);
    if (i < 0) return null;
    final fixed = monotoneTimingTags([
      for (final p in timed) p == path ? null : photoTimingTag(p),
    ]);
    String? before;
    String? after;
    for (var j = i - 1; j >= 0 && before == null; j--) {
      before = fixed[j];
    }
    for (var j = i + 1; j < timed.length && after == null; j++) {
      after = fixed[j];
    }
    if (before != null && before == after) return before;
    if (before == null && after == 'PRE') return 'PRE';
    if (after == null && before == 'POST') return 'POST';
    return null;
  }

  /// "3rd period" style words for a timing tag, for messages.
  String timingTagWords(String tag) {
    switch (tag) {
      case 'PRE':
        return 'pre-game';
      case 'POST':
        return 'post-game';
      case 'OT':
        return 'overtime';
      case 'SO':
        return 'shootout';
      case 'ET':
        return 'extra time';
      case '1H':
        return '1st half';
      case '2H':
        return '2nd half';
    }
    if (tag.startsWith('Q'))
      return '${_ordinal(int.tryParse(tag.substring(1)) ?? 0)} quarter';
    final unit = timingUnitTitle.toLowerCase();
    return '${tag.toLowerCase()} ${unit == 'qtr' ? 'quarter' : unit}';
  }

  /// Remember [clicks] on each pasted picture. A null snapshot clears them so
  /// a text-only paste does not resurrect old buttons.
  void rememberClicks(Iterable<String> paths, CaptionClickSnapshot? clicks) {
    final targets = paths.toList();
    for (final path in targets) {
      // A pasted caption brings its own timing.
      _connectorPlannedTiming.remove(path);
      if (clicks == null) {
        _clicksByPath.remove(path);
        _restoreClicksOnOpen.remove(path);
      } else {
        _clicksByPath[path] = clicks;
        _restoreClicksOnOpen.add(path);
      }
    }
    final current = currentPath;
    if (clicks != null && current != null && targets.contains(current)) {
      applyCaptionClicks(clicks);
    }
  }

  void _rememberLeavingFrame(String? path) {
    if (path == null) return;
    if (manualCaptionOverride != null || !captionSelectionStarted) {
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
      return;
    }
    // A pin alone is the default for every picture, not this picture's buttons.
    if (!_frameHasUserClicks) {
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
      return;
    }
    final clicks = captionClicksForTransfer();
    if (clicks == null) {
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
      return;
    }
    _clicksByPath[path] = clicks;
    _restoreClicksOnOpen.add(path);
  }

  /// Unclicking took the frame back to its file caption. When FloFile wrote
  /// that caption, press the buttons it was saved with so the board matches
  /// the words again. Never guesses: the buttons must rebuild exactly the
  /// file's caption, otherwise nothing changes.
  void _restoreFloClicksAfterUnclick(Player removed, {required bool isHome}) {
    final path = currentPath;
    if (path == null || !showsFileCaption) return;
    if (currentCaptionClassOrNull != CaptionFileClass.floSaved) return;
    final clicks = _storyClicks[path] ?? _clicksByPath[path];
    if (clicks == null || !clicks.hasButtons) return;
    // Unclicking one of the saved buttons themselves means "take this off",
    // not "put it back".
    final removedId = removed.playerId?.trim() ?? '';
    final removedJersey = removed.jerseyNumber?.trim() ?? '';
    final removedSaved = clicks.players.any((row) {
      if (row.isHome != isHome) return false;
      final id = row.playerId?.trim() ?? '';
      if (id.isNotEmpty && removedId.isNotEmpty) return id == removedId;
      return row.fullName.trim() == removed.fullName.trim() &&
          (row.jerseyNumber?.trim() ?? '') == removedJersey;
    });
    if (removedSaved) return;

    String loose(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();
    final fileCaption = loose(displayedCaption);
    if (fileCaption.isEmpty) return;

    final before = (
      players: List<RosterHit>.from(selectedPlayers),
      selectedPlayer: selectedPlayer,
      selectedIsHome: selectedIsHome,
      teamPlayersIsHome: teamPlayersIsHome,
      teamSubjectKind: teamSubjectKind,
      opposingTeamPlayersIsHome: opposingTeamPlayersIsHome,
      opposingTeamSubjectKind: opposingTeamSubjectKind,
      withTeammatesIsHome: withTeammatesIsHome,
      selectedVerb: selectedVerb,
      customVerbPhrase: customVerbPhrase,
      lastCustomVerbPhrase: lastCustomVerbPhrase,
      celebrationType: celebrationType,
      modifiers: Map<String, String?>.from(verbModifierSelections),
      rbi: rbi,
      selectedBase: selectedBase,
      verbCategory: verbCategory,
      preGame: preGame,
      postGame: postGame,
      inning: inning,
      timingHalf: timingHalf,
      timingPicked: timingPicked,
      manualCaptionOverride: manualCaptionOverride,
      captionSelectionStarted: captionSelectionStarted,
    );

    final applied = applyCaptionClicks(clicks, syncFirebarVerbs: false);
    if (applied &&
        !showsFileCaption &&
        loose(buildCaptionSentence()) == fileCaption) {
      return;
    }

    // Buttons don't rebuild the file's words: put everything back as it was.
    selectedPlayers
      ..clear()
      ..addAll(before.players);
    selectedPlayer = before.selectedPlayer;
    selectedIsHome = before.selectedIsHome;
    teamPlayersIsHome = before.teamPlayersIsHome;
    teamSubjectKind = before.teamSubjectKind;
    opposingTeamPlayersIsHome = before.opposingTeamPlayersIsHome;
    opposingTeamSubjectKind = before.opposingTeamSubjectKind;
    withTeammatesIsHome = before.withTeammatesIsHome;
    selectedVerb = before.selectedVerb;
    customVerbPhrase = before.customVerbPhrase;
    lastCustomVerbPhrase = before.lastCustomVerbPhrase;
    celebrationType = before.celebrationType;
    verbModifierSelections
      ..clear()
      ..addAll(before.modifiers);
    rbi = before.rbi;
    selectedBase = before.selectedBase;
    verbCategory = before.verbCategory;
    preGame = before.preGame;
    postGame = before.postGame;
    inning = before.inning;
    timingHalf = before.timingHalf;
    timingPicked = before.timingPicked;
    manualCaptionOverride = before.manualCaptionOverride;
    captionSelectionStarted = before.captionSelectionStarted;
    _syncPrimaryPlayer();
    _syncFirebarToSelection(includeVerbs: false);
    _syncKeywords();
    _syncPersonality();
  }

  void _restoreRememberedClicks() {
    final path = currentPath;
    if (path == null || !_restoreClicksOnOpen.contains(path)) return;
    final stored = _clicksByPath[path];
    if (stored == null) return;
    // Restore the board/caption, but leave Firebar verb chips alone until
    // the user clicks Firebar ([setSearchOpen]).
    applyCaptionClicks(stored, syncFirebarVerbs: false);
  }

  /// True when this frame's buttons differ from the pins that return on every
  /// picture. Pin-only state is not stored, so a pin does not become a paste.
  bool get _frameHasUserClicks {
    if (teamPlayersIsHome != null ||
        opposingTeamPlayersIsHome != null ||
        withTeammatesIsHome != null) {
      return true;
    }
    if (preGame || postGame) return true;
    if (celebrationType != null && celebrationType!.trim().isNotEmpty) {
      return true;
    }
    if (selectedBase != null && selectedBase!.trim().isNotEmpty) return true;
    if (rbi != 0) return true;
    if (customVerbPhrase.trim().isNotEmpty && !customVerbPinned) return true;
    if (selectedVerb != null && selectedVerb != pinnedVerb) return true;
    if (pinnedPlayer == null) return selectedPlayers.isNotEmpty;
    if (selectedPlayers.length != 1) return selectedPlayers.isNotEmpty;
    final only = selectedPlayers.first;
    return only.isHome != pinnedPlayer!.isHome ||
        !_samePlayer(only.player, pinnedPlayer!.player);
  }

  /// Buttons behind the caption currently on screen, when it was built from
  /// those buttons rather than typed over.
  CaptionClickSnapshot? captionClicksForTransfer() {
    if (manualCaptionOverride != null) return null;
    return _captionClicksSnapshot();
  }

  /// Live player/verb/team buttons, including when the caption strip was typed
  /// over. Used so Paste last can restore selections after a save.
  CaptionClickSnapshot? _captionClicksSnapshot() {
    final players = <CaptionClickPlayer>[
      for (var i = 0; i < selectedPlayers.length; i++)
        CaptionClickPlayer(
          fullName: selectedPlayers[i].player.fullName,
          jerseyNumber: selectedPlayers[i].player.jerseyNumber,
          playerId: selectedPlayers[i].player.playerId,
          isHome: selectedPlayers[i].isHome,
          primary: i == 0,
        ),
    ];
    final custom = customVerbPhrase.trim();
    final verb = selectedVerb?.trim();
    final snapshot = CaptionClickSnapshot(
      players: players,
      verb: verb == null || verb.isEmpty ? null : verb,
      customVerb: custom,
      rbi: rbi,
      base: selectedBase,
      celebration: celebrationType,
      modifiers: {
        for (final entry in verbModifierSelections.entries)
          if (entry.value != null && entry.value!.trim().isNotEmpty)
            entry.key: entry.value!.trim(),
      },
      preGame: preGame,
      postGame: postGame,
      inning: timingPicked ? inning : null,
      timingHalf: pickedTimingHalf,
      teamPlayersIsHome: teamPlayersIsHome,
      teamSubjectKind: teamPlayersIsHome == null ? null : teamSubjectKind.name,
      opposingTeamPlayersIsHome: opposingTeamPlayersIsHome,
      opposingTeamSubjectKind: opposingTeamPlayersIsHome == null
          ? null
          : opposingTeamSubjectKind.name,
      withTeammatesIsHome: withTeammatesIsHome,
    );
    return snapshot.hasButtons ? snapshot : null;
  }

  /// Press the copied buttons that still exist. Players and verbs that do not
  /// match this roster or catalog are left unselected.
  ///
  /// Returns false when nothing matched, leaving the current selection as it
  /// was.
  ///
  /// When [applyTiming] is false, inning / period / pre / post stay as they
  /// are (used when replaying a recent caption without changing time of game).
  bool applyCaptionClicks(
    CaptionClickSnapshot clicks, {
    bool applyTiming = true,
    bool syncFirebarVerbs = true,
  }) {
    final nextPlayers = <RosterHit>[];
    RosterHit? primaryHit;
    for (final row in clicks.players) {
      final stub = Player(
        fullName: row.fullName,
        firstName: row.fullName.split(RegExp(r'\s+')).first,
        jerseyNumber: row.jerseyNumber,
        displayName: row.fullName,
        playerId: row.playerId,
      );
      final match = _findRosterPlayer(stub, isHome: row.isHome);
      if (match == null) continue;
      final already = nextPlayers.any(
        (item) => item.isHome == row.isHome && _samePlayer(item.player, match),
      );
      if (already) continue;
      final hit = RosterHit(player: match, isHome: row.isHome);
      nextPlayers.add(hit);
      if (row.primary && primaryHit == null) primaryHit = hit;
    }
    if (primaryHit != null) {
      final primaryAt = nextPlayers.indexOf(primaryHit);
      if (primaryAt > 0) {
        nextPlayers.removeAt(primaryAt);
        nextPlayers.insert(0, primaryHit);
      }
    }

    final custom = clicks.customVerb.trim();
    final verbKey = clicks.verb?.trim();
    final verbOk = custom.isEmpty &&
        verbKey != null &&
        verbKey.isNotEmpty &&
        verbDefinition(verbKey) != null;

    bool? teamSide;
    TeamSubjectKind? teamKind;
    if (clicks.teamPlayersIsHome != null) {
      final side = clicks.teamPlayersIsHome!;
      final team = side ? homeTeam : awayTeam;
      if (team.trim().isNotEmpty) {
        teamSide = side;
        teamKind = _teamSubjectKindFromName(clicks.teamSubjectKind);
      }
    }

    bool? opposingSide;
    TeamSubjectKind? opposingKind;
    if (teamSide != null && clicks.opposingTeamPlayersIsHome != null) {
      final side = clicks.opposingTeamPlayersIsHome!;
      if (side != teamSide) {
        final team = side ? homeTeam : awayTeam;
        if (team.trim().isNotEmpty) {
          opposingSide = side;
          opposingKind =
              _teamSubjectKindFromName(clicks.opposingTeamSubjectKind);
        }
      }
    }

    bool? teammatesSide;
    if (teamSide == null && clicks.withTeammatesIsHome != null) {
      final side = clicks.withTeammatesIsHome!;
      final team = side ? homeTeam : awayTeam;
      if (team.trim().isNotEmpty) teammatesSide = side;
    }

    final applied = nextPlayers.isNotEmpty ||
        verbOk ||
        custom.isNotEmpty ||
        teamSide != null ||
        teammatesSide != null;
    if (!applied) return false;

    selectedPlayers
      ..clear()
      ..addAll(nextPlayers);
    teamPlayersIsHome = teamSide;
    if (teamKind != null) teamSubjectKind = teamKind;
    opposingTeamPlayersIsHome = opposingSide;
    if (opposingKind != null) opposingTeamSubjectKind = opposingKind;
    withTeammatesIsHome = teammatesSide;
    _dropTeammatesIfSubjectLeft();

    if (custom.isNotEmpty) {
      final pinnedPhrase = customVerbPhrase.trim();
      if (customVerbPinned &&
          pinnedPhrase.isNotEmpty &&
          pinnedPhrase != custom) {
        lastCustomVerbPhrase = pinnedPhrase;
      }
      customVerbPhrase = custom;
      lastCustomVerbPhrase = custom;
      selectedVerb = null;
      celebrationType = null;
      verbModifierSelections.clear();
      rbi = 0;
      selectedBase = null;
    } else if (verbOk) {
      _stashCustomVerbIfNeeded();
      customVerbPhrase = '';
      selectedVerb = verbKey;
      _applyCopiedVerbExtras(verbKey, clicks);
      final category = _categoryForVerb(verbKey);
      if (category != null) verbCategory = category;
    } else {
      selectedVerb = null;
      if (!customVerbPinned) customVerbPhrase = '';
      celebrationType = null;
      verbModifierSelections.clear();
      rbi = 0;
      selectedBase = null;
    }

    if (applyTiming) {
      preGame = clicks.preGame;
      postGame = clicks.postGame;
      if (preGame || postGame) {
        timingHalf = null;
      } else {
        final nextInning = clicks.inning;
        if (nextInning != null && nextInning > 0) {
          inning = nextInning;
          timingPicked = true;
        }
        if (clicks.timingHalf != null) timingPicked = true;
        timingHalf = clicks.timingHalf;
      }
    }
    manualCaptionOverride = null;
    captionSelectionStarted = true;
    _syncPrimaryPlayer();
    _syncFirebarToSelection(includeVerbs: syncFirebarVerbs);
    _syncKeywords();
    _syncPersonality();
    return true;
  }

  /// True when applying [clicks] would change inning / period / pre / post.
  bool captionClicksWouldChangeTiming(CaptionClickSnapshot clicks) {
    if (clicks.preGame != preGame || clicks.postGame != postGame) return true;
    if (clicks.preGame || clicks.postGame) return false;
    if (clicks.timingHalf != timingHalf) return true;
    final nextInning = clicks.inning;
    if (nextInning != null && nextInning > 0 && nextInning != inning) {
      return true;
    }
    return false;
  }

  /// Short label for the live time-of-game chip (e.g. "3rd period", "Q2").
  String get timingChoiceLabel => _timingChoiceLabel(
        preGame: preGame,
        postGame: postGame,
        inning: inning,
        timingHalf: timingHalf,
      );

  /// Short label for the time-of-game stored on a history / paste snapshot.
  String timingChoiceLabelForClicks(CaptionClickSnapshot clicks) =>
      _timingChoiceLabel(
        preGame: clicks.preGame,
        postGame: clicks.postGame,
        inning: clicks.inning ?? inning,
        timingHalf: clicks.timingHalf,
      );

  String _timingChoiceLabel({
    required bool preGame,
    required bool postGame,
    required int inning,
    String? timingHalf,
  }) {
    if (preGame) return 'Before the game';
    if (postGame) return 'After the game';
    if (timingHalf == '1H') return '1st half';
    if (timingHalf == '2H') return '2nd half';
    final max = timingRegulationCount;
    final s = sport.toLowerCase();
    if (isShootoutInning(inning)) return 'Shootout';
    if (inning > max && s != 'baseball') {
      switch (s) {
        case 'soccer':
          return 'Extra time';
        default:
          return 'Overtime';
      }
    }
    switch (s) {
      case 'hockey':
        return '${_ordinal(inning)} period';
      case 'basketball':
      case 'wnba':
        return 'Q$inning';
      case 'football':
        return '${_ordinal(inning)} quarter';
      case 'soccer':
        return inning == 1 ? '1st half' : '2nd half';
      case 'baseball':
      default:
        return '${_ordinal(inning)} inning';
    }
  }

  void _applyCopiedVerbExtras(String verb, CaptionClickSnapshot clicks) {
    final groups = verbDefinition(verb)?.authoring.groups ?? const [];
    verbModifierSelections
      ..clear()
      ..addEntries(
        groups.map((group) => MapEntry(group.id, group.defaultOptionId)),
      );
    for (final group in groups) {
      final chosen = clicks.modifiers[group.id];
      if (chosen == null) continue;
      if (group.options.any((option) => option.id == chosen)) {
        verbModifierSelections[group.id] = chosen;
      }
    }
    rbi = _verbNeedsRbi(verb) ? clicks.rbi : 0;
    selectedBase = _verbNeedsBase(verb) ? clicks.base : null;
    celebrationType = null;
    final celebration = clicks.celebration?.trim();
    if (celebration != null &&
        celebration.isNotEmpty &&
        verbNeedsCelebration(verb) &&
        celebrationOptionsFor(verb).contains(celebration)) {
      celebrationType = celebration;
    }
  }

  TeamSubjectKind _teamSubjectKindFromName(String? raw) {
    for (final kind in TeamSubjectKind.values) {
      if (kind.name == raw) return kind;
    }
    return TeamSubjectKind.players;
  }

  void _syncFirebarToSelection({bool includeVerbs = true}) {
    // Chips only exist while Firebar is open; board picks alone must not
    // leave Firebar "entries" visible in the idle bar.
    if (!searchOpen) {
      _firebarCommitted.clear();
      return;
    }
    _firebarCommitted.removeWhere(
      (item) =>
          item.kind == FirebarResultKind.player ||
          item.kind == FirebarResultKind.verb,
    );
    for (final row in selectedPlayers) {
      _firebarCommitted.add(
        FirebarResult.player(player: row.player, isHome: row.isHome),
      );
    }
    if (includeVerbs && selectedVerb != null) {
      _firebarCommitted.add(FirebarResult.verb(selectedVerb));
    }
  }

  /// Right-click Paste Caption on a photo: drop live player/verb picks and show
  /// the pasted text immediately in the preview strip.
  void applyPastedPhotoCaption({
    required String caption,
    String personality = '',
    String keywords = '',
  }) {
    selectedPlayers.clear();
    selectedPlayer = null;
    selectedVerb = null;
    customVerbPhrase = '';
    _turnFreeformOff(notify: false);
    celebrationType = null;
    verbModifierSelections.clear();
    rbi = 0;
    selectedBase = null;
    preGame = false;
    postGame = false;
    _firebarCommitted.clear();
    _clearFirebarOptions();
    searchQuery = '';
    selectedImagePaths.clear();

    manualCaptionOverride = caption;
    final path = currentPath;
    if (path != null) {
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
    }
    this.personality = personality;
    if (keywords.isNotEmpty || showKeywordsField) {
      this.keywords = keywords;
      _baseKeywordKeys
        ..clear()
        ..addAll(_parseMetadataList(keywords).map((e) => e.toLowerCase()));
      _managedKeywordKeys.clear();
    }
    metadataDirty = true;
    captionSelectionStarted = caption.trim().isNotEmpty;
    notifyListeners();
  }

  Future<bool> applyPreviousCaption() async {
    final previous = previousCaption;
    if (previous == null) return false;
    await applyTransferredCaption(previous);
    return true;
  }

  void resetCurrentCaption() {
    final path = currentPath;
    if (path != null) {
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
    }
    captionSelectionStarted = false;
    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    selectedVerb = null;
    customVerbPhrase = '';
    lastCustomVerbPhrase = '';
    customVerbPinned = false;
    _turnFreeformOff(notify: false);
    rbi = 0;
    selectedBase = null;
    preGame = false;
    postGame = false;
    manualCaptionOverride = null;
    externalCaptionEdited = false;
    personality = originalPersonality;
    _basePersonalityNames
      ..clear()
      ..addAll(_parseMetadataList(originalPersonality));
    statusMessage = null;
    notifyListeners();
  }

  /// Undo a Verb Index pick without wiping players / personality.
  void clearSelectedVerbOnly() {
    selectedVerb = null;
    celebrationType = null;
    verbModifierSelections.clear();
    rbi = 0;
    selectedBase = null;
    _syncKeywords();
    notifyListeners();
  }

  /// Pre / During / Post from the period picker.
  GamePhase get gamePhase =>
      preGame ? GamePhase.pre : (postGame ? GamePhase.post : GamePhase.live);

  /// False when [verb] is a catalog verb that can't be used at the current
  /// game timing (shown dimmed, can't be picked). Unknown text is allowed.
  bool verbFitsTiming(String? verb) {
    if (verb == null) return true;
    final def = verbDefinition(verb) ?? _verbIndexResolve(verb);
    return def == null || def.fitsPhase(gamePhase);
  }

  /// "Scores can't be used Pre-game — change the game timing first."
  String verbTimingBlockedMessage(String verb) {
    final def = verbDefinition(verb) ?? _verbIndexResolve(verb);
    final label = def?.label ?? verb;
    final when = switch (gamePhase) {
      GamePhase.pre => 'before the game',
      GamePhase.live => 'during play',
      GamePhase.post => 'after the game',
    };
    final fits =
        def == null ? '' : ' (${VerbGameTiming.describe(def.gameTiming)})';
    return '$label can\'t be used $when$fits. Change the game timing first.';
  }

  /// The game timing changed by hand: a picked verb that can't be used at
  /// the new timing is taken off ("hits a double before the game").
  void _dropVerbOffTiming() {
    final verb = selectedVerb;
    if (verb == null || verbFitsTiming(verb)) return;
    final label =
        (verbDefinition(verb) ?? _verbIndexResolve(verb))?.label ?? verb;
    final when = switch (gamePhase) {
      GamePhase.pre => 'before the game',
      GamePhase.live => 'during play',
      GamePhase.post => 'after the game',
    };
    selectedVerb = null;
    celebrationType = null;
    verbModifierSelections.clear();
    rbi = 0;
    selectedBase = null;
    _syncKeywords();
    statusMessage = '$label removed: it can\'t be used $when. Pick a verb.';
  }

  void selectVerb(String verb) {
    if (consumePinModeVerb(verb)) return;
    if (!verbFitsTiming(verb)) {
      statusMessage = verbTimingBlockedMessage(verb);
      notifyListeners();
      return;
    }
    captionSelectionStarted = true;
    if (statusMessage == incompleteCaptionWarning ||
        statusMessage == missingPhotographerWarning) {
      statusMessage = null;
    }
    if (selectedVerb != verb) {
      celebrationType = null;
      verbModifierSelections
        ..clear()
        ..addEntries(
          (verbDefinition(verb)?.authoring.groups ?? const []).map(
            (group) => MapEntry(group.id, group.defaultOptionId),
          ),
        );
    }
    selectedVerb = verb;
    // Selecting a catalog verb for this frame must not drop a pinned custom
    // verb — stash the phrase and restore it after save / frame advance.
    _stashCustomVerbIfNeeded();
    customVerbPhrase = '';
    manualCaptionOverride = null;
    if (!_verbNeedsRbi(verb)) {
      rbi = 0;
    }
    if (!_verbNeedsBase(verb)) {
      selectedBase = null;
    }
    _syncKeywords();
    // Burst memory tracks the pick; History only updates on save/FTP.
    if (_autoCaptionWriting != true) {
      _rememberBurstVerb(verb);
      unawaited(_recordVerbUsage(verb));
    }
    if (autoAdvanceTabs) {
      final def = verbDefinition(verb);
      // Mode-3 style: wants an opposing player and none is chosen yet.
      final needsSecond = def != null &&
          def.wantsOpponent &&
          opposingPlayers.isEmpty &&
          subjectPlayers.isNotEmpty;
      if (needsSecond) {
        columnFocus = subjectPlayers.first.isHome ? 2 : 0;
      }
    }
    notifyListeners();
  }

  Future<void> setAutoAdvanceTabs(bool enabled) async {
    if (autoAdvanceTabs == enabled) return;
    autoAdvanceTabs = enabled;
    await _prefs?.saveAutoAdvanceTabs(enabled);
    notifyListeners();
  }

  /// Mobile Clear — wipe this frame's players/verb/personality (pins stay).
  void clearFrameCaption() {
    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    selectedVerb = null;
    customVerbPhrase = '';
    celebrationType = null;
    personality = '';
    _basePersonalityNames.clear();
    manualCaptionOverride = null;
    rbi = 0;
    selectedBase = null;
    captionSelectionStarted = false;
    columnFocus = 0;
    _syncKeywords();
    notifyListeners();
  }

  Future<void> _recordVerbUsage(String verb) async {
    final prefs = _prefs;
    if (prefs == null || verb.trim().isEmpty) return;
    final next = await prefs.incrementVerbUsage(sport, verb);
    _verbUsageCounts[verb] = next;
    if (verbSortMode == VerbSortMode.mostUsed) {
      notifyListeners();
    }
  }

  Future<void> setVerbSortMode(VerbSortMode mode) async {
    if (verbSortMode == mode) return;
    verbSortMode = mode;
    await _prefs?.saveVerbSortMode(mode);
    notifyListeners();
  }

  /// Persist a new within-category order and switch to Custom arrange.
  Future<void> rearrangeVerbsInCategory(
    String category,
    List<String> orderedKeys,
  ) async {
    final prefs = _prefs;
    if (prefs == null || category == 'Favorites' || category == 'All') return;
    final order = {
      for (final entry in _verbCatalog.verbsByCategory.entries)
        if (entry.key != 'Favorites' && entry.key != 'All')
          entry.key: entry.value.map((item) => item.key).toList(),
    };
    order[category] = List<String>.from(orderedKeys);
    await prefs.saveVerbOrder(order, sport: sport);
    await prefs.saveVerbSortMode(VerbSortMode.custom);
    verbSortMode = VerbSortMode.custom;
    await _loadVerbCatalog();
    notifyListeners();
  }

  Future<void> resetVerbsToFactoryDefaults() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.resetSportVerbsToFactory(sport);
    await _loadVerbCatalog();
    notifyListeners();
  }

  void setVerbModifierOption(String groupId, String optionId) {
    final definition =
        selectedVerb == null ? null : verbDefinition(selectedVerb!);
    final matches =
        definition?.authoring.groups.where((item) => item.id == groupId) ??
            const [];
    final group = matches.isEmpty ? null : matches.first;
    if (group == null) return;
    if (!group.required && verbModifierSelections[groupId] == optionId) {
      verbModifierSelections[groupId] = null;
    } else {
      verbModifierSelections[groupId] = optionId;
    }
    manualCaptionOverride = null;
    notifyListeners();
  }

  bool get authoredVerbModifiersComplete {
    final definition =
        selectedVerb == null ? null : verbDefinition(selectedVerb!);
    if (definition == null || !definition.hasAuthoredModifiers) return true;
    return definition.authoring.groups.every((group) {
      if (!group.required) return true;
      final selected =
          verbModifierSelections[group.id] ?? group.defaultOptionId;
      return selected != null &&
          group.options.any((option) => option.id == selected);
    });
  }

  void clearSelectedVerb() {
    if (selectedVerb == null &&
        customVerbPhrase.trim().isEmpty &&
        celebrationType == null &&
        rbi == 0 &&
        selectedBase == null) {
      return;
    }
    selectedVerb = null;
    verbModifierSelections.clear();
    if (!customVerbPinned) {
      customVerbPhrase = '';
    }
    celebrationType = null;
    rbi = 0;
    selectedBase = null;
    manualCaptionOverride = null;
    captionSelectionStarted =
        selectedPlayers.isNotEmpty || pinnedVerb != null || customVerbPinned;
    _syncKeywords();
    notifyListeners();
  }

  void setCustomVerbPhrase(String value) {
    customVerbPhrase = value;
    final custom = value.trim();
    if (custom.isNotEmpty) {
      if (statusMessage == incompleteCaptionWarning ||
          statusMessage == missingPhotographerWarning) {
        statusMessage = null;
      }
      lastCustomVerbPhrase = custom;
      captionSelectionStarted = true;
      selectedVerb = null;
      // Keep [pinnedVerb] — a one-off custom phrase is for this frame only;
      // the pinned catalog verb returns on the next picture.
      celebrationType = null;
      rbi = 0;
      selectedBase = null;
      manualCaptionOverride = null;
      _syncKeywords();
    } else {
      // Explicit clear of the custom field drops the custom pin; selectVerb
      // stashes the phrase without going through this setter so pins survive.
      customVerbPinned = false;
      if (selectedVerb == null && pinnedVerb != null) {
        selectedVerb = pinnedVerb;
      }
      captionSelectionStarted = selectedPlayers.isNotEmpty ||
          selectedVerb != null ||
          pinnedVerb != null;
    }
    notifyListeners();
  }

  void toggleCustomVerbPin() {
    if (customVerbPhrase.trim().isEmpty && lastCustomVerbPhrase.isEmpty) {
      return;
    }
    if (customVerbPhrase.trim().isEmpty && lastCustomVerbPhrase.isNotEmpty) {
      customVerbPhrase = lastCustomVerbPhrase;
    }
    customVerbPinned = !customVerbPinned;
    if (customVerbPinned) {
      pinnedVerb = null;
      selectedVerb = null;
      lastCustomVerbPhrase = customVerbPhrase.trim();
      captionSelectionStarted = selectedPlayers.isNotEmpty;
      manualCaptionOverride = null;
      _syncKeywords();
    }
    notifyListeners();
  }

  void useLastCustomVerb() {
    if (lastCustomVerbPhrase.isEmpty) return;
    setCustomVerbPhrase(lastCustomVerbPhrase);
  }

  /// [fromMenu]: pinned via the header 📌, a context menu or a pin button —
  /// show the long-press hint. Otherwise it was a long press, so the user
  /// knows the shortcut: stop hinting it.
  void toggleVerbPin(String verb, {bool fromMenu = false}) {
    if (pinnedVerb == verb) {
      pinnedVerb = null;
      notifyListeners();
      return;
    }
    pinnedVerb = verb;
    fromMenu ? _notePinByMouse(verb: true) : noteShortcutUsed(ShortcutTip.pin);
    // Catalog pin replaces a custom pin; keep the custom text for "last used".
    if (customVerbPhrase.trim().isNotEmpty) {
      lastCustomVerbPhrase = customVerbPhrase.trim();
    }
    customVerbPinned = false;
    customVerbPhrase = '';
    // Pinning also selects that verb for the current frame, but selecting a
    // *different* verb later must leave [pinnedVerb] untouched.
    if (selectedVerb != verb) {
      selectVerb(verb);
    } else {
      notifyListeners();
    }
    // Pin alone should not start a caption — wait for a player.
    if (!hasCaptionSubject) {
      captionSelectionStarted = false;
      notifyListeners();
    }
  }

  void unpinVerb() {
    if (pinnedVerb == null) return;
    pinnedVerb = null;
    notifyListeners();
  }

  void togglePlayerPin(
    Player player, {
    required bool isHome,
    bool fromMenu = false,
  }) {
    if (isPlayerPinned(player, isHome: isHome)) {
      pinnedPlayer = null;
      notifyListeners();
      return;
    }
    pinnedPlayer = RosterHit(player: player, isHome: isHome);
    fromMenu ? _notePinByMouse(verb: false) : noteShortcutUsed(ShortcutTip.pin);
    // Pinning also selects that player for the current frame, but selecting a
    // *different* player later must leave [pinnedPlayer] untouched.
    if (!isPlayerSelected(player, isHome: isHome)) {
      selectPlayer(player, isHome: isHome);
    } else {
      notifyListeners();
    }
  }

  void unpinPlayer() {
    if (pinnedPlayer == null) return;
    pinnedPlayer = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Pin mode (header 📌) + pin coaching tips
  // ---------------------------------------------------------------------------

  /// Non-null while the user is choosing what to pin; the next player / verb
  /// tap pins instead of selecting.
  PinModeTarget? pinMode;

  /// Latest coaching tip for the screen to show (see [CaptionV2Tip]).
  CaptionV2Tip? pendingTip;
  int _tipSeq = 0;

  /// Contextual tip for the title bar (e.g. right after pinning). Text uses
  /// `[[…]]` around shortcut keys so the bar can draw them as keycaps.
  /// [headerTipId] bumps on every new tip; the bar shows it for a while,
  /// then falls back to its rotating shortcut tips.
  String? headerTip;
  int headerTipId = 0;
  HeaderTipKind headerTipKind = HeaderTipKind.shortcut;

  /// Prefs key per tip; -1 once the user has used that shortcut.
  static String get _mod =>
      defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Ctrl+';

  /// Title-bar text: just the hint label and the keys, no explanation —
  /// the user just did the action, so they know what it is.
  static String _shortcutTipText(ShortcutTip tip) {
    final m = _mod;
    final keys = switch (tip) {
      ShortcutTip.saveNext => '${m}S',
      ShortcutTip.savePrevious => '$m⇧↵',
      ShortcutTip.pasteLast => '$m⇧V',
      ShortcutTip.saveToBurst => '${m}B',
      ShortcutTip.ftp => '${m}E',
      ShortcutTip.firebar => '${m}K',
      ShortcutTip.crop => 'C',
      ShortcutTip.cropSwap => 'X',
      ShortcutTip.iptc => 'I',
      ShortcutTip.verbFaves => 'F',
      ShortcutTip.pin => 'Long press',
    };
    return 'Shortcut hint: [[$keys]]';
  }

  /// The user did [tip]'s action with the mouse: name its shortcut in the
  /// title bar, every time.
  void noteMouseAction(ShortcutTip tip, {String? text}) {
    // Phones / tablets have no keyboard shortcuts to teach.
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android) {
      return;
    }
    _showHeaderTip(text ?? _shortcutTipText(tip));
  }

  /// The user pressed [tip]'s shortcut. Hints show on every mouse use
  /// regardless, so nothing is recorded.
  void noteShortcutUsed(ShortcutTip tip) {}

  /// "Shortcut hint: To pin a player, Long press".
  void _notePinByMouse({required bool verb}) {
    noteMouseAction(
      ShortcutTip.pin,
      text: 'Shortcut hint: To pin a ${verb ? 'verb' : 'player'}, '
          '[[Long press]]',
    );
  }

  /// Phone remote status in the title bar ("iPhone connected").
  void showHeaderNotice(String text, HeaderTipKind kind) {
    headerTip = text;
    headerTipKind = kind;
    headerTipId++;
    notifyListeners();
  }

  void _showHeaderTip(String text) {
    headerTipKind = HeaderTipKind.shortcut;
    headerTip = text;
    headerTipId++;
    notifyListeners();
  }

  static const String _pinTipPrefsKey = 'caption_v2_pin_tips_shown';

  /// Repeat-pick nudge shows at most this many times per install.
  static const int _maxRepeatPinTips = 3;

  /// Consecutive saved frames that must share a verb / player for the nudge.
  static const int _repeatPinThreshold = 3;

  String? _repeatVerbKey;
  int _repeatVerbRun = 0;
  String? _repeatPlayerKey;
  int _repeatPlayerRun = 0;
  RosterHit? _repeatPlayerHit;

  /// Kinds of repeat nudge already shown this session (one each).
  final Set<String> _repeatTipShownThisSession = {};

  bool get pinModeActive => pinMode != null;

  bool isPinModeFor(PinModeTarget target) => pinMode == target;

  /// Header 📌 tap. Tapping the same header again cancels.
  void togglePinMode(PinModeTarget target) {
    final wasOn = pinMode != null;
    pinMode = pinMode == target ? null : target;
    if (wasOn && pinMode == null) dismissHeaderTip();
    notifyListeners();
    // Teach the faster way the moment they reach for the 📌 button.
    if (pinMode != null) {
      _notePinByMouse(verb: pinMode == PinModeTarget.verb);
    }
  }

  void cancelPinMode() {
    if (pinMode == null) return;
    pinMode = null;
    // Clear the "To pin a player…" hint too, so nothing still reads as pinning.
    dismissHeaderTip();
    notifyListeners();
  }

  /// Hides the title-bar tip now (e.g. Esc out of pin mode).
  void dismissHeaderTip() {
    if (headerTip == null) return;
    headerTip = null;
    headerTipId++;
    notifyListeners();
  }

  void _showTip(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    pendingTip = CaptionV2Tip(
      id: ++_tipSeq,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
    );
    notifyListeners();
  }

  /// Pin mode: a player tap pins (instead of selecting). Returns true when
  /// the tap was consumed.
  bool _consumePinModePlayer(Player player, {required bool isHome}) {
    final mode = pinMode;
    if (mode != PinModeTarget.homePlayer && mode != PinModeTarget.awayPlayer) {
      return false;
    }
    pinMode = null;
    if (!isPlayerPinned(player, isHome: isHome)) {
      togglePlayerPin(player, isHome: isHome, fromMenu: true);
    } else {
      notifyListeners();
    }
    return true;
  }

  /// Pin mode: a verb tap pins (instead of selecting / toggling off).
  bool consumePinModeVerb(String verb) {
    if (pinMode != PinModeTarget.verb) return false;
    pinMode = null;
    if (!isVerbPinned(verb)) {
      toggleVerbPin(verb, fromMenu: true);
    } else {
      notifyListeners();
    }
    return true;
  }

  /// After a caption save: count runs of the same verb / single player and
  /// suggest pinning once a run hits [_repeatPinThreshold].
  void _trackRepeatPicksForPinTip() {
    final verb = selectedVerb?.trim();
    if (verb != null && verb.isNotEmpty && !isVerbPinned(verb)) {
      _repeatVerbRun = verb == _repeatVerbKey ? _repeatVerbRun + 1 : 1;
      _repeatVerbKey = verb;
    } else {
      _repeatVerbKey = null;
      _repeatVerbRun = 0;
    }

    final rows = selectedPlayers;
    if (rows.length == 1 &&
        !isPlayerPinned(rows.first.player, isHome: rows.first.isHome)) {
      final hit =
          RosterHit(player: rows.first.player, isHome: rows.first.isHome);
      final key = '${hit.isHome ? 'H' : 'A'}|${hit.player.jerseyNumber ?? ''}'
          '|${hit.player.fullName}';
      _repeatPlayerRun = key == _repeatPlayerKey ? _repeatPlayerRun + 1 : 1;
      _repeatPlayerKey = key;
      _repeatPlayerHit = hit;
    } else {
      _repeatPlayerKey = null;
      _repeatPlayerRun = 0;
      _repeatPlayerHit = null;
    }

    if (_repeatVerbRun >= _repeatPinThreshold &&
        !_repeatTipShownThisSession.contains('verb')) {
      final key = _repeatVerbKey!;
      final label = verbDefinition(key)?.label ?? key;
      unawaited(_maybeShowRepeatTip(
        kind: 'verb',
        message: 'Using “$label” on every photo? Pin it and it stays on as '
            'you move through the shoot.',
        actionLabel: 'Pin “$label”',
        onAction: () {
          if (!isVerbPinned(key)) toggleVerbPin(key);
        },
      ));
    } else if (_repeatPlayerRun >= _repeatPinThreshold &&
        !_repeatTipShownThisSession.contains('player')) {
      final hit = _repeatPlayerHit!;
      final name = hit.player.displayName;
      unawaited(_maybeShowRepeatTip(
        kind: 'player',
        message: 'Shooting $name a lot? Pin them and they stay selected as '
            'you move through the shoot.',
        actionLabel: 'Pin $name',
        onAction: () {
          if (!isPlayerPinned(hit.player, isHome: hit.isHome)) {
            togglePlayerPin(hit.player, isHome: hit.isHome);
          }
        },
      ));
    }
  }

  Future<void> _maybeShowRepeatTip({
    required String kind,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) async {
    _repeatTipShownThisSession.add(kind);
    final prefs = await SharedPreferences.getInstance();
    final shown = prefs.getInt(_pinTipPrefsKey) ?? 0;
    if (shown >= _maxRepeatPinTips) return;
    await prefs.setInt(_pinTipPrefsKey, shown + 1);
    _showTip(message, actionLabel: actionLabel, onAction: onAction);
  }

  void _stashCustomVerbIfNeeded() {
    final custom = customVerbPhrase.trim();
    if (custom.isNotEmpty) {
      lastCustomVerbPhrase = custom;
    }
  }

  /// Caption text shown in the strip / used by Copy.
  String get displayedCaption {
    if (manualCaptionOverride != null) return manualCaptionOverride!;
    if (freeformMode) return buildCaptionSentence();
    // File caption before an incomplete pin-only compose (player pin, no verb).
    if (showsFileCaption) {
      final path = currentPath;
      final cached = path == null ? null : fileCaptionByPath[path];
      if (cached != null && cached.trim().isNotEmpty) return cached;
      return originalCaption;
    }
    if (hasCaptionSubject || _connectorCustomActive != null) {
      return buildCaptionSentence();
    }
    // BLANK / BOILERPLATE → empty; UI shows the Player-chip template.
    // Unclassified with no file text → empty.
    return '';
  }

  Future<void> toggleVerbFavorite(String verb) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final favorites = await prefs.getFavoriteVerbs(sport: sport);
    final added = !favorites.remove(verb);
    if (added) favorites.add(verb);
    await prefs.saveFavoriteVerbs(favorites, sport: sport);
    await _loadVerbCatalog();
    notifyListeners();
    final label = verbDefinition(verb)?.label ?? verb;
    showTopToastMessage(
      added ? 'Added “$label” to Favorites' : 'Removed “$label” from Favorites',
    );
  }

  bool isQuickVerb(String key) => quickVerbKeys.contains(key);

  Future<void> _loadWheelCategories() async {
    final prefs = _prefs;
    if (prefs == null) {
      wheelCategories = defaultWheelCategoriesForSport(
        sport,
        quickVerbKeys: quickVerbKeys,
      );
      return;
    }
    final raw = await prefs.getWheelCategories(sport: sport);
    if (raw.isEmpty) {
      wheelCategories = defaultWheelCategoriesForSport(
        sport,
        quickVerbKeys: quickVerbKeys,
      );
      return;
    }
    wheelCategories = decodeWheelCategories(raw);
  }

  /// Persist verb-wheel categories (remote editor / prefs).
  Future<void> saveWheelCategories(List<WheelCategory> categories) async {
    final prefs = _prefs;
    if (prefs == null) return;
    wheelCategories = categories.take(6).toList(growable: false);
    await prefs.saveWheelCategories(
      encodeWheelCategories(wheelCategories),
      sport: sport,
    );
    notifyListeners();
  }

  /// Right-click on remote / Big Picture: add or remove a quick-use verb.
  Future<void> toggleQuickVerb(String verb) async {
    final key = verb.trim();
    if (key.isEmpty) return;
    final prefs = _prefs;
    if (prefs == null) return;
    final next = List<String>.from(quickVerbKeys);
    if (next.remove(key)) {
      // Removed.
    } else {
      next.insert(0, key);
      if (next.length > quickVerbLimit) {
        next.removeRange(quickVerbLimit, next.length);
      }
    }
    quickVerbKeys = next;
    await prefs.saveQuickVerbs(quickVerbKeys, sport: sport);
    notifyListeners();
  }

  /// Stable key for player favorites (syncs to Firebase with user prefs).
  String playerFavoriteKey(Player player, {required bool isHome}) {
    final id = player.playerId?.trim();
    if (id != null && id.isNotEmpty) return 'id:$id';
    final team = (isHome ? homeAbbr : awayAbbr).toUpperCase();
    final jersey = (player.jerseyNumber ?? '').trim();
    return '$team|$jersey|${player.fullName}';
  }

  bool isPlayerFavorite(Player player, {required bool isHome}) =>
      _favoritePlayerKeys.contains(
        playerFavoriteKey(player, isHome: isHome),
      );

  Future<void> togglePlayerFavorite(
    Player player, {
    required bool isHome,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final key = playerFavoriteKey(player, isHome: isHome);
    final favorites = await prefs.getFavoritePlayers(sport: sport);
    final added = !favorites.remove(key);
    if (added) favorites.add(key);
    await prefs.saveFavoritePlayers(favorites, sport: sport);
    _favoritePlayerKeys = favorites;
    notifyListeners();
    showTopToastMessage(
      added
          ? 'Added ${player.fullName} to Favorites'
          : 'Removed ${player.fullName} from Favorites',
    );
  }

  Future<void> _loadFavoritePlayers() async {
    final prefs = _prefs;
    if (prefs == null) {
      _favoritePlayerKeys = {};
      return;
    }
    _favoritePlayerKeys = await prefs.getFavoritePlayers(sport: sport);
  }

  Future<void> deleteVerb(String verb) async {
    final prefs = _prefs;
    final definition = verbDefinition(verb);
    if (prefs == null || definition == null) return;
    // Always tombstone so app-default / Firebase catalogs cannot resurrect it.
    await prefs.addDeletedVerb(verb, sport: sport);
    await prefs.removeVerbOverride(verb, sport: sport);
    if (definition.isCustom) {
      final customs = await prefs.getCustomVerbs(sport: sport)
        ..removeWhere((item) {
          final key = (item['key'] ?? item['label'] ?? '').toString();
          final label = item['label']?.toString() ?? '';
          final phrase = item['verbPhrase']?.toString() ?? '';
          final lower = verb.toLowerCase();
          return key == verb ||
              label == verb ||
              phrase == verb ||
              key.toLowerCase() == lower ||
              label.toLowerCase() == lower;
        });
      await prefs.saveCustomVerbs(customs, sport: sport);
    }
    final favorites = await prefs.getFavoriteVerbs(sport: sport)
      ..remove(verb)
      ..removeWhere((value) => value.toLowerCase() == verb.toLowerCase());
    await prefs.saveFavoriteVerbs(favorites, sport: sport);
    await _loadVerbCatalog();
    notifyListeners();
  }

  Future<void> moveVerb(String verb, String category, int index) async {
    final prefs = _prefs;
    if (prefs == null || !_verbCatalog.byKey.containsKey(verb)) return;
    if (category == 'All') return;
    if (category == 'Favorites') {
      final favorites =
          (await prefs.getFavoriteVerbs(sport: sport)).toList(growable: true);
      favorites.remove(verb);
      favorites.insert(index.clamp(0, favorites.length), verb);
      await prefs.saveFavoriteVerbs(
        Set<String>.from(favorites),
        sport: sport,
      );
      await _loadVerbCatalog();
      verbCategory = 'Favorites';
      notifyListeners();
      return;
    }
    final order = {
      for (final entry in _verbCatalog.verbsByCategory.entries)
        if (entry.key != 'Favorites' && entry.key != 'All')
          entry.key: entry.value.map((item) => item.key).toList(),
    };
    for (final verbs in order.values) {
      verbs.remove(verb);
    }
    final target = order.putIfAbsent(category, () => <String>[]);
    target.insert(index.clamp(0, target.length), verb);
    await prefs.saveVerbOrder(order, sport: sport);
    final definition = verbDefinition(verb);
    if (definition != null && definition.category != category) {
      if (definition.isCustom) {
        final customs = await prefs.getCustomVerbs(sport: sport);
        final customIndex =
            customs.indexWhere((item) => item['label']?.toString() == verb);
        if (customIndex >= 0) customs[customIndex]['category'] = category;
        await prefs.saveCustomVerbs(customs, sport: sport);
      } else {
        final overrides = await prefs.getVerbOverrides(sport: sport);
        final override = Map<String, dynamic>.from(overrides[verb] ?? {});
        override['category'] = category;
        await prefs.saveVerbOverride(verb, override, sport: sport);
        final pins = await prefs.getVerbCategoryOverrides(sport: sport);
        final factoryCategory =
            SportVerbCategories.categoryForVerb(verb, sport: sport);
        if (factoryCategory != null && factoryCategory == category) {
          pins.remove(verb);
        } else {
          pins[verb] = category;
        }
        await prefs.saveVerbCategoryOverrides(pins, sport: sport);
      }
    }
    await _loadVerbCatalog();
    verbCategory = category;
    notifyListeners();
  }

  Future<void> saveVerbOrder(
    Map<String, List<String>> order,
  ) async {
    await _prefs?.saveVerbOrder(order, sport: sport);
    await _loadVerbCatalog();
    notifyListeners();
  }

  Future<void> saveCategoryOrder(List<String> order) async {
    final cleaned = order
        .where((category) => category != 'Favorites' && category != 'All')
        .toList();
    await _prefs?.saveCategoryOrder(cleaned, sport: sport);
    await _loadVerbCatalog();
    notifyListeners();
  }

  /// Move [from] to the slot occupied by [to]. Favorites stays first and All
  /// stays last; neither can be dragged.
  Future<void> reorderVerbCategory(String from, String to) async {
    if (from == to) return;
    if (from == 'Favorites' ||
        from == 'All' ||
        to == 'Favorites' ||
        to == 'All') {
      return;
    }
    final order = verbCategories
        .where((category) => category != 'Favorites' && category != 'All')
        .toList();
    final fromIndex = order.indexOf(from);
    final toIndex = order.indexOf(to);
    if (fromIndex < 0 || toIndex < 0) return;
    order.removeAt(fromIndex);
    order.insert(toIndex, from);
    await saveCategoryOrder(order);
  }

  /// Paint [bundle] on the caption verb list before prefs finish writing.
  void showVerbBundle(Map<String, dynamic> bundle) {
    _verbPreviewToken++;
    _verbCatalog =
        EffectiveVerbRepository.fromBundle(sport: sport, bundle: bundle);
    if (!_verbCatalog.verbsByCategory.containsKey(verbCategory)) {
      verbCategory = _verbCatalog.categoryOrder.isEmpty
          ? null
          : _verbCatalog.categoryOrder.first;
    }
    if (selectedVerb != null && !_verbCatalog.byKey.containsKey(selectedVerb)) {
      selectedVerb = null;
    }
    if (pinnedVerb != null && !_verbCatalog.byKey.containsKey(pinnedVerb)) {
      pinnedVerb = null;
    }
    notifyListeners();
  }

  Future<void> reloadVerbCatalog() async {
    final token = _verbPreviewToken;
    await _loadVerbCatalog();
    if (token != _verbPreviewToken) return;
    notifyListeners();
  }

  /// Disk now matches the latest editor bundle. Reload the caption verb list.
  Future<void> commitVerbBundleFromDisk() => reloadVerbCatalog();

  Map<String, dynamic> verbEditorInitialData(String verb) {
    final definition = verbDefinition(verb);
    if (definition == null) return const {};
    return {
      'label': definition.label,
      'verbPhrase': definition.singularPhrase,
      'pluralPhrase': definition.pluralPhrase,
      'ingPhrase': definition.ingPhrase,
      'usePluralPhrase': true,
      'keywords': definition.keywords,
      'wantsOpponent': definition.wantsOpponent,
      'omitAgainst': definition.omitAgainst,
      'opponentJoiner': definition.opponentJoiner,
      'withTeammates': definition.withTeammates,
      'teammateJoiner': definition.teammateJoiner,
      'category': definition.category,
      'subOptions': definition.subOptions,
    };
  }

  Map<String, dynamic> _verbRecord({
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
    required String category,
    required VerbSubOptions subOptions,
    required bool isCustom,
  }) {
    return {
      'label': label,
      'verbPhrase': singular,
      'pluralPhrase': usePluralPhrase ? pluralText : null,
      'ingPhrase': ingText,
      'usePluralPhrase': usePluralPhrase,
      'keywords': keywords,
      'wantsOpponent': wantsOpponent,
      'omitAgainst': omitAgainst,
      'opponentJoiner': opponentJoiner,
      'withTeammates': withTeammates,
      'teammateJoiner':
          teammateJoiner.trim().isEmpty ? 'with' : teammateJoiner.trim(),
      'category': category,
      'isCustom': isCustom,
      'subOptions': subOptions.toJson(),
    };
  }

  Future<void> createCustomVerb({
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
    required String category,
    required VerbSubOptions subOptions,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.addCustomVerb(
      _verbRecord(
        label: label,
        singular: singular,
        pluralText: pluralText,
        ingText: ingText,
        usePluralPhrase: usePluralPhrase,
        keywords: keywords,
        wantsOpponent: wantsOpponent,
        omitAgainst: omitAgainst,
        opponentJoiner: opponentJoiner,
        withTeammates: withTeammates,
        teammateJoiner: teammateJoiner,
        category: category,
        subOptions: subOptions.copyWith(rbiEnabled: false),
        isCustom: true,
      ),
      sport: sport,
    );
    final order = {
      for (final entry in _verbCatalog.verbsByCategory.entries)
        if (entry.key != 'Favorites' && entry.key != 'All')
          entry.key: entry.value.map((item) => item.key).toList(),
    };
    order.putIfAbsent(category, () => <String>[]).add(label);
    await prefs.saveVerbOrder(order, sport: sport);
    await _loadVerbCatalog();
    verbCategory = category;
    notifyListeners();
  }

  Future<void> updateCustomVerb({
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
    required String category,
    required VerbSubOptions subOptions,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final customs = await prefs.getCustomVerbs(sport: sport);
    final record = _verbRecord(
      label: label,
      singular: singular,
      pluralText: pluralText,
      ingText: ingText,
      usePluralPhrase: usePluralPhrase,
      keywords: keywords,
      wantsOpponent: wantsOpponent,
      omitAgainst: omitAgainst,
      opponentJoiner: opponentJoiner,
      withTeammates: withTeammates,
      teammateJoiner: teammateJoiner,
      category: category,
      subOptions: subOptions.copyWith(rbiEnabled: false),
      isCustom: true,
    );
    final index = customs
        .indexWhere((item) => item['label']?.toString() == previousLabel);
    if (index < 0) {
      customs.add(record);
    } else {
      customs[index] = record;
    }
    await prefs.saveCustomVerbs(customs, sport: sport);
    final order = await prefs.getVerbOrder(sport: sport);
    for (final verbs in order.values) {
      final oldIndex = verbs.indexOf(previousLabel);
      if (oldIndex >= 0) verbs[oldIndex] = label;
      verbs.remove(label);
    }
    order.putIfAbsent(category, () => <String>[]).add(label);
    await prefs.saveVerbOrder(order, sport: sport);
    final favorites = await prefs.getFavoriteVerbs(sport: sport);
    if (favorites.remove(previousLabel)) {
      favorites.add(label);
      await prefs.saveFavoriteVerbs(favorites, sport: sport);
    }
    if (selectedVerb == previousLabel) selectedVerb = label;
    if (pinnedVerb == previousLabel) pinnedVerb = label;
    await _loadVerbCatalog();
    verbCategory = category;
    notifyListeners();
  }

  Future<void> saveBuiltInVerb({
    required String key,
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
    required String category,
    required VerbSubOptions subOptions,
    required bool asDefault,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final override = _verbRecord(
      label: label,
      singular: singular,
      pluralText: pluralText,
      ingText: ingText,
      usePluralPhrase: usePluralPhrase,
      keywords: keywords,
      wantsOpponent: wantsOpponent,
      omitAgainst: omitAgainst,
      opponentJoiner: opponentJoiner,
      withTeammates: withTeammates,
      teammateJoiner: teammateJoiner,
      category: category,
      subOptions: subOptions,
      isCustom: false,
    );
    await prefs.saveVerbOverride(key, override, sport: sport);
    await prefs.saveCustomVerbWording(key, singular, sport: sport);
    if (asDefault) {
      await prefs.saveVerbWordingDefault(key, override, sport: sport);
    }
    await moveVerb(key, category, 9999);
  }

  Future<void> resetBuiltInVerb(String key) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final savedDefault = await prefs.getVerbWordingDefault(key, sport: sport);
    if (savedDefault == null) {
      await prefs.removeVerbOverride(key, sport: sport);
      await prefs.removeCustomVerbWording(key, sport: sport);
    } else {
      await prefs.saveVerbOverride(key, savedDefault, sport: sport);
      final singular = savedDefault['verbPhrase']?.toString() ??
          VerbCaptionWording.defaultWording(key);
      await prefs.saveCustomVerbWording(key, singular, sport: sport);
    }
    await _loadVerbCatalog();
    notifyListeners();
  }

  bool verbNeedsRbi(String verb) => _verbNeedsRbi(verb);

  bool verbNeedsBase(String verb) => _verbNeedsBase(verb);

  bool verbNeedsCelebration(String verb) {
    if (!VerbSubOptions.isBaseballSport(sport)) return false;
    final definition = verbDefinition(verb);
    final options = definition?.subOptions ??
        VerbSubOptions.defaultsFor(verb, sport: sport);
    return VerbSubOptions.showCelebrationEditor(
          verbLabel: verb,
          value: options,
          isCustom: definition?.isCustom ?? false,
          sport: sport,
        ) &&
        options.celebrationEnabled;
  }

  List<String> celebrationOptionsFor(String verb) {
    if (VerbSubOptions.isHitVerb(verb)) {
      return reactionOptionsFor(verb);
    }
    return celebrationTypeOptionsFor(verb);
  }

  List<String> reactionOptionsFor(String verb) {
    return const ['Celebrates', 'Reacts'];
  }

  List<String> celebrationTypeOptionsFor(String verb) {
    final definition = verbDefinition(verb);
    final options = definition?.subOptions ??
        VerbSubOptions.defaultsFor(verb, sport: sport);
    return options.celebrationTypeList(sport: sport);
  }

  void setCelebrationType(String? value) {
    celebrationType = celebrationType == value ? null : value;
    manualCaptionOverride = null;
    _syncKeywords();
    notifyListeners();
  }

  bool _verbNeedsRbi(String verb) {
    return const {
      'Single',
      'Double',
      'Triple',
      'Home Run',
      'Sacrifice Fly',
      'Grand Slam',
    }.contains(verb);
  }

  bool _verbNeedsBase(String verb) {
    return VerbSubOptions.isBaseballSport(sport) &&
        CaptionV2CaptionDomain.runningVerbs.contains(verb);
  }

  void setRbi(int value) {
    rbi = value.clamp(0, 4);
    manualCaptionOverride = null;
    _syncKeywords();
    notifyListeners();
  }

  void setSelectedBase(String? value) {
    final next = value?.trim();
    final normalized = (next == null || next.isEmpty) ? null : next;
    if (selectedBase == normalized) return;
    selectedBase = normalized;
    manualCaptionOverride = null;
    _syncKeywords();
    notifyListeners();
  }

  void setVerbCategory(String cat) {
    verbCategory = cat;
    notifyListeners();
  }

  void _clearManualCaptionUnlessFreeformFrozen() {
    if (freeformFrozen) return;
    manualCaptionOverride = null;
  }

  void bumpInning(int delta) {
    _cancelPendingMlbTimestamp();
    final max = timingMaxInning;
    inning = (inning + delta).clamp(1, max);
    if (delta != 0) {
      timingPicked = true;
      timingHalf = null;
      _clearManualCaptionUnlessFreeformFrozen();
      preGame = false;
      postGame = false;
      mlbTimestampMatchedPath = null;
    }
    _dropVerbOffTiming();
    notifyListeners();
  }

  /// A period button was tapped: picks it, or clears it when it is the one
  /// already lit (no time of game in the caption).
  void pickInning(int value) {
    final lit = timingPicked &&
        !preGame &&
        !postGame &&
        timingHalf == null &&
        inning == value.clamp(1, timingMaxInning);
    if (lit) {
      _clearPickedTiming();
    } else {
      setInning(value);
    }
  }

  /// See [pickInning].
  void pickTimingHalf(String half) {
    final lit = timingPicked &&
        !preGame &&
        !postGame &&
        timingHalf == half.trim().toUpperCase();
    if (lit) {
      _clearPickedTiming();
    } else {
      setTimingHalf(half);
    }
  }

  void _clearPickedTiming() {
    _cancelPendingMlbTimestamp();
    timingPicked = false;
    _clearManualCaptionUnlessFreeformFrozen();
    mlbTimestampMatchedPath = null;
    notifyListeners();
  }

  void setInning(int value) {
    _cancelPendingMlbTimestamp();
    final max = supportsShootout ? shootoutInning : timingMaxInning;
    final next = value.clamp(1, max);
    final wasPicked = timingPicked;
    timingPicked = true;
    if (wasPicked &&
        next == inning &&
        timingHalf == null &&
        !preGame &&
        !postGame) {
      notifyListeners();
      return;
    }
    inning = next;
    timingHalf = null;
    _clearManualCaptionUnlessFreeformFrozen();
    preGame = false;
    postGame = false;
    mlbTimestampMatchedPath = null;
    _dropVerbOffTiming();
    notifyListeners();
  }

  void setTimingHalf(String half) {
    _cancelPendingMlbTimestamp();
    if (!supportsTimingHalves) return;
    final normalized = half.trim().toUpperCase();
    if (normalized != '1H' && normalized != '2H') return;
    timingByQuarter = false;
    final wasPicked = timingPicked;
    timingPicked = true;
    if (wasPicked && timingHalf == normalized && !preGame && !postGame) {
      notifyListeners();
      return;
    }
    timingHalf = normalized;
    inning = normalized == '1H' ? 1 : 2;
    _clearManualCaptionUnlessFreeformFrozen();
    preGame = false;
    postGame = false;
    mlbTimestampMatchedPath = null;
    _dropVerbOffTiming();
    notifyListeners();
  }

  void setTimingByQuarter(bool quarters) {
    _cancelPendingMlbTimestamp();
    if (!supportsTimingHalves) return;
    timingByQuarter = quarters;
    if (quarters) {
      if (timingHalf == '1H') {
        inning = 1;
      } else if (timingHalf == '2H') {
        inning = 3;
      }
      timingHalf = null;
    } else if (inning > timingRegulationCount) {
      timingHalf = null;
    } else {
      timingHalf = inning <= 2 ? '1H' : '2H';
      inning = timingHalf == '1H' ? 1 : 2;
    }
    _clearManualCaptionUnlessFreeformFrozen();
    preGame = false;
    postGame = false;
    mlbTimestampMatchedPath = null;
    notifyListeners();
  }

  void setGettyEditorsNote(GettyEditorsNote? note, {String? customText}) {
    if (note == GettyEditorsNote.custom) {
      final text = (customText ?? gettyEditorsNoteCustomText).trim();
      if (text.isEmpty) {
        if (gettyEditorsNote == null && gettyEditorsNoteCustomText.isEmpty) {
          return;
        }
        gettyEditorsNote = null;
        gettyEditorsNoteCustomText = '';
      } else {
        if (gettyEditorsNote == GettyEditorsNote.custom &&
            gettyEditorsNoteCustomText == text) {
          return;
        }
        gettyEditorsNote = GettyEditorsNote.custom;
        gettyEditorsNoteCustomText = text;
      }
    } else {
      if (gettyEditorsNote == note && customText == null) return;
      gettyEditorsNote = note;
    }
    manualCaptionOverride = null;
    notifyListeners();
  }

  void setPre(bool v) {
    _cancelPendingMlbTimestamp();
    preGame = v;
    _clearManualCaptionUnlessFreeformFrozen();
    if (v) {
      postGame = false;
      timingHalf = null;
    }
    mlbTimestampMatchedPath = null;
    _dropVerbOffTiming();
    notifyListeners();
  }

  void setPost(bool v) {
    _cancelPendingMlbTimestamp();
    postGame = v;
    _clearManualCaptionUnlessFreeformFrozen();
    if (v) {
      preGame = false;
      timingHalf = null;
    }
    mlbTimestampMatchedPath = null;
    _dropVerbOffTiming();
    notifyListeners();
  }

  void activateInning() {
    _cancelPendingMlbTimestamp();
    if (!preGame && !postGame) return;
    preGame = false;
    postGame = false;
    mlbTimestampMatchedPath = null;
    _dropVerbOffTiming();
    notifyListeners();
  }

  /// A manual time-of-game choice wins over an MLB clock lookup still in
  /// flight; otherwise the lookup lands later and flips the period back.
  void _cancelPendingMlbTimestamp() {
    if (!mlbTimestampLoading) return;
    _mlbTimestampToken++;
    mlbTimestampLoading = false;
  }

  Future<void> toggleMlbTimestamp() async {
    if (!mlbTimestampAvailable || sport.toLowerCase() != 'baseball') return;
    if (mlbTimestampEnabled) {
      mlbTimestampEnabled = false;
      mlbTimestampMatchedPath = null;
      _mlbTimestampToken++;
      await _prefs?.setMlbInningFromClockEnabled(false);
      notifyListeners();
      return;
    }
    mlbTimestampEnabled = true;
    await _prefs?.setMlbInningFromClockEnabled(true);
    await applyMlbTimestamp(userInitiated: true);
  }

  Future<void> applyMlbTimestamp({bool userInitiated = false}) async {
    if (!mlbTimestampEnabled && !userInitiated) return;
    final path = currentPath;
    if (path == null) {
      _mlbTimestampFailure('No image selected.', userInitiated);
      return;
    }
    if (sport.toLowerCase() != 'baseball') {
      _mlbTimestampFailure(
        'Switch to baseball to use MLB timestamp.',
        userInitiated,
      );
      return;
    }
    if (!hasOpponentTeam) {
      _mlbTimestampFailure(
        'MLB timestamp needs home and away teams.',
        userInitiated,
      );
      return;
    }
    if (!mlbTimestampAvailable) {
      _mlbTimestampFailure(
        'MLB timestamp is not enabled for this account.',
        userInitiated,
      );
      return;
    }

    final wall = MlbInningFromTimestampService.parseExifDateTimeOriginal(
        currentIptcMeta);
    if (wall == null) {
      _mlbTimestampFailure(
        'No EXIF capture time found for this image.',
        userInitiated,
      );
      return;
    }
    final prefs = _prefs;
    if (prefs == null) return;
    final timezone = await prefs.getMlbInningExifTimezone();
    final photoUtc =
        MlbInningFromTimestampService.naiveWallClockToUtc(timezone, wall);
    if (photoUtc == null) {
      _mlbTimestampFailure(
        'Invalid MLB EXIF timezone in Preferences.',
        userInitiated,
      );
      return;
    }
    final gameInfo = await prefs.getCaptionGameInfo();
    final photoDay = DateTime(wall.year, wall.month, wall.day);
    final gameDay = gameInfo.gameDate ?? photoDay;
    final token = ++_mlbTimestampToken;
    mlbTimestampLoading = true;
    notifyListeners();

    try {
      final lookup = await _mlbTimestamp.lookupPhotoInning(
        userHomeName: homeTeam,
        userAwayName: awayTeam,
        gameCalendarDay: gameDay,
        photoCalendarDay: photoDay,
        photoTimeUtc: photoUtc,
      );
      if (token != _mlbTimestampToken || path != currentPath) return;
      if (!lookup.hasScheduleMatch) {
        _mlbTimestampFailure(
          'No MLB game matched these teams on the game date.',
          userInitiated,
        );
        return;
      }
      if (!lookup.hasPlayByPlay) {
        _mlbTimestampFailure(
          'No MLB play-by-play timestamps are available.',
          userInitiated,
        );
        return;
      }

      switch (lookup.phase) {
        case MlbPhotoGametimePhase.pregame:
          preGame = true;
          postGame = false;
          break;
        case MlbPhotoGametimePhase.postgame:
          preGame = false;
          postGame = true;
          break;
        case MlbPhotoGametimePhase.live:
          final matchedInning = lookup.inningNumber;
          if (matchedInning == null) {
            _mlbTimestampFailure(
              'Could not map this image time to an inning.',
              userInitiated,
            );
            return;
          }
          inning = matchedInning;
          timingPicked = true;
          timingHalf = null;
          preGame = false;
          postGame = false;
          break;
      }
      mlbTimestampMatchedPath = path;
      statusMessage = null;
    } catch (error) {
      if (token == _mlbTimestampToken && path == currentPath) {
        _mlbTimestampFailure(
          'MLB timestamp request failed: $error',
          userInitiated,
        );
      }
    } finally {
      if (token == _mlbTimestampToken) {
        mlbTimestampLoading = false;
        notifyListeners();
      }
    }
  }

  void _mlbTimestampFailure(String message, bool userInitiated) {
    mlbTimestampMatchedPath = null;
    preGame = false;
    postGame = false;
    if (userInitiated) statusMessage = message;
    notifyListeners();
  }

  void setColumnFocus(int col) {
    columnFocus = col.clamp(0, 3);
    notifyListeners();
  }

  void setSearchQuery(String q) {
    // Typing a line of your own replaces an unverified auto-caption. With
    // its picks showing as chips, the line adds to them instead.
    if (q.trim().isNotEmpty &&
        autoCaptionNeedsCheck &&
        _firebarCommitted.isEmpty) {
      undoAutoCaption();
    }
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    firebarApplyError = null;
    final inningMatch =
        RegExp(r'^(?:i(\d{1,2})|(\d{1,2})i)$', caseSensitive: false)
            .firstMatch(q.trim());
    final inningValue = int.tryParse(
      inningMatch?.group(1) ?? inningMatch?.group(2) ?? '',
    );
    if (inningValue != null &&
        inningValue >= 1 &&
        inningValue <= timingMaxInning) {
      inning = inningValue;
      timingPicked = true;
      preGame = false;
      postGame = false;
      manualCaptionOverride = null;
      mlbTimestampMatchedPath = null;
      searchQuery = '';
      _firebarLine = null;
      firebarSelectionIndex = -1;
      notifyListeners();
      return;
    }
    if (firebarOptions.isNotEmpty) {
      if (_firebarOptionKind == FirebarOptionKind.jerseySide) {
        final side = _jerseySideAnswer(q);
        if (side != null) {
          _applyJerseySideChoice(isHome: side);
          return;
        }
        // Waiting on H/V — ignore every other edit so the typed # stays put.
        return;
      }
      if (_firebarOptionKind == FirebarOptionKind.destination) {
        searchQuery = q;
        firebarOptionIndex = 0;
        notifyListeners();
        return;
      }
      // Verb follow-up (home run type, RBI, base, reaction). One key that
      // names a single choice picks it; Space skips the question; anything
      // that names no choice closes it and is typed as the next word.
      if (q.isNotEmpty && q.trim().isEmpty) {
        searchQuery = '';
        _clearFirebarOptions();
        notifyListeners();
        return;
      }
      final typed = _normalizeFirebarText(q);
      final hits = typed.isEmpty
          ? firebarOptions
          : firebarOptions
              .where((option) =>
                  _normalizeFirebarText(option.label).startsWith(typed))
              .toList(growable: false);
      if (typed.isNotEmpty && hits.length == 1) {
        chooseFirebarOption(hits.single);
        return;
      }
      if (typed.isEmpty || hits.isNotEmpty) {
        searchQuery = q;
        firebarOptionIndex = 0;
        notifyListeners();
        return;
      }
      _clearFirebarOptions();
    }

    if (q.trim().isEmpty) {
      searchQuery = '';
      _firebarLine = null;
      _firebarSuppressCompleteTyped = null;
      firebarSelectionIndex = -1;
      // Keep chip selection; only clear caption when there are no chips.
      if (_firebarCommitted.isEmpty) {
        _syncCaptionFromFirebarLine(
          const FirebarShorthandLine(
            tokens: [],
            displayLine: '',
            trailingSpace: false,
            preview: FirebarShorthandPreview(),
            activeTokenIndex: -1,
          ),
        );
      } else {
        _syncCaptionFromFirebarChips();
      }
      notifyListeners();
      return;
    }

    // Typing past the suppressed un-complete clears the hold.
    if (_firebarSuppressCompleteTyped != null) {
      final parts = q.trim().split(RegExp(r' +'));
      final last = parts.isEmpty ? '' : parts.last;
      if (FirebarShorthand.normalize(last) !=
          FirebarShorthand.normalize(_firebarSuppressCompleteTyped!)) {
        _firebarSuppressCompleteTyped = null;
      }
    }

    _adoptFirebarCaptionPlayers();
    // A finished verb/name is waiting in the field for Space. Typing a
    // digit right after it starts a new word (a jersey #) instead of
    // gluing onto the finished one and losing it.
    if (firebarHeldChip != null) {
      final prev = searchQuery;
      if (q.length > prev.length &&
          q.startsWith(prev) &&
          RegExp(r'^\d').hasMatch(q.substring(prev.length))) {
        q = '$prev ${q.substring(prev.length)}';
      }
    }
    final engine = _firebarShorthandEngine();
    final line = engine.parse(
      q,
      prior: _firebarLine?.tokens,
      suppressAutoCompleteFor: _firebarSuppressCompleteTyped,
    );
    _firebarLine = line;
    searchQuery = line.displayLine;
    final menu = firebarMenuResults;
    firebarSelectionIndex = menu.isEmpty ? -1 : 0;
    // Completed players/actions write the caption as you go (same as clicking).
    _syncCaptionFromFirebarLine(line);

    // Confirmed tokens become chips; only the open token stays in the field.
    _promoteCompletedFirebarTokens(line);

    // Space after a shared jersey # → ask H or V in the Firebar box.
    if ((_firebarLine?.trailingSpace ?? false) &&
        beginFirebarJerseySidePromptIfNeeded()) {
      return;
    }
    notifyListeners();
  }

  /// Move completed shorthand tokens into [firebarCommitted] chips and leave
  /// only incomplete text in the Firebar field.
  ///
  /// The last completed verb/name stays in the field until Space (or a menu
  /// pick that already inserts a trailing space). Otherwise finishing the word
  /// after auto-select (`fa` → Faceoff + `c`) leaks into the next token.
  /// Unique jersey codes still chip immediately.
  void _promoteCompletedFirebarTokens(FirebarShorthandLine line) {
    final completed = <FirebarShorthandToken>[];
    final open = <FirebarShorthandToken>[];
    final lastIndex = line.tokens.length - 1;
    final alone = line.tokens.length == 1;
    for (var i = 0; i < line.tokens.length; i++) {
      final token = line.tokens[i];
      if (token.completed && token.resolved != null && !token.error) {
        if (_holdCompletedFirebarTokenInField(
          token,
          isLast: i == lastIndex,
          trailingSpace: line.trailingSpace,
          alone: alone,
        )) {
          open.add(token);
          continue;
        }
        completed.add(token);
      } else if (token.typed.trim().isNotEmpty ||
          token.display.trim().isNotEmpty) {
        open.add(token);
      }
    }
    if (completed.isEmpty) return;
    _adoptFirebarCaptionPlayers();

    var added = false;
    String? addedVerb;
    for (final token in completed) {
      final result = _firebarResultFromMatch(token.resolved!);
      if (_firebarCommitted.any((chip) => chip.key == result.key)) continue;
      _firebarCommitted.add(result);
      added = true;
      if (token.isVerb) addedVerb = token.resolved!.verbKey;
    }

    // Peel completed tokens out of the typing field.
    final remainder = open.map((t) => t.display).join(' ');
    final nextQuery = remainder.isEmpty
        ? ''
        : (line.trailingSpace ? '$remainder ' : remainder);
    if (nextQuery != searchQuery || added) {
      if (nextQuery.isEmpty) {
        searchQuery = '';
        _firebarLine = null;
      } else {
        final peeled = _firebarShorthandEngine().parse(
          nextQuery,
          prior: open,
          suppressAutoCompleteFor: _firebarSuppressCompleteTyped,
        );
        _firebarLine = peeled;
        searchQuery = peeled.displayLine;
      }
      firebarMenuIndex = 0;
      _syncCaptionFromFirebarChips();
      // A verb just became a chip with nothing left to type: ask its
      // follow-up (home run type, RBI, base, reaction), as a click would.
      if (addedVerb != null &&
          nextQuery.isEmpty &&
          verbDefinition(addedVerb) != null) {
        _prepareFirebarOptions(addedVerb);
      }
    }
  }

  /// Keep a just-completed verb/name visible so further letters absorb into it.
  bool _holdCompletedFirebarTokenInField(
    FirebarShorthandToken token, {
    required bool isLast,
    required bool trailingSpace,
    required bool alone,
  }) {
    // Only when this token is the whole field — compound lines (jersey + verb)
    // still peel confirmed prefixes immediately.
    if (!alone || !isLast || trailingSpace) return false;
    // Unique jersey codes chip immediately (Photo Mechanic feel).
    if (token.isPlayer &&
        FirebarShorthand.jerseyToken
            .hasMatch(FirebarShorthand.normalize(token.typed))) {
      return false;
    }
    return token.isVerb || token.isPlayer;
  }

  /// Caption selection from confirmed Firebar chips (and any open line tokens).
  void _syncCaptionFromFirebarChips() {
    final matches = <FirebarMatch>[
      for (final chip in _firebarCommitted)
        if (_firebarMatchFromResult(chip) != null)
          _firebarMatchFromResult(chip)!,
      if (_firebarLine != null)
        for (final token in _firebarLine!.tokens)
          if (token.completed && token.resolved != null) token.resolved!,
    ];
    if (matches.isEmpty) {
      if (_firebarOwnsSelection) {
        _firebarOwnsSelection = false;
        selectedPlayers.clear();
        _syncPrimaryPlayer();
        _dropTeammatesIfSubjectLeft();
        _syncPersonality();
        _syncKeywords();
      }
      return;
    }
    _applyFirebarMatchesToCaption(matches);
  }

  void _applyFirebarMatchesToCaption(List<FirebarMatch> matches) {
    _firebarOwnsSelection = true;

    var actionIndex = -1;
    for (var i = 0; i < matches.length; i++) {
      if (matches[i].kind == FirebarMatchKind.verb) actionIndex = i;
    }

    final subjects = <RosterHit>[];
    final opponents = <RosterHit>[];
    String? actionKey;
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      if (match.kind == FirebarMatchKind.verb) {
        if (i == actionIndex) actionKey = match.verbKey;
        continue;
      }
      if (match.player == null || match.isHome == null) continue;
      final hit = RosterHit(player: match.player!, isHome: match.isHome!);
      // Already picked and typed again: named once.
      if ([...subjects, ...opponents].any(
          (h) => h.isHome == hit.isHome && _samePlayer(h.player, hit.player))) {
        continue;
      }
      if (actionIndex < 0 || i < actionIndex) {
        subjects.add(hit);
      } else {
        opponents.add(hit);
      }
    }

    if (subjects.isEmpty && opponents.isEmpty && actionKey == null) return;

    captionSelectionStarted = true;
    manualCaptionOverride = null;
    selectedPlayers
      ..clear()
      ..addAll([...subjects, ...opponents]);
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();

    if (actionKey != null) {
      if (verbDefinition(actionKey) == null) {
        setCustomVerbPhrase(actionKey);
      } else if (selectedVerb != actionKey) {
        selectedVerb = actionKey;
        _stashCustomVerbIfNeeded();
        customVerbPhrase = '';
        celebrationType = null;
        if (!_verbNeedsRbi(actionKey)) rbi = 0;
        if (!_verbNeedsBase(actionKey)) selectedBase = null;
      }
    }

    _syncPersonality();
    _syncKeywords();
  }

  /// Backspace: drop trailing space, delete a completed entry, or un-complete.
  /// Returns true when the key was handled (TextField should not also edit).
  bool backspaceFirebarShorthand() {
    final line = _firebarLine;
    if ((line == null || line.tokens.isEmpty) && searchQuery.isEmpty) {
      if (_firebarCommitted.isEmpty) return _dropLastCaptionPlayer();
      removeLastFirebarChip();
      return true;
    }

    // Trailing space after a dropdown pick — remove it first.
    if (line != null && line.trailingSpace) {
      _firebarSuppressCompleteTyped = null;
      setSearchQuery(searchQuery.trimRight());
      return true;
    }

    if (line == null || line.tokens.isEmpty) return false;
    final last = line.tokens.last;

    // Completed entry → remove it entirely (and sync caption).
    if (last.completed && !last.error) {
      final remaining = line.tokens.sublist(0, line.tokens.length - 1);
      _firebarSuppressCompleteTyped = null;
      if (remaining.isEmpty) {
        setSearchQuery('');
      } else {
        final rebuilt = remaining.map((t) => t.display).join(' ');
        _firebarLine = _firebarShorthandEngine().parse(
          '$rebuilt ',
          prior: remaining,
        );
        searchQuery = _firebarLine!.displayLine;
        _syncCaptionFromFirebarLine(_firebarLine!);
        firebarMenuIndex = 0;
        notifyListeners();
      }
      return true;
    }

    // Un-complete path is unused when we delete completed tokens wholesale.
    return false;
  }

  /// True when every typed Firebar token has exactly one match.
  bool get firebarQueryIsUnique {
    final sections = firebarMenuSections;
    if (sections.isEmpty) return false;
    for (final section in sections) {
      if (section.results.length != 1) return false;
    }
    return true;
  }

  /// When each token has only one option, commit and write the caption.
  /// Returns true if a commit happened (caller should skip a second notify).
  bool _maybeAutoCommitUniqueFirebar() {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    if (!firebarQueryIsUnique) return false;
    final compound = _parseFirebarJerseyVerbCompound(_normalizedFirebarQuery);
    if (compound != null) {
      // Still need a side pick for home+away collisions.
      if (_pendingJerseySideFor(_normalizedFirebarQuery) != null) return false;
      final players = _resolveFirebarJerseyPlayers(compound.jerseys);
      if (players == null || players.length != compound.jerseys.length) {
        return false;
      }
      if (firebarVerbResults.length != 1) return false;
      // Drop live previews so ⌘Z restores the pre-commit selection, not the
      // half-applied preview of this same query.
      _clearFirebarAutoPlayerPreview();
      _clearFirebarVerbPreview();
      _commitFirebarJerseyVerbCompound(compound);
      return true;
    }
    final query = _normalizedFirebarQuery;
    // Bare jersey numbers wait for a verb (or Enter). Auto-commit only when
    // the typed text is already a unique name/verb — not mid `41 skates`.
    if (RegExp(r'^([hv])?\d+$').hasMatch(query)) return false;
    final results = firebarMenuResults;
    if (results.length != 1) return false;
    _clearFirebarAutoPlayerPreview();
    _clearFirebarVerbPreview();
    commitFirebarResult(results.single);
    return true;
  }

  void _pushFirebarUndoSnapshot() {
    _firebarUndoStack.add(
      _FirebarUndoSnapshot(
        players: [
          for (final row in selectedPlayers)
            RosterHit(
              player: row.player,
              isHome: row.isHome,
              source: row.source,
              recognitionDetail: row.recognitionDetail,
            ),
        ],
        selectedVerb: selectedVerb,
        customVerbPhrase: customVerbPhrase,
        committed: List<FirebarResult>.from(_firebarCommitted),
        personality: personality,
        basePersonalityNames: Set<String>.from(_basePersonalityNames),
        captionSelectionStarted: captionSelectionStarted,
        rbi: rbi,
        selectedBase: selectedBase,
        celebrationType: celebrationType,
      ),
    );
    if (_firebarUndoStack.length > 40) {
      _firebarUndoStack.removeAt(0);
    }
  }

  bool get canUndoFirebar => _firebarUndoStack.isNotEmpty;

  /// ⌘Z — restore the Firebar / caption selection from before the last commit.
  bool undoFirebar() {
    if (_firebarUndoStack.isEmpty) return false;
    final snap = _firebarUndoStack.removeLast();
    selectedPlayers
      ..clear()
      ..addAll(snap.players);
    selectedVerb = snap.selectedVerb;
    customVerbPhrase = snap.customVerbPhrase;
    _firebarCommitted
      ..clear()
      ..addAll(snap.committed);
    personality = snap.personality;
    _basePersonalityNames
      ..clear()
      ..addAll(snap.basePersonalityNames);
    captionSelectionStarted = snap.captionSelectionStarted;
    rbi = snap.rbi;
    selectedBase = snap.selectedBase;
    celebrationType = snap.celebrationType;
    _firebarAutoPreviewKeys.clear();
    _firebarVerbPreviewKey = null;
    _firebarVerbPreviewPriorSelected = null;
    searchQuery = '';
    firebarSelectionIndex = -1;
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    _clearFirebarOptions();
    _syncPrimaryPlayer();
    _syncPersonality();
    _syncKeywords();
    notifyListeners();
    return true;
  }

  void setSearchOpen(bool open) {
    if (open && hideFirebar) return;
    if (open && !searchOpen) {
      searchQuery = '';
      _firebarLine = null;
      _firebarOwnsSelection = false;
      _firebarSuppressCompleteTyped = null;
      firebarApplyError = null;
      guidedSearchPrompt = null;
      _guidedSearchHits = const [];
      _pendingCommandInning = null;
      _clearFirebarOptions();
      _firebarAutoPreviewKeys.clear();
      _discardFirebarVerbPreview(keepSelection: true);
      _firebarCommitted.clear();
      searchOpen = true;
      firebarSelectionIndex = -1;
      // Clicking Firebar mirrors the live board into chips (including verbs).
      _syncFirebarToSelection();
      notifyListeners();
      return;
    }
    searchOpen = open;
    firebarSelectionIndex = -1;
    if (!open) {
      // Esc exits and keeps the board selection — line / chips / prompts go.
      searchQuery = '';
      _firebarLine = null;
      _firebarOwnsSelection = false;
      _firebarSuppressCompleteTyped = null;
      firebarApplyError = null;
      guidedSearchPrompt = null;
      _guidedSearchHits = const [];
      _pendingCommandInning = null;
      _firebarAutoPreviewKeys.clear();
      _discardFirebarVerbPreview(keepSelection: true);
      _firebarCommitted.clear();
      _clearFirebarOptions();
    }
    notifyListeners();
  }

  /// Clear the shorthand line after a photo change; keep Firebar armed.
  /// Verb chips stay hidden until the user clicks Firebar again.
  void clearFirebarLineKeepOpen() {
    searchQuery = '';
    _firebarLine = null;
    _firebarOwnsSelection = false;
    _firebarSuppressCompleteTyped = null;
    firebarApplyError = null;
    firebarSelectionIndex = -1;
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    _firebarCommitted
        .removeWhere((item) => item.kind == FirebarResultKind.verb);
    _clearFirebarOptions();
  }

  /// Clicking a name or verb in Firebar commits it and leaves Firebar, unless
  /// the verb still needs a follow-up choice (RBI, base, celebration).
  void commitFirebarResultAndClose(FirebarResult result) {
    commitFirebarResult(result);
    if (searchOpen && firebarOptions.isEmpty) {
      setSearchOpen(false);
    }
  }

  void moveFirebarSelection(int delta) {
    if (firebarOptions.isNotEmpty) {
      final options = filteredFirebarOptions;
      if (options.isEmpty || delta == 0) return;
      firebarOptionIndex =
          (firebarOptionIndex + delta).clamp(0, options.length - 1);
      if (_firebarOptionKind == FirebarOptionKind.jerseySide) {
        _jerseySideChoiceArmed = true;
      }
      notifyListeners();
      return;
    }
    final results = firebarOrderedResults;
    if (!searchOpen || results.isEmpty || delta == 0) return;
    final int next;
    if (firebarSelectionIndex < 0) {
      next = delta > 0 ? 0 : results.length - 1;
    } else {
      next = (firebarSelectionIndex + delta).clamp(0, results.length - 1);
      if (next == firebarSelectionIndex) return;
    }
    firebarSelectionIndex = next;
    _syncFirebarPlayerPreview();
    _syncFirebarVerbPreview();
    notifyListeners();
  }

  void selectFirebarResult(FirebarResult result) {
    final index = firebarOrderedResults
        .indexWhere((candidate) => candidate.key == result.key);
    if (index < 0 || index == firebarSelectionIndex) return;
    firebarSelectionIndex = index;
    _syncFirebarPlayerPreview();
    _syncFirebarVerbPreview();
    notifyListeners();
  }

  /// True once Space/Enter opened the in-Firebar H / V prompt.
  bool get firebarJerseySideChoiceOpen {
    return searchOpen &&
        _firebarOptionKind == FirebarOptionKind.jerseySide &&
        _pendingJerseySide != null &&
        firebarOptions.isNotEmpty;
  }

  /// Pick the home or visitor chip for the number just typed.
  void chooseFirebarJerseySide({required bool isHome}) {
    if (_pendingJerseySide == null) {
      final pending = _pendingJerseySideFor(_normalizedFirebarQuery);
      if (pending == null) return;
      _pendingJerseySide = pending;
    }
    _applyJerseySideChoice(isHome: isHome);
  }

  /// Last committed chip is a player, so an empty query suggests verbs.
  bool get firebarMenuPrefersVerbs {
    if (_firebarCommitted.isEmpty) return false;
    return _firebarCommitted.last.kind == FirebarResultKind.player;
  }

  /// Sticky menu title: suggested verbs, players, a jersey, or matches.
  String get firebarMenuLabel {
    final query = searchQuery.trim();
    if (query.isEmpty) {
      return firebarMenuPrefersVerbs ? 'Suggested verbs' : 'Players';
    }
    if (RegExp(r'^\d+$').hasMatch(query)) return 'Jersey #$query';
    return 'Matches';
  }

  /// Dropdown opens while the active token still has choices to pick from.
  bool get firebarMenuOpen {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    final line = _firebarLine;
    if (line == null) return false;
    final token = line.activeToken;
    if (token == null) return false;
    if (token.completed && !token.error && token.matches.length <= 1) {
      return false;
    }
    return token.matches.isNotEmpty;
  }

  /// Lookup helper for the active shorthand token (never applies the line).
  List<FirebarMenuSection> get firebarMenuSections {
    if (!firebarMenuOpen) return const [];
    final token = _firebarLine?.activeToken;
    if (token == null) return const [];
    final results = <FirebarResult>[];
    for (final match in token.matches) {
      final result = _firebarResultFromMatch(match);
      if (_isFirebarPlayerAlreadyPicked(result)) continue;
      results.add(result);
    }
    final title = token.error
        ? (token.errorReason ?? 'No match')
        : (RegExp(r'^\d+$').hasMatch(token.typed)
            ? 'Jersey #${token.typed}'
            : firebarMenuLabel);
    return [
      FirebarMenuSection(
        title: title,
        results: results,
      ),
    ];
  }

  /// Flat menu rows (keyboard ↑↓ / Enter). Built from [firebarMenuSections].
  List<FirebarResult> get firebarMenuResults {
    return [
      for (final section in firebarMenuSections) ...section.results,
    ];
  }

  /// Plain 1–6 can pick a pop-up row: the word being typed is letters
  /// (digits can't be part of it), or it's a jersey # every match wears
  /// exactly (no longer number left to type).
  bool get firebarMenuDigitPicks {
    if (!firebarMenuOpen) return false;
    final token = _firebarLine?.activeToken;
    if (token == null) return false;
    final typed = token.typed.trim();
    if (typed.isEmpty) return false;
    if (!RegExp(r'^\d+$').hasMatch(typed)) return true;
    final results = firebarMenuResults;
    return results.isNotEmpty &&
        results.every(
          (r) =>
              r.kind == FirebarResultKind.player &&
              (r.player?.jerseyNumber ?? '').trim() == typed,
        );
  }

  FirebarResult? get firebarMenuSelection {
    final results = firebarMenuResults;
    if (results.isEmpty) return null;
    final index = firebarMenuIndex.clamp(0, results.length - 1);
    return results[index];
  }

  /// When the typed text can only be one verb (or one row), the finished word.
  /// Enter still confirms it. Null while more than one verb is possible.
  String? get firebarWordCompletion {
    final result = firebarWordCompletionResult;
    if (result == null) return null;
    return _finishUniqueWord(
      searchQuery.trimRight(),
      _firebarMenuLabelText(result),
    );
  }

  /// The single verb the typed text can be, even if player rows are also listed.
  FirebarResult? get firebarWordCompletionResult {
    if (!firebarMenuOpen) return null;
    final typed = searchQuery.trimRight();
    if (typed.isEmpty) return null;
    if (RegExp(r'^([hv])?\d+$').hasMatch(_normalizeFirebarText(typed))) {
      return null;
    }
    final results = firebarMenuResults;
    final verbs = results
        .where((result) => result.kind == FirebarResultKind.verb)
        .toList(growable: false);
    if (verbs.length == 1) return verbs.single;
    if (results.length == 1) return results.single;
    return null;
  }

  String _firebarMenuLabelText(FirebarResult result) {
    if (result.kind == FirebarResultKind.player) {
      return result.player?.fullName ?? '';
    }
    final key = result.verbKey ?? '';
    return verbDefinition(key)?.label ?? key;
  }

  static String? _finishUniqueWord(String typed, String label) {
    if (label.isEmpty || !label.toLowerCase().startsWith(typed.toLowerCase())) {
      return null;
    }
    final rest = label.substring(typed.length);
    if (rest.isEmpty) return null;
    if (rest.startsWith(' ')) {
      final next = rest.substring(1);
      final split = next.indexOf(' ');
      final word = split < 0 ? next : next.substring(0, split);
      if (word.isEmpty) return null;
      return '$typed $word';
    }
    final split = rest.indexOf(' ');
    final suffix = split < 0 ? rest : rest.substring(0, split);
    if (suffix.isEmpty) return null;
    return typed + suffix;
  }

  void moveFirebarMenu(int delta) {
    final results = firebarMenuResults;
    if (delta == 0 || results.isEmpty) return;
    final length = results.length;
    final current = firebarMenuIndex.clamp(0, length - 1);
    firebarMenuIndex = (current + delta) % length;
    if (firebarMenuIndex < 0) firebarMenuIndex += length;
    firebarChipCursor = -1;
    notifyListeners();
  }

  void hoverFirebarMenu(int index) {
    final results = firebarMenuResults;
    if (index < 0 || index >= results.length || index == firebarMenuIndex) {
      return;
    }
    firebarMenuIndex = index;
    firebarChipCursor = -1;
    notifyListeners();
  }

  /// Menu click / Tab: replace the active token in the line, then mirror
  /// completed players into the caption (same as a roster click).
  void commitFirebarMenu() {
    final menuSel = firebarMenuSelection;
    final line = _firebarLine;
    if (menuSel == null || line == null) return;
    if (_isFirebarPlayerAlreadyPicked(menuSel)) return;
    final match = _firebarMatchFromResult(menuSel);
    if (match == null) return;
    final engine = _firebarShorthandEngine();
    final next = engine.pickMatch(line, match);
    _firebarLine = next;
    searchQuery = next.displayLine;
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    firebarApplyError = null;
    _syncCaptionFromFirebarLine(next);
    _promoteCompletedFirebarTokens(next);
    notifyListeners();
  }

  /// Whether a Firebar directory entry is already on the line.
  bool isFirebarResultPicked(FirebarResult result) =>
      _isFirebarPlayerAlreadyPicked(result);

  /// Mirror completed Firebar tokens onto the live caption selection so the
  /// first picked/typed player starts writing the caption like a roster click.
  void _syncCaptionFromFirebarLine(FirebarShorthandLine line) {
    // Only fully completed tokens — never a unique-but-still-open prefix.
    final completed = [
      for (final chip in _firebarCommitted)
        if (_firebarMatchFromResult(chip) != null)
          _firebarMatchFromResult(chip)!,
      for (final token in line.tokens)
        if (token.completed && token.resolved != null) token.resolved!,
    ];
    if (completed.isEmpty) {
      if (_firebarOwnsSelection) {
        _firebarOwnsSelection = false;
        selectedPlayers.clear();
        _syncPrimaryPlayer();
        _dropTeammatesIfSubjectLeft();
        _syncPersonality();
        _syncKeywords();
      }
      return;
    }
    _applyFirebarMatchesToCaption(completed);
  }

  /// Return: apply the whole shorthand line (replaces this photo's selection).
  /// Returns false when any token is red/ambiguous — nothing is applied.
  bool applyFirebarLine() {
    if (firebarOptions.isNotEmpty) {
      commitSelectedFirebarResult();
      return firebarOptions.isEmpty;
    }
    final raw = searchQuery;
    if (raw.trim().isEmpty) return false;

    final engine = _firebarShorthandEngine();
    final line = engine.parse(
      raw,
      prior: _firebarLine?.tokens,
      finalizeOpenNumber: true,
    );
    _firebarLine = line;
    searchQuery = line.displayLine;

    // Chips already in the bar: Return adds the finished words as more
    // chips instead of replacing the whole selection with just this line.
    if (_firebarCommitted.isNotEmpty &&
        line.tokens.isNotEmpty &&
        line.tokens.every(
          (t) => t.completed && !t.error && t.resolved != null,
        )) {
      final picks = [
        for (final t in line.tokens) _firebarResultFromMatch(t.resolved!),
      ];
      searchQuery = '';
      _firebarLine = null;
      _firebarSuppressCompleteTyped = null;
      for (var i = 0; i < picks.length; i++) {
        commitFirebarResult(picks[i], recordUndo: i == 0);
      }
      _syncCaptionFromFirebarChips();
      notifyListeners();
      return true;
    }

    if (!line.preview.canApply) {
      // Shared jersey # → ask H / V in the Firebar instead of lecturing.
      if (beginFirebarJerseySidePromptIfNeeded()) return false;
      final reason = line.preview.errorReason;
      firebarApplyError = (reason != null && reason.isNotEmpty) ? reason : null;
      firebarMenuIndex = 0;
      notifyListeners();
      return false;
    }

    firebarApplyError = null;
    _pushFirebarUndoSnapshot();
    captionSelectionStarted = true;
    manualCaptionOverride = null;

    selectedPlayers
      ..clear()
      ..addAll([
        for (final match in line.preview.subjects)
          if (match.player != null && match.isHome != null)
            RosterHit(player: match.player!, isHome: match.isHome!),
        for (final match in line.preview.opponents)
          if (match.player != null && match.isHome != null)
            RosterHit(player: match.player!, isHome: match.isHome!),
      ]);
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();

    final actionKey = line.preview.action?.verbKey;
    if (actionKey != null) {
      if (verbDefinition(actionKey) == null) {
        setCustomVerbPhrase(actionKey);
      } else {
        selectedVerb = actionKey;
        _stashCustomVerbIfNeeded();
        customVerbPhrase = '';
        celebrationType = null;
        if (!_verbNeedsRbi(actionKey)) rbi = 0;
        if (!_verbNeedsBase(actionKey)) selectedBase = null;
        _prepareFirebarOptions(actionKey);
      }
    }

    _firebarCommitted
      ..clear()
      ..addAll([
        for (final match in [
          ...line.preview.subjects,
          if (line.preview.action != null) line.preview.action!,
          ...line.preview.opponents,
        ])
          _firebarResultFromMatch(match),
      ]);

    _syncPersonality();
    _syncKeywords();
    if (firebarOptions.isEmpty) {
      searchQuery = '';
      _firebarLine = null;
    }
    firebarSelectionIndex = -1;
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    notifyListeners();
    return true;
  }

  /// First Backspace on an empty field outlines the last chip. The next one
  /// removes it.
  void backspaceFirebarChip() {
    if (searchQuery.isNotEmpty) return;
    if (_firebarCommitted.isEmpty) {
      _dropLastCaptionPlayer();
      return;
    }
    final i =
        firebarChipCursor >= 0 && firebarChipCursor < _firebarCommitted.length
            ? firebarChipCursor
            : _firebarCommitted.length - 1;
    firebarChipCursor = -1;
    removeFirebarChip(_firebarCommitted[i]);
  }

  /// Backspace with nothing committed: drop the last chip read from the
  /// saved caption. Returns false when there is none.
  bool _dropLastCaptionPlayer() {
    final players = firebarCaptionPlayers;
    if (players.isEmpty) return false;
    dropFirebarCaptionPlayer(players.last);
    return true;
  }

  /// Highlight a committed chip (click).
  void selectFirebarChip(int index) {
    if (index < 0 || index >= _firebarCommitted.length) return;
    firebarChipCursor = index;
    notifyListeners();
  }

  /// ← / → across committed chips while the field is empty.
  void moveFirebarChipCursor(int delta) {
    if (delta == 0 ||
        searchQuery.trim().isNotEmpty ||
        _firebarCommitted.isEmpty) {
      return;
    }
    if (delta > 0) {
      if (firebarChipCursor < 0) return;
      firebarChipCursor = firebarChipCursor >= _firebarCommitted.length - 1
          ? -1
          : firebarChipCursor + 1;
    } else {
      firebarChipCursor = firebarChipCursor < 0
          ? _firebarCommitted.length - 1
          : (firebarChipCursor - 1).clamp(0, _firebarCommitted.length - 1);
    }
    notifyListeners();
  }

  List<FirebarResult> _firebarCatalogPlayers() {
    return [
      for (final player in homeRoster)
        FirebarResult.player(player: player, isHome: true),
      for (final player in awayRoster)
        FirebarResult.player(player: player, isHome: false),
    ];
  }

  List<FirebarResult> _firebarCatalogVerbs() {
    final seen = <String>{};
    final results = <FirebarResult>[];
    for (final category in verbCategories) {
      for (final verb
          in verbDefinitionsByCategory[category] ?? const <EffectiveVerb>[]) {
        if (!seen.add(verb.key)) continue;
        results.add(FirebarResult.verb(verb.key));
      }
    }
    return results;
  }

  /// 80 name prefix, 70 word prefix, 40 contains, 35 initials, else no match.
  static int _firebarMenuTextScore(String value, String query) {
    final name = _normalizeFirebarText(value);
    if (name.isEmpty || query.isEmpty) return -1;
    if (name.startsWith(query)) return 80;
    final words = name
        .split(RegExp(r'[^a-z0-9]+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    if (words.any((word) => word.startsWith(query))) return 70;
    if (name.contains(query)) return 40;
    if (words.isEmpty) return -1;
    final initials = words.map((word) => word[0]).join();
    if (initials.startsWith(query)) return 35;
    return -1;
  }

  /// Best menu score across label, phrases, keywords, and authored wording so
  /// user verbs (and factory aliases like `solo`) show up in Firebar.
  static int _firebarVerbMenuScore(
    EffectiveVerb? definition,
    String fallbackLabel,
    String query,
  ) {
    var best = _firebarMenuTextScore(fallbackLabel, query);
    if (definition == null) return best;

    void consider(String value) {
      final score = _firebarMenuTextScore(value, query);
      if (score > best) best = score;
    }

    consider(definition.label);
    consider(definition.key);
    consider(definition.singularPhrase);
    consider(definition.pluralPhrase);
    consider(definition.ingPhrase);
    for (final keyword in definition.keywords) {
      consider(keyword);
    }
    final phraseText = definition.authoring.phrase.parts
        .whereType<VerbPhraseText>()
        .map((part) => part.text)
        .join();
    consider(phraseText);
    for (final group in definition.authoring.groups) {
      consider(group.name);
      for (final option in group.options) {
        consider(option.label);
        consider(option.value);
      }
    }
    return best;
  }

  /// Move between the two same-number players, not the rest of the Firebar list.
  void moveFirebarJerseySide(int delta) {
    if (delta == 0 || !firebarJerseySideChoiceOpen) {
      moveFirebarSelection(delta);
      return;
    }
    final players = firebarOrderedResults
        .where((result) => result.kind == FirebarResultKind.player)
        .toList(growable: false);
    if (players.length < 2) {
      moveFirebarSelection(delta);
      return;
    }
    final currentKey = firebarSelectedResult?.key;
    var index = players.indexWhere((result) => result.key == currentKey);
    if (index < 0) index = 0;
    final next = (index + delta).clamp(0, players.length - 1);
    if (next == index) return;
    firebarSelectionIndex = firebarOrderedResults
        .indexWhere((result) => result.key == players[next].key);
    notifyListeners();
  }

  void commitSelectedFirebarResult() {
    if (firebarOptions.isNotEmpty) {
      if (_firebarOptionKind == FirebarOptionKind.jerseySide) {
        _commitJerseySideAnswer();
        return;
      }
      final options = filteredFirebarOptions;
      if (options.isEmpty) return;
      chooseFirebarOption(
        options[firebarOptionIndex.clamp(0, options.length - 1)],
      );
      return;
    }
    applyFirebarLine();
  }

  /// Applies `88 looks` / `88 92 look` as player(s) + matching verb in one Enter.
  void _commitFirebarJerseyVerbCompound(_FirebarJerseyVerbCompound compound) {
    final resolved = _resolveFirebarJerseyPlayers(compound.jerseys);
    final verbs = firebarVerbResults;
    if (resolved == null || resolved.isEmpty || verbs.isEmpty) {
      final result = firebarSelectedResult;
      if (result != null) commitFirebarResult(result);
      return;
    }

    // Multi-jersey compounds commit every resolved player. Single-jersey with
    // home+away collisions still prefer the highlighted / subject-side player.
    List<FirebarResult> playersToCommit;
    if (compound.jerseys.length == 1 && resolved.length > 1) {
      final highlighted = firebarSelectedResult;
      if (highlighted?.kind == FirebarResultKind.player &&
          resolved.any((candidate) => candidate.key == highlighted!.key)) {
        playersToCommit = [highlighted!];
      } else if (selectedPlayers.isNotEmpty) {
        final preferredSide = selectedPlayers.first.isHome;
        final preferred = resolved
            .where((candidate) => candidate.isHome == preferredSide)
            .toList();
        playersToCommit = preferred.length == 1 ? preferred : [resolved.first];
      } else {
        if (highlighted?.kind != FirebarResultKind.player) {
          firebarSelectionIndex = firebarOrderedResults.indexWhere(
            (candidate) => candidate.kind == FirebarResultKind.player,
          );
          _syncFirebarPlayerPreview();
          _syncFirebarVerbPreview();
          notifyListeners();
        }
        return;
      }
    } else {
      playersToCommit = resolved;
    }

    final highlighted = firebarSelectedResult;
    final verbKey = _matchCommandVerb(compound.verbQuery);
    final FirebarResult verbResult;
    if (verbKey != null &&
        verbs.any((candidate) => candidate.verbKey == verbKey)) {
      verbResult = FirebarResult.verb(verbKey);
    } else if (verbs.length == 1) {
      verbResult = verbs.first;
    } else if (highlighted?.kind == FirebarResultKind.verb) {
      verbResult = highlighted!;
    } else {
      verbResult = verbs.first;
    }

    _pushFirebarUndoSnapshot();
    for (final playerResult in playersToCommit) {
      final player = playerResult.player!;
      final isHome = playerResult.isHome!;
      if (_firebarAutoPreviewKeys.remove(playerResult.key)) {
        // Already applied as a search preview — keep selection.
      } else if (!isPlayerSelected(player, isHome: isHome)) {
        selectedPlayers.add(RosterHit(player: player, isHome: isHome));
      }
      if (!_firebarCommitted.any((item) => item.key == playerResult.key)) {
        _firebarCommitted.add(playerResult);
      }
    }
    _syncPrimaryPlayer();
    _syncPersonality();
    commitFirebarResult(verbResult, recordUndo: false);
  }

  /// Shift+Enter / ⌘⇧Enter from Firebar: commit the highlighted player/verb
  /// match, or pick FTP (or Save when [transmit] is false) from the destination
  /// prompt. Returns true if save or FTP was already kicked off, or follow-up
  /// chips need a choice; false if the caller should still save or FTP.
  bool commitFirebarForShiftEnterSave({bool transmit = false}) {
    if (firebarShowingDestinationOptions) {
      final options = filteredFirebarOptions.isNotEmpty
          ? filteredFirebarOptions
          : firebarOptions;
      FirebarOption? chosen;
      for (final option in options) {
        final isFtp = option.transmit == true;
        if (transmit ? isFtp : !isFtp) {
          chosen = option;
          break;
        }
      }
      chooseFirebarOption(chosen ?? options.first);
      return true;
    }
    if (firebarCanQuickSavePlayer) {
      commitSelectedFirebarResult();
      return false;
    }
    if (firebarCanQuickSaveVerb) {
      commitSelectedFirebarResult();
      // Verb commit may open RBI/base/celebration chips — wait for those.
      // Destination Save/FTP chips are cleared so the caller still FTPs
      // (or saves when FTP mode is off), matching jersey quick-save.
      if (firebarShowingDestinationOptions) {
        _clearFirebarOptions();
        return false;
      }
      if (firebarOptions.isNotEmpty) return true;
      return false;
    }
    return false;
  }

  void commitFirebarResult(
    FirebarResult result, {
    bool recordUndo = true,
  }) {
    // Don't re-add a player who's already on the caption / chips.
    if (_isFirebarPlayerAlreadyPicked(result)) return;
    if (result.kind == FirebarResultKind.verb &&
        !verbFitsTiming(result.verbKey)) {
      statusMessage = verbTimingBlockedMessage(result.verbKey!);
      notifyListeners();
      return;
    }
    if (recordUndo) _pushFirebarUndoSnapshot();
    _adoptFirebarCaptionPlayers();
    captionSelectionStarted = true;
    manualCaptionOverride = null;
    if (result.kind == FirebarResultKind.player) {
      final player = result.player!;
      final isHome = result.isHome!;
      if (_firebarAutoPreviewKeys.remove(result.key)) {
        // Already applied as a search preview — keep selection.
      } else if (!isPlayerSelected(player, isHome: isHome)) {
        selectedPlayers.add(RosterHit(player: player, isHome: isHome));
      }
      _syncPrimaryPlayer();
      _syncPersonality();
    } else {
      final verb = result.verbKey!;
      if (verbDefinition(verb) == null) {
        _discardFirebarVerbPreview(keepSelection: true);
        setCustomVerbPhrase(verb);
        _firebarCommitted
            .removeWhere((item) => item.kind == FirebarResultKind.verb);
        _clearFirebarOptions();
        if (!_firebarCommitted.any((item) => item.key == result.key)) {
          _firebarCommitted.add(result);
        }
        searchQuery = '';
        firebarSelectionIndex = -1;
        firebarMenuIndex = 0;
        firebarChipCursor = -1;
        notifyListeners();
        return;
      }
      // One-frame override: keep [pinnedVerb] so the next frame restores it.
      _discardFirebarVerbPreview(keepSelection: true);
      selectedVerb = verb;
      _stashCustomVerbIfNeeded();
      customVerbPhrase = '';
      celebrationType = null;
      if (!_verbNeedsRbi(verb)) rbi = 0;
      if (!_verbNeedsBase(verb)) selectedBase = null;
      _firebarCommitted.removeWhere(
        (item) => item.kind == FirebarResultKind.verb,
      );
      _prepareFirebarOptions(verb);
    }
    if (!_firebarCommitted.any((item) => item.key == result.key)) {
      _firebarCommitted.add(result);
    }
    _syncKeywords();
    searchQuery = '';
    firebarSelectionIndex = -1;
    firebarMenuIndex = 0;
    firebarChipCursor = -1;
    notifyListeners();
  }

  /// When Firebar search narrows to roster match(es), apply player(s) to the
  /// live caption immediately so the strip updates while typing.
  void _syncFirebarPlayerPreview() {
    if (!searchOpen || firebarOptions.isNotEmpty) {
      _clearFirebarAutoPlayerPreview();
      return;
    }
    final query = _normalizedFirebarQuery;
    if (query.isEmpty) {
      _clearFirebarAutoPlayerPreview();
      return;
    }

    final jerseyTokens = _firebarJerseyTokensForQuery(query);
    List<FirebarResult>? previewTargets;
    if (jerseyTokens == null) {
      previewTargets = _singleFirebarPreviewMatch();
    } else if (jerseyTokens.any(
      (token) =>
          token.side == null && _jerseyNumberIsOnlySideAmbiguous(token.jersey),
    )) {
      // Same number on home and visitor — wait for h/v. Don't pick a side.
      previewTargets = null;
    } else if (jerseyTokens.length == 1) {
      // One jersey (± verb): if both teams wear it, follow the highlight.
      final matches = [...firebarHomeResults, ...firebarAwayResults];
      previewTargets = matches.length > 1
          ? _preferredFirebarPlayerPreview(matches)
          : _resolveFirebarJerseyPlayers(jerseyTokens);
    } else {
      previewTargets = _resolveFirebarJerseyPlayers(jerseyTokens);
    }
    if (previewTargets == null || previewTargets.isEmpty) {
      _clearFirebarAutoPlayerPreview();
      return;
    }

    final targetKeys = previewTargets.map((result) => result.key).toSet();
    if (setEquals(targetKeys, _firebarAutoPreviewKeys)) return;

    _clearFirebarAutoPlayerPreview();
    for (final result in previewTargets) {
      final player = result.player!;
      final isHome = result.isHome!;
      if (!isPlayerSelected(player, isHome: isHome)) {
        selectedPlayers.add(RosterHit(player: player, isHome: isHome));
      }
      _firebarAutoPreviewKeys.add(result.key);
    }
    captionSelectionStarted = true;
    manualCaptionOverride = null;
    _syncPrimaryPlayer();
    _syncPersonality();
    _syncKeywords();
  }

  /// While Firebar narrows onto a verb, preview it as the active verb without
  /// clearing [pinnedVerb] (one-frame override while typing / arrowing).
  void _syncFirebarVerbPreview() {
    if (!searchOpen || firebarOptions.isNotEmpty) {
      _clearFirebarVerbPreview();
      return;
    }
    final query = _normalizedFirebarQuery;
    if (query.isEmpty || _parseFirebarJerseyTokens(query) != null) {
      _clearFirebarVerbPreview();
      return;
    }
    final compound = _parseFirebarJerseyVerbCompound(query);
    final matches = firebarVerbResults;
    final players = [...firebarHomeResults, ...firebarAwayResults];
    final highlighted = firebarSelectedResult;
    final String? verb;
    if (compound != null) {
      // Prefer the command resolver so `looks` picks Looks On over
      // National Anthem (whose wording also starts with "looks on").
      final resolved = _matchCommandVerb(compound.verbQuery);
      if (resolved != null &&
          matches.any((candidate) => candidate.verbKey == resolved)) {
        verb = resolved;
      } else if (matches.length == 1) {
        verb = matches.first.verbKey;
      } else {
        _clearFirebarVerbPreview();
        return;
      }
    } else if (matches.length == 1) {
      verb = matches.first.verbKey;
    } else if (players.isEmpty &&
        matches.isNotEmpty &&
        highlighted?.kind == FirebarResultKind.verb &&
        highlighted?.verbKey != null &&
        verbDefinition(highlighted!.verbKey!) != null) {
      // Verb-focused query with several hits — follow the highlight.
      verb = highlighted.verbKey;
    } else if (highlighted?.kind == FirebarResultKind.verb &&
        highlighted?.verbKey != null &&
        verbDefinition(highlighted!.verbKey!) == null) {
      // Custom wording is its own chip; don't treat it as a catalog verb.
      _clearFirebarVerbPreview();
      return;
    } else {
      _clearFirebarVerbPreview();
      return;
    }
    // Wrong game timing: never preview it into the caption.
    if (!verbFitsTiming(verb)) {
      _clearFirebarVerbPreview();
      return;
    }
    if (verb == null) {
      _clearFirebarVerbPreview();
      return;
    }
    if (_firebarVerbPreviewKey == verb && selectedVerb == verb) return;

    if (_firebarVerbPreviewKey == null) {
      _firebarVerbPreviewPriorSelected = selectedVerb;
    }
    _firebarVerbPreviewKey = verb;
    selectedVerb = verb;
    _stashCustomVerbIfNeeded();
    customVerbPhrase = '';
    celebrationType = null;
    if (!_verbNeedsRbi(verb)) rbi = 0;
    if (!_verbNeedsBase(verb)) selectedBase = null;
    manualCaptionOverride = null;
    if (selectedPlayer != null || pinnedVerb == null) {
      captionSelectionStarted = true;
    }
    _syncKeywords();
  }

  void _clearFirebarVerbPreview() {
    _discardFirebarVerbPreview(keepSelection: false);
  }

  void _discardFirebarVerbPreview({required bool keepSelection}) {
    final previewKey = _firebarVerbPreviewKey;
    final prior = _firebarVerbPreviewPriorSelected;
    if (previewKey == null) return;
    _firebarVerbPreviewKey = null;
    _firebarVerbPreviewPriorSelected = null;
    if (keepSelection) return;
    if (selectedVerb != previewKey) return;
    selectedVerb = prior;
    if (selectedVerb == null && pinnedVerb != null) {
      selectedVerb = pinnedVerb;
    }
  }

  List<FirebarResult>? _singleFirebarPreviewMatch() {
    final matches = [...firebarHomeResults, ...firebarAwayResults];
    if (matches.isEmpty) return null;
    if (matches.length == 1) return matches;

    final query = _normalizedFirebarQuery;
    final compound = _parseFirebarJerseyVerbCompound(query);
    if (compound != null) {
      // `88 skates` with home+away #88 — preview the highlighted player so
      // the caption starts writing; ↑↓ swaps sides.
      return _preferredFirebarPlayerPreview(matches);
    }

    final jerseyMatch = _firebarJerseyTokenPattern.firstMatch(query);
    if (jerseyMatch == null) return null;
    final jersey = jerseyMatch.group(2)!;
    if (jerseyMatch.group(1) == null &&
        _jerseyNumberIsOnlySideAmbiguous(jersey)) {
      return null;
    }
    final exactMatches = matches
        .where((match) => (match.player!.jerseyNumber ?? '').trim() == jersey)
        .toList();
    // Prefix hits like `4` → #4 and #40 stay unresolved until unique.
    if (exactMatches.isEmpty || exactMatches.length != matches.length) {
      return null;
    }
    return _preferredFirebarPlayerPreview(exactMatches);
  }

  List<FirebarResult> _preferredFirebarPlayerPreview(
    List<FirebarResult> matches,
  ) {
    final highlighted = firebarSelectedResult;
    if (highlighted?.kind == FirebarResultKind.player &&
        matches.any((match) => match.key == highlighted!.key)) {
      return [highlighted!];
    }
    return [matches.first];
  }

  List<FirebarResult>? _resolveFirebarJerseyPlayers(
    List<_FirebarJerseyToken> tokens,
  ) {
    final results = <FirebarResult>[];
    bool? teamBiasIsHome;

    for (final token in tokens) {
      final candidates = <FirebarResult>[];
      if (token.side != 'v') {
        for (final player in homeRoster) {
          if ((player.jerseyNumber ?? '').trim() == token.jersey) {
            candidates.add(FirebarResult.player(player: player, isHome: true));
          }
        }
      }
      if (token.side != 'h') {
        for (final player in awayRoster) {
          if ((player.jerseyNumber ?? '').trim() == token.jersey) {
            candidates.add(
              FirebarResult.player(player: player, isHome: false),
            );
          }
        }
      }
      if (candidates.isEmpty) return null;

      FirebarResult? chosen;
      if (candidates.length == 1) {
        chosen = candidates.first;
      } else if (token.side == null &&
          _jerseyNumberIsOnlySideAmbiguous(token.jersey)) {
        return null;
      } else if (teamBiasIsHome != null) {
        final preferred = candidates
            .where((candidate) => candidate.isHome == teamBiasIsHome)
            .toList();
        if (preferred.length == 1) chosen = preferred.first;
      } else if (selectedPlayers.isNotEmpty) {
        final subjectIsHome = selectedPlayers.first.isHome;
        final preferred = candidates
            .where((candidate) => candidate.isHome == subjectIsHome)
            .toList();
        if (preferred.length == 1) chosen = preferred.first;
      }

      chosen ??= candidates.first;
      results.add(chosen);
      teamBiasIsHome ??= chosen.isHome;
    }
    return results;
  }

  void _clearFirebarAutoPlayerPreview() {
    if (_firebarAutoPreviewKeys.isEmpty) return;
    final keys = Set<String>.from(_firebarAutoPreviewKeys);
    _firebarAutoPreviewKeys.clear();
    selectedPlayers.removeWhere((row) {
      final candidate = FirebarResult.player(
        player: row.player,
        isHome: row.isHome,
      );
      // A committed chip is a real pick. Clearing the search preview must
      // not drop that player while the chip stays on the Firebar.
      return keys.contains(candidate.key) &&
          !_firebarCommitted.any((item) => item.key == candidate.key);
    });
    _syncPrimaryPlayer();
    _syncPersonality();
    _syncKeywords();
  }

  void removeFirebarChip(FirebarResult result) {
    final removed = _firebarCommitted.any((item) => item.key == result.key);
    if (!removed) return;
    _pushFirebarUndoSnapshot();
    _hideFileCaptionForBar();
    _firebarCommitted.removeWhere((item) => item.key == result.key);
    if (result.kind == FirebarResultKind.player) {
      selectedPlayers.removeWhere(
        (row) =>
            row.isHome == result.isHome &&
            _samePlayer(row.player, result.player!),
      );
      _syncPrimaryPlayer();
    } else if (selectedVerb == result.verbKey) {
      celebrationType = null;
      rbi = 0;
      selectedBase = null;
      _clearFirebarOptions();
      if (pinnedVerb != null && pinnedVerb != result.verbKey) {
        // Cleared a one-frame override — restore the pinned verb for this frame.
        selectedVerb = pinnedVerb;
        if (!_firebarCommitted.any((item) => item.verbKey == pinnedVerb)) {
          _firebarCommitted.add(FirebarResult.verb(pinnedVerb));
        }
      } else {
        // Cleared this frame's verb (including the pinned chip) — pin stays
        // for the next frame via [_clearCaptionSelection].
        selectedVerb = null;
      }
    } else if (result.kind == FirebarResultKind.verb &&
        verbDefinition(result.verbKey ?? '') == null &&
        customVerbPhrase.trim() == (result.verbKey ?? '').trim()) {
      customVerbPhrase = '';
      customVerbPinned = false;
      if (pinnedVerb != null) selectedVerb = pinnedVerb;
    }
    if (_firebarCommitted.isEmpty) {
      captionSelectionStarted = false;
      manualCaptionOverride = null;
    }
    _syncKeywords();
    firebarSelectionIndex =
        searchQuery.trim().isEmpty || firebarOrderedResults.isEmpty
            ? -1
            : firebarSelectionIndex.clamp(0, firebarOrderedResults.length - 1);
    notifyListeners();
  }

  void removeLastFirebarChip() {
    if (_firebarCommitted.isEmpty) return;
    removeFirebarChip(_firebarCommitted.last);
  }

  void _prepareFirebarOptions(String verb) {
    if (verb == 'Home Run') {
      firebarOptionPrompt = 'Home run type?';
      _firebarOptionKind = FirebarOptionKind.homeRun;
      firebarOptions = const [
        FirebarOption('1R', rbi: 1),
        FirebarOption('2R', rbi: 2),
        FirebarOption('3R', rbi: 3),
        // Four runs on Home Run is worded as a grand slam.
        FirebarOption('GS', rbi: 4),
      ];
    } else if (_verbNeedsRbi(verb)) {
      firebarOptionPrompt = 'How many RBI?';
      _firebarOptionKind = FirebarOptionKind.rbi;
      firebarOptions = const [
        FirebarOption('0 RBI', rbi: 0),
        FirebarOption('1 RBI', rbi: 1),
        FirebarOption('2 RBI', rbi: 2),
        FirebarOption('3 RBI', rbi: 3),
      ];
    } else if (_verbNeedsBase(verb)) {
      firebarOptionPrompt = 'Which base?';
      _firebarOptionKind = FirebarOptionKind.base;
      firebarOptions = const [
        FirebarOption('1B', base: '1B'),
        FirebarOption('2B', base: '2B'),
        FirebarOption('3B', base: '3B'),
        FirebarOption('Home', base: 'Home'),
      ];
    } else if (verbNeedsCelebration(verb)) {
      _prepareFirebarCelebrationOptions(verb);
    } else {
      // Leave the field open so another jersey can be added after the verb.
      // Save stays on ⌘S / ⌘↵ / Shift+Enter; FTP on ⌘E / ⌘U.
      _clearFirebarOptions();
      return;
    }
    firebarOptionIndex = 0;
  }

  void _prepareFirebarCelebrationOptions(String verb) {
    firebarOptionPrompt =
        VerbSubOptions.isHitVerb(verb) ? 'Reaction?' : 'Celebration?';
    _firebarOptionKind = FirebarOptionKind.celebration;
    firebarOptions = [
      const FirebarOption('None'),
      ...celebrationOptionsFor(verb).map(
        (value) => FirebarOption(value, celebration: value),
      ),
    ];
    firebarOptionIndex = 0;
  }

  void _prepareFirebarDestinationOptions() {
    firebarOptionPrompt = ftpModeEnabled ? 'Save or FTP?' : 'Save?';
    _firebarOptionKind = FirebarOptionKind.destination;
    firebarOptions = ftpModeEnabled
        ? const [
            FirebarOption('Save', transmit: false),
            FirebarOption('FTP', transmit: true),
          ]
        : const [
            FirebarOption('Save', transmit: false),
          ];
    firebarOptionIndex = 0;
  }

  void chooseFirebarOption(FirebarOption option) {
    final kind = _firebarOptionKind;
    if (kind == null) return;

    if (kind == FirebarOptionKind.jerseySide) {
      final isHome = option.jerseyIsHome;
      if (isHome == null) return;
      _applyJerseySideChoice(isHome: isHome);
      return;
    }

    if (kind == FirebarOptionKind.destination) {
      searchQuery = '';
      _clearFirebarOptions();
      notifyListeners();
      unawaited(_finishFirebarAction(transmit: option.transmit == true));
      return;
    }

    if (option.verbOverride != null) {
      selectedVerb = option.verbOverride;
      _firebarCommitted.removeWhere(
        (item) => item.kind == FirebarResultKind.verb,
      );
      _firebarCommitted.add(FirebarResult.verb(option.verbOverride));
    }
    if (option.rbi != null) rbi = option.rbi!;
    if (option.base != null) selectedBase = option.base;
    if (kind == FirebarOptionKind.celebration) {
      celebrationType = option.celebration;
    }
    final verb = selectedVerb;
    searchQuery = '';
    _clearFirebarOptions();
    if (kind != FirebarOptionKind.celebration &&
        verb != null &&
        verbNeedsCelebration(verb)) {
      _prepareFirebarCelebrationOptions(verb);
    } else {
      _clearFirebarOptions();
    }
    _syncKeywords();
    notifyListeners();
  }

  Future<void> _finishFirebarAction({required bool transmit}) async {
    final handler = onSaveTransmit;
    if (handler != null) {
      await handler(transmit: transmit);
      return;
    }
    final path = currentPath;
    if (path == null) return;
    final keepFirebar = searchOpen;
    final saved = await saveCurrent();
    if (!saved) return;
    if (transmit) unawaited(transmitPath(path));
    if (currentPath == path || imagePaths.contains(path)) {
      goToFrameAfter(path, keepSearchOpen: keepFirebar);
    }
  }

  Future<void> saveOrTransmitFromVerbMenu({required bool transmit}) async {
    await _finishFirebarAction(transmit: transmit);
  }

  void _clearFirebarOptions() {
    firebarOptionPrompt = null;
    _firebarOptionKind = null;
    firebarOptions = const [];
    firebarOptionIndex = 0;
    _pendingJerseySide = null;
    _jerseySideChoiceArmed = false;
  }

  /// Esc on RBI / base / celebration / destination — drop the prompt only.
  void dismissFirebarChoicePrompt() {
    if (firebarOptions.isEmpty) return;
    _clearFirebarOptions();
    notifyListeners();
  }

  /// Exact jersey on one home player and one visitor.
  bool _jerseyNumberIsOnlySideAmbiguous(String jersey) {
    var homeExact = 0;
    var awayExact = 0;
    for (final player in homeRoster) {
      if ((player.jerseyNumber ?? '').trim() == jersey) homeExact++;
    }
    for (final player in awayRoster) {
      if ((player.jerseyNumber ?? '').trim() == jersey) awayExact++;
    }
    return homeExact == 1 && awayExact == 1;
  }

  _PendingJerseySideQuery? _pendingJerseySideFor(String raw) {
    final parts = raw.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return null;
    final prior = <String>[];
    for (var i = 0; i < parts.length; i++) {
      final match =
          _firebarJerseyTokenPattern.firstMatch(parts[i].toLowerCase());
      if (match == null) return null;
      final side = match.group(1);
      final jersey = match.group(2)!;
      if (side == null && _jerseyNumberIsOnlySideAmbiguous(jersey)) {
        return _PendingJerseySideQuery(
          prefix: prior.join(' '),
          jersey: jersey,
          suffix: parts.sublist(i + 1).join(' '),
        );
      }
      prior.add(parts[i]);
    }
    return null;
  }

  /// Ambiguous bare number in the shorthand line (e.g. `34` on both teams).
  _PendingJerseySideQuery? _pendingJerseySideFromShorthandLine() {
    final line = _firebarLine;
    if (line == null) return null;
    for (var i = 0; i < line.tokens.length; i++) {
      final token = line.tokens[i];
      final typed = token.typed.trim();
      if (!RegExp(r'^\d+$').hasMatch(typed)) continue;
      if (token.completed) continue;
      final exact = [
        for (final match in token.matches)
          if (match.kind == FirebarMatchKind.player &&
              (match.player?.jerseyNumber ?? '').trim() == typed)
            match,
      ];
      final hasHome = exact.any((m) => m.isHome == true);
      final hasAway = exact.any((m) => m.isHome == false);
      if (!hasHome || !hasAway) continue;
      return _PendingJerseySideQuery(
        prefix: [
          for (final t in line.tokens.take(i)) t.display,
        ].join(' '),
        jersey: typed,
        suffix: [
          for (final t in line.tokens.skip(i + 1)) t.display,
        ].join(' '),
      );
    }
    return null;
  }

  void _showJerseySidePrompt(_PendingJerseySideQuery pending) {
    _clearFirebarAutoPlayerPreview();
    _clearFirebarVerbPreview();
    _pendingJerseySide = pending;
    firebarOptionPrompt = 'Which #${pending.jersey}?';
    _firebarOptionKind = FirebarOptionKind.jerseySide;
    final homeName = _playerNameForJersey(pending.jersey, isHome: true);
    final awayName = _playerNameForJersey(pending.jersey, isHome: false);
    firebarOptions = [
      FirebarOption(
        homeName == null ? 'H' : 'H - $homeName',
        jerseyIsHome: true,
      ),
      FirebarOption(
        awayName == null ? 'V' : 'V - $awayName',
        jerseyIsHome: false,
      ),
    ];
    firebarOptionIndex = 0;
    _jerseySideChoiceArmed = false;
    // Keep the typed number in the field while H/V is open.
    searchQuery = [
      if (pending.prefix.trim().isNotEmpty) pending.prefix.trim(),
      pending.jersey,
    ].join(' ');
    _firebarLine = null;
    firebarSelectionIndex = -1;
    firebarApplyError = null;
    notifyListeners();
  }

  /// A verb clicked on the Superbar's verb rail: picked like a Firebar
  /// verb, so it shows as the bar's chip and ⌘Z takes it back.
  void pickVerbIntoFirebar(String verb) {
    if (!searchOpen) {
      selectVerb(verb);
      return;
    }
    _pushFirebarUndoSnapshot();
    _adoptFirebarCaptionPlayers();
    selectVerb(verb);
    if (selectedVerb != verb) return;
    _clearFirebarOptions();
    _syncFirebarToSelection();
    notifyListeners();
  }

  /// The mic heard a number worn on both teams: ask "Which #22?" in the
  /// Firebar, as if it had been typed. False when the bar isn't open.
  bool askFirebarJerseySide(int number) {
    if (!searchOpen) return false;
    _showJerseySidePrompt(
      _PendingJerseySideQuery(prefix: '', jersey: '$number', suffix: ''),
    );
    return true;
  }

  /// Esc while H/V is open: dismiss the prompt, keep the typed #, stay in Firebar.
  void cancelFirebarJerseySidePrompt() {
    if (!firebarJerseySideChoiceOpen && _pendingJerseySide == null) return;
    final pending = _pendingJerseySide;
    final keep = pending == null
        ? searchQuery.trim()
        : [
            if (pending.prefix.trim().isNotEmpty) pending.prefix.trim(),
            pending.jersey,
          ].join(' ');
    _clearFirebarOptions();
    _pendingJerseySide = null;
    // No trailing space — otherwise Space/setSearchQuery would reopen H/V.
    if (keep.isEmpty) {
      searchQuery = '';
      _firebarLine = null;
    } else {
      final line = _firebarShorthandEngine().parse(keep);
      _firebarLine = line;
      searchQuery = line.displayLine;
    }
    firebarSelectionIndex = -1;
    firebarApplyError = null;
    notifyListeners();
  }

  String? _playerNameForJersey(String jersey, {required bool isHome}) {
    final roster = isHome ? homeRoster : awayRoster;
    for (final player in roster) {
      if ((player.jerseyNumber ?? '').trim() == jersey) {
        final name = _shortName(player.fullName);
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  /// Space / Enter on a shared jersey number → ask H or V in the Firebar.
  bool beginFirebarJerseySidePromptIfNeeded() {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    final pending = _pendingJerseySideFromShorthandLine() ??
        _pendingJerseySideFor(_normalizedFirebarQuery);
    if (pending == null) return false;
    _showJerseySidePrompt(pending);
    return true;
  }

  /// True when Space should open the H/V chooser instead of committing the menu
  /// (bare number that exists on both home and visitor).
  bool get firebarSpaceOpensJerseySide {
    if (!searchOpen || firebarOptions.isNotEmpty) return false;
    return _pendingJerseySideFromShorthandLine() != null ||
        _pendingJerseySideFor(_normalizedFirebarQuery) != null;
  }

  /// `h` / `home` pick home. `v` / `visitor` / `away` pick the visitor.
  bool? _jerseySideAnswer(String raw) {
    final answer = _normalizeFirebarText(raw);
    if (answer.isEmpty) return null;
    switch (answer) {
      case 'h':
      case 'home':
        return true;
      case 'v':
      case 'visitor':
      case 'away':
        return false;
    }
    final filtered = filteredFirebarOptions;
    if (filtered.length == 1) return filtered.single.jerseyIsHome;
    return null;
  }

  void _commitJerseySideAnswer() {
    final side = _jerseySideAnswer(searchQuery);
    if (side != null) {
      _applyJerseySideChoice(isHome: side);
      return;
    }
    final options = filteredFirebarOptions;
    if (options.isEmpty) return;
    final chosen = options[firebarOptionIndex.clamp(0, options.length - 1)];
    final isHome = chosen.jerseyIsHome;
    if (isHome == null) return;
    _applyJerseySideChoice(isHome: isHome);
  }

  void _applyJerseySideChoice({required bool isHome}) {
    final pending = _pendingJerseySide;
    _clearFirebarOptions();
    _pendingJerseySide = null;
    if (pending == null) {
      searchQuery = '';
      notifyListeners();
      return;
    }
    final code = '${isHome ? 'h' : 'v'}${pending.jersey}';
    final line = [
      if (pending.prefix.trim().isNotEmpty) pending.prefix.trim(),
      code,
      if (pending.suffix.trim().isNotEmpty) pending.suffix.trim(),
    ].join(' ');
    // Trailing space so the next token is ready after H/V.
    setSearchQuery('$line ');
  }

  void toggleSort() {
    cycleRosterSortField();
  }

  /// Cycles # → First → Last → # (direction unchanged).
  void cycleRosterSortField() {
    const order = RosterSortMode.values;
    final index = order.indexOf(rosterSort);
    _applyRosterSort(order[(index + 1) % order.length], rosterSortAscending);
  }

  void setRosterSortField(RosterSortMode mode) {
    if (rosterSort == mode) return;
    _applyRosterSort(mode, rosterSortAscending);
  }

  /// Steps the sort field without wrapping. Negative moves toward jersey number.
  void stepRosterSortField(int delta) {
    if (delta == 0) return;
    const order = RosterSortMode.values;
    final index = order.indexOf(rosterSort);
    final next = (index + delta).clamp(0, order.length - 1);
    if (next == index) return;
    _applyRosterSort(order[next], rosterSortAscending);
  }

  /// Toggles ascending ↔ descending without changing the sort field.
  void toggleRosterSortDirection() {
    _applyRosterSort(rosterSort, !rosterSortAscending);
  }

  void setRosterSortAscending(bool ascending) {
    if (rosterSortAscending == ascending) return;
    _applyRosterSort(rosterSort, ascending);
  }

  void resetRosterSort() {
    if (rosterSort == RosterSortMode.number && rosterSortAscending) return;
    _applyRosterSort(RosterSortMode.number, true);
  }

  void _applyRosterSort(RosterSortMode mode, bool ascending) {
    rosterSort = mode;
    rosterSortAscending = ascending;
    homeRoster = _sortPlayers(homeRoster);
    awayRoster = _sortPlayers(awayRoster);
    notifyListeners();
  }

  String rosterSortFieldLabel() {
    switch (rosterSort) {
      case RosterSortMode.number:
        return '#';
      case RosterSortMode.firstName:
        return 'First';
      case RosterSortMode.lastName:
        return 'Last';
    }
  }

  String rosterSortDirectionLabel() => rosterSortAscending ? '↑' : '↓';

  String rosterSortLabel() =>
      '${rosterSortFieldLabel()}${rosterSortDirectionLabel()}';

  String playerListName(Player player) {
    switch (rosterSort) {
      case RosterSortMode.lastName:
        final last = playerLastName(player);
        if (last == player.fullName.trim()) return player.fullName;
        return '$last, ${player.firstName}';
      case RosterSortMode.firstName:
      case RosterSortMode.number:
        return player.fullName;
    }
  }

  static String playerLastName(Player player) {
    final parts = player.fullName.trim().split(RegExp(r'\s+'));
    if (parts.length <= 1) return player.fullName.trim();
    return parts.sublist(1).join(' ');
  }

  void rememberCombo() {
    if (selectedVerb == null) return;
    final combo = LastUsedCombo(
      verb: selectedVerb!,
      rbi: rbi,
      playerLabel: hasCaptionSubject ? playerChipLabel : null,
      verbLabel: verbDefinition(selectedVerb!)?.label,
    );
    lastUsed.removeWhere((c) => c.verb == combo.verb && c.rbi == combo.rbi);
    lastUsed.insert(0, combo);
    if (lastUsed.length > 8) lastUsed.removeLast();
  }

  void applyLastUsed([LastUsedCombo? combo]) {
    final c = combo ?? (lastUsed.isEmpty ? null : lastUsed.first);
    if (c == null || !_verbCatalog.byKey.containsKey(c.verb)) return;
    captionSelectionStarted = true;
    selectedVerb = c.verb;
    _stashCustomVerbIfNeeded();
    customVerbPhrase = '';
    rbi = c.rbi;
    final cat = _categoryForVerb(c.verb);
    if (cat != null) verbCategory = cat;
    notifyListeners();
  }

  String? _categoryForVerb(String verb) {
    final definition = verbDefinition(verb);
    if (definition != null) return definition.category;
    for (final e in verbsByCategory.entries) {
      if (e.key == 'Favorites' || e.key == 'All') continue;
      if (e.value.contains(verb)) return e.key;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  void goToIndex(int index, {bool keepSearchOpen = false}) {
    if (imagePaths.isEmpty) return;
    final previousBurstId = _burstSoundIdFor(currentPath);
    if (!_dropAutoCaptionOnLeave()) _rememberLeavingFrame(currentPath);
    _connectorTimingOnLeave(currentPath);
    _barClearedFileCaption.clear();
    currentIndex = index.clamp(0, imagePaths.length - 1);
    _clearCaptionSelection();
    _restoreRememberedClicks();
    _connectorTimingOnOpen();
    // Drop previous-frame IPTC before open-frame policy so we never treat
    // another photo's Caption-Abstract as this frame's original caption.
    _clearFrameBylineState();
    _applyOpenFrameCaptionPolicy();
    syncBurstMemoryForCurrentFrame();
    // Each new photo opens on the Home players page (phone TOR tab).
    // Mobile drum selects in place; user swipes to Actions.
    columnFocus = 0;
    // On photo change the Firebar clears and stays focused for the next line.
    final wasSearchOpen = searchOpen || keepSearchOpen;
    clearFirebarLineKeepOpen();
    searchOpen = wasSearchOpen;
    guidedSearchPrompt = null;
    _guidedSearchHits = const [];
    _pendingCommandInning = null;
    mlbTimestampMatchedPath = null;
    mlbTimestampLoading = false;
    _mlbTimestampToken++;
    _maybePlayBurstDetectionSound(previousBurstId);
    notifyListeners();
    _schedulePreviewWarmup();
    unawaited(_refreshFrameIptc());
    // Already read this frame (preload or an earlier visit) — show it.
    // Only hit Vision when this photo has never been scanned.
    if (!_applyCachedFrameOcr()) {
      _scheduleJerseyOcr();
    }
    final opened = currentPath;
    if (opened != null) {
      // "No model" is re-checked on each visit, so a model dropped in
      // mid-session shows up on the next photo.
      final key = '${sport.trim().toLowerCase()}|$opened';
      if (_photoVerbsByKey[key]?.available == false) {
        _photoVerbsByKey.remove(key);
      }
      _photoVerbsFor(opened);
    }
  }

  /// Stable id for the coherent burst containing [path], or null when the
  /// frame is not part of a multi-frame burst (or detection is off).
  String? _burstSoundIdFor(String? path) {
    if (!burstDetectionEnabled || path == null) return null;
    final chain = burstChainFromAnchor(imagePaths, path, captureByPath);
    if (chain.length < 2) return null;
    return chain.join('|');
  }

  /// Chirp once when navigating onto a different multi-frame burst.
  ///
  /// Skips frames that already have a saved caption, and leftovers whose
  /// burst neighbors were already written (deselected from Save to Burst).
  void _maybePlayBurstDetectionSound(String? previousBurstId) {
    final path = currentPath;
    final nextId = _burstSoundIdFor(path);
    if (nextId == null || nextId == previousBurstId) return;
    final chain = path == null
        ? const <String>[]
        : burstChainFromAnchor(imagePaths, path, captureByPath);
    final captionedOrSaved = <String>{
      ...savedImages,
      ...captionedImages,
    };
    if (!shouldPlayBurstDetectionSound(
      path: path,
      chain: chain,
      captionedOrSaved: captionedOrSaved,
    )) {
      return;
    }
    unawaited(BurstDetectionSound.play());
  }

  /// Paint the current frame's cached OCR without a new Vision pass.
  bool _applyCachedFrameOcr() {
    if (!jerseyOcrEnabled) return false;
    final path = currentPath;
    if (path == null) return false;
    final hits = _cachedFullFrameOcr(path);
    if (hits == null) return false;
    _jerseyOcrTimer?.cancel();
    _jerseyOcrTimer = null;
    jerseyOcrHits = hits;
    jerseySuggestions = _matchJerseyOcrHits(hits);
    jerseyOcrBusy = false;
    notifyListeners();
    return true;
  }

  List<JerseyOcrHit>? _cachedFullFrameOcr(String path) {
    final direct = _jerseyOcrByPath[path];
    if (direct != null) return direct;
    for (final entry in _jerseyOcrCache.entries) {
      if (!entry.key.startsWith('$path|')) continue;
      if (!entry.key.contains('|full|')) continue;
      _jerseyOcrByPath[path] = entry.value;
      return entry.value;
    }
    return null;
  }

  /// Bumped on every programmatic frame step so the thumb grid can skip a
  /// stale "current became hidden by filter" repair that would jump into the
  /// middle/end of a burst during Save & next.
  int selectionRepairEpoch = 0;

  void nextFrame({bool keepSearchOpen = false}) {
    selectionRepairEpoch++;
    goToIndex(currentIndex + 1, keepSearchOpen: keepSearchOpen);
  }

  void prevFrame({bool keepSearchOpen = false}) {
    selectionRepairEpoch++;
    goToIndex(currentIndex - 1, keepSearchOpen: keepSearchOpen);
  }

  /// Go to the frame after [path] in folder order (Save & next).
  ///
  /// When that next frame sits inside a burst that [path] is not part of,
  /// land on the first frame of that burst — never the last (equal-second
  /// capture sorts can put the last shot immediately after [path]).
  ///
  /// When [path] itself sits inside a multi-frame burst, skip already-
  /// captioned siblings so a leftover middle frame (deselected from Save
  /// to Burst) jumps to the next unfinished frame in that burst, or past
  /// the burst entirely once every remaining frame is done.
  void goToFrameAfter(String path, {bool keepSearchOpen = false}) {
    selectionRepairEpoch++;
    final index = imagePaths.indexOf(path);
    if (index < 0) {
      nextFrame(keepSearchOpen: keepSearchOpen);
      return;
    }
    if (index >= imagePaths.length - 1) {
      goToIndex(index, keepSearchOpen: keepSearchOpen);
      return;
    }
    final nextPath = imagePaths[index + 1];
    final nextBurst = burstDetectionEnabled
        ? burstChainFromAnchor(imagePaths, nextPath, captureByPath)
        : const <String>[];
    if (nextBurst.length >= 2 && !nextBurst.contains(path)) {
      // Earliest capture in the burst — not list order. Equal-second sorts
      // can put the last shot at index+1; list-first would land there.
      // Same-timestamp ties break by basename so shot order stays stable.
      var land = nextBurst.first;
      DateTime? landT = captureByPath[land];
      for (final candidate in nextBurst) {
        final t = captureByPath[candidate];
        if (t == null) continue;
        if (landT == null || t.isBefore(landT)) {
          land = candidate;
          landT = t;
        } else if (t.isAtSameMomentAs(landT) &&
            p
                    .basename(candidate)
                    .toLowerCase()
                    .compareTo(p.basename(land).toLowerCase()) <
                0) {
          land = candidate;
        }
      }
      final landIndex = imagePaths.indexOf(land);
      if (landIndex >= 0) {
        goToIndex(landIndex, keepSearchOpen: keepSearchOpen);
        return;
      }
    }

    if (burstDetectionEnabled) {
      final currentBurst =
          burstChainFromAnchor(imagePaths, path, captureByPath);
      if (currentBurst.length >= 2) {
        final ordered = <String>[
          for (final candidate in imagePaths)
            if (currentBurst.contains(candidate)) candidate,
        ];
        final start = ordered.indexOf(path);
        if (start >= 0) {
          for (var i = start + 1; i < ordered.length; i++) {
            final candidate = ordered[i];
            if (captionedImages.contains(candidate)) continue;
            final landIndex = imagePaths.indexOf(candidate);
            if (landIndex >= 0) {
              goToIndex(landIndex, keepSearchOpen: keepSearchOpen);
              return;
            }
          }
          // Rest of the burst is already done — step to the frame after it.
          advancePastHandledChain(ordered, keepSearchOpen: keepSearchOpen);
          return;
        }
      }
    }

    goToIndex(index + 1, keepSearchOpen: keepSearchOpen);
  }

  /// Re-read the current frame after an external IPTC or file operation.
  Future<void> refreshCurrentFrameMetadata() => _refreshFrameIptc();

  // ---------------------------------------------------------------------------
  // Jersey / name OCR suggestions
  // ---------------------------------------------------------------------------

  void _clearJerseyOcrState({bool clearCache = false}) {
    _jerseyOcrTimer?.cancel();
    _jerseyOcrTimer = null;
    _jerseyOcrToken++;
    jerseySuggestions = const [];
    jerseyOcrHits = const [];
    jerseyOcrBusy = false;
    if (clearCache) {
      _jerseyOcrCache.clear();
      _jerseyOcrByPath.clear();
      unawaited(_jerseyScanStore?.flush());
      _jerseyScanStore = null;
      _clearArrivalScans();
    }
  }

  /// Brings back the reads saved the last time this folder was open. Photos
  /// that changed since, or were never read, are left for the scan.
  Future<void> _restoreJerseyScans(String dirPath, int generation) async {
    unawaited(_jerseyScanStore?.flush());
    _jerseyScanStore = null;
    if (!JerseyOcrChannel.supported) return;
    final store = await JerseyScanStore.open(
      folder: dirPath,
      gameKey: [sport, homeTeam, awayTeam]
          .map((part) => part.trim().toLowerCase())
          .join('|'),
    );
    if (generation != _folderWatchGeneration) return;
    for (final path in List<String>.from(imagePaths)) {
      final read = await store.readFor(path);
      if (generation != _folderWatchGeneration) return;
      if (read == null) continue;
      _jerseyOcrByPath[path] = read.hits;
      _jerseyOcrPrescanned.add(path);
    }
    _jerseyScanStore = store;
    jerseyOcrPrescanTotal = imagePaths.length;
    jerseyOcrPrescanDone = _jerseyOcrPrescanned.length;
    _refreshTeamColorChoices();
  }

  void _invalidateJerseyOcrCacheFor(String path) {
    _jerseyOcrCache.removeWhere((key, _) => key.startsWith('$path|'));
    _jerseyOcrByPath.remove(path);
    _jerseyScanStore?.remove(path);
  }

  void _onJerseyOcrPreferenceChanged() {
    unawaited(_refreshJerseyOcrEnabled());
  }

  void _onApplicationModesChanged() {
    unawaited(reloadApplicationModes());
  }

  /// Reloads the preference gate. OCR is off by default; macOS only.
  Future<void> _refreshJerseyOcrEnabled() async {
    final prefOn = await _prefs?.getJerseyOcrEnabled() ?? false;
    final next = prefOn && JerseyOcrChannel.supported;
    final prefChanged = prefOn != jerseyOcrPreferenceEnabled;
    jerseyOcrPreferenceEnabled = prefOn;
    if (next == jerseyOcrEnabled) {
      if (!next &&
          (jerseySuggestions.isNotEmpty ||
              jerseyOcrHits.isNotEmpty ||
              jerseyOcrBusy)) {
        _clearJerseyOcrState();
        notifyListeners();
      } else if (prefChanged) {
        notifyListeners();
      }
      return;
    }
    jerseyOcrEnabled = next;
    if (!next) {
      _clearJerseyOcrState();
      notifyListeners();
      return;
    }
    notifyListeners();
    _scheduleJerseyOcr();
    _kickJerseyOcrPrescan();
  }

  /// Header toggle; effective OCR also needs macOS.
  Future<void> setJerseyOcrPreferenceEnabled(bool enabled) async {
    final prefs = _prefs;
    if (prefs == null) return;
    jerseyOcrPreferenceEnabled = enabled;
    notifyListeners();
    await prefs.saveJerseyOcrEnabled(enabled);
  }

  /// Debounced auto-scan of the current frame for jersey numbers + names.
  void _scheduleJerseyOcr() {
    if (!jerseyOcrEnabled) {
      if (jerseySuggestions.isNotEmpty ||
          jerseyOcrHits.isNotEmpty ||
          jerseyOcrBusy) {
        jerseySuggestions = const [];
        jerseyOcrHits = const [];
        jerseyOcrBusy = false;
        notifyListeners();
      }
      return;
    }

    _jerseyOcrTimer?.cancel();
    // Drop stale matches immediately when the frame changes.
    if (jerseySuggestions.isNotEmpty || jerseyOcrHits.isNotEmpty) {
      jerseySuggestions = const [];
      jerseyOcrHits = const [];
      notifyListeners();
    }

    _jerseyOcrTimer = Timer(const Duration(milliseconds: 180), () {
      _jerseyOcrTimer = null;
      unawaited(runOcrTestScan(force: false));
    });
  }

  /// Manual / auto OCR on the current frame (numbers + names). macOS only.
  ///
  /// When [regionOfInterest] is set (loupe), Vision scans only that crop.
  /// Requires the Jersey OCR preference enabled.
  Future<OcrScanResult> runOcrTestScan({
    bool force = true,
    JerseyOcrRegion? regionOfInterest,
  }) async {
    if (!jerseyOcrEnabled) {
      jerseySuggestions = const [];
      jerseyOcrHits = const [];
      jerseyOcrBusy = false;
      notifyListeners();
      return OcrScanResult(
        supported: JerseyOcrChannel.supported,
        hits: const [],
        matches: const [],
      );
    }

    final path = currentPath;
    final isLoupe = regionOfInterest != null;
    // A loupe pass rides alongside the frame scan: it only cancels an older
    // loupe pass, never the frame scan (and a frame change cancels both).
    final token = isLoupe ? _jerseyOcrToken : ++_jerseyOcrToken;
    final loupeToken = isLoupe ? ++_loupeOcrToken : _loupeOcrToken;
    bool stale() =>
        token != _jerseyOcrToken || (isLoupe && loupeToken != _loupeOcrToken);
    if (path == null) {
      jerseySuggestions = const [];
      jerseyOcrHits = const [];
      jerseyOcrBusy = false;
      notifyListeners();
      return const OcrScanResult(
        supported: true,
        hits: [],
        matches: [],
      );
    }

    int mtimeMs = 0;
    try {
      mtimeMs = (await File(path).lastModified()).millisecondsSinceEpoch;
    } catch (_) {}
    if (stale()) {
      return OcrScanResult(
        supported: true,
        hits: jerseyOcrHits,
        matches: jerseySuggestions,
      );
    }

    final customWords = _ocrCustomWords();
    final roiKey = regionOfInterest == null
        ? 'full'
        : '${regionOfInterest.x.toStringAsFixed(3)},'
            '${regionOfInterest.y.toStringAsFixed(3)},'
            '${regionOfInterest.width.toStringAsFixed(3)},'
            '${regionOfInterest.height.toStringAsFixed(3)}';
    final sportKey = sport.trim().toLowerCase();
    final cacheKey = _jerseyOcrCacheKey(
      path: path,
      mtimeMs: mtimeMs,
      roiKey: roiKey,
      sportKey: sportKey,
      customWords: customWords,
    );
    late final List<JerseyOcrHit> hits;
    final cached = force
        ? null
        : (isLoupe ? _jerseyOcrCache[cacheKey] : _cachedFullFrameOcr(path));
    if (cached != null) {
      hits = cached;
    } else {
      _jerseyOcrInflight++;
      jerseyOcrBusy = true;
      notifyListeners();
      try {
        hits = await JerseyOcrChannel.recognize(
          path: path,
          customWords: customWords,
          regionOfInterest: regionOfInterest,
          sport: sportKey,
        );
      } finally {
        if (_jerseyOcrInflight > 0) _jerseyOcrInflight--;
      }
      if (stale()) {
        if (_jerseyOcrInflight == 0 && jerseyOcrBusy) {
          jerseyOcrBusy = false;
          notifyListeners();
        }
        return OcrScanResult(
          supported: true,
          hits: jerseyOcrHits,
          matches: jerseySuggestions,
        );
      }
      _putJerseyOcrCache(cacheKey, hits);
    }

    // Frame and loupe reads live in one list so neither wipes the other.
    //  • Frame scan: replaces earlier frame reads, keeps loupe reads.
    //  • Loupe scan: adds to the frame reads; only an older loupe read of
    //    the same spot is superseded (the fresh focused pass is better).
    final List<JerseyOcrHit> combined;
    if (!isLoupe) {
      combined = [
        for (final prior in jerseyOcrHits)
          if (prior.region == 'loupe') prior,
        ...hits,
      ];
    } else {
      final kept = <JerseyOcrHit>[
        for (final prior in jerseyOcrHits)
          if (!(prior.region == 'loupe' &&
              _hitCenterInside(prior, regionOfInterest, pad: 1.6)))
            prior,
      ];
      // Bound accumulation from a long hover session: drop oldest loupe reads.
      var loupeCount = kept.where((h) => h.region == 'loupe').length;
      if (loupeCount > 160) {
        kept.removeWhere((h) {
          if (loupeCount <= 160 || h.region != 'loupe') return false;
          loupeCount--;
          return true;
        });
      }
      combined = [...kept, ...hits];
    }
    final suggestions = _matchJerseyOcrHits(combined);
    if (stale()) {
      return OcrScanResult(
        supported: true,
        hits: jerseyOcrHits,
        matches: jerseySuggestions,
      );
    }
    jerseyOcrHits = combined;
    jerseySuggestions = suggestions;
    jerseyOcrBusy = _jerseyOcrInflight > 0;
    notifyListeners();
    if (!isLoupe) _maybeAutoCaption();
    return OcrScanResult(
      supported: true,
      hits: hits,
      matches: suggestions,
    );
  }

  /// OCR the loupe region (Vision-normalized ROI, origin bottom-left).
  /// Always a fresh Vision pass on that crop (no cache, no person gating).
  Future<OcrScanResult> runOcrLoupeScan(JerseyOcrRegion region) =>
      runOcrTestScan(force: true, regionOfInterest: region);

  static String _jerseyOcrCacheKey({
    required String path,
    required int mtimeMs,
    required String roiKey,
    required String sportKey,
    required List<String> customWords,
  }) =>
      '$path|$mtimeMs|$roiKey|$sportKey|${customWords.length}|${customWords.hashCode}';

  void _putJerseyOcrCache(String key, List<JerseyOcrHit> hits) {
    _jerseyOcrCache[key] = hits;
    // Full-frame reads are reused across mtime changes (saves, IPTC).
    final full = RegExp(r'\|full\|');
    if (full.hasMatch(key)) {
      final path = key.split('|full|').first;
      final pipe = path.lastIndexOf('|');
      if (pipe > 0) {
        final photo = path.substring(0, pipe);
        _jerseyOcrByPath[photo] = hits;
        final mtimeMs = int.tryParse(path.substring(pipe + 1)) ?? 0;
        if (mtimeMs > 0) _jerseyScanStore?.put(photo, mtimeMs, hits);
      }
      _refreshTeamColorChoices();
    }
    while (_jerseyOcrCache.length > _jerseyOcrCacheMax) {
      _jerseyOcrCache.remove(_jerseyOcrCache.keys.first);
    }
  }

  // ---------------------------------------------------------------------------
  // Background pre-scan
  // ---------------------------------------------------------------------------

  /// Start (or resume) warming the OCR cache for the session's frames.
  /// No-op unless text recognition is on and the session is loaded.
  /// Stop the folder pre-scan (loading screen and background badge).
  void stopJerseyOcrPrescan() {
    if (_jerseyOcrPrescanStop) return;
    _jerseyOcrPrescanStop = true;
    if (!_jerseyOcrStopSignal.isCompleted) _jerseyOcrStopSignal.complete();
    unawaited(JerseyOcrChannel.cancelPrescan());
    notifyListeners();
  }

  void _kickJerseyOcrPrescan() {
    if (_jerseyOcrPrescanStop) return;
    if (!jerseyOcrEnabled || !sessionReady || imagePaths.isEmpty) return;
    if (_jerseyOcrPrescanRunning) return;
    if (_nextJerseyOcrPrescanPath() == null) return;
    unawaited(_runJerseyOcrPrescan());
  }

  /// Queues a photo that just landed in the folder for a jersey-number read,
  /// so its chips are ready when you open it. A burst is read a few at a
  /// time on the batch lane: on the frame lane each read would cancel the
  /// one before it (and the scan of the photo you're looking at).
  void _ocrScanOnArrival(String path) {
    if (!jerseyOcrEnabled || !sessionReady) return;
    if (_jerseyOcrPrescanned.contains(path) || !_arrivalScans.add(path)) return;
    _arrivalScanDoneTimer?.cancel();
    _arrivalScanDoneTimer = null;
    if (!arrivalScanActive) {
      // First of a new batch: count from zero.
      arrivalScanDone = 0;
      arrivalScanTotal = 0;
      arrivalScanActive = true;
    }
    arrivalScanTotal++;
    // The photo on screen goes first.
    if (path == currentPath) {
      _arrivalQueue.insert(0, path);
    } else {
      _arrivalQueue.add(path);
    }
    notifyListeners();
    if (_arrivalReaders < _jerseyOcrPrescanReaders) {
      unawaited(_readArrivals(_folderWatchGeneration));
    }
  }

  Future<void> _readArrivals(int generation) async {
    _arrivalReaders++;
    while (generation == _folderWatchGeneration && _arrivalQueue.isNotEmpty) {
      final path = _arrivalQueue.removeAt(0);
      try {
        await _readArrival(path, generation);
      } catch (e) {
        debugPrint('Arrival scan failed for $path: $e');
      }
      // Another folder opened meanwhile: its counts aren't this reader's.
      if (generation != _folderWatchGeneration) return;
      _arrivalScans.remove(path);
      arrivalScanDone++;
      notifyListeners();
    }
    if (generation != _folderWatchGeneration) return;
    _arrivalReaders--;
    if (_arrivalReaders > 0 || !arrivalScanActive) return;
    arrivalScanActive = false;
    // Leaves "scanned" up for a moment, then clears.
    _arrivalScanDoneTimer = Timer(const Duration(seconds: 2), () {
      _arrivalScanDoneTimer = null;
      arrivalScanTotal = 0;
      arrivalScanDone = 0;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _readArrival(String path, int generation) async {
    final int mtimeMs;
    try {
      mtimeMs = (await File(path).lastModified()).millisecondsSinceEpoch;
    } catch (_) {
      _jerseyOcrPrescanned.add(path);
      return;
    }
    final customWords = _ocrCustomWords();
    final sportKey = sport.trim().toLowerCase();
    final key = _jerseyOcrCacheKey(
      path: path,
      mtimeMs: mtimeMs,
      roiKey: 'full',
      sportKey: sportKey,
      customWords: customWords,
    );
    if (!_jerseyOcrCache.containsKey(key)) {
      final List<JerseyOcrHit> hits;
      try {
        hits = await JerseyOcrChannel.recognize(
          path: path,
          customWords: customWords,
          sport: sportKey,
          batch: true,
        ).timeout(_loadOcrTimeout);
      } on TimeoutException {
        // Left unread: it's scanned when you open it.
        return;
      }
      if (!jerseyOcrEnabled || generation != _folderWatchGeneration) return;
      _putJerseyOcrCache(key, hits);
    }
    _jerseyOcrPrescanned.add(path);
    jerseyOcrPrescanDone =
        _jerseyOcrPrescanned.intersection(imagePaths.toSet()).length;
    jerseyOcrPrescanTotal = imagePaths.length;

    // If the user switched onto this frame while we were scanning, surface it.
    if (path == currentPath && _jerseyOcrTimer == null) {
      unawaited(runOcrTestScan(force: false));
    }
  }

  /// Forgets arrivals waiting for a scan (the folder closed or changed).
  void _clearArrivalScans() {
    _arrivalScanDoneTimer?.cancel();
    _arrivalScanDoneTimer = null;
    _arrivalQueue.clear();
    _arrivalScans.clear();
    _arrivalReaders = 0;
    arrivalScanActive = false;
    arrivalScanDone = 0;
    arrivalScanTotal = 0;
  }

  void _resetJerseyOcrPrescan() {
    _clearArrivalScans();
    _jerseyOcrPrescanned.clear();
    jerseyOcrPrescanDone = 0;
    jerseyOcrPrescanTotal = 0;
  }

  /// Next frame to pre-scan: walk forward from the current frame (the ones
  /// the user will hit next), then wrap to the start.
  String? _nextJerseyOcrPrescanPath({Set<String> skip = const {}}) {
    final n = imagePaths.length;
    if (n == 0) return null;
    final start = currentIndex.clamp(0, n - 1);
    for (var step = 0; step < n; step++) {
      final path = imagePaths[(start + step) % n];
      if (!_jerseyOcrPrescanned.contains(path) &&
          !_arrivalScans.contains(path) &&
          !skip.contains(path)) {
        return path;
      }
    }
    return null;
  }

  /// Photos the background pre-scan reads at once (the native pre-scan
  /// lane runs them side by side).
  static const _jerseyOcrPrescanReaders = 4;

  Future<void> _runJerseyOcrPrescan() {
    final run = _readJerseyNumbersAhead();
    _jerseyOcrPrescanRun = run;
    return run.whenComplete(() {
      if (identical(_jerseyOcrPrescanRun, run)) _jerseyOcrPrescanRun = null;
    });
  }

  Future<void> _readJerseyNumbersAhead() async {
    _jerseyOcrPrescanRunning = true;
    final generation = sessionGeneration;
    jerseyOcrPrescanTotal = imagePaths.length;
    jerseyOcrPrescanDone =
        _jerseyOcrPrescanned.intersection(imagePaths.toSet()).length;
    notifyListeners();
    var lastNotify = DateTime.now();
    // Several readers side by side, each taking the next photo no one has.
    final claimed = <String>{};
    Future<void> reader() async {
      while (jerseyOcrEnabled &&
          generation == sessionGeneration &&
          !_jerseyOcrPrescanStop) {
        // The user's own frame / loupe scans come first — idle while one
        // is in flight so Vision isn't fighting itself for the GPU.
        if (_jerseyOcrInflight > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          continue;
        }
        final path = _nextJerseyOcrPrescanPath(skip: claimed);
        if (path == null) break;
        claimed.add(path);

        int mtimeMs = 0;
        try {
          mtimeMs = (await File(path).lastModified()).millisecondsSinceEpoch;
        } catch (_) {
          _jerseyOcrPrescanned.add(path);
          jerseyOcrPrescanDone++;
          continue;
        }
        if (generation != sessionGeneration ||
            !jerseyOcrEnabled ||
            _jerseyOcrPrescanStop) {
          break;
        }

        final customWords = _ocrCustomWords();
        final sportKey = sport.trim().toLowerCase();
        final key = _jerseyOcrCacheKey(
          path: path,
          mtimeMs: mtimeMs,
          roiKey: 'full',
          sportKey: sportKey,
          customWords: customWords,
        );
        if (!_jerseyOcrCache.containsKey(key)) {
          // First notify so the Pre-scan badge appears before Vision starts.
          notifyListeners();
          final read = JerseyOcrChannel.recognize(
            path: path,
            customWords: customWords,
            sport: sportKey,
            // On the loading screen the scan is the work, so it runs at
            // normal priority: about twice as fast as the background lane.
            prescan: !sessionLoading,
            batch: sessionLoading,
          );
          final List<JerseyOcrHit> hits;
          try {
            // A stuck photo must not hold the loading screen; it is left
            // unread and the background scan tries it again.
            hits = sessionLoading
                ? await Future.any([
                    read.timeout(_loadOcrTimeout),
                    // Stop opens the session now, not after these reads.
                    _jerseyOcrStopSignal.future
                        .then((_) => const <JerseyOcrHit>[]),
                  ])
                : await read;
          } on TimeoutException {
            continue;
          }
          if (generation != sessionGeneration ||
              !jerseyOcrEnabled ||
              _jerseyOcrPrescanStop) {
            break;
          }
          _putJerseyOcrCache(key, hits);
          // If the user is sitting on this frame with no reads yet (frame
          // scan still pending / skipped), surface the result now.
          if (path == currentPath &&
              jerseyOcrHits.isEmpty &&
              _jerseyOcrInflight == 0 &&
              _jerseyOcrTimer == null) {
            unawaited(runOcrTestScan(force: false));
          }
        }
        _jerseyOcrPrescanned.add(path);
        jerseyOcrPrescanDone =
            _jerseyOcrPrescanned.intersection(imagePaths.toSet()).length;
        jerseyOcrPrescanTotal = imagePaths.length;

        if (sessionLoading && jerseyOcrPrescanTotal > 0) {
          _setLoadStageFraction(jerseyOcrPrescanDone / jerseyOcrPrescanTotal);
        }
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds > 400 ||
            jerseyOcrPrescanDone >= jerseyOcrPrescanTotal) {
          lastNotify = now;
          if (sessionLoading) {
            _setSessionLoadingLabel('Reading jersey numbers · '
                '$jerseyOcrPrescanDone of $jerseyOcrPrescanTotal');
          }
          notifyListeners();
        }
        // Breathe between frames so UI work (thumbnails, EXIF) stays smooth.
        // Not needed on the loading screen, where the scan is the work.
        if (!sessionLoading) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
      }
    }

    try {
      await Future.wait(
          [for (var i = 0; i < _jerseyOcrPrescanReaders; i++) reader()]);
    } finally {
      _jerseyOcrPrescanRunning = false;
      notifyListeners();
    }
  }

  /// True when [hit]'s centre lies within [roi] grown by [pad] about its centre.
  static bool _hitCenterInside(
    JerseyOcrHit hit,
    JerseyOcrRegion roi, {
    double pad = 1.0,
  }) {
    final cx = hit.x + hit.width * 0.5;
    final cy = hit.y + hit.height * 0.5;
    final w = roi.width * pad;
    final h = roi.height * pad;
    final left = roi.x + roi.width * 0.5 - w * 0.5;
    final bottom = roi.y + roi.height * 0.5 - h * 0.5;
    return cx >= left && cx <= left + w && cy >= bottom && cy <= bottom + h;
  }

  /// Roster last names + jersey numbers for Vision `customWords` bias.
  ///
  /// Vision caps at ~200 words and only applies them when language correction
  /// is on. Last names go first (jerseys are ALL CAPS surnames). First names
  /// are left out so they don't crowd the lexicon or false-match.
  List<String> _ocrCustomWords() {
    final lasts = <String>{};
    final jerseys = <String>{};
    void addRoster(List<Player> roster) {
      for (final player in roster) {
        final last = playerLastName(player).trim();
        if (last.length >= 2) {
          lasts.add(last);
          final upper = last.toUpperCase();
          if (upper != last) lasts.add(upper);
          // Hyphen / space / apostrophe variants ("O'Neill", "Van Meter").
          final compact = last.replaceAll(RegExp(r"[^A-Za-z]"), '');
          if (compact.length >= 3 &&
              compact.toLowerCase() != last.toLowerCase()) {
            lasts.add(compact);
            lasts.add(compact.toUpperCase());
          }
        }
        final jersey = (player.jerseyNumber ?? '').trim();
        if (RegExp(r'^\d{1,2}$').hasMatch(jersey)) {
          jerseys.add(jersey);
        }
      }
    }

    addRoster(homeRoster);
    addRoster(awayRoster);

    final lastList = lasts.toList()..sort();
    final jerseyList = jerseys.toList()..sort();
    final out = <String>[...lastList, ...jerseyList];
    if (out.length <= 200) return out;
    return out.sublist(0, 200);
  }

  /// Developer detection test: the app's own ranked roster matches for
  /// [hits], and the Vision word bias it sends with a scan. Set [homeRoster],
  /// [awayRoster] and [sport] first.
  List<JerseyOcrSuggestion> matchJerseyOcrHitsForDetectionTest(
    List<JerseyOcrHit> hits,
  ) =>
      _matchJerseyOcrHits(hits);

  List<String> ocrCustomWordsForDetectionTest() => _ocrCustomWords();

  /// A number read whose edges are less sharp than this share of the
  /// sharpest number in the photo is left out: it is on someone in the
  /// soft background, not the subject.
  static double jerseyFocusKeepRatio = 0.7;

  /// The sharpest number has to be at least this crisp before anything is
  /// dropped, so a photo that is soft all over keeps its reads.
  static const double _jerseyFocusFloor = 0.25;

  /// With [rosterNumbers], only a number someone wears sets how sharp the
  /// subject is: a crisp "78" off a sign must not hide a goalie's #25.
  @visibleForTesting
  static List<JerseyOcrHit> dropOutOfFocusHits(
    List<JerseyOcrHit> hits, {
    Set<String>? rosterNumbers,
  }) {
    var sharpest = 0.0;
    for (final h in hits) {
      if (rosterNumbers != null &&
          !rosterNumbers.contains(_normalizeJerseyKey(h.text))) {
        continue;
      }
      final f = h.focus;
      if (f != null && f > sharpest) sharpest = f;
    }
    if (sharpest < _jerseyFocusFloor || jerseyFocusKeepRatio <= 0) {
      return hits;
    }
    final cut = sharpest * jerseyFocusKeepRatio;
    return [
      for (final h in hits)
        if (h.focus == null || h.focus! >= cut) h,
    ];
  }

  List<JerseyOcrSuggestion> _matchJerseyOcrHits(List<JerseyOcrHit> allHits) {
    if (allHits.isEmpty) return const [];
    final hits = dropOutOfFocusHits(
      allHits,
      rosterNumbers: {
        for (final player in [...homeRoster, ...awayRoster])
          if (_normalizeJerseyKey(player.jerseyNumber) case final n?) n,
      },
    );

    final bestByPlayerKey = <String, JerseyOcrSuggestion>{};
    // Players that got both a jersey and a nearby name hit — boost later.
    final jerseyHitPlayers = <String>{};
    final nameHitPlayers = <String>{};
    final jerseyHitsByPlayer = <String, List<JerseyOcrHit>>{};
    final nameHitsByPlayer = <String, List<JerseyOcrHit>>{};
    // Ordering score per player. Unlike the shown confidence it is not
    // clamped to 1, so jersey colour and number size still separate two
    // reads Vision was equally sure of.
    final rankByPlayerKey = <String, double>{};

    double hitSpatialBoost(JerseyOcrHit hit) {
      final cx = hit.x + hit.width * 0.5;
      final cy = hit.y + hit.height * 0.5;
      final centerDist = ((cx - 0.5) * (cx - 0.5) + (cy - 0.5) * (cy - 0.5));
      final centerFactor = (1.0 - (centerDist * 2.2)).clamp(0.0, 1.0);
      final area = (hit.width * hit.height).clamp(0.0, 0.25);
      final sizeFactor = (area / 0.02).clamp(0.0, 1.0);
      var boost = centerFactor * 0.10 + sizeFactor * 0.08;
      // Hockey: small digits high in frame are often helmet stickers.
      if (sport.trim().toLowerCase() == 'hockey') {
        final digits = hit.text.replaceFirst(RegExp(r'^#+'), '').trim();
        final isJersey = RegExp(r'^\d{1,2}$').hasMatch(digits);
        if (isJersey && cy >= 0.55 && area <= 0.045) {
          boost += 0.12;
        }
      }
      return boost;
    }

    final homeDark = homeWearsDark;
    final sideLean = _recentSideLean();

    // The biggest number in the frame is usually the subject. Everything
    // else is ordered, and the tiniest reads dropped, relative to it.
    var biggestNumberArea = 0.0;
    for (final hit in hits) {
      if (hit.region == 'loupe') continue;
      final digits = hit.text.replaceFirst(RegExp(r'^#+'), '').trim();
      if (!RegExp(r'^[1-9]\d?$').hasMatch(digits)) continue;
      final area = hit.width * hit.height;
      if (area > biggestNumberArea) biggestNumberArea = area;
    }
    double sizeRank(JerseyOcrHit hit) {
      if (biggestNumberArea <= 0 || hit.region == 'loupe') return 0;
      final share =
          (hit.width * hit.height / biggestNumberArea).clamp(0.0, 1.0);
      return 0.30 * math.sqrt(share);
    }

    /// Eyedropper colours first, then dark/light. Two navy kits still separate
    /// when the user has sampled both.
    double toneBoost(JerseyOcrHit hit, {required bool isHome}) {
      final sample = hit.fabricColor;
      final homeSwatch = homeJerseySwatch;
      final awaySwatch = awayJerseySwatch;
      if (sample != null && homeSwatch != null && awaySwatch != null) {
        final homeDist = _jerseyColorDistance(sample, homeSwatch);
        final awayDist = _jerseyColorDistance(sample, awaySwatch);
        if ((homeDist - awayDist).abs() >= 0.06) {
          final closerHome = homeDist < awayDist;
          return closerHome == isHome ? 0.18 : -0.16;
        }
      }
      if (homeDark == null || hit.jerseyTone == null) return 0;
      final hitSaysHome = hit.isDarkJersey == homeDark;
      return hitSaysHome == isHome ? 0.14 : -0.14;
    }

    void consider({
      required Player player,
      required bool isHome,
      required JerseyOcrHit hit,
      required JerseyOcrMatchKind kind,
      required int nameScore,
      double confidenceBoost = 0,
    }) {
      final playerKey = _ocrPlayerKey(player, isHome: isHome);
      if (kind == JerseyOcrMatchKind.jersey) {
        jerseyHitPlayers.add(playerKey);
        (jerseyHitsByPlayer[playerKey] ??= []).add(hit);
      } else {
        nameHitPlayers.add(playerKey);
        (nameHitsByPlayer[playerKey] ??= []).add(hit);
      }
      final existing = bestByPlayerKey[playerKey];
      // Prefer jersey matches, then tighter name scores, then confidence.
      final kindRank = kind == JerseyOcrMatchKind.jersey ? 0 : (10 + nameScore);
      final existingRank = existing == null
          ? 999
          : (existing.matchKind == JerseyOcrMatchKind.jersey
              ? 0
              : 10 +
                  _ocrPlayerNameScore(
                    existing.player,
                    _normalizeFirebarText(existing.matchedText),
                  ));
      final tone = toneBoost(hit, isHome: isHome);
      final rawScore = hit.confidence +
          confidenceBoost +
          hitSpatialBoost(hit) +
          tone +
          _recentPickBoost(playerKey) +
          // Sticky bench: small nudge toward the side being worked.
          (isHome ? sideLean : -sideLean) * 0.05;
      final conf = rawScore.clamp(0.0, 1.0);
      final digits = hit.text.replaceFirst(RegExp(r'^#+'), '').trim();
      // Colour counts double for ordering, and a lone digit is more often a
      // piece of a number than a whole one.
      final rank = rawScore +
          tone +
          (kind == JerseyOcrMatchKind.jersey ? sizeRank(hit) : 0) +
          (kind == JerseyOcrMatchKind.jersey && digits.length == 1 ? -0.15 : 0);
      if (existing != null && existingRank < kindRank) return;
      if (existing != null &&
          existingRank == kindRank &&
          (rankByPlayerKey[playerKey] ?? 0) >= rank) {
        return;
      }
      rankByPlayerKey[playerKey] = rank;
      bestByPlayerKey[playerKey] = JerseyOcrSuggestion(
        player: player,
        isHome: isHome,
        confidence: conf,
        matchedText: hit.text,
        matchKind: kind,
        box: JerseyOcrRegion(
          x: hit.x,
          y: hit.y,
          width: hit.width,
          height: hit.height,
        ),
        jerseyTone: hit.jerseyTone,
        region: hit.region,
      );
    }

    Iterable<String> queryTokens(String raw) sync* {
      final cleaned = raw.replaceFirst(RegExp(r'^#+'), '').trim();
      if (cleaned.isEmpty) return;
      yield cleaned;
      final digitFixed = _ocrDigitConfusionFix(cleaned);
      if (digitFixed != null && digitFixed != cleaned) yield digitFixed;
      for (final part in cleaned.split(RegExp(r'[\s\-/]+'))) {
        final token = part.trim();
        if (token.isNotEmpty && token != cleaned) {
          yield token;
          final partFixed = _ocrDigitConfusionFix(token);
          if (partFixed != null && partFixed != token) yield partFixed;
        }
      }
      // "O'Neill21" / "Judge99" style glue.
      final glued = RegExp(r'^(.*?)(\d{1,2})$').firstMatch(cleaned);
      if (glued != null) {
        final name = glued.group(1)?.trim() ?? '';
        final digits = glued.group(2) ?? '';
        if (name.length >= 2) yield name;
        if (digits.isNotEmpty) yield digits;
      }
      // "21O'Neill" style prefix digits.
      // The name part must be a real word: "5O:" on a board is not #5.
      final leading = RegExp(r'^(\d{1,2})([A-Za-z]{3}.*)$').firstMatch(cleaned);
      if (leading != null) {
        yield leading.group(1)!;
        final name = leading.group(2)?.trim() ?? '';
        if (name.length >= 2) yield name;
      }
    }

    bool boxesAreNear(List<JerseyOcrHit>? a, List<JerseyOcrHit>? b) {
      if (a == null || b == null || a.isEmpty || b.isEmpty) return false;
      for (final left in a) {
        final lx = left.x + left.width * 0.5;
        final ly = left.y + left.height * 0.5;
        for (final right in b) {
          final dx = lx - (right.x + right.width * 0.5);
          final dy = ly - (right.y + right.height * 0.5);
          if (dx * dx + dy * dy <= 0.32 * 0.32) return true;
        }
      }
      return false;
    }

    void matchHit(JerseyOcrHit hit) {
      final cy = hit.y + hit.height * 0.5;
      final area = hit.width * hit.height;
      // Tiny text glued to the top scorebug or bottom ticker.
      if (area < 0.015 && (cy > 0.91 || cy < 0.055)) return;

      for (final raw in queryTokens(hit.text)) {
        final query = _normalizeFirebarText(raw);
        if (query.isEmpty) continue;

        // "B" inside "B Be" must not become jersey 8. Letter→digit fixes
        // apply only to the whole read ("B", "8B"). A split piece counts
        // as a number only when it is already digits ("23" in "JUDGE 23").
        final source = hit.text.replaceFirst(RegExp(r'^#+'), '').trim();
        final bare = raw.replaceFirst(RegExp(r'^#+'), '').trim();
        final isFragment = bare.toLowerCase() != source.toLowerCase();
        final String? jerseyKey;
        if (isFragment) {
          jerseyKey = RegExp(r'^\d{1,2}$').hasMatch(bare)
              ? int.parse(bare).toString()
              : null;
        } else {
          jerseyKey = _normalizeJerseyKey(raw);
        }
        // A jersey number is a compact block. A wide, short box is a board ad.
        // Loupe/focused scans already exclude boards — accept any 1–2 digits.
        // Frame and loupe hits now live in one list, so this is per hit.
        final focused = hit.region == 'loupe';
        final aspect = hit.height > 0.0001 ? hit.width / hit.height : 1.0;
        final compactNumber = focused || hit.height <= 0.004 || aspect <= 2.6;
        // "05" / "03" is a clock or a board, never a sweater.
        final zeroPadded = RegExp(r'^0[1-9]$').hasMatch(bare);
        final isJerseyToken = compactNumber &&
            !zeroPadded &&
            jerseyKey != null &&
            RegExp(r'^\d{1,2}$').hasMatch(jerseyKey);
        final loneDigit = isJerseyToken && jerseyKey.length == 1;

        void scanRoster(List<Player> roster, {required bool isHome}) {
          for (final player in roster) {
            if (isJerseyToken) {
              // Loupe digit reads are often wrong on helmet stickers — need
              // a stronger Vision score before locking a jersey match.
              if (focused && hit.confidence < 0.42) continue;
              final playerJersey = _normalizeJerseyKey(player.jerseyNumber);
              if (playerJersey != null && playerJersey == jerseyKey) {
                // A lone digit is usually a piece of a bigger number ("8" of
                // "88"). Whole-frame reads only count when Vision is sure
                // and the jersey colour does not point at the other bench.
                // Specks next to a real number are the scoreboard, the bench
                // or the crowd.
                if (!focused &&
                    hit.width * hit.height < 0.0001 &&
                    hit.width * hit.height * 10 < biggestNumberArea) {
                  continue;
                }
                if (loneDigit && !focused) {
                  if (hit.confidence < 0.5) continue;
                  if (toneBoost(hit, isHome: isHome) < 0) continue;
                }
                consider(
                  player: player,
                  isHome: isHome,
                  hit: hit,
                  kind: JerseyOcrMatchKind.jersey,
                  nameScore: 0,
                );
                continue;
              }
            }

            // Skip very short name tokens (noise); allow 1–2 digit jerseys above.
            if (query.length < 3) continue;
            final score = _ocrPlayerNameScore(player, query);
            // Only surnames that clearly resemble the OCR text.
            if (!_ocrNameScoreOk(score, query)) continue;
            consider(
              player: player,
              isHome: isHome,
              hit: hit,
              kind: JerseyOcrMatchKind.name,
              nameScore: score,
            );
          }
        }

        scanRoster(homeRoster, isHome: true);
        scanRoster(awayRoster, isHome: false);
      }
    }

    for (final hit in hits) {
      matchHit(hit);
    }

    // A number and a name that both point at one roster player is as good as
    // it gets — the odds of that being a coincidence anywhere in the frame are
    // negligible, so distance between the two reads is a bonus, not a gate.
    bool confirmedByNameAndNumber(String key) =>
        jerseyHitPlayers.contains(key) && nameHitPlayers.contains(key);

    for (final key in jerseyHitPlayers.intersection(nameHitPlayers)) {
      final existing = bestByPlayerKey[key];
      if (existing == null) continue;
      final near = boxesAreNear(jerseyHitsByPlayer[key], nameHitsByPlayer[key]);
      bestByPlayerKey[key] = existing.copyWith(
        confidence:
            (existing.confidence + (near ? 0.22 : 0.14)).clamp(0.0, 1.0),
        confirmed: true,
      );
    }

    // Once someone is confirmed, the weak reads are noise: single-digit
    // jersey fragments and partial-name guesses for *other* players go.
    if (bestByPlayerKey.values.any((s) => s.confirmed)) {
      bestByPlayerKey.removeWhere((key, s) {
        if (s.confirmed) return false;
        final text = s.matchedText.replaceFirst(RegExp(r'^#+'), '').trim();
        if (s.matchKind == JerseyOcrMatchKind.jersey) {
          return !RegExp(r'^\d{2}$').hasMatch(text);
        }
        return _ocrPlayerNameScore(s.player, _normalizeFirebarText(text)) != 2;
      });
    }

    // Same number on both teams: keep the side whose name is also in frame.
    // Failing that, keep the side whose jersey tone matches the bench, or
    // the side seen on the previous frames of this shift.
    final keysByJersey = <String, List<String>>{};
    for (final entry in bestByPlayerKey.entries) {
      if (entry.value.matchKind != JerseyOcrMatchKind.jersey) continue;
      final jersey = _normalizeJerseyKey(entry.value.jersey);
      if (jersey == null || !RegExp(r'^\d{1,2}$').hasMatch(jersey)) continue;
      keysByJersey.putIfAbsent(jersey, () => []).add(entry.key);
    }
    for (final keys in keysByJersey.values) {
      if (keys.length < 2) continue;
      final confirmed = keys.where(confirmedByNameAndNumber).toList();
      if (confirmed.isNotEmpty) {
        for (final key in keys) {
          if (!confirmed.contains(key)) bestByPlayerKey.remove(key);
        }
        continue;
      }
      // Tone: both candidates share the hit, so tone picks exactly one side.
      if (homeDark != null) {
        final toneAgree = keys.where((key) {
          final s = bestByPlayerKey[key]!;
          if (s.jerseyTone == null) return false;
          final hitSaysHome = (s.jerseyTone == 'dark') == homeDark;
          return hitSaysHome == s.isHome;
        }).toList();
        if (toneAgree.length == 1) {
          for (final key in keys) {
            if (key != toneAgree.first) bestByPlayerKey.remove(key);
          }
          continue;
        }
      }
      // Shift continuity: one side was confirmed seconds ago.
      final recent = keys.where((k) => _recentPickBoost(k) >= 0.07).toList();
      if (recent.length == 1) {
        for (final key in keys) {
          if (key != recent.first) bestByPlayerKey.remove(key);
        }
      }
    }

    // A lone "B" that shares its box with "B Be" is the logo, not jersey 8.
    bestByPlayerKey.removeWhere((_, suggestion) {
      if (suggestion.matchKind != JerseyOcrMatchKind.jersey) return false;
      final text =
          suggestion.matchedText.replaceFirst(RegExp(r'^#+'), '').trim();
      if (text.length != 1 || RegExp(r'^\d$').hasMatch(text)) return false;
      final box = suggestion.box;
      if (box == null) return false;
      return hits.any((hit) {
        final other = hit.text.trim();
        if (other.length <= text.length) return false;
        if (!other.toLowerCase().contains(text.toLowerCase())) return false;
        return (box.x - hit.x).abs() < 0.03 &&
            (box.y - hit.y).abs() < 0.03 &&
            (box.width - hit.width).abs() < 0.03 &&
            (box.height - hit.height).abs() < 0.03;
      });
    });

    String playerKeyOf(JerseyOcrSuggestion suggestion) =>
        _ocrPlayerKey(suggestion.player, isHome: suggestion.isHome);

    final out = bestByPlayerKey.values.toList()
      ..sort((a, b) {
        final aBoth = confirmedByNameAndNumber(playerKeyOf(a));
        final bBoth = confirmedByNameAndNumber(playerKeyOf(b));
        if (aBoth != bBoth) return aBoth ? -1 : 1;
        final byKind = a.matchKind.index.compareTo(b.matchKind.index);
        if (byKind != 0) return byKind;
        final byRank = (rankByPlayerKey[playerKeyOf(b)] ?? b.confidence)
            .compareTo(rankByPlayerKey[playerKeyOf(a)] ?? a.confidence);
        if (byRank != 0) return byRank;
        final byJersey = (int.tryParse(a.jersey) ?? 999)
            .compareTo(int.tryParse(b.jersey) ?? 999);
        if (byJersey != 0) return byJersey;
        return a.player.fullName.compareTo(b.player.fullName);
      });

    String digitsOf(String text) =>
        text.replaceFirst(RegExp(r'^#+'), '').trim();
    bool isJerseyRead(JerseyOcrSuggestion s) =>
        s.matchKind == JerseyOcrMatchKind.jersey &&
        RegExp(r'^\d{1,2}$').hasMatch(digitsOf(s.matchedText));

    // "34" read as "3" / "4" too: a 2-digit read at the same spot owns the
    // 1-digit fragments inside it, so #3 / #4 players don't get invented.
    out.removeWhere((s) {
      if (!isJerseyRead(s)) return false;
      final frag = digitsOf(s.matchedText);
      if (frag.length != 1) return false;
      return out.any((o) {
        if (identical(o, s) || !isJerseyRead(o)) return false;
        final full = digitsOf(o.matchedText);
        return full.length == 2 &&
            full.contains(frag) &&
            _ocrBoxesOverlap(o.box, s.box);
      });
    });

    // One player per patch of fabric. A name + number read that agree on one
    // roster player owns that box — nothing else read there can be someone
    // else. Also a higher-ranked jersey read of a different number at the
    // same spot wins over a lower one (Vision alternates like 34 vs 84).
    final kept = <JerseyOcrSuggestion>[];
    for (final s in out) {
      final dominated = kept.any((k) {
        if (k.isHome == s.isHome && _samePlayer(k.player, s.player)) {
          return false;
        }
        // A confirmed player owns both the spot its number was read at and
        // the spot its name was read at.
        if (k.confirmed) {
          final kKey = playerKeyOf(k);
          final owned = <JerseyOcrHit>[
            ...?jerseyHitsByPlayer[kKey],
            ...?nameHitsByPlayer[kKey],
          ];
          for (final hit in owned) {
            final hitBox = JerseyOcrRegion(
              x: hit.x,
              y: hit.y,
              width: hit.width,
              height: hit.height,
            );
            if (_ocrBoxesOverlap(hitBox, s.box)) return true;
          }
        }
        if (!_ocrBoxesOverlap(k.box, s.box)) return false;
        if (k.confirmed) return true;
        // Same number on both benches, still unresolved: keep both choices.
        if (_normalizeJerseyKey(k.jersey) == _normalizeJerseyKey(s.jersey)) {
          return false;
        }
        return isJerseyRead(k) && isJerseyRead(s);
      });
      if (!dominated) kept.add(s);
    }

    if (kept.length <= 12) return kept;
    return kept.sublist(0, 12);
  }

  /// True when two OCR boxes cover mostly the same spot on the frame.
  static bool _ocrBoxesOverlap(JerseyOcrRegion? a, JerseyOcrRegion? b) {
    if (a == null || b == null) return false;
    final left = a.x > b.x ? a.x : b.x;
    final bottom = a.y > b.y ? a.y : b.y;
    final right =
        (a.x + a.width) < (b.x + b.width) ? (a.x + a.width) : (b.x + b.width);
    final top = (a.y + a.height) < (b.y + b.height)
        ? (a.y + a.height)
        : (b.y + b.height);
    if (right <= left || top <= bottom) {
      // Not touching — still "same spot" if one center sits inside the other.
      final acx = a.x + a.width / 2, acy = a.y + a.height / 2;
      final bcx = b.x + b.width / 2, bcy = b.y + b.height / 2;
      final aInB = acx >= b.x &&
          acx <= b.x + b.width &&
          acy >= b.y &&
          acy <= b.y + b.height;
      final bInA = bcx >= a.x &&
          bcx <= a.x + a.width &&
          bcy >= a.y &&
          bcy <= a.y + a.height;
      return aInB || bInA;
    }
    final inter = (right - left) * (top - bottom);
    final areaA = a.width * a.height;
    final areaB = b.width * b.height;
    final smaller = areaA < areaB ? areaA : areaB;
    if (smaller <= 0) return false;
    return inter / smaller >= 0.35;
  }

  static String? _normalizeJerseyKey(String? raw) {
    var trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    while (trimmed.startsWith('#')) {
      trimmed = trimmed.substring(1).trim();
    }
    final digitFixed = _ocrDigitConfusionFix(trimmed) ?? trimmed;
    final parsed = int.tryParse(digitFixed);
    if (parsed != null && parsed >= 0 && parsed <= 99) {
      return parsed.toString();
    }
    return trimmed.toLowerCase();
  }

  /// OCR name match — only when the read clearly resembles the last name.
  ///
  /// Lower is better. 900+ means no match. Rejects brand/noise like "Bauer".
  static int _ocrPlayerNameScore(Player player, String query) {
    final last = _ocrLettersOnly(playerLastName(player));
    final q = _ocrLettersOnly(query);
    if (last.length < 3 || q.length < 3) return 900;

    // Exact / strong prefix only when the OCR token covers most of the name.
    if (last == q) return 2;
    if (last.startsWith(q) && q.length >= 4) return 5;
    if (q.startsWith(last) && last.length >= 4) return 5;

    // Truncation / dropped first letter — token must still be a big chunk.
    if (last.contains(q) && q.length >= 4 && q.length * 2 >= last.length) {
      return 8;
    }
    if (q.contains(last) && last.length >= 4) return 5;

    // Shared prefix: "MATTH" ↔ "matthews" (not "auer" ↔ anything).
    final shared = _ocrSharedPrefixLen(last, q);
    if (shared >= 4 &&
        shared * 2 >= q.length &&
        shared * 2 >= last.length.clamp(0, shared * 3)) {
      return 5;
    }

    return 900;
  }

  static String _ocrLettersOnly(String raw) =>
      _normalizeFirebarText(raw).replaceAll(RegExp(r'[^a-z]'), '');

  static int _ocrSharedPrefixLen(String a, String b) {
    final n = a.length < b.length ? a.length : b.length;
    var i = 0;
    while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  /// Exact last name or a long, high-overlap last-name partial.
  ///
  /// First-name-only hits are rejected — OCR nameplates are surnames.
  static bool _ocrNameScoreOk(int score, String query) {
    final letters = _ocrLettersOnly(query);
    if (score == 2) return letters.length >= 3; // exact last
    if (score == 5 || score == 8) return letters.length >= 4; // strong partial
    return false;
  }

  /// Map common OCR letter↔digit confusions for 1–2 character jersey tokens.
  static String? _ocrDigitConfusionFix(String raw) {
    final text = raw.replaceFirst(RegExp(r'^#+'), '').trim();
    if (text.isEmpty || text.length > 2) return null;
    // "AI" and "B" are words on the boards, not jersey numbers. Only repair
    // a letter when the token already has a digit ("4I" → "41").
    if (!RegExp(r'\d').hasMatch(text)) return null;
    const map = {
      'O': '0',
      'o': '0',
      'Q': '0',
      'D': '0',
      'U': '0',
      'I': '1',
      'l': '1',
      '|': '1',
      'i': '1',
      'Z': '2',
      'z': '2',
      'E': '3',
      'A': '4',
      'H': '4',
      'S': '5',
      's': '5',
      'G': '6',
      'b': '6',
      'C': '6',
      'T': '7',
      'Y': '7',
      'B': '8',
      'g': '9',
      'q': '9',
      'P': '9',
    };
    const ambiguousAlone = {'A', 'H', 'E', 'Y', 'P', 'U', 'C'};
    if (text.length == 1 && ambiguousAlone.contains(text)) return null;
    final buf = StringBuffer();
    var changed = false;
    for (final ch in text.split('')) {
      if (RegExp(r'^\d$').hasMatch(ch)) {
        buf.write(ch);
      } else {
        final digit = map[ch];
        if (digit == null) return null;
        buf.write(digit);
        changed = true;
      }
    }
    if (!changed) return text;
    final out = buf.toString();
    return RegExp(r'^\d{1,2}$').hasMatch(out) ? out : null;
  }

  Future<Map<String, String>> readIptcPanelValues(String path) async {
    final metadata = await IptcTemplateImportService.readMetadata(path);
    if (metadata == null) return {};
    return IptcTemplateImportService.panelValuesFromExiftool(metadata);
  }

  Future<bool> writeIptcPanelValues(
    String path,
    Map<String, String> values, {
    Set<String>? fieldsToClear,
  }) async {
    final existing = await IptcTemplateImportService.readMetadata(path);
    final result = await IptcTemplateApplyService.applyToImage(
      path,
      values,
      skipInAppGenerated: false,
      existingMetadata: existing,
      fieldsToClear: fieldsToClear,
    );
    if (!result.success) return false;
    await _syncFileSig(path);
    if (path == currentPath) await _refreshFrameIptc();
    notifyListeners();
    return true;
  }

  Future<bool> applySelectedIptcTemplate(String path) async {
    final preset = await _loadSelectedIptcPreset();
    final cleared = await _loadIptcClearedFields();
    if (preset.isEmpty && cleared.isEmpty) return false;
    final result = await IptcTemplateApplyService.applyToImage(
      path,
      preset,
      imageIndex: imagePaths.indexOf(path),
      fieldsToClear: cleared.isEmpty ? null : cleared,
      keepCaptionedPersonality: true,
    );
    if (!result.success) return false;
    await _syncFileSig(path);
    if (path == currentPath) await _refreshFrameIptc();
    notifyListeners();
    return true;
  }

  /// Folder for the loaded session images (IPTC dialog populate / write).
  ///
  /// Prefer the watched/open folder so an empty game directory (mobile session
  /// with no photos yet) can still receive AirDropped files.
  String? get sessionFolderPath => _openFolderPath;

  /// Writes the saved IPTC template onto every session image (replace or
  /// fill-gaps from prefs). Used after the in-session IPTC pad is filled —
  /// always writes, even if Apply on load was turned off in the pad.
  Future<void> applyIptcTemplateToSessionImages() async {
    if (imagePaths.isEmpty || _prefs == null) {
      await syncSessionCaptionIptcFromPreset();
      return;
    }
    try {
      final preset = await _loadSelectedIptcPreset();
      final cleared = await _loadIptcClearedFields();
      if (preset.isEmpty && cleared.isEmpty) {
        await syncSessionCaptionIptcFromPreset();
        await _refreshFrameIptc();
        notifyListeners();
        return;
      }
      statusMessage = 'Writing IPTC template to ${imagePaths.length} images…';
      notifyListeners();
      final fillGaps = await _prefs!.getIptcFillGapsOnly();
      var i = 0;
      for (final path in imagePaths) {
        final result = await IptcTemplateApplyService.applyToImage(
          path,
          preset,
          imageIndex: i,
          replaceExisting: !fillGaps,
          preserveOnLoad: true,
          fillEmptyOnly: fillGaps,
          keepCaptionedPersonality: true,
          fieldsToClear: (!fillGaps && cleared.isNotEmpty) ? cleared : null,
        );
        if (result.success && !result.skipped) {
          captionedImages.remove(path);
          savedImages.remove(path);
        }
        await _syncFileSig(path);
        i++;
      }
      statusMessage = null;
    } catch (e) {
      statusMessage = 'IPTC write failed: $e';
    }
    await syncSessionCaptionIptcFromPreset();
    await _refreshFrameIptc();
    notifyListeners();
  }

  /// Fills empty session location / credit fields from the saved IPTC preset
  /// so caption formulas can resolve without waiting on per-file meta.
  Future<void> syncSessionCaptionIptcFromPreset() async {
    final preset = await _loadSelectedIptcPreset();
    if (preset.isEmpty) return;
    final panel = IptcTemplateApplyService.denormalizeForPanel(preset);
    final fromPreset = IptcTemplateApplyService.gameInfoFromPanelValues(panel);
    var changed = false;
    void take(String Function() get, void Function(String) set, String next) {
      if (get().trim().isNotEmpty) return;
      final v = next.trim();
      if (v.isEmpty) return;
      set(v);
      changed = true;
    }

    take(() => city, (v) => city = v, fromPreset.city);
    take(() => region, (v) => region = v, fromPreset.region);
    take(() => country, (v) => country = v, fromPreset.country);
    take(() => countryCode, (v) => countryCode = v, fromPreset.countryCode);
    take(() => venue, (v) => venue = v, fromPreset.venue);
    // Do not fill photographerName / agencyName from the IPTC preset — Use
    // Existing IPTC bylines must come from the current file only (or stay
    // empty → "Photographer" / sample agency in the formula).
    if (changed) notifyListeners();
  }

  /// Renames freshly captioned [paths] in the folder with the rename
  /// pattern when "Rename photos" is on and set to rename on save.
  /// Returns old path → new path for the files that moved.
  Future<Map<String, String>> _renameOnSave(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final prefs = await PreferencesService.getInstance();
    if (!await prefs.getFileRenamingEnabled()) return const {};
    if (await prefs.getRenameWhen() == PreferencesService.renameWhenFtp) {
      return const {};
    }
    final renameAs = await _currentRenamePattern();
    if (renameAs.trim().isEmpty) return const {};
    try {
      await _lastMarkWrite;
    } catch (_) {}
    final out = <String, String>{};
    var failed = 0;
    for (final path in paths) {
      final name = await _renamedFileName(path, renameAs);
      if (name == p.basename(path)) continue;
      if (await renameImage(path, name)) {
        out[path] = p.join(p.dirname(path), name);
      } else {
        failed++;
      }
    }
    if (out.isNotEmpty) await prefs.addRenamedOnSavePaths(out.values);
    if (failed > 0) {
      statusMessage = failed == 1
          ? 'Saved, but could not rename the file (that name is taken)'
          : 'Saved, but could not rename $failed files (names taken)';
      notifyListeners();
    }
    return out;
  }

  Future<String> _currentRenamePattern() async {
    final prefs = await PreferencesService.getInstance();
    final profiles = await prefs.getFtpProfiles();
    final current = await prefs.getCurrentFtpProfile();
    final name = current != null && profiles.containsKey(current)
        ? current
        : (profiles.isNotEmpty ? profiles.keys.first : null);
    return name == null ? '' : (profiles[name]?['renameAs']?.toString() ?? '');
  }

  Future<bool> renameImage(String oldPath, String newFileName) async {
    final nextPath = p.join(p.dirname(oldPath), newFileName);
    if (await File(nextPath).exists()) return false;
    try {
      await PhotoWriteQueue.run(
        [oldPath, nextPath],
        () => File(oldPath).rename(nextPath),
      );
    } catch (_) {
      return false;
    }
    final index = imagePaths.indexOf(oldPath);
    if (index >= 0) imagePaths[index] = nextPath;
    final captured = captureByPath.remove(oldPath);
    if (captured != null) captureByPath[nextPath] = captured;
    if (savedImages.remove(oldPath)) savedImages.add(nextPath);
    final movedClicks = _clicksByPath.remove(oldPath);
    if (movedClicks != null) _clicksByPath[nextPath] = movedClicks;
    if (_restoreClicksOnOpen.remove(oldPath)) {
      _restoreClicksOnOpen.add(nextPath);
    }
    if (captionedImages.remove(oldPath)) captionedImages.add(nextPath);
    if (sentImages.remove(oldPath)) sentImages.add(nextPath);
    if (selectedImagePaths.remove(oldPath)) selectedImagePaths.add(nextPath);
    void moveKey<V>(Map<String, V> map) {
      if (!map.containsKey(oldPath)) return;
      map[nextPath] = map.remove(oldPath) as V;
    }

    moveKey(floCaptionMetaByPath);
    moveKey(captionClassByPath);
    moveKey(fileCaptionByPath);
    moveKey(_jerseyOcrByPath);
    if (_jerseyOcrPrescanned.remove(oldPath)) {
      _jerseyOcrPrescanned.add(nextPath);
    }
    _jerseyScanStore?.rename(oldPath, nextPath);
    moveKey(_imageContentStamp);
    moveKey(_fileLength);
    moveKey(_fileModifiedMs);
    if (aiCaptionNeedsReview.remove(oldPath)) {
      aiCaptionNeedsReview.add(nextPath);
    }
    _connectorRenamed[oldPath] = nextPath;
    moveKey(_connectorPlannedTiming);
    moveKey(_connectorCustomBody);
    moveKey(_connectorSkipped);
    moveKey(_connectorNotes);
    if (_connectorLeadWith.remove(oldPath)) _connectorLeadWith.add(nextPath);
    if (_connectorDirty.remove(oldPath)) _connectorDirty.add(nextPath);
    await _persistSaved();
    notifyListeners();
    if (currentPath == nextPath) await _refreshFrameIptc();
    return true;
  }

  Future<bool> deleteImage(String path) async {
    return (await deleteImages([path])) == 1;
  }

  /// Copies [paths] into [destinationFolder]. Session list is unchanged.
  /// Returns how many images copied successfully.
  Future<int> copyImagesToFolder(
    List<String> paths,
    String destinationFolder,
  ) async {
    final unique = <String>{
      for (final path in paths)
        if (path.trim().isNotEmpty) path,
    };
    if (unique.isEmpty) return 0;
    var copied = 0;
    for (final path in unique) {
      try {
        await copyImageToFolder(path, destinationFolder);
        copied++;
      } catch (_) {}
    }
    return copied;
  }

  /// Moves [paths] into [destinationFolder] and drops them from this session.
  /// Returns how many images moved successfully.
  Future<int> moveImagesToFolder(
    List<String> paths,
    String destinationFolder,
  ) async {
    final unique = <String>{
      for (final path in paths)
        if (path.trim().isNotEmpty) path,
    };
    if (unique.isEmpty) return 0;

    final removed = <String>[];
    for (final path in unique) {
      try {
        await moveImageToFolder(path, destinationFolder);
        removed.add(path);
      } catch (_) {}
    }
    if (removed.isEmpty) return 0;

    final removedSet = removed.toSet();
    final previousPath = currentPath;
    final previousIndex = currentIndex;
    imagePaths.removeWhere(removedSet.contains);
    for (final path in removed) {
      captureByPath.remove(path);
      savedImages.remove(path);
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
      captionedImages.remove(path);
      sentImages.remove(path);
      selectedImagePaths.remove(path);
    }

    if (imagePaths.isEmpty) {
      currentIndex = 0;
    } else if (previousPath != null && !removedSet.contains(previousPath)) {
      final kept = imagePaths.indexOf(previousPath);
      currentIndex = kept >= 0 ? kept : 0;
    } else {
      currentIndex = previousIndex.clamp(0, imagePaths.length - 1);
    }

    await _persistSaved();
    notifyListeners();
    await _refreshFrameIptc();
    _scheduleJerseyOcr();
    return removed.length;
  }

  /// Moves every path that still exists on disk to the OS trash.
  /// One persist / IPTC refresh.
  Future<int> deleteImages(List<String> paths) async {
    final unique = <String>{
      for (final path in paths)
        if (path.trim().isNotEmpty) path,
    };
    if (unique.isEmpty) return 0;

    final removed = <String>[];
    for (final path in unique) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        await deleteImageFromDisk(path);
        removed.add(path);
      } catch (_) {}
    }
    if (removed.isEmpty) return 0;

    final removedSet = removed.toSet();
    final previousPath = currentPath;
    final previousIndex = currentIndex;
    imagePaths.removeWhere(removedSet.contains);
    for (final path in removed) {
      captureByPath.remove(path);
      savedImages.remove(path);
      _clicksByPath.remove(path);
      _restoreClicksOnOpen.remove(path);
      captionedImages.remove(path);
      sentImages.remove(path);
      selectedImagePaths.remove(path);
    }

    if (imagePaths.isEmpty) {
      currentIndex = 0;
    } else if (previousPath != null && !removedSet.contains(previousPath)) {
      final kept = imagePaths.indexOf(previousPath);
      currentIndex = kept >= 0 ? kept : 0;
    } else {
      currentIndex = previousIndex.clamp(0, imagePaths.length - 1);
    }

    await _persistSaved();
    notifyListeners();
    await _refreshFrameIptc();
    _scheduleJerseyOcr();
    return removed.length;
  }

  Future<void> transmitPath(String path) => _transmitPaths([path]);

  void clearSentStatus(String path) {
    if (!sentImages.remove(path)) return;
    savedImages.add(path);
    queuedCount = savedNotSentCount;
    notifyListeners();
  }

  String? _metaFirst(List<String> keys) {
    for (final k in keys) {
      final v = currentIptcMeta[k]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  /// Photographer the caption byline should use for [path], read from that
  /// file's IPTC. A pasted caption calls this per photo so two shooters of the
  /// same moment are not credited with the source name.
  Future<String> photographerNameForPath(String path) async {
    final metadata = await IptcTemplateImportService.readMetadata(path);
    if (metadata == null) {
      return path == currentPath ? photographerName : '';
    }
    return photographerNameFromMetadata(metadata);
  }

  /// IPTC/XMP Creator / By-line / Photographer only.
  ///
  /// Never uses EXIF Artist — cameras often stamp Artist independently, and
  /// that must not satisfy the save gate or skip writing IPTC Creator.
  static String photographerNameFromMetadata(Map<dynamic, dynamic> raw) {
    final meta = <String, dynamic>{
      for (final e in raw.entries) e.key.toString(): e.value,
    };
    return IptcTemplateImportService.creatorPrimaryFromExiftool(meta).trim();
  }

  static String? serialNumberFromMetadata(Map<dynamic, dynamic> raw) {
    return _stringFromMeta(raw['SerialNumber']) ??
        _stringFromMeta(raw['BodySerialNumber']) ??
        _stringFromMeta(raw['InternalSerialNumber']) ??
        _stringFromMeta(raw['CameraSerialNumber']);
  }

  /// When serial bylines is enabled: map known serials to photographer, or
  /// flag the UI to ask who took the photo (missing / unknown serial).
  ///
  /// If Creator is already filled but matches the serial→name map, keep the
  /// name and mark provenance as serial so hover tips can say so.
  Future<void> _resolveSerialBylines(
    String path,
    Map<dynamic, dynamic> raw,
  ) async {
    final prefs = await PreferencesService.getInstance();
    final enabled = await prefs.getSerialNumberBylines();
    serialBylinesEnabled = enabled;
    if (!enabled) {
      _releaseSerialBylinesGate();
      return;
    }

    final camera = CameraSerialService.instance;
    await camera.initialize();

    final serial = serialNumberFromMetadata(raw)?.trim() ?? '';
    final body = CameraSerialService.bodyNameFromExif(raw);
    if (serial.isNotEmpty && !camera.isSerialNumberUnknown(serial)) {
      if (body.isNotEmpty) {
        await camera.rememberCameraBodies({serial: body});
      }
      final mapped = camera.getPhotographerForSerial(serial)?.trim() ?? '';
      if (mapped.isNotEmpty) {
        final current = photographerName.trim();
        if (current.isEmpty) {
          photographerName = mapped;
          _photographerProvenance = _BylineProvenance.serial;
          _photographerSerialUsed = serial;
          return;
        }
        if (current.toLowerCase() == mapped.toLowerCase()) {
          _photographerProvenance = _BylineProvenance.serial;
          _photographerSerialUsed = serial;
          return;
        }
      }
    }

    if (photographerName.trim().isNotEmpty) return;
    if (_deferSerialBylinesUi) return;
    if (_serialBylinesHandled.contains(_serialPromptKey(serial))) return;

    final dismissKey = '$path|${serial.isEmpty ? '_' : serial}';
    if (_serialBylinesPromptDismissed.contains(dismissKey)) return;
    _enqueueSerialPrompt(serial, imagePath: path, body: body);
  }

  /// Distinct unmapped serials in the open folder, before the session UI.
  /// An empty folder waits and checks each photo as it is ingested.
  Future<void> _checkSerialBylinesBeforeSession() async {
    _scanSerialsOnArrival = false;
    if (!serialBylinesEnabled) {
      _deferSerialBylinesUi = false;
      return;
    }
    if (imagePaths.isEmpty) {
      _scanSerialsOnArrival = true;
      _deferSerialBylinesUi = false;
      return;
    }
    _setSessionLoadingLabel('Matching cameras to photographers…');
    final unknown = await _unknownSerialsForPaths(imagePaths);
    _deferSerialBylinesUi = false;
    if (unknown.isEmpty) return;
    final gate = Completer<void>();
    _serialBylinesGate = gate;
    for (final prompt in unknown) {
      _enqueueSerialPrompt(
        prompt.serial,
        imagePath: prompt.imagePath,
        body: prompt.body,
      );
    }
    if (_serialBylinesQueue.isEmpty) {
      if (identical(_serialBylinesGate, gate)) _serialBylinesGate = null;
      if (!gate.isCompleted) gate.complete();
      return;
    }
    _setSessionLoadingLabel('New camera found — choose who shot with it');
    await gate.future;
  }

  /// Read the serial on a photo that landed in a folder that started empty.
  Future<void> _checkArrivingSerial(String path) async {
    if (!_scanSerialsOnArrival || !serialBylinesEnabled) return;
    if (!imagePaths.contains(path)) return;
    final read = await _readFrameSerials([path]);
    if (read == null || !imagePaths.contains(path)) return;
    final frame = read[path];
    if (frame == null) return;
    final serial = frame.serial;
    if (serial.isNotEmpty) {
      final camera = CameraSerialService.instance;
      await camera.initialize();
      if (!camera.isSerialNumberUnknown(serial)) {
        if (frame.body.isNotEmpty) {
          await camera.rememberCameraBodies({serial: frame.body});
        }
        if (path == currentPath && photographerName.trim().isEmpty) {
          final mapped = camera.getPhotographerForSerial(serial)?.trim() ?? '';
          if (mapped.isNotEmpty) {
            photographerName = mapped;
            _photographerProvenance = _BylineProvenance.serial;
            _photographerSerialUsed = serial;
            notifyListeners();
          }
        }
        return;
      }
      _enqueueSerialPrompt(serial, imagePath: path, body: frame.body);
      return;
    }
    if (!frame.hasCreator) {
      _enqueueSerialPrompt('', imagePath: path, body: frame.body);
    }
  }

  Future<List<_SerialPrompt>> _unknownSerialsForPaths(
      List<String> paths) async {
    final camera = CameraSerialService.instance;
    await camera.initialize();
    final ordered = <_SerialPrompt>[];
    final seen = <String>{};
    final matchedBodies = <String, String>{};
    void consider(_FrameSerialScan frame, String path) {
      final serial = frame.serial;
      if (serial.isNotEmpty &&
          frame.body.isNotEmpty &&
          !camera.isSerialNumberUnknown(serial)) {
        matchedBodies.putIfAbsent(serial, () => frame.body);
      }
      final key = _serialPromptKey(serial);
      if (seen.contains(key) || _serialBylinesHandled.contains(key)) return;
      if (serial.isEmpty) {
        // A filled byline does not answer a later file that has neither.
        if (frame.hasCreator) return;
        seen.add(key);
        ordered.add(_SerialPrompt(serial: '', imagePath: path));
        return;
      }
      seen.add(key);
      if (!camera.isSerialNumberUnknown(serial)) return;
      ordered.add(
        _SerialPrompt(serial: serial, imagePath: path, body: frame.body),
      );
    }

    const chunk = 40;
    for (var i = 0; i < paths.length; i += chunk) {
      final end = i + chunk > paths.length ? paths.length : i + chunk;
      final slice = paths.sublist(i, end);
      final read = await _readFrameSerials(slice);
      if (read == null) continue;
      for (final path in slice) {
        final frame = read[path];
        if (frame == null) continue;
        consider(frame, path);
      }
    }
    if (matchedBodies.isNotEmpty) {
      await camera.rememberCameraBodies(matchedBodies);
    }
    return ordered;
  }

  /// Serial plus whether Creator/byline is already filled.
  /// Null when ExifTool could not read the batch.
  Future<Map<String, _FrameSerialScan>?> _readFrameSerials(
    List<String> paths,
  ) async {
    if (paths.isEmpty) return {};
    try {
      final proc = await ExiftoolHelper.run([
        '-j',
        '-SerialNumber',
        '-BodySerialNumber',
        '-InternalSerialNumber',
        '-CameraSerialNumber',
        '-Make',
        '-Model',
        '-IPTC:By-line',
        '-By-line',
        '-Byline',
        '-Creator',
        '-XMP:Creator',
        '-Artist',
        '-Photographer',
        ...paths,
      ]);
      if (!proc.isSuccess || proc.stdoutText.trim().isEmpty) return null;
      final decoded = jsonDecode(proc.stdoutText);
      if (decoded is! List) return null;
      final bySource = <String, _FrameSerialScan>{};
      for (final item in decoded) {
        if (item is! Map) continue;
        final source = item['SourceFile']?.toString();
        if (source == null || source.isEmpty) continue;
        bySource[p.normalize(source)] = _FrameSerialScan(
          serial: serialNumberFromMetadata(item)?.trim() ?? '',
          hasCreator: photographerNameFromMetadata(item).trim().isNotEmpty,
          body: CameraSerialService.bodyNameFromExif(item),
        );
      }
      final out = <String, _FrameSerialScan>{};
      for (final path in paths) {
        final frame = bySource[p.normalize(path)];
        if (frame != null) out[path] = frame;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  String _serialPromptKey(String serial) {
    final trimmed = serial.trim();
    return trimmed.isEmpty ? '_' : trimmed.toLowerCase();
  }

  void _enqueueSerialPrompt(
    String serial, {
    String? imagePath,
    String body = '',
  }) {
    final trimmed = serial.trim();
    final key = _serialPromptKey(trimmed);
    if (_serialBylinesHandled.contains(key)) return;
    if (_serialBylinesQueue
        .any((queued) => _serialPromptKey(queued.serial) == key)) {
      return;
    }
    _serialBylinesQueue.add(
      _SerialPrompt(serial: trimmed, imagePath: imagePath, body: body.trim()),
    );
    pendingSerialBylinesPrompt = _serialBylinesQueue.first.serial;
    notifyListeners();
  }

  void _popSerialPrompt() {
    if (_serialBylinesQueue.isNotEmpty) {
      _serialBylinesQueue.removeAt(0);
    }
    pendingSerialBylinesPrompt =
        _serialBylinesQueue.isEmpty ? null : _serialBylinesQueue.first.serial;
    if (_serialBylinesQueue.isEmpty) {
      final gate = _serialBylinesGate;
      _serialBylinesGate = null;
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    notifyListeners();
  }

  void _releaseSerialBylinesGate() {
    _serialBylinesQueue.clear();
    pendingSerialBylinesPrompt = null;
    final gate = _serialBylinesGate;
    _serialBylinesGate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  void dismissSerialBylinesPrompt() {
    final serial = pendingSerialBylinesPrompt ?? '';
    final path = currentPath;
    if (path != null) {
      _serialBylinesPromptDismissed.add(
        '$path|${serial.isEmpty ? '_' : serial}',
      );
    }
    _serialBylinesHandled.add(_serialPromptKey(serial));
    _popSerialPrompt();
  }

  /// Apply a photographer chosen in the unknown-serial dialog for the current
  /// frame. Mapping is already saved by the dialog when a serial exists.
  void applySerialBylinesAssignment({
    required String name,
    String initials = '',
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      dismissSerialBylinesPrompt();
      return;
    }
    final serial = (pendingSerialBylinesPrompt ?? '').trim();
    final currentSerial = (_photographerSerialUsed ?? '').trim();
    final appliesToFrame = serial.isEmpty
        ? currentSerial.isEmpty
        : currentSerial.toLowerCase() == serial.toLowerCase();
    if (appliesToFrame) {
      photographerName = trimmed;
      _photographerProvenance = _BylineProvenance.serialAssigned;
      if (serial.isNotEmpty) _photographerSerialUsed = serial;
      metadataDirty = true;
      if (statusMessage == missingPhotographerWarning) {
        statusMessage = null;
      }
    }
    final path = currentPath;
    if (path != null) {
      _serialBylinesPromptDismissed
          .add('$path|${serial.isEmpty ? '_' : serial}');
    }
    _serialBylinesHandled.add(_serialPromptKey(serial));
    _popSerialPrompt();
  }

  static String? _stringFromMeta(dynamic value) {
    if (value == null) return null;
    if (value is List) {
      for (final item in value) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) return s;
      }
      return null;
    }
    final s = value.toString().trim();
    return s.isEmpty ? null : s;
  }

  /// Largest positive integer in a tag. Lists keep the full-size value
  /// instead of a thumbnail that appears first.
  static int? _largestPixelValue(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final n = value.round();
      return n > 0 ? n : null;
    }
    if (value is List) {
      int? best;
      for (final item in value) {
        final n = _largestPixelValue(item);
        if (n == null) continue;
        if (best == null || n > best) best = n;
      }
      return best;
    }
    int? best;
    for (final match in RegExp(r'\d+').allMatches(value.toString())) {
      final n = int.tryParse(match.group(0)!);
      if (n == null || n <= 0) continue;
      if (best == null || n > best) best = n;
    }
    return best;
  }

  static void _applyLargestExifDimensions(
    Map<String, dynamic> raw,
    Map<String, String> meta,
  ) {
    int? width;
    int? height;
    void consider(dynamic w, dynamic h) {
      final pw = _largestPixelValue(w);
      final ph = _largestPixelValue(h);
      if (pw == null || ph == null) return;
      final longest = pw > ph ? pw : ph;
      final current = width == null || height == null
          ? 0
          : (width! > height! ? width! : height!);
      if (longest < current) return;
      width = pw;
      height = ph;
    }

    consider(raw['ImageWidth'], raw['ImageHeight']);
    consider(raw['ExifImageWidth'], raw['ExifImageHeight']);
    consider(raw['PixelXDimension'], raw['PixelYDimension']);
    final size = _stringFromMeta(raw['ImageSize']);
    if (size != null) {
      final parts = size.split(RegExp(r'[xX×]'));
      if (parts.length >= 2) consider(parts[0], parts[1]);
    }
    if (width == null || height == null) return;
    meta['ImageWidth'] = '$width';
    meta['ImageHeight'] = '$height';
  }

  /// Pixel size of the file itself, not the camera's original EXIF size.
  Future<(int, int)?> _encodedPixelSize(String path) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0) return null;
      return (width, height);
    } catch (_) {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// Clears Creator/Credit from the previous frame before async IPTC load.
  void _clearFrameBylineState() {
    currentIptcMeta = {};
    photographerName = '';
    agencyName = '';
    _photographerProvenance = _BylineProvenance.none;
    _photographerSerialUsed = null;
  }

  /// Frame IPTC/XMP (+ EXIF when ExifTool is available).
  ///
  /// Mobile has no ExifTool — use the pure-Dart JPEG reader so Creator /
  /// By-line / location still load. Desktop uses ExifTool only (no full-file
  /// Dart fallback — reading a 20–40MB sports JPEG on miss was too slow).
  Future<Map<String, dynamic>?> _readFrameMetadataRaw(String path) async {
    if (FloFileStorage.isMobilePlatform) {
      return DartJpegMetadataReader.readFile(path);
    }
    final proc = await ExiftoolHelper.run([
      '-a',
      '-j',
      '-DateTimeOriginal',
      '-CreateDate',
      '-ModifyDate',
      '-IPTC:Description',
      '-Description',
      '-Caption-Abstract',
      '-IPTC:Caption-Abstract',
      '-ImageDescription',
      '-XMP:Description',
      '-Model',
      '-Make',
      '-ImageWidth',
      '-ImageHeight',
      '-ExifImageWidth',
      '-ExifImageHeight',
      '-PixelXDimension',
      '-PixelYDimension',
      '-ImageSize',
      '-ShutterSpeed',
      '-FNumber',
      '-ISO',
      '-LensID',
      '-LensModel',
      '-Lens',
      '-FocalLength',
      '-IPTC:By-line',
      '-By-line',
      '-Byline',
      '-Creator',
      '-XMP-dc:Creator',
      '-XMP:Creator',
      '-Artist',
      '-Photographer',
      '-IPTC:Photographer',
      '-XMP:Photographer',
      '-SerialNumber',
      '-BodySerialNumber',
      '-InternalSerialNumber',
      '-CameraSerialNumber',
      '-IPTC:Credit',
      '-Credit',
      '-IPTC:City',
      '-City',
      '-XMP:City',
      '-IPTC:ProvinceState',
      '-Province-State',
      '-ProvinceState',
      '-XMP:State',
      '-IPTC:CountryPrimaryLocationName',
      '-CountryPrimaryLocationName',
      '-Country',
      '-XMP:Country',
      '-IPTC:CountryPrimaryLocationCode',
      '-CountryPrimaryLocationCode',
      '-CountryCode',
      '-IPTC:SubLocation',
      '-IPTC:Sub-location',
      '-Sub-location',
      '-SubLocation',
      '-Location',
      '-IPTC:Location',
      '-XMP:Location',
      '-XMP-iptcCore:Location',
      '-XMP-getty:Personality',
      '-Personality',
      '-IPTC:Headline',
      '-Headline',
      '-XMP:Headline',
      '-IPTC:Keywords',
      '-Keywords',
      '-XMP:Subject',
      '-XMP-dc:Subject',
      path,
    ]);
    if (!proc.isSuccess) return null;
    try {
      final List data = jsonDecode(proc.stdoutText);
      if (data.isNotEmpty && data.first is Map) {
        return Map<String, dynamic>.from(data.first as Map);
      }
    } catch (_) {}
    return null;
  }

  /// Load the current frame's header EXIF plus caption-related IPTC.
  Future<void> _refreshFrameIptc() async {
    await _loadFrameIptc();
    _maybeAutoCaption();
  }

  Future<void> _loadFrameIptc() async {
    final path = currentPath;
    final gen = ++_iptcLoadGen;
    if (path == null) {
      _clearFrameBylineState();
      if (_serialBylinesQueue.isEmpty) pendingSerialBylinesPrompt = null;
      notifyListeners();
      return;
    }

    try {
      final loaded = await _readFrameMetadataRaw(path);
      if (gen != _iptcLoadGen) return;
      if (loaded == null || loaded.isEmpty) {
        final pixels = await _encodedPixelSize(path);
        if (gen != _iptcLoadGen) return;
        _iptcLoadedPath = path;
        currentIptcMeta = pixels == null
            ? {}
            : {
                'ImageWidth': '${pixels.$1}',
                'ImageHeight': '${pixels.$2}',
              };
        photographerName = '';
        agencyName = '';
        _photographerProvenance = _BylineProvenance.none;
        _photographerSerialUsed = null;
        notifyListeners();
        return;
      }
      final raw = Map<String, dynamic>.from(loaded);
      final meta = <String, String>{};
      raw.forEach((key, value) {
        if (key == 'SourceFile') return;
        final s = _stringFromMeta(value);
        if (s != null) meta[key.toString()] = s;
      });
      _iptcLoadedPath = path;
      currentIptcMeta = meta;
      final pixels = await _encodedPixelSize(path);
      if (gen != _iptcLoadGen) return;
      if (pixels != null) {
        meta['ImageWidth'] = '${pixels.$1}';
        meta['ImageHeight'] = '${pixels.$2}';
        currentIptcMeta = meta;
      } else {
        _applyLargestExifDimensions(raw, meta);
        currentIptcMeta = meta;
      }
      photographerName = photographerNameFromMetadata(raw);
      _photographerSerialUsed = serialNumberFromMetadata(raw)?.trim();
      _photographerProvenance = photographerName.trim().isEmpty
          ? _BylineProvenance.none
          : _BylineProvenance.iptc;
      if (photographerName.trim().isNotEmpty &&
          statusMessage == missingPhotographerWarning) {
        statusMessage = null;
      }
      agencyName = _stringFromMeta(raw['IPTC:Credit']) ??
          _stringFromMeta(raw['Credit']) ??
          '';
      personality = _normalizeGettyPersonality(
        _metadataListFromRaw(
          raw['XMP-getty:Personality'] ?? raw['Personality'],
          separator: ';',
        ),
      );
      _basePersonalityNames
        ..clear()
        ..addAll(_parseMetadataList(personality));
      // Real frame picks win over IPTC leftovers. Pin-only must not wipe the
      // embedded Personality we just loaded (same rule as [_frameHasUserClicks]).
      if (_frameHasUserClicks || hasTeamPlayersSubject) {
        _syncPersonality();
      }
      headline = _stringFromMeta(raw['IPTC:Headline']) ??
          _stringFromMeta(raw['Headline']) ??
          _stringFromMeta(raw['XMP:Headline']) ??
          '';
      keywords = _metadataListFromRaw(
        raw['IPTC:Keywords'] ??
            raw['Keywords'] ??
            raw['XMP:Subject'] ??
            raw['XMP-dc:Subject'],
        separator: ', ',
      );
      _baseKeywordKeys
        ..clear()
        ..addAll(_parseMetadataList(keywords).map((e) => e.toLowerCase()));
      _managedKeywordKeys.clear();

      // Prefer EXIF capture time from IPTC if we don't already have one.
      final dto = _stringFromMeta(raw['DateTimeOriginal']) ??
          _stringFromMeta(raw['CreateDate']);
      final parsed = dto == null ? null : _parseExifDate(dto);
      if (parsed != null) {
        captureByPath[path] = parsed;
      }
      await _resolveSerialBylines(path, raw);
      if (gen != _iptcLoadGen) return;

      // Keep classify cache in sync with the frame IPTC we just read.
      final frameCaption = _captionFromMetaMap(raw) ?? '';
      if (frameCaption.isNotEmpty) {
        fileCaptionByPath[path] = frameCaption;
      }
      final priorClass = captionClassByPath[path];
      if (priorClass == null ||
          (priorClass == CaptionFileClass.blank &&
              frameCaption.trim().isNotEmpty)) {
        await _classifyFolderCaptions(paths: [path]);
        if (gen != _iptcLoadGen) return;
      }
      // Open-frame policy runs before IPTC load (meta is cleared on navigate),
      // so refresh the EXTERNAL baseline once the real caption is known.
      if (captionClassByPath[path] == CaptionFileClass.external &&
          !externalCaptionEdited &&
          manualCaptionOverride == null) {
        final cached = (fileCaptionByPath[path] ?? frameCaption).trim();
        if (cached.isNotEmpty) {
          externalFileCaptionBaseline = cached;
        }
      }

      notifyListeners();
      if (mlbTimestampAvailable &&
          mlbTimestampEnabled &&
          sport.toLowerCase() == 'baseball') {
        unawaited(applyMlbTimestamp());
      }
    } catch (_) {
      if (gen != _iptcLoadGen) return;
      _iptcLoadedPath = path;
      currentIptcMeta = {};
      photographerName = '';
      agencyName = '';
      _photographerProvenance = _BylineProvenance.none;
      _photographerSerialUsed = null;
      notifyListeners();
    }
  }

  static String _metadataListFromRaw(
    dynamic value, {
    required String separator,
  }) {
    if (value == null) return '';
    final values =
        value is List ? value.map((e) => e.toString()) : [value.toString()];
    return _dedupeMetadataList(values.join(separator), separator: separator);
  }

  // ---------------------------------------------------------------------------
  // Save / burst / transmit
  // ---------------------------------------------------------------------------

  Future<void> _storePreviousCaption({
    required String caption,
    required String personality,
    CaptionClickSnapshot? clicks,
  }) async {
    final payload = CaptionTransferPayload(
      caption: caption,
      personality: personality,
      headline: headline,
      keywords: keywords,
      photographerName: photographerName,
      // Prefer the snapshot taken while the saved selection was still live.
      // Fall back to live buttons (including under a typed caption) so Paste
      // last can re-press players/verbs instead of text-only.
      clicks: clicks ?? _captionClicksSnapshot(),
    );
    previousCaption = payload;
    await _prefs?.saveLastSavedMetadata(payload.toJson());
  }

  Future<bool> saveCurrent({
    bool advance = false,
    bool allowIncomplete = false,
  }) async {
    final path = currentPath;
    // Always the open frame only. Multi-select batch writes must go through
    // the UI confirm path (_saveInDirection) — never Remote Save › / ⌘S via
    // this method, or one sticky ⌘A selection captions the whole shoot.
    if (selectedImagePaths.isNotEmpty) {
      setSelectedImagePaths(const []);
    }
    final targets = path == null ? const <String>[] : <String>[path];
    if (targets.isEmpty) {
      statusMessage = 'No image to save';
      notifyListeners();
      return false;
    }
    final keepFirebar = searchOpen;
    final result = await savePaths(targets, allowIncomplete: allowIncomplete);
    if (result.anySucceeded) {
      if (cardIngestUnseen > 0) {
        cardIngestUnseen = 0;
        notifyListeners();
      }
      if (advance && path != null) {
        goToFrameAfter(result.pathAfterSave(path), keepSearchOpen: keepFirebar);
      }
    }
    return result.anySucceeded;
  }

  /// True when a player/team is selected but no verb — incomplete caption.
  bool get hasIncompleteCaptionSelection =>
      hasCaptionSubject && !hasVerbSelection && manualCaptionOverride == null;

  /// True when a generated caption's byline would fall back to "Photographer".
  ///
  /// Only IPTC By-line / XMP Creator count — never EXIF Artist.
  bool get hasMissingPhotographerForCaption {
    if (!hasCaptionSubject && !(freeformMode && hasFreeformUserContent)) {
      return false;
    }
    if (photographerName.trim().isNotEmpty) return false;
    return photographerNameFromMetadata(currentIptcMeta).isEmpty;
  }

  static const String incompleteCaptionWarning = 'Pick an action before saving';

  static const String missingPhotographerWarning =
      'No photographer name — set Creator in the template or IPTC';

  /// Inline save gates shown in the reserved warning slot (not snackbars).
  bool get hasInlineSaveWarning =>
      statusMessage == incompleteCaptionWarning ||
      statusMessage == missingPhotographerWarning ||
      statusMessage == freeformEmptyLeadHint ||
      statusMessage == autoCaptionUnseenWarning;

  Future<CaptionSaveResult> savePaths(
    List<String> paths, {
    bool allowIncomplete = false,
  }) async {
    final targets = <String>[];
    for (final path in paths) {
      if (imagePaths.contains(path) && !targets.contains(path)) {
        targets.add(path);
      }
    }
    if (targets.isEmpty) {
      statusMessage = 'No image to save';
      notifyListeners();
      return const CaptionSaveResult(
        requestedPaths: [],
        succeededPaths: [],
      );
    }

    // Freeform with empty lead: refuse write + advance.
    if (freeformMode && !hasCaptionSubject && !hasFreeformUserContent) {
      statusMessage = freeformEmptyLeadHint;
      notifyListeners();
      return CaptionSaveResult(
        requestedPaths: targets,
        succeededPaths: const [],
      );
    }

    // An auto-caption that popped up as Save was pressed hasn't been read.
    if (autoCaptionNeedsCheck &&
        !allowIncomplete &&
        targets.contains(currentPath) &&
        DateTime.now().difference(_autoCaption!.writtenAt) <
            _autoCaptionMinLook) {
      statusMessage = autoCaptionUnseenWarning;
      notifyListeners();
      return CaptionSaveResult(
        requestedPaths: targets,
        succeededPaths: const [],
      );
    }

    final captionUnchanged = !hasCaptionSubject &&
        _connectorCustomActive == null &&
        !freeformMode &&
        (!hasVerbSelection || pinDefersCaptionUntilPlayer) &&
        manualCaptionOverride == null &&
        !externalCaptionEdited;
    // Untouched frame (empty or existing caption, no selection, no dirty
    // metadata): do not write a caption — Save & Next / Prev still succeed so
    // navigation can continue. Incomplete player-without-verb is blocked below.

    // Player without a verb would write a caption missing the action. Refuse
    // unless the user overrides (Shift / "Save anyway").
    if (hasIncompleteCaptionSelection && !allowIncomplete) {
      statusMessage = incompleteCaptionWarning;
      notifyListeners();
      return CaptionSaveResult(
        requestedPaths: targets,
        succeededPaths: const [],
      );
    }

    // Generated caption would use the "Photographer" byline placeholder.
    // Refuse unless overridden (Shift / "Save anyway").
    // Re-read from disk first — async IPTC load / ExifTool misses can leave
    // [photographerName] empty even when Creator/By-line is on the file.
    if (hasMissingPhotographerForCaption && !allowIncomplete) {
      final open = currentPath;
      if (open != null && targets.contains(open)) {
        final fromFile = (await photographerNameForPath(open)).trim();
        if (fromFile.isNotEmpty) {
          photographerName = fromFile;
          _photographerProvenance = _BylineProvenance.iptc;
          if (statusMessage == missingPhotographerWarning) {
            statusMessage = null;
          }
          currentIptcMeta = {
            ...currentIptcMeta,
            'By-line': fromFile,
            'Creator': fromFile,
          };
        }
      }
    }
    if (hasMissingPhotographerForCaption && !allowIncomplete) {
      statusMessage = missingPhotographerWarning;
      notifyListeners();
      return CaptionSaveResult(
        requestedPaths: targets,
        succeededPaths: const [],
      );
    }

    // Saving an auto-caption is the user's OK.
    if (targets.contains(currentPath)) verifyAutoCaption();

    final manualCaption = manualCaptionOverride?.trim().isNotEmpty == true;
    final generatedCaption =
        hasCaptionSubject || (freeformMode && hasFreeformUserContent);
    if (generatedCaption && selectedVerb != null) rememberCombo();
    // Snapshot buttons before async IPTC/write work, and before any later
    // frame advance clears the live selection.
    final clicksForPrevious = _captionClicksSnapshot();
    final openPath = currentPath;
    if (openPath != null && targets.contains(openPath)) {
      _rememberLeavingFrame(openPath);
    }

    // User cleared a FLO_SAVED frame and is saving empty.
    final clearingSavedEmpty = openPath != null &&
        currentCaptionClass == CaptionFileClass.floSaved &&
        !hasCaptionSubject &&
        !freeformMode &&
        (manualCaptionOverride?.trim().isEmpty ?? true) &&
        displayedCaption.trim().isEmpty &&
        captionSelectionStarted;

    final shouldWriteCaption = !captionUnchanged || clearingSavedEmpty;
    final shouldWriteValues = shouldWriteCaption || metadataDirty;
    final values = shouldWriteValues
        ? (clearingSavedEmpty
            ? <String, String>{
                'IPTC:Caption-Abstract': '',
                'Caption-Abstract': '',
                'IPTC:Description': '',
                'Description': '',
                'XMP:Description': '',
                'EXIF:ImageDescription': '',
              }
            : captionValues())
        : const <String, String>{};

    if (!shouldWriteCaption && shouldWriteValues) {
      for (final key in const [
        'IPTC:Caption-Abstract',
        'Caption-Abstract',
        'IPTC:Description',
        'Description',
        'XMP:Description',
        'EXIF:ImageDescription',
      ]) {
        values[key] = originalCaption;
      }
    }
    final templateApplied = <String>[];
    for (final pth in targets) {
      if (await _applyIptcTemplateOnSaveIfEnabled(pth)) {
        templateApplied.add(pth);
      }
    }

    // Untouched frame (no caption/metadata write): still succeed so Save &
    // Next can advance, without pretending a template no-op was a write.
    // Rename on save happens on a photo's first caption only.
    final captionedBefore = {
      for (final pth in targets)
        if (captionedImages.contains(pth)) pth,
    };
    final succeeded = shouldWriteValues
        ? await _writer.writeCaptionToPaths(paths: targets, values: values)
        : List<String>.from(targets);
    if (succeeded.isNotEmpty) {
      // Any successful write of a new/edited caption counts as captioned —
      // including multi-select apply — so thumbs show saved, not todo.
      final wroteCaption = clearingSavedEmpty
          ? false
          : (shouldWriteCaption || generatedCaption || manualCaption);
      // Analytics: only frames whose caption was actually (re)written.
      if (shouldWriteCaption && !clearingSavedEmpty) {
        UsageAnalyticsService.instance.recordCaptionsSaved(
          count: succeeded.length,
          mode: manualCaption
              ? 'manual'
              : (freeformMode ? 'freeform' : 'generated'),
          sport: sport,
        );
      }
      if (clearingSavedEmpty) {
        for (final pth in succeeded) {
          captionedImages.remove(pth);
          captionClassByPath[pth] = CaptionFileClass.blank;
          floCaptionMetaByPath[pth] = const FloCaptionFileMeta();
        }
        unawaited(FloCaptionMark.clearSaved(succeeded));
        await _persistSaved();
        for (final pth in succeeded) {
          await _syncFileSig(pth);
        }
        metadataDirty = false;
        externalCaptionEdited = false;
      } else if (shouldWriteValues) {
        final written =
            (values['IPTC:Caption-Abstract'] ?? displayedCaption).trim();
        final hash =
            written.isEmpty ? '' : CaptionFileClassifiers.sha1Exact(written);
        // Game Story and search read this cache for photos that are not open,
        // so it has to match what was just written.
        if (shouldWriteCaption) {
          for (final pth in succeeded) {
            fileCaptionByPath[pth] = written;
          }
        }
        final mode = freeformMode
            ? FloCaptionMark.modeFreeform
            : FloCaptionMark.modeVerb;
        await markPathsSaved(
          succeeded,
          captioned: wroteCaption,
          captionHash: wroteCaption ? hash : null,
          captionMode: wroteCaption ? mode : null,
          captionLead: wroteCaption && freeformMode && !freeformFrozen
              ? freeformLead
              : (wroteCaption ? '' : null),
          captionPeriod: wroteCaption && freeformMode && !freeformFrozen
              ? freeformPeriodToken()
              : (wroteCaption ? '' : null),
          clearFreeformFields:
              wroteCaption && (!freeformMode || freeformFrozen),
        );
        for (final pth in succeeded) {
          await _syncFileSig(pth);
        }
        metadataDirty = false;
        externalCaptionEdited = false;
      } else if (templateApplied.isNotEmpty) {
        // Apply-on-save wrote template fields on an otherwise untouched frame.
        await markPathsSaved(templateApplied, captioned: false);
      }
      // Only a real caption write updates Paste last. Skipping / metadata-only
      // / empty-frame Save & Next must not wipe the previous player+verb
      // buttons — that was why Paste last came back text-only.
      if (wroteCaption) {
        await _storePreviousCaption(
          caption: shouldWriteCaption
              ? values['IPTC:Caption-Abstract'] ?? ''
              : originalCaption,
          personality: shouldWriteCaption
              ? values['XMP-getty:Personality'] ?? ''
              : personality,
          clicks: clicksForPrevious,
        );
        // History registers the verb only once it's actually saved / FTPed.
        final used = selectedVerb?.trim();
        if (used != null && used.isNotEmpty) {
          rememberVerbIndexPick(used);
        }
        _trackRepeatPicksForPinTip();
        final historySnap = captionHistorySnapshot(
          imagePath: succeeded.isNotEmpty ? succeeded.first : currentPath,
        );
        if (historySnap != null) {
          await _recordCaptionHistory(historySnap);
        }
      }
      // Drop unpinned custom verbs after a successful save so the next frame
      // starts clean (pinned custom verbs intentionally survive).
      if (wroteCaption && !customVerbPinned && customVerbPhrase.isNotEmpty) {
        customVerbPhrase = '';
      }
    }

    final renamed = shouldWriteValues && !clearingSavedEmpty
        ? await _renameOnSave([
            for (final pth in succeeded)
              if (!captionedBefore.contains(pth) &&
                  captionedImages.contains(pth))
                pth,
          ])
        : const <String, String>{};
    String moved(String pth) => renamed[pth] ?? pth;
    final result = CaptionSaveResult(
      requestedPaths: List.unmodifiable(targets.map(moved)),
      succeededPaths: List.unmodifiable(succeeded.map(moved)),
      renamedPaths: Map.unmodifiable(renamed),
    );
    if (!result.anySucceeded) {
      statusMessage = targets.length == 1
          ? 'Save failed (exiftool?)'
          : 'Save failed for all ${targets.length} frames';
    } else if (!result.allSucceeded) {
      statusMessage = 'Saved ${succeeded.length} of ${targets.length}; '
          '${result.failedPaths.length} failed';
    } else {
      statusMessage =
          targets.length == 1 ? 'Saved' : 'Saved ${targets.length} frames';
    }
    // The photographer saving an AI-written caption is their check.
    if (!_connectorSaving) {
      for (final path in succeeded) {
        if (aiCaptionNeedsReview.contains(path)) {
          unawaited(verifyAiCaption(path));
        }
      }
    }
    notifyListeners();
    return result;
  }

  Future<bool> applyCaptionToBurst() async {
    final result = await savePaths(forwardBurstChain);
    return result.anySucceeded;
  }

  /// Write a previously captured caption [values] map to [paths].
  ///
  /// Used when applying a saved caption to the rest of a burst via the
  /// Apply to burst button (caption selection may already be cleared).
  ///
  /// [leaveUntouched] paths are never written and never have their click
  /// memory rewritten — used for deselected burst thumbs.
  Future<CaptionSaveResult> savePathsWithFixedValues(
    List<String> paths,
    Map<String, String> values, {
    Iterable<String>? leaveUntouched,
  }) async {
    final forbidden =
        leaveUntouched == null ? const <String>{} : leaveUntouched.toSet();
    final targets = <String>[];
    for (final path in paths) {
      if (forbidden.contains(path)) continue;
      if (imagePaths.contains(path) && !targets.contains(path)) {
        targets.add(path);
      }
    }
    if (targets.isEmpty) {
      statusMessage = 'No image to save';
      notifyListeners();
      return const CaptionSaveResult(
        requestedPaths: [],
        succeededPaths: [],
      );
    }
    if (values.isEmpty) {
      statusMessage = 'No caption to apply';
      notifyListeners();
      return CaptionSaveResult(
        requestedPaths: targets,
        succeededPaths: const [],
      );
    }

    final templateSucceeded = <String>[];
    for (final pth in targets) {
      if (await _applyIptcTemplateOnSaveIfEnabled(pth)) {
        templateSucceeded.add(pth);
      }
    }

    // Capture clicks while the live selection still has the verb — stamped
    // onto every *written* frame so scrubbing the burst (esp. the last frame)
    // restores player+verb instead of a stale player-only visit. Deselected
    // frames in [forbidden] keep whatever click memory they already had.
    final stampedClicks = captionClicksForTransfer();
    final usedVerb = selectedVerb?.trim();

    final succeeded = await _writer.writeCaptionToPaths(
      paths: targets,
      values: values,
    );
    if (succeeded.isNotEmpty) {
      await markPathsSaved(succeeded, captioned: true);
      for (final pth in succeeded) {
        if (forbidden.contains(pth)) continue;
        await _syncFileSig(pth);
        if (stampedClicks != null) {
          _clicksByPath[pth] = stampedClicks;
          _restoreClicksOnOpen.add(pth);
        } else {
          _clicksByPath.remove(pth);
          _restoreClicksOnOpen.remove(pth);
        }
      }
      final writtenCaption = values['IPTC:Caption-Abstract'] ?? '';
      if (currentPath != null &&
          succeeded.contains(currentPath) &&
          writtenCaption.isNotEmpty) {
        currentIptcMeta = {
          ...currentIptcMeta,
          'IPTC:Caption-Abstract': writtenCaption,
          'Caption-Abstract': writtenCaption,
          'IPTC:Description': writtenCaption,
          'Description': writtenCaption,
          'XMP:Description': writtenCaption,
        };
      }
      await _storePreviousCaption(
        caption: writtenCaption,
        personality: values['XMP-getty:Personality'] ?? '',
        clicks: stampedClicks,
      );
      if (usedVerb != null && usedVerb.isNotEmpty) {
        rememberVerbIndexPick(usedVerb);
      }
      final historySnap = captionHistorySnapshot(
        imagePath: succeeded.isNotEmpty ? succeeded.first : currentPath,
      );
      if (historySnap != null) {
        await _recordCaptionHistory(historySnap);
      }
    }

    final result = CaptionSaveResult(
      requestedPaths: List.unmodifiable(targets),
      succeededPaths: List.unmodifiable(succeeded),
    );
    if (!result.anySucceeded) {
      statusMessage = targets.length == 1
          ? 'Save failed (exiftool?)'
          : 'Save failed for all ${targets.length} frames';
    } else if (!result.allSucceeded) {
      statusMessage = 'Saved ${succeeded.length} of ${targets.length}; '
          '${result.failedPaths.length} failed';
    } else {
      statusMessage =
          targets.length == 1 ? 'Saved' : 'Saved ${targets.length} frames';
    }
    // The photographer saving an AI-written caption is their check.
    if (!_connectorSaving) {
      for (final path in succeeded) {
        if (aiCaptionNeedsReview.contains(path)) {
          unawaited(verifyAiCaption(path));
        }
      }
    }
    notifyListeners();
    return result;
  }

  void advancePastHandledChain(
    List<String> chain, {
    bool keepSearchOpen = false,
  }) {
    if (imagePaths.isEmpty || chain.isEmpty) return;
    var lastIndex = -1;
    for (final path in chain) {
      final index = imagePaths.indexOf(path);
      if (index > lastIndex) lastIndex = index;
    }
    if (lastIndex < 0) return;
    goToIndex(
      (lastIndex + 1).clamp(0, imagePaths.length - 1),
      keepSearchOpen: keepSearchOpen,
    );
  }

  /// After saving a subset of a burst, land on the next unfinished frame.
  ///
  /// Prefers the next frame after the current one in folder order among
  /// [chain] that was not saved and is not already captioned — so saving the
  /// first of a burst never jumps to the last leftover. Earlier unfinished
  /// frames are only used when nothing remains ahead. If every frame in
  /// [chain] is done, advance past the chain.
  void advanceAfterBurstSelection({
    required List<String> chain,
    required Iterable<String> savedPaths,
    bool keepSearchOpen = false,
  }) {
    final saved = savedPaths.toSet();
    final chainSet = chain.toSet();
    final ordered = <String>[
      for (final path in imagePaths)
        if (chainSet.contains(path)) path,
    ];
    if (ordered.isEmpty) {
      advancePastHandledChain(chain, keepSearchOpen: keepSearchOpen);
      return;
    }

    bool usable(String path) =>
        !saved.contains(path) && !captionedImages.contains(path);

    final current = currentPath;
    final start = current == null ? -1 : ordered.indexOf(current);

    // 1) Next unfinished frame after current (forward through the burst).
    if (start >= 0) {
      for (var i = start + 1; i < ordered.length; i++) {
        final path = ordered[i];
        if (!usable(path)) continue;
        final index = imagePaths.indexOf(path);
        if (index >= 0) {
          goToIndex(index, keepSearchOpen: keepSearchOpen);
          return;
        }
      }
    }

    // 2) Earlier unfinished frames (deselected thumbs before current).
    final earlierEnd = start < 0 ? ordered.length : start;
    for (var i = 0; i < earlierEnd; i++) {
      final path = ordered[i];
      if (!usable(path)) continue;
      final index = imagePaths.indexOf(path);
      if (index >= 0) {
        goToIndex(index, keepSearchOpen: keepSearchOpen);
        return;
      }
    }

    advancePastHandledChain(ordered, keepSearchOpen: keepSearchOpen);
  }

  Future<bool> saveAndNext() async {
    final saved = await saveCurrent(advance: true);
    if (saved) {
      _clearCaptionSelection();
      _restoreRememberedClicks();
      notifyListeners();
    }
    return saved;
  }

  /// Save current frame, then step to the previous frame (remote ‹ Save).
  Future<bool> saveAndPrevious() async {
    final saved = await saveCurrent(advance: false);
    if (saved) {
      _clearCaptionSelection();
      _restoreRememberedClicks();
      prevFrame();
      notifyListeners();
    }
    return saved;
  }

  void _clearCaptionSelection() {
    selectedPlayers.clear();
    selectedPlayer = null;
    _clearTeamPlayersSubject();
    withTeammatesIsHome = null;
    playerSearchClearGeneration++;
    // Freeform restore for Flo-saved frames is applied in
    // [_applyOpenFrameCaptionPolicy] after navigation.
    freeformMode = false;
    freeformLead = '';
    freeformFrozen = false;
    externalCaptionEdited = false;
    externalFileCaptionBaseline = null;
    // Pinned catalog verb always comes back on the next frame, even if the
    // user picked a different verb for the frame they just saved.
    if (pinnedVerb != null) {
      selectedVerb = pinnedVerb;
      // Drop any leftover last-used / Verb Index ghost so the pin is what
      // the caption and Actions panel show on the next frame.
      verbGhostPreview = null;
      if (!customVerbPinned) {
        customVerbPhrase = '';
      }
    } else if (customVerbPinned && lastCustomVerbPhrase.isNotEmpty) {
      customVerbPhrase = lastCustomVerbPhrase;
      selectedVerb = null;
    } else {
      selectedVerb = null;
      customVerbPhrase = '';
    }
    celebrationType = null;
    personality = '';
    _basePersonalityNames.clear();
    manualCaptionOverride = null;
    rbi = 0;
    selectedBase = null;
    // Pinned player always comes back on the next frame, even if the user
    // picked a different player for the frame they just saved.
    // Only refresh the Player object when roster resolve succeeds — assigning
    // null here used to drop the pin after save.
    final resolvedPin = _resolvePinnedPlayer();
    if (resolvedPin != null) pinnedPlayer = resolvedPin;
    if (pinnedPlayer != null) {
      selectedPlayers.add(pinnedPlayer!);
      selectedPlayer = pinnedPlayer!.player;
      selectedIsHome = pinnedPlayer!.isHome;
      // Do not _syncPersonality here — pin-only must leave Personality empty
      // until [_refreshFrameIptc] loads the embedded tag for this frame.
    }
    // Pinned verb alone waits for a player; a pinned player starts the caption.
    captionSelectionStarted = selectedPlayers.isNotEmpty;
    // Never park Firebar chips on photo land — only after Firebar is opened.
    if (searchOpen) {
      _firebarCommitted
          .removeWhere((item) => item.kind == FirebarResultKind.player);
      if (pinnedPlayer != null) {
        final playerChip = FirebarResult.player(
          player: pinnedPlayer!.player,
          isHome: pinnedPlayer!.isHome,
        );
        if (!_firebarCommitted.any((item) => item.key == playerChip.key)) {
          _firebarCommitted.add(playerChip);
        }
      }
      _firebarCommitted
          .removeWhere((item) => item.kind == FirebarResultKind.verb);
    } else {
      _firebarCommitted.clear();
    }
    if (pinnedVerb != null) {
      // A pinned favorite always comes back on the Favorites panel, even if
      // the user was browsing another category when they saved.
      if (isVerbFavorite(pinnedVerb!)) {
        verbCategory = 'Favorites';
      } else {
        final category = _categoryForVerb(pinnedVerb!);
        if (category != null) verbCategory = category;
      }
    }
    _clearFirebarOptions();
    _syncKeywords();
  }

  Future<void> enterComboSaveAdvance() async {
    applyLastUsed();
    await saveAndNext();
  }

  Future<void> transmitQueued() async {
    if (!ftpModeEnabled) {
      statusMessage = 'FTP mode is off';
      notifyListeners();
      return;
    }
    final toSend =
        imagePaths.where((p) => frameStateFor(p) == FrameState.saved).toList();
    if (toSend.isEmpty) {
      // Button / shortcut often fire with nothing pre-queued — save+send current.
      await transmitCurrent();
      return;
    }
    await _transmitPaths(toSend);
  }

  Future<void> transmitCurrent() async {
    if (!ftpModeEnabled) {
      statusMessage = 'FTP mode is off';
      notifyListeners();
      return;
    }
    final path = currentPath;
    if (path == null) {
      statusMessage = 'No image to FTP';
      notifyListeners();
      return;
    }
    // Ensure saved first.
    if (frameStateFor(path) == FrameState.todo) {
      final ok = await saveCurrent();
      if (!ok) return;
    }
    await _transmitPaths([path]);
  }

  bool _wasAlreadyFtpd(String path) {
    if (sentImages.contains(path)) return true;
    for (final entry in ftpHistory) {
      if (entry.success && entry.path == path) return true;
    }
    return false;
  }

  Future<void> _transmitPaths(
    List<String> paths, {
    bool ignoreFtpMode = false,
    int concurrency = ftpConcurrency,
  }) async {
    if (!ftpModeEnabled && !ignoreFtpMode) {
      statusMessage = 'FTP mode is off';
      notifyListeners();
      return;
    }
    if (paths.isEmpty) {
      statusMessage = 'Nothing to FTP';
      notifyListeners();
      return;
    }
    if (_retransmitPromptOpen || _ftpDestinationPromptOpen) {
      statusMessage = 'FTP already in progress';
      notifyListeners();
      return;
    }

    final busy = <String>{
      ..._ftpWait.map((job) => job.path),
      ...ftpActiveProgress.keys,
    };
    final fresh = paths.where((path) => !busy.contains(path)).toList();
    if (fresh.isEmpty) {
      statusMessage =
          _ftpSessionOpen ? 'Already in the FTP queue' : 'Nothing to FTP';
      notifyListeners();
      return;
    }

    final alreadySent = fresh.where(_wasAlreadyFtpd).toList();
    var toSend = fresh.where((path) => !_wasAlreadyFtpd(path)).toList();
    if (alreadySent.isNotEmpty) {
      _retransmitPromptOpen = true;
      bool allow = false;
      try {
        allow = await confirmRetransmit?.call(alreadySent) ?? false;
      } finally {
        _retransmitPromptOpen = false;
      }
      if (allow) toSend = [...toSend, ...alreadySent];
    }
    if (toSend.isEmpty) {
      statusMessage = alreadySent.isEmpty ? 'Nothing to FTP' : 'FTP cancelled';
      notifyListeners();
      return;
    }

    final prefs = _prefs;
    if (prefs == null) {
      sentImages.addAll(toSend);
      savedImages.addAll(toSend);
      lastSentLabel = _formatTime(DateTime.now());
      queuedCount = _ftpWait.length;
      statusMessage = 'Marked sent (prefs unavailable)';
      notifyListeners();
      return;
    }

    final profileName = await prefs.getCurrentFtpProfile();
    final profiles = await prefs.getFtpProfiles();
    final profile = profileName == null ? null : profiles[profileName];

    if (profile == null) {
      if (!_ftpSessionOpen) {
        queuedCount = savedNotSentCount;
        statusMessage = 'Configure an FTP profile first (Settings → FTP)';
        notifyListeners();
      }
      return;
    }

    final host = profile['host']?.toString() ?? '';
    final user = profile['username']?.toString() ?? '';
    final pass = profile['password']?.toString() ?? '';
    final port = int.tryParse(profile['port']?.toString() ?? '') ?? 21;
    final remoteDir = profile['remotePath']?.toString() ?? '/';
    final passive = profile['passiveMode'] != false;
    final tls = FtpTls.fromProfile(profile['tls']);
    final renameAs = profile['renameAs']?.toString() ?? '';
    final duplicateFolder = profile['duplicateFolder']?.toString() ?? '';

    if (host.isEmpty || user.isEmpty || pass.isEmpty) {
      if (!_ftpSessionOpen) {
        statusMessage = 'FTP profile is incomplete';
        notifyListeners();
      }
      return;
    }

    if (!_ftpDestinationConfirmedThisSession) {
      _ftpDestinationPromptOpen = true;
      bool allow = false;
      try {
        allow = await confirmFtpDestination?.call(
              profileName: profileName ?? 'FTP',
              host: host,
              remoteDir: remoteDir,
            ) ??
            true;
      } finally {
        _ftpDestinationPromptOpen = false;
      }
      if (!allow) {
        statusMessage = 'FTP cancelled';
        notifyListeners();
        return;
      }
      _ftpDestinationConfirmedThisSession = true;
    }

    final jobs = [
      for (final path in toSend)
        _FtpSendJob(
          path: path,
          host: host,
          username: user,
          password: pass,
          port: port,
          remoteDir: remoteDir,
          passive: passive,
          tls: tls,
          renameAs: renameAs,
          duplicateFolder: duplicateFolder,
          profileName: profileName ?? '',
        ),
    ];

    final starting = !_ftpSessionOpen;
    if (starting) {
      _ftpSessionOpen = true;
      _ftpSessionStartedAt = DateTime.now();
      // Keep sending for a while if the user switches apps (iOS).
      BackgroundTaskBridge.begin();
      _ftpSessionConcurrency = concurrency;
      _ftpSessionTotal = jobs.length;
      _ftpSessionDone = 0;
      _ftpSessionOk = 0;
      _ftpSessionError = null;
      _ftpCopyError = null;
      _ftpSessionDuplicateFolder = duplicateFolder;
      _ftpSessionFailedPaths.clear();
      _ftpSessionBatchPaths
        ..clear()
        ..addAll(toSend);
      _ftpSessionSucceededPaths.clear();
      _ftpLastRemovedJob = null;
      ftpSessionHost = host;
      ftpSessionProfileLabel =
          (profileName ?? ftpProfileName)?.trim().isNotEmpty == true
              ? (profileName ?? ftpProfileName)!.trim()
              : 'FTP';
      ftpJustSentAt = null;
      ftpJustSentCount = 0;
      ftpStoppedPending = false;
      ftpStoppedSent = 0;
      ftpStoppedTotal = 0;
      ftpStoppedRemainingPaths = [];
      transmitting = true;
      transmitProgress = 0;
      transmitStatus = jobs.length > 1 ? 'Connecting…' : 'Uploading…';
    } else {
      _ftpSessionTotal += jobs.length;
      for (final path in toSend) {
        if (!_ftpSessionBatchPaths.contains(path)) {
          _ftpSessionBatchPaths.add(path);
        }
      }
    }
    _ftpWait.addAll(jobs);
    queuedCount = _ftpWait.length;
    statusMessage = starting
        ? (jobs.length == 1
            ? 'FTP starting'
            : 'FTP ${jobs.length} · $_ftpSessionConcurrency at a time')
        : 'Queued ${jobs.length} · ${_ftpWait.length} waiting';
    _publishFtpProgress(force: true);
    unawaited(_ensureFtpDrain());
  }

  void _publishFtpProgress({bool force = false}) {
    final activeSum =
        ftpActiveProgress.values.fold<double>(0, (sum, value) => sum + value);
    final next = _ftpSessionTotal == 0
        ? 0.0
        : ((_ftpSessionDone + activeSum) / _ftpSessionTotal).clamp(0.0, 1.0);
    final waiting = _ftpWait.length;
    final active = ftpActiveProgress.length;
    final shown = _ftpSessionDone + active;
    final status = _ftpSessionTotal <= 1
        ? 'Uploading…'
        : (waiting > 0
            ? 'Sending $shown/$_ftpSessionTotal · $waiting queued'
            : 'Sending $shown/$_ftpSessionTotal');
    final bumped = force ||
        (next - transmitProgress).abs() >= 0.01 ||
        status != transmitStatus;
    transmitProgress = next;
    transmitStatus = status;
    transmitting = true;
    queuedCount = waiting;
    if (bumped) notifyListeners();
    final current = ftpPreviewPath;
    LiveActivityBridge.update(
      profile: ftpSessionProfileLabel ?? 'FTP',
      sent: _ftpSessionOk,
      total: _ftpSessionTotal,
      failed: _ftpSessionFailedPaths.length,
      active: active,
      progress: current == null ? null : ftpActiveProgress[current],
      name: current == null ? '' : p.basename(current),
    );
  }

  Future<void> _ensureFtpDrain() async {
    if (_ftpDraining) return;
    _ftpDraining = true;
    try {
      final running = <Future<void>>[];
      while (_ftpWait.isNotEmpty || running.isNotEmpty) {
        if (_ftpUserCancelled) _ftpWait.clear();
        while (!_ftpUserCancelled &&
            running.length < _ftpSessionConcurrency &&
            _ftpWait.isNotEmpty) {
          final job = _ftpWait.removeAt(0);
          _ftpCancelTokens[job.path] = FtpCancelToken();
          ftpPreviewPath = job.path;
          ftpFileProgress = 0;
          ftpActiveProgress[job.path] = 0;
          late final Future<void> task;
          task = _uploadFtpJob(job).whenComplete(() => running.remove(task));
          running.add(task);
          _publishFtpProgress(force: true);
        }
        if (running.isEmpty) break;
        await Future.any(List<Future<void>>.of(running));
      }
    } finally {
      _ftpDraining = false;
      if (_ftpWait.isNotEmpty || ftpActiveProgress.isNotEmpty) {
        await _ensureFtpDrain();
      } else if (_ftpSessionOpen) {
        _finishFtpSession();
      }
    }
  }

  /// Expands FTP rename tokens (`{date}`, `{teams}`, `{n}`, …) for [path].
  ///
  /// `{n}` prefers digits already in IPTC Object Name / MEID; otherwise uses a
  /// session counter so each upload in the batch gets the next number.
  Future<String> _resolveFtpFileName(String path, String renameAs) async {
    // Re-read: the switch can change from the FTP profile screen mid-session.
    fileRenamingEnabled =
        await (await PreferencesService.getInstance()).getFileRenamingEnabled();
    if (!fileRenamingEnabled) {
      return ftpTransferFileName(path, '');
    }
    // Renamed in the folder on save: send it under that name.
    final prefs = await PreferencesService.getInstance();
    final when = await prefs.getRenameWhen();
    if (when == PreferencesService.renameWhenSave) {
      return ftpTransferFileName(path, '');
    }
    if (when == PreferencesService.renameWhenBoth &&
        (await prefs.getRenamedOnSavePaths()).contains(path)) {
      return ftpTransferFileName(path, '');
    }
    return _renamedFileName(path, renameAs);
  }

  /// [path]'s file name built from the rename pattern [renameAs].
  Future<String> _renamedFileName(String path, String renameAs) async {
    final template = FtpRenameTemplate.ensureSequenceToken(renameAs);
    if (!template.contains('{')) {
      return ftpTransferFileName(path, template);
    }

    Map<String, String> iptc = const {};
    try {
      iptc = await readIptcPanelValues(path);
    } catch (_) {}

    final seqSvc = NumberSequenceService.instance;
    await seqSvc.ensureLoaded();
    final width = await seqSvc.digits();
    final fromIptc = FtpRenameTemplate.sequenceFromIptc(iptc);
    final int sequence;
    if (fromIptc != null) {
      sequence = fromIptc;
      await seqSvc.ensureNextAtLeast(fromIptc + 1);
    } else {
      sequence = await seqSvc.consumeValue();
    }

    final away = awayAbbr.trim();
    final home = homeAbbr.trim();

    final photo = photographerName.trim().isNotEmpty
        ? photographerName.trim()
        : (IptcTemplateApplyService.lookupValue(iptc, 'Creator') ?? '');

    // Permanent rename initials if set; otherwise {initials} uses Creator letters.
    final prefs = await PreferencesService.getInstance();
    final initials = await prefs.getRenameInitials();
    final profiles = await prefs.getFtpProfiles();
    final profileName = await prefs.getCurrentFtpProfile();
    final profile = profileName != null ? profiles[profileName] : null;
    final letterCase = FtpRenameCaseFormats.normalize(
      profile?['renameLetterCase']?.toString(),
    );

    return ftpTransferFileName(
      path,
      template,
      context: FtpRenameContext(
        sourcePath: path,
        date: captureByPath[path] ?? DateTime.now(),
        awayTeam: away,
        homeTeam: home,
        photographer: photo,
        initials: initials,
        sequence: sequence,
        sequenceWidth: width,
        iptc: iptc,
        letterCase: letterCase,
      ),
    );
  }

  Future<void> _uploadFtpJob(_FtpSendJob job) async {
    final path = job.path;
    final cancelToken = _ftpCancelTokens[path];
    String? error;
    var success = false;
    try {
      final applied = await _applyIptcTemplateOnFtpIfEnabled(path);
      if (!applied) {
        error = 'IPTC template apply failed before FTP';
        _ftpSessionError = error;
        _ftpSessionFailedPaths.add(path);
        ftpFailureReasons[path] = error;
        await _recordFtpHistory(
          FtpHistoryEntry(
            at: DateTime.now(),
            fileName: p.basename(path),
            path: path,
            profile: job.profileName,
            success: false,
            error: error,
            sessionId: ftpSessionId,
          ),
        );
        return;
      }
      final fileName = await _resolveFtpFileName(path, job.renameAs);
      final remote = job.remoteDir.endsWith('/')
          ? '${job.remoteDir}$fileName'
          : '${job.remoteDir}/$fileName';
      final copied = await copyFtpDuplicate(
        sourcePath: path,
        folder: job.duplicateFolder,
        fileName: fileName,
      );
      if (copied != null) _ftpCopyError = copied;
      final result = await FtpClientService.uploadFile(
        host: job.host,
        username: job.username,
        password: job.password,
        localFilePath: path,
        remoteFilePath: remote,
        port: job.port,
        passiveMode: job.passive,
        tls: job.tls,
        cancelToken: cancelToken,
        onProgress: (status, progress, progressError) {
          if (!ftpActiveProgress.containsKey(path)) return;
          final value = progress.clamp(0.0, 1.0);
          ftpActiveProgress[path] = value;
          if (ftpPreviewPath == path) ftpFileProgress = value;
          if (progressError != null && progressError.isNotEmpty) {
            _ftpSessionError = progressError;
          }
          _publishFtpProgress();
        },
      );
      final cancelled = _ftpUserCancelled ||
          cancelToken?.cancelled == true ||
          result.error == 'Cancelled';
      success = result.success && !cancelled;
      if (!cancelled) {
        UsageAnalyticsService.instance.recordFtpUpload(success: success);
      }
      if (success) {
        _ftpSessionOk++;
        if (!_ftpSessionSucceededPaths.contains(path)) {
          _ftpSessionSucceededPaths.add(path);
        }
        sentImages.add(path);
        savedImages.add(path);
        ftpFailureReasons.remove(path);
        _shareTrainingPrint(path);
      } else if (!cancelled) {
        error = result.details ?? result.error ?? 'Upload failed';
        _ftpSessionError = error;
        _ftpSessionFailedPaths.add(path);
        ftpFailureReasons[path] = error;
      } else {
        error = 'Cancelled';
      }
      if (!cancelled) {
        await _recordFtpHistory(
          FtpHistoryEntry(
            at: DateTime.now(),
            fileName: p.basename(path),
            path: path,
            profile: job.profileName,
            success: success,
            error: success ? null : error,
            sessionId: ftpSessionId,
          ),
        );
      }
    } finally {
      ftpActiveProgress.remove(path);
      _ftpCancelTokens.remove(path);
      if (ftpPreviewPath == path && ftpActiveProgress.isNotEmpty) {
        ftpPreviewPath = ftpActiveProgress.keys.first;
        ftpFileProgress = ftpActiveProgress[ftpPreviewPath] ?? 0;
      }
      _ftpSessionDone++;
      if (_ftpSessionOpen) _publishFtpProgress(force: true);
    }
  }

  /// Contributors only: shares the sent photo's feature print and verb (no
  /// photo) to train the verb models. Never holds up sending.
  bool _trainingPrintsDisposed = false;

  void _shareTrainingPrint(String path) {
    unawaited(
      TrainingPrintService.instance
          .onSent(path: path, sport: sport)
          .then((notice) {
        if (notice != null && !_trainingPrintsDisposed) _warnStatus(notice);
      }),
    );
  }

  void cancelFtp() {
    if (!_ftpSessionOpen && !transmitting && _ftpWait.isEmpty) return;
    // Snapshot remaining before clearing the wait queue so mobile UI can
    // offer "Send them" immediately (finish still runs after the drain).
    final remaining = <String>[
      ...ftpActiveProgress.keys,
      for (final job in _ftpWait) job.path,
    ];
    ftpStoppedRemainingPaths = remaining;
    ftpStoppedSent = _ftpSessionOk;
    ftpStoppedTotal = _ftpSessionBatchPaths.isNotEmpty
        ? _ftpSessionBatchPaths.length
        : (_ftpSessionOk + remaining.length);
    ftpStoppedPending = true;
    ftpJustSentAt = null;
    ftpJustSentCount = 0;
    _ftpUserCancelled = true;
    _ftpWait.clear();
    for (final token in List.of(_ftpCancelTokens.values)) {
      token.cancel();
    }
    statusMessage = 'Cancelling FTP…';
    notifyListeners();
  }

  void _finishFtpSession() {
    final total = _ftpSessionTotal;
    final ok = _ftpSessionOk;
    final cancelled = _ftpUserCancelled;
    final lastError = _ftpSessionError;
    final copyError = _ftpCopyError;
    final duplicateFolder = _ftpSessionDuplicateFolder;
    final failedPaths = List<String>.from(_ftpSessionFailedPaths);
    // Keep reasons only for photos that are still failed.
    ftpFailureReasons.removeWhere(
      (path, _) =>
          !failedPaths.contains(path) &&
          !ftpUnresolvedFailedPaths.contains(path),
    );
    final batchPaths = List<String>.from(_ftpSessionBatchPaths);
    final succeeded = List<String>.from(_ftpSessionSucceededPaths);
    // Paths that never made it (waiting + cut mid-upload + prior failures).
    final remaining = [
      for (final path in batchPaths)
        if (!succeeded.contains(path)) path,
    ];
    final stoppedTotal = batchPaths.isNotEmpty ? batchPaths.length : total;
    if (_ftpSessionOpen) {
      BackgroundTaskBridge.end();
      LiveActivityBridge.end(
        sent: ok,
        total: stoppedTotal,
        failed: stoppedTotal - ok,
      );
    }
    _ftpSessionOpen = false;
    _ftpSessionTotal = 0;
    _ftpSessionDone = 0;
    final sessionStartedAt = _ftpSessionStartedAt;
    _ftpSessionStartedAt = null;
    _ftpSessionOk = 0;
    _ftpSessionError = null;
    _ftpCopyError = null;
    _ftpSessionDuplicateFolder = '';
    _ftpSessionFailedPaths.clear();
    _ftpUserCancelled = false;
    _ftpCancelTokens.clear();
    _ftpSessionConcurrency = ftpConcurrency;
    ftpActiveProgress.clear();
    ftpPreviewPath = null;
    ftpFileProgress = 0;
    transmitting = false;
    transmitProgress = 0;
    transmitStatus = null;
    lastSentLabel = _formatTime(DateTime.now());
    queuedCount = savedNotSentCount;
    // Keep batch sent/total so the mobile sheet still shows "1 of 1 sent"
    // after the live session counters are cleared.
    ftpStoppedSent = ok;
    ftpStoppedTotal = stoppedTotal;
    if (cancelled) {
      ftpStoppedPending = true;
      ftpStoppedRemainingPaths = remaining;
      ftpJustSentAt = null;
      ftpJustSentCount = 0;
      ftpUnresolvedFailedPaths = [];
    } else if (failedPaths.isNotEmpty) {
      ftpUnresolvedFailedPaths = failedPaths;
      ftpJustSentAt = null;
      ftpJustSentCount = 0;
      ftpStoppedPending = false;
      ftpStoppedRemainingPaths = [];
    } else if (ok > 0) {
      ftpJustSentCount = ok;
      ftpJustSentAt = DateTime.now();
      ftpJustSentPath = succeeded.isNotEmpty ? succeeded.last : null;
      final started = sessionStartedAt;
      ftpJustSentElapsed =
          started == null ? null : ftpJustSentAt!.difference(started);
      ftpStoppedPending = false;
      ftpStoppedRemainingPaths = [];
    } else {
      ftpStoppedPending = false;
      ftpStoppedRemainingPaths = [];
    }
    final copyNote = copyError == null
        ? (duplicateFolder.trim().isEmpty ? '' : ' · copy saved')
        : ' · copy failed: $copyError';
    if (cancelled) {
      statusMessage = ok == 0 ? 'FTP cancelled' : 'FTP cancelled · sent $ok';
    } else if (ok == total) {
      statusMessage =
          (total == 1 ? 'FTP complete' : 'Sent $ok / $total') + copyNote;
    } else if (ok == 0) {
      statusMessage =
          (lastError == null ? 'FTP failed' : 'FTP failed: $lastError') +
              copyNote;
    } else {
      statusMessage = 'Sent $ok / $total'
          '${lastError == null ? '' : ' — $lastError'}'
          '$copyNote';
    }
    notifyListeners();
    if (!cancelled && ok > 0) unawaited(FtpCompleteSound.play());
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }

  static const _ftpHistoryKey = 'caption_v2_ftp_history';

  Future<void> _loadFtpHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ftpHistoryKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      ftpHistory
        ..clear()
        ..addAll(
          decoded.whereType<Map>().map(
                (item) => FtpHistoryEntry.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              ),
        );
    } catch (_) {}
  }

  Future<void> _recordFtpHistory(FtpHistoryEntry entry) async {
    ftpHistory.insert(0, entry);
    if (ftpHistory.length > 80) {
      ftpHistory.removeRange(80, ftpHistory.length);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _ftpHistoryKey,
      jsonEncode(ftpHistory.map((item) => item.toJson()).toList()),
    );
  }

  /// Restore caption history only when [dirPath] matches the folder it was
  /// saved for. A different shoot starts empty; reopening the same folder
  /// brings the last five captions back.
  Future<void> _recordCaptionStory(
    String? path,
    CaptionClickSnapshot? clicks,
  ) async {
    final folder = _openFolderPath;
    if (path == null || folder == null || folder.isEmpty) return;
    if (clicks == null || !clicks.hasButtons) {
      if (_storyClicks.remove(path) == null) return;
    } else {
      _storyClicks[path] = clicks;
    }
    await _prefs?.saveCaptionStory(
      _normalizeDir(folder),
      {for (final e in _storyClicks.entries) e.key: e.value.toJson()},
    );
  }

  Future<void> _loadCaptionStoryForFolder(String dirPath) async {
    _storyClicks.clear();
    final prefs = _prefs;
    final folder = _normalizeDir(dirPath);
    if (prefs == null || folder.isEmpty) return;
    final stored = await prefs.getCaptionStory(folder);
    for (final e in stored.entries) {
      final clicks = CaptionClickSnapshot.fromJson(e.value);
      if (clicks != null) _storyClicks[e.key] = clicks;
    }
    notifyListeners();
  }

  Future<void> _loadCaptionHistoryForFolder(String dirPath) async {
    final prefs = _prefs;
    final folder = _normalizeDir(dirPath);
    captionHistory.clear();
    if (prefs == null || folder.isEmpty) {
      notifyListeners();
      return;
    }
    final stored = await prefs.getCaptionHistory();
    final storedFolder = stored.folder;
    if (storedFolder == null ||
        storedFolder.isEmpty ||
        _normalizeDir(storedFolder) != folder) {
      notifyListeners();
      return;
    }
    captionHistory.addAll(
      stored.entries
          .map(CaptionHistoryEntry.fromJson)
          .where((e) => e.body.isNotEmpty),
    );
    if (captionHistory.length > 5) {
      captionHistory.removeRange(5, captionHistory.length);
    }
    notifyListeners();
  }

  /// Snapshot of the user-built portion currently on screen (no template text).
  ///
  /// [imagePath] should be the photo that was just saved / uploaded — prefer
  /// that over [currentPath] so Save & next still stores the framed thumb.
  CaptionHistoryEntry? captionHistorySnapshot({String? imagePath}) {
    final body = buildCaptionBody().trim();
    if (body.isEmpty) return null;
    final players = !hasCaptionSubject
        ? ''
        : (hasTeamPlayersSubject
            ? _teamPlayersLead(captionTemplate)
            : _playerLead(captionTemplate));
    final path = (imagePath ?? currentPath)?.trim();
    return CaptionHistoryEntry(
      body: body,
      playersText: players,
      verbText: _captionHistoryVerbText(),
      clicks: captionClicksForTransfer(),
      imagePath: path == null || path.isEmpty ? null : path,
      savedAt: DateTime.now(),
    );
  }

  String _captionHistoryVerbText() {
    if (customVerbPhrase.trim().isNotEmpty) {
      return customVerbPhrase.trim();
    }
    final verb = selectedVerb?.trim();
    if (verb == null || verb.isEmpty) {
      final ghost = _verbIndexResolve(verbGhostPreview);
      if (ghost == null) return '';
      return _historyVerbCoreFor(ghost.key);
    }
    return _historyVerbCoreFor(verb);
  }

  String _historyVerbCoreFor(String verb) {
    final definition = verbDefinition(verb);
    final subjects = subjectPlayers;
    final withTeammates = _verbUsesLeadWithTeammates(verb);
    final plural = _playersButtonIsGroup
        ? true
        : (withTeammates ? false : subjects.length > 1);
    var action = CaptionV2CaptionDomain.actionCore(
      verb: verb,
      sport: sport,
      plural: plural,
      rbi: rbi,
      base: selectedBase,
      singularPhrase: definition?.singularPhrase,
      pluralPhrase: definition?.pluralPhrase,
      subOptions: definition?.subOptions,
    );
    action = _withCelebrationType(
      verb: verb,
      action: action,
      type: celebrationType,
      plural: plural,
      subOptions: definition?.subOptions,
    );
    return action.trim();
  }

  Future<void> _recordCaptionHistory(CaptionHistoryEntry entry) async {
    unawaited(_recordCaptionStory(entry.imagePath, entry.clicks));
    final body = entry.body.trim();
    if (body.isEmpty) return;
    final folder = _openFolderPath;
    if (folder == null || folder.isEmpty) return;
    captionHistory.removeWhere(
      (item) => item.body.trim().toLowerCase() == body.toLowerCase(),
    );
    captionHistory.insert(0, entry);
    if (captionHistory.length > 5) {
      captionHistory.removeRange(5, captionHistory.length);
    }
    notifyListeners();
    await _prefs?.saveCaptionHistory(
      folder,
      captionHistory.map((item) => item.toJson()).toList(),
    );
  }

  /// Re-apply a history row: presses stored buttons so template text regenerates
  /// for the current photo — including this file's IPTC byline (so two shooters
  /// covering the same moment each keep their own credit). Falls back to the
  /// user-built body alone when clicks no longer match this roster.
  ///
  /// [applyTiming] controls whether inning / period / pre / post from the
  /// history row overwrite the current time of game.
  Future<bool> applyCaptionHistoryEntry(
    CaptionHistoryEntry entry, {
    bool applyTiming = true,
  }) async {
    final path = currentPath;
    // Same as paste: always prefer this frame's IPTC By-line / Creator before
    // regenerating template text around the history body.
    if (path != null) {
      final fromFile = await photographerNameForPath(path);
      if (fromFile.isNotEmpty) {
        photographerName = fromFile;
        _photographerProvenance = _BylineProvenance.iptc;
      }
    }
    final clicks = entry.clicks;
    if (clicks != null &&
        applyCaptionClicks(clicks, applyTiming: applyTiming)) {
      if (path != null) {
        // Persist the applied timing choice on this frame's click snapshot.
        final stored = applyTiming
            ? clicks
            : CaptionClickSnapshot(
                players: clicks.players,
                verb: clicks.verb,
                customVerb: clicks.customVerb,
                rbi: clicks.rbi,
                base: clicks.base,
                celebration: clicks.celebration,
                modifiers: clicks.modifiers,
                preGame: preGame,
                postGame: postGame,
                inning: timingPicked ? inning : null,
                timingHalf: pickedTimingHalf,
                teamPlayersIsHome: clicks.teamPlayersIsHome,
                teamSubjectKind: clicks.teamSubjectKind,
                opposingTeamPlayersIsHome: clicks.opposingTeamPlayersIsHome,
                opposingTeamSubjectKind: clicks.opposingTeamSubjectKind,
                withTeammatesIsHome: clicks.withTeammatesIsHome,
              );
        _clicksByPath[path] = stored;
        _restoreClicksOnOpen.add(path);
      }
      metadataDirty = true;
      captionSelectionStarted = true;
      notifyListeners();
      return true;
    }
    final body = entry.body.trim();
    if (body.isEmpty) return false;
    // No matching buttons — keep the user-built portion as a manual caption;
    // template text for this photo is not reconstructed without clicks.
    manualCaptionOverride = body;
    metadataDirty = true;
    captionSelectionStarted = true;
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Search hits
  // ---------------------------------------------------------------------------

  List<RosterHit> get filteredHome {
    return _filterRoster(homeRoster, isHome: true);
  }

  List<RosterHit> get filteredAway {
    return _filterRoster(awayRoster, isHome: false);
  }

  List<RosterHit> _filterRoster(
    List<Player> roster, {
    required bool isHome,
  }) {
    final rawQuery = searchQuery.trim().toLowerCase();
    if (searchIsTeamPrefixOnly) return const [];
    final command =
        RegExp(r'^([hv])?\s*#?(\d+)(?:\s+.+)?$').firstMatch(rawQuery);
    final side = command?.group(1);
    if ((side == 'h' && !isHome) || (side == 'v' && isHome)) {
      return const [];
    }
    final q = command?.group(2) ?? rawQuery;
    final numericQuery = RegExp(r'^\d+$').hasMatch(q);
    final list = roster.where((pl) {
      if (q.isEmpty) return true;
      if (numericQuery) {
        return (pl.jerseyNumber ?? '').trim() == q;
      }
      return pl.fullName.toLowerCase().contains(q) ||
          (pl.jerseyNumber ?? '').contains(q) ||
          pl.displayName.toLowerCase().contains(q);
    });
    return list.map((pl) => RosterHit(player: pl, isHome: isHome)).toList();
  }

  List<String> get filteredVerbs {
    final rawQuery = searchQuery.trim().toLowerCase();
    if ((searchIsTeamPrefixOnly && !searchAwaitingVerb) || searchIsJerseyOnly) {
      return const [];
    }
    final command = RegExp(r'^(?:[hv]\s*)?#?\d+\s+(.+)$').firstMatch(rawQuery);
    final commandText = command?.group(1)?.trim() ?? rawQuery;
    final q = commandText.replaceFirst(RegExp(r'\s+\d+$'), '').trim();
    final all = _verbCatalog.byKey.values.toList();
    if (q.isEmpty) return verbsInCategory;
    final exact =
        all.where((verb) => _verbExactlyMatchesQuery(verb, q)).toList();
    final matches = exact.isNotEmpty
        ? exact
        : all.where((verb) => _verbMatchesQuery(verb, q));
    return matches.map((verb) => verb.key).toList();
  }

  bool _verbExactlyMatchesQuery(EffectiveVerb verb, String input) {
    final query = _normalizeCommandText(input);
    final compactQuery = query.replaceAll(' ', '');
    return _verbSearchTerms(verb, includeKeywords: query.length >= 3).any(
      (term) => term == query || term.replaceAll(' ', '') == compactQuery,
    );
  }

  bool _verbMatchesQuery(EffectiveVerb verb, String input) {
    final query = _normalizeCommandText(input);
    if (query.isEmpty) return true;
    final compactQuery = query.replaceAll(' ', '');
    for (final term
        in _verbSearchTerms(verb, includeKeywords: query.length >= 3)) {
      if (term.startsWith(query) ||
          term.replaceAll(' ', '').startsWith(compactQuery)) {
        return true;
      }
    }
    return false;
  }

  Set<String> _verbSearchTerms(
    EffectiveVerb verb, {
    required bool includeKeywords,
  }) {
    final terms = <String>{
      _normalizeCommandText(verb.key),
      _normalizeCommandText(verb.label),
    };
    for (final value in [verb.key, verb.label]) {
      final normalized = _normalizeCommandText(value);
      final words = normalized.split(' ').where((word) => word.isNotEmpty);
      if (words.length > 1) terms.add(words.map((word) => word[0]).join());
    }
    if (includeKeywords) {
      terms.addAll(verb.keywords.map(_normalizeCommandText));
    }
    const aliases = <String, List<String>>{
      'Home Run': ['hr', 'homer', 'homerun'],
      'Single': ['1b'],
      'Double': ['2b'],
      'Triple': ['3b'],
      'Walks': ['bb'],
      'Strikeout': ['k'],
      'Hit by Pitch': ['hbp', 'hitbypitch'],
      'Steals': ['sb'],
      'Double Play': ['dp'],
      'Triple Play': ['tp'],
      'Batting Practice': ['bp'],
      'Fielding Practice': ['fp'],
    };
    terms.addAll(aliases[verb.key] ?? const []);
    return terms;
  }

  /// Parses commands such as `27 home run`. Returns true when the input was
  /// handled as either a new command or an answer to a guided prompt.
  bool submitSearchCommand(String rawInput) {
    final input = rawInput.trim();
    if (input.isEmpty) return false;

    if (searchGuided) {
      final answer = _normalizeCommandText(input);
      for (final hit in _guidedSearchHits) {
        final candidates = [hit.label, ...hit.aliases];
        if (candidates.any((candidate) {
          final normalized = _normalizeCommandText(candidate);
          return normalized == answer ||
              normalized.startsWith(answer) ||
              answer.startsWith(normalized);
        })) {
          hit.apply();
          return true;
        }
      }
      statusMessage = 'Choose one of the options below';
      notifyListeners();
      return true;
    }

    final timedMatch = RegExp(r'^\s*([hv])?\s*#?(\d+)\s+(.+?)\s+(\d+)\s*$',
            caseSensitive: false)
        .firstMatch(input);
    final match = timedMatch ??
        RegExp(r'^\s*([hv])?\s*#?(\d+)\s+(.+?)\s*$', caseSensitive: false)
            .firstMatch(input);
    if (match == null) return false;
    final side = match.group(1)?.toLowerCase();
    final jersey = match.group(2)!;
    final verbInput = match.group(3)!;
    _pendingCommandInning =
        timedMatch == null ? null : int.tryParse(timedMatch.group(4)!);
    final verb = _matchCommandVerb(verbInput);
    if (verb == null) {
      statusMessage = 'No verb matched “$verbInput”';
      notifyListeners();
      return true;
    }

    final players = <RosterHit>[
      ...homeRoster
          .where((p) => side != 'v' && (p.jerseyNumber ?? '').trim() == jersey)
          .map((p) => RosterHit(player: p, isHome: true)),
      ...awayRoster
          .where((p) => side != 'h' && (p.jerseyNumber ?? '').trim() == jersey)
          .map((p) => RosterHit(player: p, isHome: false)),
    ];
    if (players.isEmpty) {
      statusMessage = 'No player wearing #$jersey';
      notifyListeners();
      return true;
    }

    searchOpen = true;
    if (players.length == 1) {
      _chooseCommandPlayer(players.first, verb);
      return true;
    }

    guidedSearchPrompt = 'Which team for #$jersey?';
    _guidedSearchHits = players.map((row) {
      final team = row.isHome ? homeTeam : awayTeam;
      final side = row.isHome ? 'Home' : 'Away';
      return SearchHit(
        kind: 'team',
        label: '$side · ${row.player.fullName}',
        shortcutLabel: row.isHome ? 'H' : 'V',
        aliases: [
          side,
          team,
          row.isHome ? homeAbbr : awayAbbr,
          row.player.fullName,
        ],
        apply: () => _chooseCommandPlayer(row, verb),
      );
    }).toList();
    notifyListeners();
    return true;
  }

  String? _matchCommandVerb(String input) {
    final normalized = _normalizeCommandText(input);
    const aliases = <String, String>{
      'hr': 'Home Run',
      'homer': 'Home Run',
      'homers': 'Home Run',
      'homerun': 'Home Run',
      'home run': 'Home Run',
      'grand slam': 'Grand Slam',
      'hbp': 'Hit by Pitch',
      'hitbypitch': 'Hit by Pitch',
      '1b': 'Single',
      '2b': 'Double',
      '3b': 'Triple',
      'bb': 'Walks',
      'k': 'Strikeout',
      'sb': 'Steals',
      'dp': 'Double Play',
      'tp': 'Triple Play',
      'bp': 'Batting Practice',
      'fp': 'Fielding Practice',
      'look': 'Looks On',
      'looks': 'Looks On',
    };
    final aliased = aliases[normalized];
    if (aliased != null) return aliased;

    final all = verbsByCategory.values.expand((e) => e).toSet();
    for (final verb in all) {
      final definition = verbDefinition(verb);
      final candidates = <String>[
        verb,
        _verbChip(verb),
        definition?.label ?? '',
        definition?.singularPhrase ?? VerbCaptionWording.defaultWording(verb),
        definition?.pluralPhrase ?? '',
        ...?definition?.keywords,
      ];
      if (candidates.any(
        (candidate) => _normalizeCommandText(candidate) == normalized,
      )) {
        return verb;
      }
    }
    final prefixMatches = _verbCatalog.byKey.values
        .where((verb) => _verbMatchesQuery(verb, normalized))
        .map((verb) => verb.key)
        .toSet();
    if (prefixMatches.length == 1) return prefixMatches.single;
    return null;
  }

  static String _normalizeCommandText(String input) {
    return input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  void _onCaptionFieldVisibilityChanged() {
    final prefs = _prefs;
    if (prefs == null) return;
    showKeywordsField = prefs.captionFieldKeywordsVisibleSync;
    showPersonalityField = prefs.captionFieldPersonalityVisibleSync;
    if (showKeywordsField) _syncKeywords();
    if (showPersonalityField) _syncPersonality();
    notifyListeners();
  }

  static List<String> _parseMetadataList(String value) => value
      .split(RegExp(r'[,;]'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);

  /// Getty Personality: `Name;Name` — no spaces around the semicolon.
  static String _normalizeGettyPersonality(String value) {
    final seen = <String>{};
    return _parseMetadataList(value)
        .where((item) => seen.add(item.toLowerCase()))
        .join(';');
  }

  static String _dedupeMetadataList(
    String value, {
    required String separator,
  }) {
    final seen = <String>{};
    return _parseMetadataList(value)
        .where((item) => seen.add(item.toLowerCase()))
        .join(separator);
  }

  void _syncKeywords() {
    if (!showKeywordsField) return;
    final previous = keywords;
    final retained = _parseMetadataList(keywords).where((item) {
      final key = item.toLowerCase();
      return !_managedKeywordKeys.contains(key) ||
          _baseKeywordKeys.contains(key);
    }).toList();
    final desired = <String>[];
    if (applyVerbKeywords && selectedVerb != null) {
      desired.addAll(verbDefinition(selectedVerb!)?.keywords ??
          defaultKeywordsForVerbLabel(selectedVerb!));
      if (VerbSubOptions.isCelebrationVerb(selectedVerb!) ||
          selectedVerb == 'Celebration') {
        desired.addAll(const [
          'celebrate',
          'celebration',
          'jubilation',
          'jubo',
        ]);
      }
      if (selectedVerb == 'Grand Slam' ||
          (selectedVerb == 'Home Run' && rbi == 4)) {
        desired.add('grand slam');
      }
    }
    if (applyPlayerNamesToKeywords) {
      desired.addAll(selectedPlayers.map(
        (row) => CaptionTextNormalize.stripDiacritics(row.player.fullName),
      ));
    }
    _managedKeywordKeys
      ..clear()
      ..addAll(desired.map((item) => item.trim().toLowerCase()));
    keywords = mergeVerbKeywordFieldText(retained.join(', '), desired);
    if (keywords != previous) metadataDirty = true;
  }

  void _chooseCommandPlayer(RosterHit row, String verb) {
    captionSelectionStarted = true;
    _clearTeamPlayersSubject();
    selectedPlayers
      ..clear()
      ..add(row);
    _syncPrimaryPlayer();
    _dropTeammatesIfSubjectLeft();
    selectedVerb = verb;
    _stashCustomVerbIfNeeded();
    customVerbPhrase = '';
    verbCategory = _categoryForVerb(verb) ?? verbCategory;
    rbi = 0;
    selectedBase = null;

    if (verb == 'Home Run') {
      guidedSearchPrompt = '';
      _guidedSearchHits = [
        SearchHit(
          kind: 'option',
          label: '1R',
          aliases: const ['solo', '1r', 'one run', '1 run', '1'],
          apply: () => _finishCommand(rbiValue: 1),
        ),
        SearchHit(
          kind: 'option',
          label: '2R',
          aliases: const ['two run', '2 run', '2r', '2'],
          apply: () => _finishCommand(rbiValue: 2),
        ),
        SearchHit(
          kind: 'option',
          label: '3R',
          aliases: const ['three run', '3 run', '3r', '3'],
          apply: () => _finishCommand(rbiValue: 3),
        ),
        SearchHit(
          kind: 'option',
          label: 'GS',
          aliases: const ['grand slam', 'four run', '4 run', 'gs', '4'],
          apply: () => _finishCommand(verbOverride: 'Grand Slam'),
        ),
      ];
      notifyListeners();
      return;
    }

    if (_verbNeedsRbi(verb) && verb != 'Grand Slam' && verb != 'Home Run') {
      guidedSearchPrompt = 'How many RBI?';
      _guidedSearchHits = [
        SearchHit(
          kind: 'option',
          label: '0',
          shortcutLabel: '0',
          aliases: const ['none', 'no', '0'],
          apply: () => _finishCommand(rbiValue: 0),
        ),
        for (var count = 1; count <= 3; count++)
          SearchHit(
            kind: 'option',
            label: '$count',
            shortcutLabel: '$count',
            aliases: ['$count'],
            apply: () => _finishCommand(rbiValue: count),
          ),
      ];
      notifyListeners();
      return;
    }

    if (_verbNeedsBase(verb)) {
      guidedSearchPrompt = 'Which base?';
      _guidedSearchHits = [
        SearchHit(
          kind: 'option',
          label: '1B',
          aliases: const ['1b', 'first', '1st', 'first base', '1'],
          apply: () => _finishCommand(baseValue: '1B'),
        ),
        SearchHit(
          kind: 'option',
          label: '2B',
          aliases: const ['2b', 'second', '2nd', 'second base', '2'],
          apply: () => _finishCommand(baseValue: '2B'),
        ),
        SearchHit(
          kind: 'option',
          label: '3B',
          aliases: const ['3b', 'third', '3rd', 'third base', '3'],
          apply: () => _finishCommand(baseValue: '3B'),
        ),
        SearchHit(
          kind: 'option',
          label: 'Home',
          aliases: const ['home', 'home plate', 'plate', '4'],
          apply: () => _finishCommand(baseValue: 'Home'),
        ),
      ];
      notifyListeners();
      return;
    }

    _finishCommand();
  }

  void _finishCommand(
      {int? rbiValue, String? baseValue, String? verbOverride}) {
    if (verbOverride != null) {
      selectedVerb = verbOverride;
      _stashCustomVerbIfNeeded();
      customVerbPhrase = '';
      verbCategory = _categoryForVerb(verbOverride) ?? verbCategory;
    }
    if (rbiValue != null) rbi = rbiValue;
    if (baseValue != null) selectedBase = baseValue;
    _syncKeywords();
    final commandInning = _pendingCommandInning;
    if (commandInning != null) {
      _pendingCommandInning = null;
      _completeCommandTiming(inningValue: commandInning);
      return;
    }
    _promptForCommandInning();
  }

  void _promptForCommandInning() {
    guidedSearchPrompt = 'What $timingUnitNoun?';
    final isBaseball = sport.toLowerCase() == 'baseball';
    final isBasketball = supportsTimingHalves;
    final regulationEnd = timingRegulationCount;
    _guidedSearchHits = [
      SearchHit(
        kind: 'option',
        label: 'Pre',
        aliases: const ['pre', 'pregame', 'before'],
        apply: () => _completeCommandTiming(pre: true),
      ),
      if (isBasketball) ...[
        for (var value = 1; value <= regulationEnd; value++)
          SearchHit(
            kind: 'option',
            label: 'Q$value',
            aliases: [
              '$value',
              'q$value',
              'Q$value',
              _ordinal(value),
              _ordinalWord(value),
              'quarter $value',
            ],
            apply: () => _completeCommandTiming(inningValue: value),
          ),
        SearchHit(
          kind: 'option',
          label: '1H',
          aliases: const ['1h', 'first half', '1st half', 'half 1'],
          apply: () => _completeCommandTiming(half: '1H'),
        ),
        SearchHit(
          kind: 'option',
          label: '2H',
          aliases: const ['2h', 'second half', '2nd half', 'half 2'],
          apply: () => _completeCommandTiming(half: '2H'),
        ),
        SearchHit(
          kind: 'option',
          label: 'OT',
          aliases: const ['ot', 'overtime', 'extra', 'extras'],
          apply: () =>
              _completeCommandTiming(inningValue: timingRegulationCount + 1),
        ),
      ] else ...[
        for (var value = 1;
            value <= (isBaseball ? timingMaxInning : regulationEnd);
            value++)
          SearchHit(
            kind: 'option',
            label: _ordinal(value),
            aliases: [
              '$value',
              _ordinal(value),
              _ordinalWord(value),
              if (isBaseball && value == regulationEnd + 1) ...[
                'extra',
                'extras',
                'extra innings',
              ],
            ],
            apply: () => _completeCommandTiming(inningValue: value),
          ),
        if (!isBaseball)
          SearchHit(
            kind: 'option',
            label: sport.toLowerCase() == 'soccer' ? 'ET' : 'OT',
            aliases: sport.toLowerCase() == 'soccer'
                ? const ['et', 'extra', 'extras', 'extra time']
                : const ['ot', 'overtime', 'extra', 'extras'],
            apply: () =>
                _completeCommandTiming(inningValue: timingRegulationCount + 1),
          ),
      ],
      SearchHit(
        kind: 'option',
        label: 'Post',
        aliases: const ['post', 'postgame', 'after'],
        apply: () => _completeCommandTiming(post: true),
      ),
    ];
    notifyListeners();
  }

  void previewCommandInning(int value) {
    if (value < 1) return;
    inning = value;
    timingHalf = null;
    preGame = false;
    postGame = false;
    notifyListeners();
  }

  void completeCommandInning(int value) {
    if (value < 1) return;
    _completeCommandTiming(inningValue: value);
  }

  void _completeCommandTiming({
    int? inningValue,
    String? half,
    bool pre = false,
    bool post = false,
  }) {
    if (half != null) {
      timingHalf = half;
      inning = half == '1H' ? 1 : 2;
      timingPicked = true;
    } else if (inningValue != null) {
      inning = inningValue;
      timingHalf = null;
      timingPicked = true;
    }
    preGame = pre;
    postGame = post;
    if (pre || post) timingHalf = null;
    statusMessage = !hasCaptionSubject || selectedVerb == null
        ? null
        : '$playerChipLabel · ${_verbChip(selectedVerb!)}';
    _promptForCommandDestination();
  }

  void _promptForCommandDestination() {
    if (!ftpModeEnabled) {
      unawaited(_finishCommandAction(transmit: false));
      return;
    }
    guidedSearchPrompt = 'Save or FTP?';
    _guidedSearchHits = [
      SearchHit(
        kind: 'action',
        label: 'Save',
        aliases: const ['save'],
        apply: () => unawaited(_finishCommandAction(transmit: false)),
      ),
      SearchHit(
        kind: 'action',
        label: 'FTP',
        aliases: const ['ftp', 'send', 'transmit'],
        apply: () => unawaited(_finishCommandAction(transmit: true)),
      ),
    ];
    notifyListeners();
  }

  Future<void> _finishCommandAction({required bool transmit}) async {
    final path = currentPath;
    guidedSearchPrompt = null;
    _guidedSearchHits = const [];
    searchQuery = '';
    final keepFirebar = searchOpen;
    notifyListeners();
    if (path == null) return;

    final saved = await saveCurrent();
    if (!saved) return;
    if (transmit) unawaited(transmitPath(path));
    if (currentPath == path || imagePaths.contains(path)) {
      goToFrameAfter(path, keepSearchOpen: keepFirebar);
    }
  }

  List<SearchHit> topSearchHits() {
    if (searchGuided) return _guidedSearchHits;
    final hits = <SearchHit>[];
    if (!searchAwaitingVerb) {
      for (final row in [...filteredHome, ...filteredAway]) {
        if (hits.length >= 9) break;
        final pl = row.player;
        final jersey = pl.jerseyNumber ?? '';
        final label = jersey.isEmpty ? pl.fullName : '$jersey ${pl.fullName}';
        hits.add(SearchHit(
          kind: 'player',
          label: label,
          shortcutLabel: row.isHome ? 'H' : 'V',
          apply: () => selectPlayer(pl, isHome: row.isHome),
        ));
      }
    }
    for (final verb in filteredVerbs) {
      if (hits.length >= 9) break;
      hits.add(SearchHit(
        kind: 'verb',
        label: verbDefinition(verb)?.label ?? verb,
        apply: () {
          final player = selectedPlayers.isEmpty ? null : selectedPlayers.first;
          if ((searchHasJerseyAndVerb || searchAwaitingVerb) &&
              player != null) {
            _pendingCommandInning = int.tryParse(
              RegExp(r'\s+(\d+)\s*$').firstMatch(searchQuery)?.group(1) ?? '',
            );
            _chooseCommandPlayer(player, verb);
          } else {
            selectVerb(verb);
          }
        },
      ));
    }
    return hits;
  }

  void applySearchHitByNumber(int n) {
    final hits = topSearchHits();
    if (n < 1 || n > hits.length) return;
    hits[n - 1].apply();
    if (!searchGuided) setSearchOpen(false);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  List<Player> _sortPlayers(List<Player> list) {
    final copy = List<Player>.from(list);
    copy.sort(_comparePlayers);
    return copy;
  }

  int _comparePlayers(Player a, Player b) {
    late final int cmp;
    switch (rosterSort) {
      case RosterSortMode.number:
        final na = int.tryParse(a.jerseyNumber ?? '') ?? 9999;
        final nb = int.tryParse(b.jerseyNumber ?? '') ?? 9999;
        final byNumber = na.compareTo(nb);
        cmp = byNumber != 0 ? byNumber : a.fullName.compareTo(b.fullName);
        break;
      case RosterSortMode.firstName:
        final byFirst =
            a.firstName.toLowerCase().compareTo(b.firstName.toLowerCase());
        cmp = byFirst != 0
            ? byFirst
            : playerLastName(a)
                .toLowerCase()
                .compareTo(playerLastName(b).toLowerCase());
        break;
      case RosterSortMode.lastName:
        final byLast = playerLastName(a)
            .toLowerCase()
            .compareTo(playerLastName(b).toLowerCase());
        cmp = byLast != 0
            ? byLast
            : a.firstName.toLowerCase().compareTo(b.firstName.toLowerCase());
        break;
    }
    return rosterSortAscending ? cmp : -cmp;
  }

  String _shortName(String full) {
    final parts = full.trim().split(RegExp(r'\s+'));
    if (parts.length <= 1) return full;
    // Drop given name → "Guerrero Jr."
    return parts.sublist(1).join(' ');
  }

  @override
  void dispose() {
    _trainingPrintsDisposed = true;
    ClaudeConnectorServer.enabled.removeListener(_onClaudeConnectorToggled);
    _folderWatchGeneration++;
    _stopFolderWatch();
    _sessionLoadNotifyTimer?.cancel();
    _connectorIdleTimer?.cancel();
    _sessionLoadNotifyTimer = null;
    _jerseyOcrTimer?.cancel();
    _jerseyOcrTimer = null;
    _arrivalScanDoneTimer?.cancel();
    unawaited(_jerseyScanStore?.flush());
    _prefs?.captionFieldVisibilityRevision.removeListener(
      _onCaptionFieldVisibilityChanged,
    );
    _prefs?.ftpProfilesRevision.removeListener(_onFtpProfilesChanged);
    _prefs?.jerseyOcrRevision.removeListener(_onJerseyOcrPreferenceChanged);
    _prefs?.applicationModesRevision.removeListener(_onApplicationModesChanged);
    super.dispose();
  }
}
