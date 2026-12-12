import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../caption_style/caption_formula_renderer.dart';
import '../../../caption_style/caption_style_catalog.dart';
import '../../../caption_style/caption_template.dart';
import '../../../caption_style/game_info.dart';
import '../../../caption_style/team_home_place.dart';
import '../../../config/tank01_config.dart';
import '../../../caption_style/wire_iptc_specs.dart';
import '../../../services/ai_features.dart';
import '../../../services/admin_service.dart';
import '../../../services/api_manager.dart';
import '../../../services/app_defaults_firestore_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/current_user_service.dart';
import '../../../services/flofile_storage_service.dart';
import '../../../services/iptc_template_apply_service.dart';
import '../../../services/ai_captioner.dart';
import '../../../services/ftp_rename_template.dart';
import '../../../services/ftpclient_service.dart';
import '../../../services/iptc_template_import_service.dart';
import '../../../services/number_sequence_service.dart';
import '../../../services/jersey_ocr_channel.dart';
import '../../../services/mlb_api_service.dart';
import '../../../services/preferences_service.dart';
import '../../../services/verb_admin_choice.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../utils/native_file_picker.dart';
import '../../../services/camera_serial_service.dart';
import '../../../widgets/teal_action_button.dart';
import '../../../widgets/app_styled_dialogs.dart';
import '../../../widgets/camera_serial_dialog.dart';
import '../../../widgets/ff_menu.dart';
import '../../../widgets/ftp_settings_panel.dart';
import '../../../widgets/file_rename_dialog.dart';
import '../../../widgets/caption_layout_builder_dialog.dart';
import '../../../widgets/preferences_dialog.dart';
import '../caption_v2_flag.dart';
import '../data/caption_v2_controller.dart';
import '../data/headline_teams.dart';
import 'ai_folder_options_dialog.dart';
import '../data/team_abbrev.dart';
import '../mobile/mobile_design.dart';
import '../mobile/mobile_past_folders_sheet.dart';
import '../mobile/mobile_phone_frame.dart';
import 'caption_v2_iptc_dialog.dart';
import 'iptc_template_editor.dart';
import 'roster_import_dialog.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import '../../../widgets/top_toast.dart';

/// New Session IPTC source — maps onto apply-mode + fill-gaps + elsewhere prefs.
enum _IptcSourceMode { apply, fill, files }

/// Result handed from the V2 startup screen into the caption session.
class CaptionV2StartupResult {
  const CaptionV2StartupResult({
    required this.sport,
    required this.folderPath,
    required this.homeTeam,
    required this.awayTeam,
    this.homeRoster,
    this.awayRoster,
    this.singleTeamMode = false,
    this.homeWearsDark,
    this.venue = '',
    this.city = '',
    this.region = '',
    this.country = '',
    this.countryCode = '',
  });

  final String sport;
  final String folderPath;
  final String homeTeam;
  final String awayTeam;
  final List<Player>? homeRoster;
  final List<Player>? awayRoster;

  /// When true, the session has one roster only ([homeTeam]); [awayTeam] is empty.
  final bool singleTeamMode;

  /// Which bench wears the dark jersey tonight (OCR home/away tie-break).
  /// Null → the controller's sport default.
  final bool? homeWearsDark;

  /// Location seeded from home-team place / IPTC so Getty USA vs International
  /// can resolve before photo metadata is loaded.
  final String venue;
  final String city;
  final String region;
  final String country;
  final String countryCode;
}

/// Sport default for "home wears dark" — hockey yes, basketball/baseball no.
bool? defaultHomeWearsDark(String? sport) {
  switch ((sport ?? '').trim().toLowerCase()) {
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

/// FloFile V2 initial screen — sport, folder, teams via API, then Go Time.
class CaptionV2StartupScreen extends StatefulWidget {
  const CaptionV2StartupScreen({
    super.key,
    required this.onComplete,
    this.onAiModeChanged,
  });

  final ValueChanged<CaptionV2StartupResult> onComplete;

  /// Switches the workspace's AI mode (FloFile AI or the connector).
  final Future<void> Function(AiMode mode)? onAiModeChanged;

  @override
  State<CaptionV2StartupScreen> createState() => _CaptionV2StartupScreenState();
}

class _CaptionV2StartupScreenState extends State<CaptionV2StartupScreen> {
  final _api = ApiManager();
  final _rootFocus = FocusNode();
  final _awayFocus = FocusNode();
  final _homeFocus = FocusNode();
  final _captionBuilderKey = GlobalKey<CaptionLayoutBuilderDialogState>();
  final _phoneScrollController = ScrollController();
  final _phoneIptcSession = IptcPhoneSessionController();
  Future<void> Function()? _flushCaptionBuilder;
  bool _savingCaptionDefault = false;
  PreferencesService? _prefs;

  String? _sport;
  int _sportSelectGen = 0;
  String? _folderPath;
  int _imageCount = 0;

  /// Caption preview date: EXIF from folder photos, else today.
  DateTime _previewPhotoDate = DateTime.now();

  /// True when [_previewPhotoDate] came from a folder photo; false when today.
  bool _previewDateFromFolder = false;
  String? _homeTeam;
  String? _awayTeam;
  List<Player>? _homeRoster;
  List<Player>? _awayRoster;

  /// Real roster names for the caption style preview / shuffle.
  List<CaptionPreviewPlayer> _captionPreviewPlayers = const [];
  int _captionPreviewRosterGen = 0;
  int _captionPreviewSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;

  /// Home venue from the league API when available.
  String? _previewHomeVenue;

  List<String> _teams = const [];
  bool _loadingTeams = false;
  bool _offline = false;
  bool _pickingFolder = false;

  /// Mobile: user picked Browse / a past FloFile folder — don't auto-rewrite.
  bool _mobileFolderPinned = false;
  bool _folderDragOver = false;
  bool _going = false;

  /// Desktop New Session: the photo folder is the first step. Set in build.
  bool _folderFirst = false;

  /// Teams were filled in from the photos' IPTC headline.
  bool _teamsFromHeadline = false;

  /// Ticks on every setState so the IPTC window (its own route) rebuilds
  /// with the same live values as this screen.
  final _iptcWindowTick = ValueNotifier<int>(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _iptcWindowTick.value++;
  }

  /// "AI-caption whole folder" by Go time: always shown to admins on the
  /// Mac, whichever AI is picked; on the phone only once one is.
  bool get _aiFolderAvailable =>
      kAiFeaturesEnabled &&
      !AdminService.previewAsNonAdmin.value &&
      (Platform.isMacOS || _aiFolderModePicked);
  bool _aiFolderModePicked = false;
  bool _aiFolderOnOpen = false;
  bool _aiConnect = false;
  bool _usingCustomRosters = false;
  String? _error;

  String? _favoriteHome;
  String? _favoriteAway;

  /// All favorited team display names for the current sport (home, away, plain).
  Set<String> _favoriteTeamNamesRaw = {};
  bool _useOfficialLeagueApis = false;
  IptcApplyMode _iptcMode = IptcApplyMode.none;
  String _iptcStatus = 'Off';

  /// When true, FloFile will not write IPTC and will not block Go Time on
  /// missing caption/filing fields (handled in Photo Mechanic / elsewhere).
  bool _iptcAppliedElsewhere = false;

  /// When writing IPTC on ingest, only fill empty file fields (keep existing).
  bool _iptcFillGapsOnly = false;
  List<String> _missingCaptionIptc = const [];
  List<String> _missingFilingIptc = const [];
  bool _scanningIptc = false;
  int _iptcScanGen = 0;

  /// Folder scan: files that already have City + Date (for "Already in files").
  int _iptcScanWithCityDate = 0;
  int _iptcScanTotal = 0;

  /// IPTC values read from folder photos (inline menu / Already in files).
  Map<String, String> _iptcValuesFromFiles = const {};

  /// IPTC template values shown/edited for Apply / Fill missing.
  Map<String, String> _iptcValuesFromTemplate = const {};

  /// Keys the user typed into this session (Fill Partial Gaps teal borders).
  Set<String> _iptcTemplateTypedKeys = {};

  /// Panel keys present on folder photos (marks “Found in files”).
  Set<String> _iptcKeysFoundInFiles = const {};
  int _iptcInlineRevision = 0;

  /// When true, folder auto-select will not override the user's IPTC source pick.
  bool _iptcSourceManual = false;

  /// Importing IPTC from JPG / Getty TXT / XMP on Apply IPTC Template.
  bool _loadingExternalIptc = false;

  /// Step 1 = setup (wire / images / game / IPTC);
  /// Step 2 = optional caption template + session options.
  int _setupStep = 1;

  /// Which setup field to focus when returning from the summary strip.
  String? _setupFocusTarget;

  /// Latest folder + template IPTC panel values (for caption / structure preview).
  Map<String, String> _iptcPanelForPreview = const {};

  bool _ftpModeEnabled = true;
  bool _fileRenamingEnabled = true;
  String _renameWhen = PreferencesService.renameWhenFtp;
  String _fileRenameTemplate = '';

  /// Example rename for the Rename photos row: (original, renamed).
  (String, String)? _renameExample;
  String? _renameExampleKey;
  String? _ftpProfileName;
  List<String> _ftpProfileNames = const [];

  /// When true, the caption Firebar is hidden. Same pref as the session menu.
  bool _hideFirebar = false;

  /// On-device jersey/name OCR + folder pre-scan (macOS). Same pref as the
  /// session header toggle.
  bool _jerseyOcrEnabled = false;
  bool _serialBylinesEnabled = false;
  int? _openMenuId;

  CaptionStyleCatalog? _styleCatalog;
  CaptionTemplate? _captionTemplate;
  String? _selectedStyleToken;
  bool _gettyNoteIsNbae = false;
  bool _loadingStyles = true;

  /// IPTC pad already opened for this wire on the Caption step (avoid loops).
  String? _iptcOpenedForStyleToken;

  static const _sports = <String>[
    'baseball',
    'hockey',
    'basketball',
    'wnba',
    'soccer',
  ];

  static const _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.tif',
    '.tiff',
    '.png',
  };

  /// Shared stage size for setup / caption steps.
  static const double _stageWidth = 1180;
  static const double _stageHeight = 760;
  static const double _templateBtnWidth = 176;

  bool get _sportChosen => _sport != null && _sport!.isNotEmpty;
  bool get _folderChosen => _folderPath != null && _folderPath!.isNotEmpty;

  /// Who wears dark tonight. Defaults by sport; the user can flip it.
  bool? _homeWearsDark;

  bool get _homeFilled => _homeTeam != null && _homeTeam!.isNotEmpty;
  bool get _awayFilled => _awayTeam != null && _awayTeam!.isNotEmpty;

  /// Exactly one side filled → single-team session.
  bool get _inferredSingleTeam =>
      (_homeFilled && !_awayFilled) || (!_homeFilled && _awayFilled);

  bool get _bothTeamsChosen =>
      _homeFilled && _awayFilled && _homeTeam != _awayTeam;

  /// Go Time (step 1 or 2): folder + both teams.
  bool get _canGo => _folderChosen && _bothTeamsChosen && !_going;

  bool get _wireChosen {
    final token = _selectedStyleToken;
    if (token == null || token.isEmpty) return false;
    return CaptionStyleCatalog.isCoreWireToken(token) ||
        CaptionStyleCatalog.isCustomMenuToken(token);
  }

  /// Caption template button / optional step 2.
  bool get _canOpenCaptionTemplate => _canGo && !_loadingStyles;

  bool get _writeIptc => _iptcMode != IptcApplyMode.none;

  /// Visual IPTC source for the 3-way control.
  _IptcSourceMode get _iptcSource {
    if (_iptcAppliedElsewhere) return _IptcSourceMode.files;
    if (_writeIptc && _iptcFillGapsOnly) return _IptcSourceMode.fill;
    return _IptcSourceMode.apply;
  }

  bool get _tank01Supported => _sport != null && tank01SupportsSport(_sport!);

  Set<String> get _favoriteTeamNames {
    final out = <String>{..._favoriteTeamNamesRaw};
    if (_favoriteHome != null) out.add(_favoriteHome!);
    if (_favoriteAway != null) out.add(_favoriteAway!);
    return out;
  }

  /// Map a saved favorite onto a name from the live team list.
  String? _resolveFavoriteToTeam(String favorite, List<String> names) {
    final trimmed = favorite.trim();
    if (trimmed.isEmpty) return null;
    if (names.contains(trimmed)) return trimmed;
    final lower = trimmed.toLowerCase();
    for (final n in names) {
      if (n.toLowerCase() == lower) return n;
    }
    for (final n in names) {
      final nl = n.toLowerCase();
      if (lower.endsWith(nl) ||
          nl.endsWith(lower) ||
          lower.contains(nl) ||
          nl.contains(lower)) {
        return n;
      }
    }
    return null;
  }

  String get _apiLabel {
    if (!_sportChosen) return '';
    // Official league APIs are admin-only (also hides under User view preview).
    final official = AdminService.isCurrentUserAdminSync() &&
        _useOfficialLeagueApis &&
        _tank01Supported;
    final tank01Fb = _tank01Supported && !official;
    switch (_sport) {
      case 'baseball':
        return tank01Fb ? 'Tank01 Firebase (MLB)' : 'MLB Stats API';
      case 'hockey':
        return tank01Fb ? 'Tank01 Firebase (NHL)' : 'NHL API';
      case 'basketball':
        return tank01Fb ? 'Tank01 Firebase (NBA)' : 'ESPN NBA';
      case 'wnba':
        return tank01Fb ? 'Tank01 Firebase (WNBA)' : 'ESPN WNBA';
      case 'soccer':
        return 'ESPN MLS';
      default:
        return _api.currentApi;
    }
  }

  String get _goHint {
    if (_canGo) return 'Ready';
    if (_folderFirst && !_folderChosen) return 'Choose the game folder';
    if (!_sportChosen) return 'Pick a league';
    if (!_awayFilled || !_homeFilled) return 'Pick both teams to continue';
    if (_homeTeam == _awayTeam) return 'Home and away must be different';
    if (!_folderChosen) return 'Choose an images folder';
    if (!_wireChosen) return 'Choose a wire';
    return 'Complete setup to start';
  }

  void _swapTeams() {
    setState(() {
      final away = _awayTeam;
      final home = _homeTeam;
      final awayRoster = _awayRoster;
      final homeRoster = _homeRoster;
      _awayTeam = home;
      _homeTeam = away;
      _awayRoster = homeRoster;
      _homeRoster = awayRoster;
      final favAway = _favoriteAway;
      _favoriteAway = _favoriteHome;
      _favoriteHome = favAway;
      _captionPreviewPlayers = const [];
    });
    unawaited(_refreshCaptionPreviewPlayers());
  }

  IconData _sportIcon(String? sport) {
    switch ((sport ?? '').toLowerCase()) {
      case 'hockey':
        return PhosphorIconsRegular.hockey;
      case 'basketball':
      case 'wnba':
        return PhosphorIconsRegular.basketball;
      case 'soccer':
        return PhosphorIconsRegular.soccerBall;
      case 'baseball':
        return PhosphorIconsRegular.baseball;
      case 'football':
        return PhosphorIconsRegular.football;
      default:
        return PhosphorIconsRegular.circlesThree;
    }
  }

  String get _filingWireLabel {
    final wire = _captionTemplate?.wireStyle ?? WireStyle.getty;
    final labelWire =
        wire == WireStyle.gettyInternational || wire == WireStyle.custom
            ? WireStyle.getty
            : wire;
    return WireIptcSpecs.factoryWireLabel(labelWire);
  }

  /// Raw gaps from the live panel / file scan (shown even in Existing IPTC).
  bool get _hasMissingIptcFields =>
      _missingCaptionIptc.isNotEmpty || _missingFilingIptc.isNotEmpty;

  /// Gaps that matter for Apply / Fill write modes (not Existing IPTC).
  bool get _hasIptcFieldWarnings =>
      !_iptcAppliedElsewhere && _hasMissingIptcFields;

  /// Caption structure fields are filled (does not require wire filing fields).
  /// [ _iptcAppliedElsewhere ] also counts as ready so Go Time is not blocked.
  bool get _captionIptcReady =>
      _iptcAppliedElsewhere ||
      (_folderChosen && !_scanningIptc && _missingCaptionIptc.isEmpty);

  /// Caption + wire filing fields are filled (not used when applied elsewhere).
  bool get _iptcComplete =>
      !_iptcAppliedElsewhere &&
      _folderChosen &&
      !_scanningIptc &&
      _missingCaptionIptc.isEmpty &&
      _missingFilingIptc.isEmpty;

  /// Missing IPTC gaps — yellow so they match the editor field highlights.
  static final Color _filingWarnColor = FfTokens.sessionWarn;
  static final Color _captionWarnColor = FfTokens.sessionWarn;

  /// Named missing fields for the Fill gaps note — caption (red) then filing
  /// (grey), matching the IPTC editor legend.
  List<InlineSpan> _missingIptcNameSpans() {
    final spans = <InlineSpan>[];
    void addNames(List<String> names, Color color) {
      for (final name in names) {
        if (spans.isNotEmpty) {
          spans.add(
            TextSpan(
              text: ' · ',
              style: TextStyle(
                color: FfTokens.sessionT3,
                fontWeight: FontWeight.w500,
              ),
            ),
          );
        }
        spans.add(
          TextSpan(
            text: name,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      }
    }

    addNames(_missingCaptionIptc, FfTokens.sessionTx);
    addNames(_missingFilingIptc, FfTokens.sessionTx);
    return spans;
  }

  WireStyle get _iptcInlineWire {
    final wire = _captionTemplate?.wireStyle ?? WireStyle.getty;
    if (wire == WireStyle.custom || wire == WireStyle.gettyInternational) {
      return WireStyle.getty;
    }
    return wire;
  }

  @override
  void initState() {
    super.initState();
    _bootstrap();
    unawaited(_loadAiFolderOption());
    unawaited(_loadAiConnect());
  }

  Future<void> _loadAiFolderOption() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.getString('ai_mode');
    final api = mode == 'api' || mode == 'connector';
    if (!mounted) return;
    setState(() {
      _aiFolderModePicked = api;
      _aiFolderOnOpen =
          prefs.getBool(CaptionV2Controller.keyAiCaptionFolderOnOpen) ?? false;
    });
  }

  Future<void> _setAiFolderOnOpen(bool on) async {
    setState(() => _aiFolderOnOpen = on);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(CaptionV2Controller.keyAiCaptionFolderOnOpen, on);
  }

  Widget _buildAiFolderSwitch() {
    return Tooltip(
      waitDuration: const Duration(milliseconds: 350),
      message: 'When the folder opens, AI-caption every photo that has no '
          'caption, with the model and API key in Preferences → Admin. '
          'Each caption is marked for you to check. Click the AI caption '
          'button to stop. Admin only.',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _going ? null : () => _setAiFolderOnOpen(!_aiFolderOnOpen),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 20,
                child: FittedBox(
                  child: Switch(
                    value: _aiFolderOnOpen,
                    onChanged: _going ? null : _setAiFolderOnOpen,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.auto_awesome_rounded,
                  size: 14, color: FfTokens.accentHover),
              const SizedBox(width: 5),
              Text(
                'AI-caption whole folder',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.sessionTx,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _phoneScrollController.dispose();
    _iptcWindowTick.dispose();
    _rootFocus.dispose();
    _awayFocus.dispose();
    _homeFocus.dispose();
    super.dispose();
  }

  /// Setup unlocks in order. Desktop: folder → league → teams → wire →
  /// IPTC (an empty folder counts: photos may land during the game).
  /// Phone: game → images → wire → IPTC.
  bool get _gameUnlocked => true;
  bool get _leagueUnlocked => _folderFirst ? _folderChosen : _gameUnlocked;
  bool get _teamsUnlocked => _leagueUnlocked && _sportChosen;
  bool get _postTeamsUnlocked => _teamsUnlocked && _bothTeamsChosen;
  bool get _imagesUnlocked => _postTeamsUnlocked;
  bool get _wireUnlocked => _postTeamsUnlocked && _folderChosen;
  bool get _iptcUnlocked => _wireUnlocked && _wireChosen;

  /// Locked steps stay unreadable: heavy blur + fade until the prior pick.
  Widget _setupGate({required bool unlocked, required Widget child}) {
    return IgnorePointer(
      ignoring: !unlocked,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: unlocked ? 0.0 : 1.0),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        builder: (context, t, child) {
          final content = child!;
          if (t <= 0.001) return content;
          return ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: 7.5 * t,
                sigmaY: 7.5 * t,
              ),
              child: Opacity(
                opacity: 1.0 - (0.78 * t),
                child: content,
              ),
            ),
          );
        },
        child: child,
      ),
    );
  }

  Future<void> _bootstrap() async {
    try {
      _prefs = await PreferencesService.getInstance();
      // Mobile: create FloFile/games/ under app Documents on first launch so
      // Files (iOS) / app storage (Android) already has the session home.
      if (FloFileStorage.isMobilePlatform) {
        unawaited(FloFileStorage.ensureGamesRoot());
      }
      // Match legacy StartupDialog: fetch public appDefaults so skip-sign-in
      // users get Firebase verbs, caption styles, IPTC catalog, game IDs.
      await _prefs!.ensureAppDefaultsHydrated();
      _useOfficialLeagueApis = await _prefs!.getUseOfficialLeagueApis();
      // Write IPTC starts off every visit unless "Already in files" is sticky.
      // The 3-way control turns writing on (Apply / Fill gaps) or keeps it off.
      _iptcMode = IptcApplyMode.none;
      await _prefs!.saveIptcApplyMode(_iptcMode);
      _iptcAppliedElsewhere = await _prefs!.getIptcAppliedElsewhere();
      _iptcFillGapsOnly = await _prefs!.getIptcFillGapsOnly();
      _iptcStatus = await _iptcStatusFromPrefs();
      _ftpModeEnabled = await _prefs!.getFtpModeEnabled();
      _fileRenamingEnabled = await _prefs!.getFileRenamingEnabled();
      _renameWhen = await _prefs!.getRenameWhen();
      await _loadFtpProfiles();
      await _refreshFileRenameTemplate();
      _hideFirebar = await _prefs!.getHideFirebar();
      _jerseyOcrEnabled =
          JerseyOcrChannel.supported && await _prefs!.getJerseyOcrEnabled();
      _serialBylinesEnabled = await _prefs!.getSerialNumberBylines();
      await _loadCaptionStyles();
      await _refreshIptcCaptionWarning();
      if (!mounted) return;
      setState(() {});

      final savedSport = await _prefs!.getLastSelectedSport();
      if (savedSport != null && _sports.contains(savedSport)) {
        // Favorites still apply. Last home/away picks do not — blank each launch.
        await _selectSport(savedSport, persist: false, restoreTeams: false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Startup failed: $e');
    }
  }

  Future<String> _iptcStatusFromPrefs() async {
    final mode = await _prefs!.getIptcApplyMode();
    final id = await _prefs!.getSelectedIptcTemplateId();
    final label = (id == null || id.isEmpty) ? 'template' : id;
    switch (mode) {
      case IptcApplyMode.none:
        return 'Off';
      case IptcApplyMode.onImport:
        return 'On load · $label';
      case IptcApplyMode.onSave:
        return 'On save · $label';
      case IptcApplyMode.onFtp:
        return 'On FTP · $label';
      case IptcApplyMode.onSaveAndFtp:
        return 'On save & FTP · $label';
    }
  }

  Future<void> _loadCaptionStyles() async {
    setState(() => _loadingStyles = true);
    try {
      final prefs = _prefs ?? await PreferencesService.getInstance();
      final catalog = await CaptionStyleCatalog.load(prefs, sport: _sport);
      var template = await prefs.getCaptionTemplate();
      final nbae = await prefs.getGettyNoteIsNbae();
      // Each sport can have its own published structure. The working template
      // may still be the previous sport until saveCurrentSport finishes.
      if (_sportChosen && !template.isUserAuthoredCaptionStyle) {
        final admin = AppDefaultsFirestoreService.mergedCaptionWireDefaults(
          sport: _sport!,
        )[template.wireStyle];
        if (admin != null) {
          template = admin.copyWith(
            wireStyle: template.wireStyle,
            includeTimingPhrase: template.includeTimingPhrase,
            showKeywordsField: template.showKeywordsField,
            showPersonalityField: template.showPersonalityField,
          );
        }
      }
      final sportAware = template;
      if (!mounted) return;
      setState(() {
        _styleCatalog = catalog;
        _captionTemplate = sportAware;
        _selectedStyleToken = catalog.activeToken;
        _gettyNoteIsNbae = nbae;
        _loadingStyles = false;
      });
      // Styles may finish after teams unlock — open IPTC once the Caption box
      // is available and this wire's caption fields are still missing.
      if (_postTeamsUnlocked) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_maybeOpenIptcAfterWirePick());
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingStyles = false;
        _error = 'Could not load caption styles: $e';
      });
    }
  }

  Future<void> _selectSport(
    String sport, {
    bool persist = true,
    bool restoreTeams = false,
  }) async {
    final gen = ++_sportSelectGen;
    if (!mounted) return;
    setState(() {
      _sport = sport;
      _error = null;
      _loadingTeams = true;
      _teams = const [];
      _homeTeam = null;
      _awayTeam = null;
      _homeRoster = null;
      _awayRoster = null;
      _usingCustomRosters = false;
      _homeWearsDark = defaultHomeWearsDark(sport);
    });
    try {
      _api.setSport(sport);
      if (persist) {
        unawaited(() async {
          try {
            await _prefs?.saveCurrentSport(sport);
          } catch (e) {
            debugPrint('saveCurrentSport failed: $e');
          }
        }());
      }
      if (!mounted || gen != _sportSelectGen) return;
      await VerbAdminChoice.offer(
        context: context,
        sport: sport,
        stillCurrent: () => mounted && gen == _sportSelectGen,
      );
      if (!mounted || gen != _sportSelectGen) return;
      await _loadFavorites(sport);
      await _loadTeams(restoreLastTeams: restoreTeams);
      await _loadCaptionStyles();
      // Each sport has its own IPTC template: show this sport's.
      if (mounted && gen == _sportSelectGen) {
        unawaited(_refreshIptcCaptionWarning());
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingTeams = false;
        _offline = true;
        _teams = _fallbackTeams(sport);
        _error = 'Could not load teams — using offline list.';
      });
    }
  }

  Future<void> _loadFavorites(String sport) async {
    final favs = await _prefs?.getFavoriteTeams(sport: sport) ?? <String>{};
    String? home;
    String? away;
    final names = <String>{};
    for (final t in favs) {
      final raw = t.trim();
      if (raw.isEmpty) continue;
      if (raw.startsWith('HOME:')) {
        home = raw.substring(5).trim();
        if (home.isNotEmpty) names.add(home);
      } else if (raw.startsWith('AWAY:')) {
        away = raw.substring(5).trim();
        if (away.isNotEmpty) names.add(away);
      } else {
        names.add(raw);
        home ??= raw;
        if (away == null && raw != home) away = raw;
      }
    }
    _favoriteHome = home?.isEmpty == true ? null : home;
    _favoriteAway = away?.isEmpty == true ? null : away;
    _favoriteTeamNamesRaw = names;
  }

  Future<void> _loadTeams({bool restoreLastTeams = false}) async {
    if (!_sportChosen) return;
    setState(() {
      _loadingTeams = true;
      _error = null;
    });
    try {
      final teams = await _api.fetchTeams();
      if (!mounted) return;
      final names = teams.map((t) => t.name).toSet().toList()..sort();
      await _applyTeamList(
        names,
        offline: false,
        restoreLastTeams: restoreLastTeams,
      );
    } catch (e) {
      if (!mounted) return;
      await _applyTeamList(
        _fallbackTeams(_sport!),
        offline: true,
        restoreLastTeams: restoreLastTeams,
        error: 'Teams loaded offline — check network to refresh.',
      );
    }
  }

  Future<void> _applyTeamList(
    List<String> names, {
    required bool offline,
    bool restoreLastTeams = false,
    String? error,
  }) async {
    // Resolve saved favorites onto the live team list (Tank01 / API names
    // can differ slightly from what was stored).
    final resolvedFavs = <String>{};
    for (final fav in _favoriteTeamNames) {
      final resolved = _resolveFavoriteToTeam(fav, names);
      if (resolved != null) resolvedFavs.add(resolved);
    }
    _favoriteTeamNamesRaw = resolvedFavs;
    final resolvedHome = _favoriteHome == null
        ? null
        : _resolveFavoriteToTeam(_favoriteHome!, names);
    final resolvedAway = _favoriteAway == null
        ? null
        : _resolveFavoriteToTeam(_favoriteAway!, names);
    _favoriteHome = resolvedHome;
    _favoriteAway = resolvedAway != null && resolvedAway != resolvedHome
        ? resolvedAway
        : null;

    String? home;
    String? away;

    if (_favoriteHome != null) {
      home = _favoriteHome;
    }
    if (_favoriteAway != null && _favoriteAway != home) {
      away = _favoriteAway;
    }

    // Only restore the previous matchup when asked. Otherwise leave blank sides
    // empty so a launch without favorites starts with no teams selected.
    if (restoreLastTeams) {
      final last = await _prefs?.getStartupLastTeams(sport: _sport!) ??
          const MapEntry(null, null);
      if (home == null &&
          last.key != null &&
          names.contains(last.key) &&
          last.key != away) {
        home = last.key;
      }
      if (away == null &&
          last.value != null &&
          names.contains(last.value) &&
          last.value != home) {
        away = last.value;
      }
    }

    if (home != null && home == away) {
      away = null;
    }

    if (!mounted) return;
    final wasUnlocked = _postTeamsUnlocked;
    setState(() {
      _offline = offline;
      _teams = names;
      _loadingTeams = false;
      _homeTeam = home;
      _awayTeam = away;
      _error = error;
      _captionPreviewPlayers = const [];
      if (!_postTeamsUnlocked) _iptcOpenedForStyleToken = null;
    });
    unawaited(_refreshCaptionPreviewPlayers());
    _onCaptionStepUnlocked(wasUnlocked: wasUnlocked);
    _maybePrefillTeamsFromHeadline();
  }

  /// Desktop: "Florida Panthers v Toronto Maple Leafs" in the photos'
  /// headline picks away and home when both are still blank.
  void _maybePrefillTeamsFromHeadline() {
    if (!_folderFirst || _teams.isEmpty) return;
    if (_awayFilled && _homeFilled) return;
    String? headline;
    _iptcValuesFromFiles.forEach((k, v) {
      if (headline == null && k.toLowerCase() == 'headline') headline = v;
    });
    final teams = teamsFromHeadline(headline ?? '', _teams);
    if (teams == null) return;
    // A favorite may already fill one side; only fill in if it agrees.
    if (_awayFilled && _awayTeam != teams.$1) return;
    if (_homeFilled && _homeTeam != teams.$2) return;
    if (!_awayFilled) _setAwayTeam(teams.$1);
    if (!_homeFilled) _setHomeTeam(teams.$2);
    setState(() => _teamsFromHeadline = true);
  }

  Future<void> _setFolder(String path) async {
    final files = await _imageFilesInFolder(path);
    // Prefer EXIF from a photo in the folder; empty folder → today.
    DateTime previewDate = DateTime.now();
    var fromFolderPhoto = false;
    if (files.isNotEmpty) {
      final fromFolder = await FileRenameDialog.previewDateFromFolder(path);
      if (fromFolder != null) {
        previewDate = fromFolder;
        fromFolderPhoto = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _folderPath = path;
      _imageCount = files.length;
      _previewPhotoDate = previewDate;
      _previewDateFromFolder = fromFolderPhoto;
      _pickingFolder = false;
      _folderDragOver = false;
      // New folder → let the IPTC checker pick Apply / Fill / Already in files.
      _iptcSourceManual = false;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_images_folder', path);
    } catch (_) {}
    if (files.isEmpty && _folderFirst) {
      // Desktop: the IPTC switch on the card shows the choice; default to
      // keeping each photo's IPTC and filling blanks from the template.
      if (!_iptcSourceManual) {
        await _setIptcSource(_IptcSourceMode.fill, markManual: false);
      } else {
        await _refreshIptcCaptionWarning();
      }
    } else if (files.isEmpty) {
      await _promptEmptyFolderIptcPlan();
    } else {
      await _refreshIptcCaptionWarning(autoSelectSource: true);
    }
  }

  static String _exifDateTimeOriginal(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}:${two(dt.month)}:${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  /// Provenance line for the New Session caption preview.
  String? get _captionPreviewSourceNote {
    final bits = <String>[];
    if (_folderChosen) {
      bits.add(
        _previewDateFromFolder
            ? 'Date from folder photo'
            : 'Date is today (no photos in folder)',
      );
    }
    if (_captionPreviewPlayers.isNotEmpty) {
      if (_homeFilled && _awayFilled) {
        bits.add('Players from $_homeTeam / $_awayTeam rosters');
      } else {
        bits.add(
          'Players from ${(_homeFilled ? _homeTeam : _awayTeam)!} roster',
        );
      }
    } else if (_homeFilled || _awayFilled) {
      bits.add('Loading team roster…');
    }
    final home = _homeFilled ? _homeTeam : (_awayFilled ? _awayTeam : null);
    if (home != null && teamHomePlace(home) != null) {
      bits.add('Location from $home');
    }
    final iptcLocation = IptcTemplateApplyService.lookupValue(
          _iptcPanelForPreview,
          'Location',
        ) ??
        IptcTemplateApplyService.lookupValue(_iptcPanelForPreview, 'Stadium');
    final venue = (iptcLocation ?? _previewHomeVenue ?? '').trim();
    if (venue.isNotEmpty) {
      bits.add('Location: $venue');
    }
    if (bits.isEmpty) return null;
    return bits.join(' · ');
  }

  /// Getty family auto-picks USA vs International from [game] territory.
  /// Saved / custom styles are left unchanged.
  CaptionTemplate? _captionTemplateForGame(GameInfo game) {
    final active = _captionTemplate;
    if (active == null) return null;
    final catalog = _styleCatalog;
    final token = _selectedStyleToken ?? catalog?.activeToken;
    if (catalog == null || token == null) return active;
    return catalog.resolveGettyForGame(
      active: active,
      game: game,
      activeToken: token,
    );
  }

  /// Sample [GameInfo] for caption style preview / layout editor.
  /// City/state from the selected home team; Location from IPTC when set,
  /// otherwise the league API stadium for home.
  GameInfo _buildPreviewGameInfo() {
    final date = _previewPhotoDate;
    final fromPanel =
        IptcTemplateApplyService.gameInfoFromPanelValues(_iptcPanelForPreview);
    final iptcLocation = fromPanel.venue.trim();
    var info = GameInfo(
      gameDate: date,
      photographerName: fromPanel.photographerName.trim().isNotEmpty
          ? fromPanel.photographerName
          : CurrentUserService.displayNameOrPlaceholder(),
      agencyName: fromPanel.agencyName,
      iptcMetadata: {
        'DateTimeOriginal': _exifDateTimeOriginal(date),
        ...fromPanel.iptcMetadata,
      },
    );
    final home = _homeFilled ? _homeTeam : (_awayFilled ? _awayTeam : null);
    if (home != null) {
      final place = teamHomePlace(home);
      if (place != null) {
        info = place.applyTo(info);
      }
    }
    // Prefer IPTC City / Province when the template or folder has them.
    // Country only overrides a known home-team place when it came from the
    // photos or the user typed it — template defaults like "United States"
    // must not pin Getty USA for Toronto / Montreal / etc.
    final countryFromFiles = _iptcKeysFoundInFiles.contains('Country') ||
        _iptcKeysFoundInFiles.contains('Country Code');
    final countryTyped = _iptcTemplateTypedKeys.contains('Country') ||
        _iptcTemplateTypedKeys.contains('Country Code');
    final preferIptcCountry = countryFromFiles || countryTyped;
    if (fromPanel.city.trim().isNotEmpty ||
        fromPanel.region.trim().isNotEmpty ||
        fromPanel.country.trim().isNotEmpty) {
      info = info.copyWith(
        city: fromPanel.city.trim().isNotEmpty ? fromPanel.city : info.city,
        region:
            fromPanel.region.trim().isNotEmpty ? fromPanel.region : info.region,
        country: fromPanel.country.trim().isNotEmpty &&
                (preferIptcCountry || info.country.trim().isEmpty)
            ? fromPanel.country
            : info.country,
        countryCode: fromPanel.countryCode.trim().isNotEmpty &&
                (preferIptcCountry || info.countryCode.trim().isEmpty)
            ? fromPanel.countryCode
            : info.countryCode,
      );
    }
    final apiVenue = (_previewHomeVenue ?? '').trim();
    final venue = iptcLocation.isNotEmpty ? iptcLocation : apiVenue;
    if (venue.isNotEmpty) {
      info = info.copyWith(
        venue: venue,
        iptcMetadata: iptcLocation.isNotEmpty
            ? CaptionFormulaRenderer.iptcLocationMetadata(
                iptcLocation,
                info.iptcMetadata,
              )
            : info.iptcMetadata,
      );
    }
    return info;
  }

  Future<List<String>> _imageFilesInFolder(String dirPath) async {
    try {
      final out = <String>[];
      await for (final entity in Directory(dirPath).list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.') || name.startsWith('._')) continue;
        final lower = name.toLowerCase();
        if (lower.startsWith('tmp.') || lower.endsWith('.tmp')) continue;
        if (_imageExtensions.contains(p.extension(lower))) {
          out.add(entity.path);
        }
      }
      out.sort();
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _pickFolder({bool pinMobile = false}) async {
    setState(() => _pickingFolder = true);
    try {
      String? last;
      try {
        final prefs = await SharedPreferences.getInstance();
        last = prefs.getString('last_images_folder');
      } catch (_) {}
      String? initial = last;
      if (FloFileStorage.isMobilePlatform) {
        final games = await FloFileStorage.ensureGamesRoot();
        if (initial == null ||
            initial.isEmpty ||
            !Directory(initial).existsSync()) {
          initial = games;
        }
      }
      final result = await NativeFilePicker.pickDirectory(
        initialDirectory: initial,
      );
      if (result == null) {
        if (mounted) setState(() => _pickingFolder = false);
        return;
      }
      if (FloFileStorage.isMobilePlatform && pinMobile) {
        _mobileFolderPinned = true;
      }
      await _setFolder(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pickingFolder = false;
        _error = 'Could not open folder: $e';
      });
    }
  }

  /// Mobile: open previous FloFile game folders (available from New Session start).
  Future<void> _openMobilePreviousGames() async {
    if (_pickingFolder) return;
    final result = await showMobilePastFoldersSheet(
      context: context,
      selectedPath: _folderPath,
    );
    if (!mounted || result == null) return;

    switch (result.action) {
      case MobilePastFoldersAction.browse:
        await _pickFolder(pinMobile: true);
        return;
      case MobilePastFoldersAction.open:
        final path = result.folderPath?.trim() ?? '';
        if (path.isEmpty) return;
        await _applyPreviousGameFolder(path);
        return;
      case MobilePastFoldersAction.deleted:
        final current = _folderPath;
        if (current != null && result.deletedPaths.contains(current)) {
          setState(() {
            _folderPath = null;
            _imageCount = 0;
            _mobileFolderPinned = false;
            _previewPhotoDate = DateTime.now();
            _previewDateFromFolder = false;
          });
        }
        return;
    }
  }

  /// Open a past FloFile game folder and fill league / away / home from its name.
  Future<void> _applyPreviousGameFolder(String path) async {
    setState(() {
      _mobileFolderPinned = true;
      _pickingFolder = true;
    });
    await _setFolder(path);
    if (!mounted) return;

    final parsed = FloFileStorage.parseGameFolderName(p.basename(path));
    final homeRaw = parsed.homeTeam?.trim();
    final awayRaw = parsed.awayTeam?.trim();
    if ((homeRaw == null || homeRaw.isEmpty) &&
        (awayRaw == null || awayRaw.isEmpty)) {
      return;
    }

    final sport = _inferSportForMatchup(home: homeRaw, away: awayRaw);
    if (sport != null) {
      if (_sport != sport) {
        await _selectSport(sport, persist: true, restoreTeams: false);
      } else if (_teams.isEmpty && !_loadingTeams) {
        await _loadTeams(restoreLastTeams: false);
      }
    } else if (_sportChosen && _teams.isEmpty && !_loadingTeams) {
      await _loadTeams(restoreLastTeams: false);
    }
    if (!mounted) return;
    if (_teams.isEmpty) return;

    final home = homeRaw == null || homeRaw.isEmpty
        ? null
        : _resolveFavoriteToTeam(homeRaw, _teams);
    final away = awayRaw == null || awayRaw.isEmpty
        ? null
        : _resolveFavoriteToTeam(awayRaw, _teams);

    // Set away then home so both sides land without clearing each other.
    if (away != null) _setAwayTeam(away);
    if (home != null && home != away) _setHomeTeam(home);
  }

  /// Prefer a sport where both folder team names resolve; keep current if it fits.
  String? _inferSportForMatchup({String? home, String? away}) {
    bool matches(String sport) {
      final teams = _fallbackTeams(sport);
      final homeOk = home == null ||
          home.isEmpty ||
          _resolveFavoriteToTeam(home, teams) != null;
      final awayOk = away == null ||
          away.isEmpty ||
          _resolveFavoriteToTeam(away, teams) != null;
      final anyTeam = (home != null && home.isNotEmpty) ||
          (away != null && away.isNotEmpty);
      return anyTeam && homeOk && awayOk;
    }

    if (_sportChosen && matches(_sport!)) return _sport;
    for (final sport in _sports) {
      if (matches(sport)) return sport;
    }
    return _sport;
  }

  /// Mobile New Session: put photos in `FloFile/games/YYYY-MM-DD Home vs Away`
  /// once both teams are chosen. Reuses the folder if it already exists.
  /// Change folder still opens the picker for a custom path.
  Future<void> _ensureMobileGameFolder() async {
    if (!FloFileStorage.isMobilePlatform) return;
    if (_pickingFolder) return;
    if (_mobileFolderPinned) return;
    if (!_bothTeamsChosen) return;
    try {
      if (_folderChosen) {
        final current = _folderPath!;
        final managedRoot = await FloFileStorage.isFloFileManagedRoot(current);
        final underGames = await FloFileStorage.isUnderGames(current);
        // Leave a user-picked path outside FloFile/games alone.
        if (!managedRoot && !underGames) return;
      }

      final path = await FloFileStorage.ensureGameFolder(
        date: _previewPhotoDate,
        homeTeam: _homeTeam!,
        awayTeam: _awayTeam!,
      );
      if (!mounted) return;
      if (_folderPath == path) return;
      await _setFolder(path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not create game folder: $e');
    }
  }

  void _onFolderDropped(DropDoneDetails detail) {
    if (detail.files.isEmpty) return;
    final first = detail.files.first.path;
    if (first.isEmpty) return;
    final entity = FileSystemEntity.typeSync(first);
    final folder =
        entity == FileSystemEntityType.directory ? first : p.dirname(first);
    unawaited(_setFolder(folder));
  }

  Future<void> _toggleFavoriteTeam(
    String team, {
    required bool isHome,
  }) async {
    if (_sport == null || _prefs == null) return;
    final favs = await _prefs!.getFavoriteTeams(sport: _sport!);
    final prefix = isHome ? 'HOME:' : 'AWAY:';
    final currently = isHome ? _favoriteHome == team : _favoriteAway == team;
    // Drop this side’s tagged entry and any plain duplicate of [team].
    favs.removeWhere(
      (e) =>
          e.startsWith(prefix) ||
          e.trim() == team ||
          e.trim().toLowerCase() == team.toLowerCase(),
    );
    if (!currently) {
      favs.add('$prefix$team');
      if (isHome) {
        _favoriteHome = team;
      } else {
        _favoriteAway = team;
      }
      _favoriteTeamNamesRaw = {..._favoriteTeamNamesRaw, team};
    } else {
      if (isHome) {
        _favoriteHome = null;
      } else {
        _favoriteAway = null;
      }
      _favoriteTeamNamesRaw = {
        for (final n in _favoriteTeamNamesRaw)
          if (n != team) n,
      };
      if (_favoriteHome != null) _favoriteTeamNamesRaw.add(_favoriteHome!);
      if (_favoriteAway != null) _favoriteTeamNamesRaw.add(_favoriteAway!);
    }
    await _prefs!.saveFavoriteTeams(favs, sport: _sport!);
    if (mounted) setState(() {});
  }

  Future<void> _setUseOfficialLeagueApis(bool enabled) async {
    await _prefs?.saveUseOfficialLeagueApis(enabled);
    if (!mounted) return;
    setState(() => _useOfficialLeagueApis = enabled);
  }

  Future<void> _setWriteIptc(bool enabled) async {
    if (enabled == _writeIptc) return;
    if (!enabled) {
      await _prefs?.saveIptcApplyMode(IptcApplyMode.none);
      if (!mounted) return;
      setState(() {
        _iptcMode = IptcApplyMode.none;
        _iptcStatus = 'Off';
      });
      await _refreshIptcCaptionWarning();
      return;
    }

    final summary = await showCaptionV2IptcDialog(
      context,
      folderPath: _folderPath,
      enableWriting: true,
      populateFromFolder: _folderChosen,
      captionTemplate: _captionTemplate,
    );
    if (!mounted) return;
    if (summary == null || summary.mode == IptcApplyMode.none) {
      await _prefs?.saveIptcApplyMode(IptcApplyMode.none);
      if (!mounted) return;
      setState(() {
        _iptcMode = IptcApplyMode.none;
        _iptcStatus = 'Off';
      });
      await _refreshIptcCaptionWarning();
      return;
    }
    await _prefs?.saveIptcApplyMode(summary.mode);
    if (!mounted) return;
    setState(() {
      _iptcMode = summary.mode;
      _iptcStatus = summary.statusLine;
    });
    await _refreshIptcCaptionWarning();
  }

  /// Startup strip toggle: write the IPTC template when the session opens.
  Future<void> _setApplyIptcOnIngest(bool enabled) async {
    if (enabled == _iptcMode.appliesOnLoad) return;
    await _setIptcSource(
      enabled
          ? (_iptcFillGapsOnly ? _IptcSourceMode.fill : _IptcSourceMode.apply)
          : _IptcSourceMode.files,
    );
  }

  /// IPTC is handled outside FloFile — do not write or block on missing fields.
  Future<void> _setIptcAppliedElsewhere(bool enabled) async {
    if (enabled == _iptcAppliedElsewhere) return;
    await _setIptcSource(
      enabled ? _IptcSourceMode.files : _IptcSourceMode.apply,
    );
  }

  /// Maps the 3-way IPTC source control onto apply-mode + fill-gaps + elsewhere.
  Future<void> _setIptcSource(
    _IptcSourceMode source, {
    bool refresh = true,
    bool markManual = true,
  }) async {
    if (markManual) _iptcSourceManual = true;
    if (source == _iptcSource &&
        (source != _IptcSourceMode.apply || _writeIptc) &&
        (source != _IptcSourceMode.fill || (_writeIptc && _iptcFillGapsOnly))) {
      // Allow re-selecting Apply/Fill when write is still off (fresh visit).
      if (source == _IptcSourceMode.files || _writeIptc) return;
    }
    switch (source) {
      case _IptcSourceMode.apply:
        await _prefs?.saveIptcApplyMode(IptcApplyMode.onImport);
        await _prefs?.saveIptcAppliedElsewhere(false);
        await _prefs?.saveIptcFillGapsOnly(false);
        if (!mounted) return;
        setState(() {
          _iptcMode = IptcApplyMode.onImport;
          _iptcAppliedElsewhere = false;
          _iptcFillGapsOnly = false;
          _iptcStatus = 'On load';
          _recomputeMissingIptcWarnings();
        });
      case _IptcSourceMode.fill:
        await _prefs?.saveIptcApplyMode(IptcApplyMode.onImport);
        await _prefs?.saveIptcAppliedElsewhere(false);
        await _prefs?.saveIptcFillGapsOnly(true);
        if (!mounted) return;
        setState(() {
          _iptcMode = IptcApplyMode.onImport;
          _iptcAppliedElsewhere = false;
          _iptcFillGapsOnly = true;
          _iptcStatus = 'Fill gaps';
          _recomputeMissingIptcWarnings();
        });
      case _IptcSourceMode.files:
        await _prefs?.saveIptcApplyMode(IptcApplyMode.none);
        await _prefs?.saveIptcAppliedElsewhere(true);
        await _prefs?.saveIptcFillGapsOnly(false);
        if (!mounted) return;
        setState(() {
          _iptcMode = IptcApplyMode.none;
          _iptcAppliedElsewhere = true;
          _iptcFillGapsOnly = false;
          _iptcStatus = 'Elsewhere';
          _recomputeMissingIptcWarnings();
        });
    }
    if (refresh) await _refreshIptcCaptionWarning();
  }

  /// Folder scan → recommended IPTC source for New Session load-in.
  ///
  /// Any IPTC already on files → Use Existing (show missing; typing → Fill).
  /// Nothing on the files → Apply my template.
  _IptcSourceMode _recommendIptcSourceFromScan({
    required Map<String, String> fromFiles,
  }) {
    final hasAny = fromFiles.values.any((v) {
      final trimmed = v.trim();
      return trimmed.isNotEmpty &&
          !IptcTemplateApplyService.isInAppGeneratedPlaceholder(trimmed);
    });
    if (!hasAny) return _IptcSourceMode.apply;
    return _IptcSourceMode.files;
  }

  /// Empty edit folder: ask which of the three IPTC sources to use.
  Future<void> _promptEmptyFolderIptcPlan() async {
    if (!mounted) return;
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final choice = await showDialog<_IptcSourceMode>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        final screenW = MediaQuery.sizeOf(ctx).width;
        final dialogW = math.min(440.0, screenW * 0.92);
        Widget option({
          required _IptcSourceMode mode,
          required String label,
          required bool primary,
        }) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedGreyButton(
                label: label,
                fontSize: 11,
                isPrimary: primary,
                onPressed: () => Navigator.pop(ctx, mode),
              ),
            ),
          );
        }

        return AppDialogFfStyle(
          enabled: true,
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: 280, maxWidth: dialogW),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
                    border: Border.all(color: tokens.divider),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                          decoration: BoxDecoration(
                            color: tokens.bg,
                            border: Border(
                              bottom: BorderSide(color: tokens.divider),
                            ),
                          ),
                          child: Text(
                            'No images yet',
                            style: tokens.labelStyle.copyWith(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                          child: Text(
                            'This folder has no images yet. How should IPTC be '
                            'handled when photos arrive?',
                            style: tokens.bodyStyle.copyWith(
                              fontSize: 13,
                              height: 1.4,
                              color: tokens.text.withValues(alpha: 0.88),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              option(
                                mode: _IptcSourceMode.apply,
                                label: 'Apply IPTC Template',
                                primary: true,
                              ),
                              option(
                                mode: _IptcSourceMode.fill,
                                label: 'Fill Partial Gaps in IPTC',
                                primary: false,
                              ),
                              option(
                                mode: _IptcSourceMode.files,
                                label: 'Use Existing IPTC in Files',
                                primary: false,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    await _setIptcSource(
      choice ?? _IptcSourceMode.files,
      refresh: false,
      markManual: false,
    );
    await _refreshIptcCaptionWarning();
  }

  void _showSetupStep(int step, {String? focus}) {
    setState(() {
      _setupStep = step;
      _setupFocusTarget = step == 1 ? focus : null;
    });
    if (step == 1 && focus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (focus) {
          case 'away':
            _awayFocus.requestFocus();
          case 'home':
            _homeFocus.requestFocus();
          default:
            _rootFocus.requestFocus();
        }
      });
    }
  }

  Future<void> _openCaptionTemplateStep() async {
    if (!_canOpenCaptionTemplate || _setupStep != 1) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (!mounted || _setupStep != 1) return;
    // Fresh visit leaves write off — sync the visible Apply/Fill choice on.
    if (!_iptcAppliedElsewhere && !_writeIptc) {
      await _setIptcSource(
        _iptcFillGapsOnly ? _IptcSourceMode.fill : _IptcSourceMode.apply,
      );
      if (!mounted || _setupStep != 1) return;
    }
    _showSetupStep(2);
  }

  void _toggleCaptionTemplateStep() {
    if (_setupStep == 2) {
      _showSetupStep(1);
      return;
    }
    unawaited(_openCaptionTemplateStep());
  }

  Future<void> _goTimeFromSetup() async {
    if (!_canGo) return;
    // Sync visible IPTC mode before starting from step 1.
    if (!_iptcAppliedElsewhere && !_writeIptc) {
      await _setIptcSource(
        _iptcFillGapsOnly ? _IptcSourceMode.fill : _IptcSourceMode.apply,
      );
      if (!mounted) return;
    }
    // Flush inline template edits so apply-on-import sees the latest values
    // (keystroke persists are async and can lag behind Go time).
    if (_writeIptc) {
      await _persistInlineIptcTemplate();
      if (!mounted) return;
    }
    await _goTime();
  }

  List<(String, String)> get _wireStepOptions {
    final catalog = _styleCatalog;
    if (catalog != null) {
      final fromCatalog = <(String, String)>[
        for (final option in catalog.options)
          if (CaptionStyleCatalog.isCoreWireToken(option.token))
            (option.token, option.label),
      ];
      if (fromCatalog.isNotEmpty) return fromCatalog;
    }
    return const [
      (CaptionStyleCatalog.tokGetty, 'Getty'),
      (CaptionStyleCatalog.tokImagn, 'Imagn'),
      (CaptionStyleCatalog.tokAp, 'AP'),
      (CaptionStyleCatalog.tokCp, 'CP'),
    ];
  }

  String get _selectedWireLabel {
    final token = _selectedStyleToken;
    if (token == null) return 'Wire';
    final catalog = _styleCatalog;
    if (catalog != null) return catalog.labelFor(token);
    for (final option in _wireStepOptions) {
      if (option.$1 == token) return option.$2;
    }
    return 'Wire';
  }

  Future<void> _refreshIptcCaptionWarning({
    bool autoSelectSource = false,
  }) async {
    final prefs = _prefs;
    final gen = ++_iptcScanGen;
    final folder = _folderPath?.trim() ?? '';
    if (prefs == null || folder.isEmpty) {
      if (!mounted || gen != _iptcScanGen) return;
      setState(() {
        _missingCaptionIptc = const [];
        _missingFilingIptc = const [];
        _iptcScanWithCityDate = 0;
        _iptcScanTotal = 0;
        _iptcValuesFromFiles = const {};
        _iptcValuesFromTemplate = const {};
        _iptcTemplateTypedKeys = {};
        _iptcKeysFoundInFiles = const {};
        _scanningIptc = false;
      });
      return;
    }

    if (mounted) {
      setState(() => _scanningIptc = true);
    }

    try {
      await AppDefaultsFirestoreService.fetchAndCacheAppDefaults();
      final hidden = await prefs.getHiddenIptcTemplateIds();
      final visible = await AppDefaultsFirestoreService.getVisibleIptcTemplates(
        hiddenIds: hidden,
      );
      final selectedId = await prefs.getSelectedIptcTemplateId() ?? 'getty';
      final captionTemplate = _captionTemplate ?? CaptionTemplate.getty();
      var wire = captionTemplate.wireStyle == WireStyle.custom
          ? WireStyle.getty
          : captionTemplate.wireStyle;
      for (final t in visible) {
        if (t.id == selectedId) {
          // Prefer the active caption style’s wire; fall back to template id.
          if (captionTemplate.wireStyle == WireStyle.custom) {
            wire = t.wireStyle;
          }
          break;
        }
      }
      if (visible.isEmpty) {
        for (final w in WireStyle.values) {
          if (AppDefaultsFirestoreService.templateIdForWire(w) == selectedId) {
            if (captionTemplate.wireStyle == WireStyle.custom) {
              wire = w;
            }
            break;
          }
        }
      }

      // 1) Scan images from the chosen folder (sample for template gaps;
      //    full folder for city+date coverage when reading from files).
      final files = await _imageFilesInFolder(folder);
      if (gen != _iptcScanGen) return;
      final rawFromFiles = <String, String>{};
      var withCityDate = 0;
      var withCityDateRaw = 0;
      if (files.isNotEmpty) {
        // Cap the coverage scan so huge folders stay responsive.
        final coverage = files.length <= 80 ? files : files.take(80).toList();
        var batch = await IptcTemplateImportService.readMetadataBatch(coverage);
        if (gen != _iptcScanGen) return;
        // Fallback: big batches can fail; read a small sample one-by-one.
        if (batch.isEmpty) {
          final sample = files.take(8).toList();
          batch = await IptcTemplateImportService.readMetadataBatch(sample);
          if (gen != _iptcScanGen) return;
          if (batch.isEmpty) {
            for (final path in sample) {
              final meta = await IptcTemplateImportService.readMetadata(path);
              if (meta != null) batch[path] = meta;
            }
            if (gen != _iptcScanGen) return;
          }
        }
        // Union filled fields from every unique metadata map (path aliases can
        // duplicate the same map under several keys).
        final seenMeta = <int>{};
        for (final meta in batch.values) {
          if (!seenMeta.add(identityHashCode(meta))) continue;
          final panel = IptcTemplateImportService.panelValuesFromExiftool(meta);
          panel.forEach((k, v) {
            final trimmed = v.trim();
            if (trimmed.isEmpty) return;
            if (IptcTemplateApplyService.isInAppGeneratedPlaceholder(trimmed)) {
              return;
            }
            rawFromFiles.putIfAbsent(k, () => trimmed);
          });
        }
        for (final path in coverage) {
          final meta = batch[path] ??
              batch[p.normalize(path)] ??
              batch[p.normalize(File(path).absolute.path)];
          if (meta == null) continue;
          final panel = IptcTemplateImportService.panelValuesFromExiftool(meta);
          final city = (panel['City'] ?? '').trim();
          final date = (panel['Date'] ?? panel['Time and Date'] ?? '').trim();
          if (city.isNotEmpty && date.isNotEmpty) withCityDateRaw++;
        }
        withCityDate = withCityDateRaw;
        // Scale the sample count up when we only scanned a subset.
        if (coverage.length < files.length && coverage.isNotEmpty) {
          withCityDate =
              ((withCityDateRaw / coverage.length) * files.length).round();
        }
      }
      // Normalize to wire panel keys so the IPTC builder can show them.
      final fromFiles =
          IptcTemplateApplyService.panelValuesFromImportedTemplate(
        rawFromFiles,
        wire,
      );
      rawFromFiles.forEach((k, v) {
        final trimmed = v.trim();
        if (trimmed.isEmpty) return;
        if (IptcTemplateApplyService.toPresetKey(k) == 'Caption' ||
            k == 'Caption') {
          return;
        }
        fromFiles.putIfAbsent(k, () => trimmed);
      });
      fromFiles.removeWhere(
        (k, _) =>
            IptcTemplateApplyService.toPresetKey(k) == 'Caption' ||
            k == 'Caption',
      );

      // Load-in checker: pick Already in files / Fill gaps / Apply template.
      if (autoSelectSource &&
          !_iptcSourceManual &&
          files.isNotEmpty &&
          gen == _iptcScanGen) {
        final recommended = _recommendIptcSourceFromScan(
          fromFiles: fromFiles,
        );
        await _setIptcSource(
          recommended,
          refresh: false,
          markManual: false,
        );
        if (!mounted || gen != _iptcScanGen) return;
      }

      // 2) Selected IPTC template fills gaps for structure/caption preview.
      // Write-IPTC warnings only count the template when writing is enabled.
      var preset = await prefs.getIptcWirePreset(wire, sport: _sport);
      if (preset.isEmpty) {
        for (final t in visible) {
          if (t.wireStyle == wire && t.preset.isNotEmpty) {
            preset = t.preset;
            break;
          }
        }
      }
      final templatePanel =
          IptcTemplateApplyService.denormalizeForPanel(preset);
      if (!mounted || gen != _iptcScanGen) return;
      final foundKeys = <String>{};
      for (final key in fromFiles.keys) {
        if (key == 'Caption' || key == 'Personality') continue;
        foundKeys.add(key);
      }
      if (!mounted || gen != _iptcScanGen) return;
      setState(() {
        _iptcValuesFromFiles = Map<String, String>.from(fromFiles);
        _iptcValuesFromTemplate = Map<String, String>.from(templatePanel);
        _iptcTemplateTypedKeys = {};
        _iptcKeysFoundInFiles = foundKeys;
        // Caption example + warnings use the same map shown / written.
        _iptcPanelForPreview =
            Map<String, String>.from(_inlineIptcDisplayValues);
        _iptcInlineRevision++;
        _scanningIptc = false;
      });
      _maybePrefillTeamsFromHeadline();
      final effective = _writeIptc
          ? _iptcPanelForPreview
          : Map<String, String>.from(fromFiles);
      final game = _buildPreviewGameInfo();
      final missing = CaptionFormulaRenderer.missingCaptionIptcLabels(
        template: _captionTemplateForGame(game) ?? captionTemplate,
        game: game,
        includeCreator: false,
      );
      final filingMissing =
          IptcTemplateApplyService.missingRequiredLabels(wire, effective)
              .where(
                (label) => !missing.any(
                  (m) => m.toLowerCase() == label.toLowerCase(),
                ),
              )
              .toList();
      if (!mounted || gen != _iptcScanGen) return;
      setState(() {
        _missingCaptionIptc = missing;
        _missingFilingIptc = filingMissing;
        _iptcScanWithCityDate = withCityDate;
        _iptcScanTotal = files.length;
      });
    } catch (_) {
      if (!mounted || gen != _iptcScanGen) return;
      setState(() {
        _missingCaptionIptc = const [];
        _missingFilingIptc = const [];
        _iptcScanWithCityDate = 0;
        _iptcScanTotal = 0;
        _iptcValuesFromFiles = const {};
        _iptcValuesFromTemplate = const {};
        _iptcTemplateTypedKeys = {};
        _iptcKeysFoundInFiles = const {};
        _scanningIptc = false;
      });
    }
  }

  Future<void> _loadFtpProfiles() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final profiles = await prefs.getFtpProfiles();
    final current = await prefs.getCurrentFtpProfile();
    final names = profiles.keys.toList()..sort();
    if (!mounted) return;
    setState(() {
      _ftpProfileNames = names;
      _ftpProfileName =
          current != null && names.contains(current) ? current : null;
    });
  }

  Future<void> _openFtpSettings(BuildContext anchorContext) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            width: 820,
            height: 580,
            decoration: BoxDecoration(
              color: FfTokens.sessionPanel,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: FfTokens.sessionLn),
              boxShadow: [
                BoxShadow(
                  color: ffAdapt(const Color(0x8C000000)),
                  blurRadius: 60,
                  offset: Offset(0, 24),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: FtpSettingsPanel(
              embedded: false,
              onClose: () {
                Navigator.pop(dialogContext);
              },
              onProfilesChanged: () {
                unawaited(_loadFtpProfiles());
              },
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    await _loadFtpProfiles();
    await _refreshFileRenameTemplate();
    final renameOn = await _prefs?.getFileRenamingEnabled();
    if (mounted && renameOn != null && renameOn != _fileRenamingEnabled) {
      setState(() => _fileRenamingEnabled = renameOn);
    }
  }

  Future<void> _setFtpMode(bool enabled) async {
    if (enabled == _ftpModeEnabled) return;
    await _prefs?.saveFtpModeEnabled(enabled);
    if (!mounted) return;
    setState(() => _ftpModeEnabled = enabled);
  }

  Future<void> _refreshFileRenameTemplate() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final current = await prefs.getCurrentFtpProfile();
    final profiles = await prefs.getFtpProfiles();
    final name = current != null && profiles.containsKey(current)
        ? current
        : (profiles.isNotEmpty ? profiles.keys.first : null);
    final template =
        name == null ? '' : (profiles[name]?['renameAs']?.toString() ?? '');
    if (!mounted) return;
    setState(() => _fileRenameTemplate = template.trim());
  }

  Future<void> _setFileRenaming(bool enabled) async {
    if (enabled == _fileRenamingEnabled) return;
    await _prefs?.saveFileRenamingEnabled(enabled);
    if (!mounted) return;
    setState(() => _fileRenamingEnabled = enabled);
  }

  /// Works out what the first photo in the folder would be renamed to,
  /// without using up a sequence number.
  void _maybeRefreshRenameExample() {
    final key = '$_fileRenameTemplate|$_folderPath|$_awayTeam|$_homeTeam';
    if (key == _renameExampleKey) return;
    _renameExampleKey = key;
    unawaited(_refreshRenameExample(key));
  }

  Future<void> _refreshRenameExample(String key) async {
    final pattern = _fileRenameTemplate.trim();
    (String, String)? example;
    try {
      final preview = await FileRenameDialog.previewDataFromFolder(
        _folderPath,
        awayTeam: _awayFilled ? mlbTeamAbbreviation(_awayTeam!) : '',
        homeTeam: _homeFilled ? mlbTeamAbbreviation(_homeTeam!) : '',
      );
      final source = preview?.sourcePath ?? 'IMG_4821.jpg';
      final template = FtpRenameTemplate.ensureSequenceToken(pattern);
      final seq = NumberSequenceService.instance;
      final prefs = await PreferencesService.getInstance();
      final profiles = await prefs.getFtpProfiles();
      final profileName = await prefs.getCurrentFtpProfile();
      final profile = profileName != null ? profiles[profileName] : null;
      final renamed = ftpTransferFileName(
        source,
        template,
        context: FtpRenameContext(
          sourcePath: source,
          date: preview?.date ?? DateTime.now(),
          awayTeam: preview?.awayTeam ?? '',
          homeTeam: preview?.homeTeam ?? '',
          photographer: preview?.photographer ?? '',
          initials: await prefs.getRenameInitials(),
          sequence: await seq.next(),
          sequenceWidth: await seq.digits(),
          iptc: preview?.iptc ?? const {},
          letterCase: FtpRenameCaseFormats.normalize(
            profile?['renameLetterCase']?.toString(),
          ),
        ),
      );
      if (renamed.trim().isNotEmpty) example = (p.basename(source), renamed);
    } catch (_) {}
    if (!mounted || key != _renameExampleKey) return;
    setState(() => _renameExample = example);
  }

  Future<void> _openFileRename() async {
    final preview = await FileRenameDialog.previewDataFromFolder(
      _folderPath,
      awayTeam: _awayFilled ? mlbTeamAbbreviation(_awayTeam!) : '',
      homeTeam: _homeFilled ? mlbTeamAbbreviation(_homeTeam!) : '',
    );
    if (!mounted) return;
    final saved = await FileRenameDialog.show(
      context,
      preview: preview,
    );
    if (!mounted) return;
    _renameExampleKey = null;
    await _refreshFileRenameTemplate();
    if (saved != null && !_fileRenamingEnabled) {
      await _setFileRenaming(true);
    }
  }

  Future<void> _setFirebarShown(bool shown) async {
    final hidden = !shown;
    if (hidden == _hideFirebar) return;
    await _prefs?.saveHideFirebar(hidden);
    if (!mounted) return;
    setState(() => _hideFirebar = hidden);
  }

  Future<void> _setJerseyOcr(bool enabled) async {
    if (enabled == _jerseyOcrEnabled) return;
    await _prefs?.saveJerseyOcrEnabled(enabled);
    if (!mounted) return;
    setState(() => _jerseyOcrEnabled = enabled);
  }

  Future<void> _setSerialBylines(bool enabled) async {
    if (enabled == _serialBylinesEnabled) return;
    await _prefs?.saveSerialNumberBylines(enabled);
    if (!mounted) return;
    setState(() => _serialBylinesEnabled = enabled);
  }

  Future<void> _openSerialNumbers() async {
    final cameraService = CameraSerialService.instance;
    await cameraService.initialize();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => CameraSerialDialog(
        cameraService: cameraService,
      ),
    );
  }

  Future<void> _openIptc({
    bool populateFromFolder = false,
    bool enableWriting = false,
    String? focusField,
    IptcMissingHighlight? missingHighlight,
  }) async {
    if (_folderFirst) {
      if (enableWriting && _iptcSource == _IptcSourceMode.files) {
        await _setIptcSource(_IptcSourceMode.fill, refresh: false);
      }
      await _openIptcWindow(highlight: missingHighlight);
      return;
    }
    final summary = await showCaptionV2IptcDialog(
      context,
      folderPath: _folderPath,
      enableWriting: enableWriting,
      // Always fill the pad from folder IPTC when a folder is set.
      populateFromFolder: _folderChosen || populateFromFolder,
      captionTemplate: _captionTemplate,
      initialFocusField: focusField,
      initialMissingHighlight: missingHighlight,
    );
    if (!mounted || summary == null) return;
    await _prefs?.saveIptcApplyMode(summary.mode);
    if (summary.mode != IptcApplyMode.none) {
      await _prefs?.saveIptcAppliedElsewhere(false);
    }
    if (!mounted) return;
    setState(() {
      _iptcMode = summary.mode;
      _iptcStatus = summary.statusLine;
      if (summary.mode != IptcApplyMode.none) {
        _iptcAppliedElsewhere = false;
      }
    });
    await _refreshIptcCaptionWarning();
  }

  /// Prefer red caption gaps; otherwise grey filing gaps.
  IptcMissingHighlight? get _preferredMissingHighlight {
    if (_missingCaptionIptc.isNotEmpty) return IptcMissingHighlight.caption;
    if (_missingFilingIptc.isNotEmpty) return IptcMissingHighlight.filing;
    return null;
  }

  /// Recalc missing caption/filing lists from the live inline panel values.
  /// Call inside [setState] after template edits so the note/footer update.
  void _recomputeMissingIptcWarnings() {
    _iptcPanelForPreview = Map<String, String>.from(_inlineIptcDisplayValues);
    final captionTemplate = _captionTemplate;
    if (captionTemplate == null || !_folderChosen) {
      _missingCaptionIptc = const [];
      _missingFilingIptc = const [];
      return;
    }
    final wire = _iptcInlineWire;
    final effective = _iptcPanelForPreview;
    final game = _buildPreviewGameInfo();
    final missing = CaptionFormulaRenderer.missingCaptionIptcLabels(
      template: _captionTemplateForGame(game) ?? captionTemplate,
      game: game,
      includeCreator: false,
    );
    final filingMissing =
        IptcTemplateApplyService.missingRequiredLabels(wire, effective)
            .where(
              (label) => !missing.any(
                (m) => m.toLowerCase() == label.toLowerCase(),
              ),
            )
            .toList();
    _missingCaptionIptc = missing;
    _missingFilingIptc = filingMissing;
  }

  Future<void> _openIptcForMissingFields({
    IptcMissingHighlight? highlight,
  }) async {
    // Opening missing fields from Existing IPTC means the user wants to fill.
    if (_iptcSource == _IptcSourceMode.files) {
      await _setIptcSource(_IptcSourceMode.fill, refresh: false);
    }
    if (!mounted) return;
    await _openIptc(
      populateFromFolder: true,
      enableWriting: true,
      missingHighlight: highlight ?? _preferredMissingHighlight,
    );
  }

  /// Opens IPTC when the Caption style box is reached (or wire changes) and
  /// caption fields are still missing. Folder pick alone must not open the pad.
  Future<void> _maybeOpenIptcAfterWirePick() async {
    if (!_postTeamsUnlocked || !_folderChosen) return;
    if (_iptcAppliedElsewhere) return;
    final token = _selectedStyleToken;
    if (token == null || _captionTemplate == null) return;

    await _refreshIptcCaptionWarning();
    if (!mounted) return;
    if (_missingCaptionIptc.isEmpty) {
      _iptcOpenedForStyleToken = token;
      return;
    }
    // Skip only if we already opened for this wire in this pass (e.g. wire
    // change fired select + onWireChanged together).
    if (_iptcOpenedForStyleToken == token) return;

    _iptcOpenedForStyleToken = token;
    await _openIptc(populateFromFolder: true, enableWriting: true);
    if (!mounted) return;
    await _refreshIptcCaptionWarning();
    // Still missing after dismiss → allow another open on the next wire tap.
    if (!_captionIptcReady) _iptcOpenedForStyleToken = null;
  }

  /// Caption style box unlocked / teams changed — keep the game folder in sync.
  void _onCaptionStepUnlocked({required bool wasUnlocked}) {
    if (!_postTeamsUnlocked) return;
    // First unlock or a later team change under FloFile/games → dated folder.
    unawaited(_ensureMobileGameFolder());
    if (wasUnlocked) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_maybeOpenIptcAfterWirePick());
    });
  }

  /// Opens IPTC when caption fields are missing. Returns true only when
  /// everything needed for captions is present (folder and/or template), or
  /// when the user marked IPTC as applied elsewhere.
  Future<bool> _ensureCaptionIptcReady() async {
    if (_iptcAppliedElsewhere) return true;
    if (_scanningIptc) {
      await _refreshIptcCaptionWarning();
      if (!mounted) return false;
    }
    if (_captionIptcReady) return true;

    await _openIptc(populateFromFolder: true, enableWriting: true);
    if (!mounted) return false;
    if (_captionIptcReady) return true;

    if (_missingCaptionIptc.isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showTopSnackBar(
        const SnackBar(
          content: Text('Missing fields to build caption'),
          duration: Duration(seconds: 4),
        ),
      );
    }
    return false;
  }

  Future<void> _pasteRoster() async {
    if (!_sportChosen) return;
    setState(() => _usingCustomRosters = true);
    final result = await showRosterImportDialog(
      context,
      sport: _sport!,
      homeTeamLabel: _homeRoster == null ? null : _homeTeam,
      awayTeamLabel: _awayRoster == null ? null : _awayTeam,
      homePlayers: _homeRoster,
      awayPlayers: _awayRoster,
    );
    if (!mounted || result == null) return;
    setState(() {
      _homeRoster = result.homePlayers;
      _awayRoster = result.awayPlayers;
      if (result.homePlayers != null) {
        _homeTeam = result.homeTeamName;
      }
      if (result.awayPlayers != null) {
        _awayTeam = result.awayTeamName;
      }
      _captionPreviewPlayers = const [];
    });
    unawaited(_refreshCaptionPreviewPlayers());
  }

  Future<void> _selectStyle(String token) async {
    final catalog = _styleCatalog;
    if (catalog == null) return;
    // Picking a wire is the go-ahead for the options step.
    if (!_wireConfirmed) setState(() => _wireConfirmed = true);
    if (token == _selectedStyleToken) {
      // Same wire re-tapped on the Caption step — open IPTC if still missing.
      await _refreshIptcCaptionWarning();
      if (!mounted) return;
      await _maybeOpenIptcAfterWirePick();
      return;
    }
    final prefs = _prefs ?? await PreferencesService.getInstance();
    CaptionTemplate template;
    if (token == CaptionStyleCatalog.tokCustom) {
      // Prefer the user's last Custom layout so switching away from a wire
      // and back does not rebuild Custom from the wire baseline.
      final raw = await prefs.getCaptionTemplateRaw();
      template = (raw.wireStyle == WireStyle.custom
              ? raw
              : catalog.resolve(token, refForCustom: _captionTemplate))
          .normalizePerOccurrenceLists();
    } else {
      template = catalog
          .resolve(token, refForCustom: _captionTemplate)
          .normalizePerOccurrenceLists();
    }
    final sportAware = _sportChosen
        ? await prefs.applyGameIdentifierForSport(
            template,
            template.wireStyle,
            _sport!,
          )
        : template;
    await prefs.saveCaptionTemplate(sportAware);
    if (!mounted) return;
    setState(() {
      _selectedStyleToken = token;
      _captionTemplate = sportAware;
    });
    // GlobalKey keeps the embedded builder State alive across KeyedSubtree
    // remounts — push the new wire template into Structure + PREVIEW.
    _captionBuilderKey.currentState?.applyHostCaptionTemplate(sportAware);
    await _refreshIptcCaptionWarning();
    if (!mounted) return;
    // Caption box + wire chosen → open IPTC if caption fields are still missing.
    await _maybeOpenIptcAfterWirePick();
  }

  Future<void> _editStyles() async {
    if (_captionPreviewPlayers.isEmpty && (_homeFilled || _awayFilled)) {
      await _refreshCaptionPreviewPlayers();
      if (!mounted) return;
    }
    final applied = await CaptionLayoutBuilderDialog.show(
      context,
      initialSport: _sport,
      previewHomeTeam: _homeFilled ? _homeTeam : null,
      previewAwayTeam: _awayFilled ? _awayTeam : null,
      previewGameInfo: _buildPreviewGameInfo(),
      previewPlayers: _captionPreviewPlayers.isEmpty
          ? null
          : List<CaptionPreviewPlayer>.from(_captionPreviewPlayers),
      previewDateFromFolder: _folderChosen ? _previewDateFromFolder : null,
    );
    if (!mounted) return;
    if (applied != null) {
      final prefs = _prefs ?? await PreferencesService.getInstance();
      final catalog = await CaptionStyleCatalog.load(prefs, sport: _sport);
      final sportAware = _sportChosen
          ? await prefs.applyGameIdentifierForSport(
              applied,
              applied.wireStyle,
              _sport!,
            )
          : applied;
      if (!mounted) return;
      setState(() {
        _styleCatalog = catalog;
        _captionTemplate = sportAware;
        _selectedStyleToken = catalog.activeToken;
      });
      await _refreshIptcCaptionWarning();
      return;
    }
    await _loadCaptionStyles();
    await _refreshIptcCaptionWarning();
  }

  Future<bool> _confirmWriteIptc() async {
    final overwrite = _iptcSource == _IptcSourceMode.apply;
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: overwrite ? 'Overwrite IPTC on photos?' : 'Fill IPTC gaps?',
      message: overwrite
          ? 'Apply IPTC Template will overwrite IPTC fields already in your '
              'photos with this template. Existing captions stay as they are.'
          : 'Empty IPTC fields will be filled from the template. Values '
              'already in the photos are kept. Existing captions stay as '
              'they are.',
      cancelLabel: 'Cancel',
      confirmLabel: overwrite ? 'Overwrite IPTC' : 'Fill gaps',
    );
    return confirmed == true;
  }

  Future<void> _restartSetup() async {
    final hasProgress = _folderChosen ||
        _homeFilled ||
        _awayFilled ||
        _writeIptc ||
        _usingCustomRosters;
    if (hasProgress) {
      final confirmed = await showAppConfirmDialog(
        context: context,
        title: 'Restart setup?',
        message:
            'Clear the folder, teams, and IPTC write settings on this screen?',
        cancelLabel: 'Cancel',
        confirmLabel: 'Restart',
      );
      if (confirmed != true || !mounted) return;
    }

    await _prefs?.saveIptcApplyMode(IptcApplyMode.none);
    await _prefs?.saveIptcAppliedElsewhere(false);
    await _prefs?.saveIptcFillGapsOnly(false);
    if (!mounted) return;
    setState(() {
      _setupStep = 1;
      _setupFocusTarget = null;
      _folderPath = null;
      _imageCount = 0;
      _pickingFolder = false;
      _mobileFolderPinned = false;
      _folderDragOver = false;
      _previewPhotoDate = DateTime.now();
      _previewDateFromFolder = false;
      _homeTeam = null;
      _awayTeam = null;
      _homeRoster = null;
      _awayRoster = null;
      _usingCustomRosters = false;
      _captionPreviewPlayers = const [];
      _previewHomeVenue = null;
      _going = false;
      _error = null;
      _iptcMode = IptcApplyMode.none;
      _iptcAppliedElsewhere = false;
      _iptcFillGapsOnly = false;
      _iptcStatus = 'Off';
      _missingCaptionIptc = const [];
      _missingFilingIptc = const [];
      _iptcScanWithCityDate = 0;
      _iptcScanTotal = 0;
      _iptcValuesFromFiles = const {};
      _iptcValuesFromTemplate = const {};
      _iptcTemplateTypedKeys = {};
      _iptcKeysFoundInFiles = const {};
      _iptcInlineRevision = 0;
      _iptcSourceManual = false;
      _scanningIptc = false;
      _iptcPanelForPreview = const {};
      _iptcOpenedForStyleToken = null;
      _homeWearsDark = null;
    });
    if (_sport != null) {
      await _loadFavorites(_sport!);
      if (mounted) setState(() {});
    }
    await _refreshIptcCaptionWarning();
  }

  Future<void> _goTime() async {
    if (!_canGo) return;

    final single = _inferredSingleTeam;
    if (single) {
      final teamName = _homeFilled ? _homeTeam! : _awayTeam!;
      final confirmed = await showAppConfirmDialog(
        context: context,
        title: 'One team only?',
        message:
            'Only $teamName is selected. Continue with a single-team session (no opponent)?',
        cancelLabel: 'Cancel',
        confirmLabel: 'Continue',
      );
      if (confirmed != true || !mounted) return;
    }

    // Caption IPTC must be complete before the session starts.
    final iptcReady = await _ensureCaptionIptcReady();
    if (!iptcReady || !mounted) return;

    if (_writeIptc) {
      // Ensure selected_metadata_preset matches the inline editor before
      // the session's on-import write runs.
      await _persistInlineIptcTemplate();
      if (!mounted) return;
      final confirmed = await _confirmWriteIptc();
      if (confirmed != true || !mounted) return;
    } else if (_sport != null) {
      // Edit IPTC and apply-on-save read the active template: make it this
      // sport's, not the last sport's.
      await _prefs?.syncActiveMetadataPresetFromWire(
        _iptcInlineWire,
        sport: _sport,
      );
      if (!mounted) return;
    }

    setState(() => _going = true);
    final aiFolder = _aiFolderAvailable && _aiFolderOnOpen;
    if (aiFolder) {
      // The switch works whichever AI was picked before.
      final connect = (await AiFolderOptions.load()).connect;
      await widget.onAiModeChanged
          ?.call(connect ? AiMode.connector : AiMode.api);
      if (!mounted) return;
    }
    CaptionV2Controller.aiCaptionFolderOnOpen = aiFolder;
    await _prefs?.saveUseOfficialLeagueApis(_useOfficialLeagueApis);
    if (_sport != null) {
      try {
        await _prefs?.saveCurrentSport(_sport!);
      } catch (_) {}
    }

    final String home;
    final String away;
    final List<Player>? homeRoster;
    final List<Player>? awayRoster;
    if (single) {
      if (_homeFilled) {
        home = _homeTeam!;
        homeRoster = _homeRoster;
      } else {
        home = _awayTeam!;
        homeRoster = _awayRoster;
      }
      away = '';
      awayRoster = null;
    } else {
      home = _homeTeam!;
      away = _awayTeam!;
      homeRoster = _homeRoster;
      awayRoster = _awayRoster;
    }

    // Mobile: land the session in FloFile/games/<date> <matchup>/ when the
    // current path is still the FloFile root or an older auto game folder.
    // Skip when the user pinned a past / browsed folder.
    if (FloFileStorage.isMobilePlatform && !_mobileFolderPinned) {
      try {
        final current = _folderPath?.trim() ?? '';
        final managed = current.isEmpty ||
            await FloFileStorage.isFloFileManagedRoot(current) ||
            await FloFileStorage.isUnderGames(current);
        if (managed) {
          final gamePath = await FloFileStorage.ensureGameFolder(
            date: _previewPhotoDate,
            homeTeam: home,
            awayTeam: away,
          );
          if (_folderPath != gamePath) {
            await _setFolder(gamePath);
          }
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _going = false;
          _error = 'Could not create game folder: $e';
        });
        return;
      }
      if (!mounted) return;
    }

    if (_sport != null && away.isNotEmpty) {
      await _prefs?.saveStartupLastTeams(
        sport: _sport!,
        homeTeam: home,
        awayTeam: away,
      );
    }

    final folder = _folderPath?.trim() ?? '';
    if (folder.isEmpty) {
      if (!mounted) return;
      setState(() {
        _going = false;
        _error = 'Choose an images folder';
      });
      return;
    }

    final location = _buildPreviewGameInfo();
    widget.onComplete(
      CaptionV2StartupResult(
        sport: _sport!,
        folderPath: folder,
        homeTeam: home,
        awayTeam: away,
        homeRoster: homeRoster,
        awayRoster: awayRoster,
        singleTeamMode: single,
        homeWearsDark: single ? null : _homeWearsDark,
        venue: location.venue,
        city: location.city,
        region: location.region,
        country: location.country,
        countryCode: location.countryCode,
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_openMenuId != null) return KeyEventResult.ignored;
      if (_setupStep == 2) {
        _showSetupStep(1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;

    final mods = HardwareKeyboard.instance.logicalKeysPressed;
    final chord = mods.contains(LogicalKeyboardKey.meta) ||
        mods.contains(LogicalKeyboardKey.control);

    // Plain Enter never submits. ⌘/Ctrl+Enter starts the session from setup.
    if (!chord) return KeyEventResult.ignored;
    if (_setupStep != 1) return KeyEventResult.ignored;
    if (_awayFocus.hasFocus || _homeFocus.hasFocus || _openMenuId != null) {
      return KeyEventResult.ignored;
    }
    if (!_canGo) return KeyEventResult.ignored;
    unawaited(_goTimeFromSetup());
    return KeyEventResult.handled;
  }

  List<String> _sortedTeams({String? exclude}) {
    final favs = _favoriteTeamNames;
    final excluded = exclude?.trim();
    final list = _teams
        .where((t) => excluded == null || excluded.isEmpty || t != excluded)
        .toList();
    list.sort((a, b) {
      final af = favs.contains(a);
      final bf = favs.contains(b);
      if (af != bf) return af ? -1 : 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }

  void _setAwayTeam(String? team) {
    final wasUnlocked = _postTeamsUnlocked;
    setState(() {
      _teamsFromHeadline = false;
      _usingCustomRosters = false;
      _awayTeam = team;
      if (team != null && team == _homeTeam) {
        _homeTeam = null;
      }
      _homeRoster = null;
      _awayRoster = null;
      _captionPreviewPlayers = const [];
      _previewHomeVenue = null;
      if (!_postTeamsUnlocked) _iptcOpenedForStyleToken = null;
    });
    unawaited(_refreshCaptionPreviewPlayers());
    _onCaptionStepUnlocked(wasUnlocked: wasUnlocked);
  }

  void _setHomeTeam(String? team) {
    final wasUnlocked = _postTeamsUnlocked;
    setState(() {
      _teamsFromHeadline = false;
      _usingCustomRosters = false;
      _homeTeam = team;
      if (team != null && team == _awayTeam) {
        _awayTeam = null;
      }
      _homeRoster = null;
      _awayRoster = null;
      _captionPreviewPlayers = const [];
      _previewHomeVenue = null;
      if (!_postTeamsUnlocked) _iptcOpenedForStyleToken = null;
    });
    unawaited(_refreshCaptionPreviewPlayers());
    _onCaptionStepUnlocked(wasUnlocked: wasUnlocked);
  }

  Future<void> _refreshCaptionPreviewPlayers() async {
    final home = _homeFilled ? _homeTeam!.trim() : null;
    final away = _awayFilled ? _awayTeam!.trim() : null;
    if (home == null && away == null) {
      if (!mounted) return;
      setState(() {
        _captionPreviewPlayers = const [];
        _previewHomeVenue = null;
      });
      return;
    }
    final gen = ++_captionPreviewRosterGen;
    final sport = _sport;
    if (sport == null || sport.isEmpty) return;

    CaptionPreviewPlayer? toPreview(Player p, String team, String opp) {
      final rawNum = (p.jerseyNumber ?? '').trim();
      final number =
          int.tryParse(rawNum.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final position = (p.position ?? '').trim();
      var name = p.fullName.trim();
      if (name.isEmpty) {
        name = p.displayName.trim().replaceAll(RegExp(r'\s*#\d+\s*$'), '');
      }
      if (name.isEmpty) return null;
      if (name.toLowerCase() == team.toLowerCase()) return null;
      return CaptionPreviewPlayer(
        team,
        position.isEmpty ? 'P' : position,
        name,
        number,
        opp,
      );
    }

    final out = <CaptionPreviewPlayer>[];
    String? homeVenue;
    try {
      _api.setSport(sport);
      if (home != null) {
        try {
          final team = await _api.findTeamByName(home);
          final venue = team?.venueName?.trim();
          if (venue != null && venue.isNotEmpty) {
            homeVenue = venue;
          } else {
            homeVenue = await _api.fetchVenueForTeam(home);
          }
        } catch (_) {}
      }
      if (_usingCustomRosters) {
        for (final p in _homeRoster ?? const <Player>[]) {
          if (home == null) continue;
          final preview = toPreview(p, home, away ?? '');
          if (preview != null) out.add(preview);
        }
        for (final p in _awayRoster ?? const <Player>[]) {
          if (away == null) continue;
          final preview = toPreview(p, away, home ?? '');
          if (preview != null) out.add(preview);
        }
      } else {
        if (home != null) {
          final roster = await _api.fetchTeamRoster(home);
          for (final p in roster) {
            final preview = toPreview(p, home, away ?? '');
            if (preview != null) out.add(preview);
          }
        }
        if (away != null && away != home) {
          final roster = await _api.fetchTeamRoster(away);
          for (final p in roster) {
            final preview = toPreview(p, away, home ?? '');
            if (preview != null) out.add(preview);
          }
        }
      }
    } catch (e) {
      debugPrint('Caption preview roster failed: $e');
    }
    if (!mounted || gen != _captionPreviewRosterGen) return;
    setState(() {
      _captionPreviewPlayers = out;
      if (homeVenue != null && homeVenue.trim().isNotEmpty) {
        _previewHomeVenue = homeVenue.trim();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width <= 620;
    final phone = useCaptionV2MobileLayout(width);
    _folderFirst = !phone;
    // Desktop-only chrome: never inset a real phone-sized screen.
    final desktopPhoneFrame =
        (captionV2ForceMobilePreview.value || kCaptionV2MobileDefine) &&
            width >= kCaptionV2MobileBreakpoint;

    Widget setupBody({required bool phoneLayout}) {
      return _setupStep == 1
          ? _buildV6SetupPanel(t, narrow: true, phone: phoneLayout)
          : _buildV6CaptionStep(t, narrow: true);
    }

    return Focus(
      focusNode: _rootFocus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ColoredBox(
        // Desktop: the host paints FfBackdrop behind the glass card.
        color: phone ? MobileDesign.bg : Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: phone
                    ? EdgeInsets.zero
                    : const EdgeInsets.fromLTRB(24, 20, 24, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (phone) {
                      final content = setupBody(phoneLayout: true);
                      if (desktopPhoneFrame) {
                        return MobilePhoneFrame(child: content);
                      }
                      return content;
                    }
                    final w = math.min(_stageWidth, constraints.maxWidth);
                    final h = math.min(_stageHeight, constraints.maxHeight);
                    return Center(
                      child: SizedBox(
                        width: w,
                        height: h,
                        child: _setupStep == 1
                            ? _buildV7SetupPanel()
                            : _buildV6CaptionStep(t, narrow: narrow),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (_error != null && !desktopPhoneFrame)
              Padding(
                padding: EdgeInsets.fromLTRB(
                    phone ? 14 : 24, 0, phone ? 14 : 24, 10),
                child: Text(
                  _error!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: FfTokens.danger,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  IconData _wireIconFor(String? token) {
    switch (token) {
      case CaptionStyleCatalog.tokImagn:
        return PhosphorIconsRegular.camera;
      case CaptionStyleCatalog.tokAp:
        return PhosphorIconsRegular.broadcast;
      case CaptionStyleCatalog.tokCp:
        return PhosphorIconsRegular.flag;
      case CaptionStyleCatalog.tokGettyIntl:
        return PhosphorIconsRegular.globeHemisphereWest;
      case CaptionStyleCatalog.tokGetty:
      default:
        return PhosphorIconsRegular.newspaper;
    }
  }

  /// Step 2 — edit caption template, then back to setup (no Go time).
  Widget _buildV6CaptionStep(FfTokens t, {required bool narrow}) {
    return FfPanel(
      color: FfTokens.sessionPanel,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: AdminService.previewAsNonAdmin,
              builder: (context, _, __) {
                return _buildV4CaptionHeader(
                  showAdminSave: AdminService.isCurrentUserAdminSync(),
                );
              },
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _buildEmbeddedCaptionBuilder(showAdminSave: false),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _FooterStatus(
                      icon: PhosphorIconsRegular.textAa,
                      iconColor: FfTokens.sessionT3,
                      text: 'Edit caption template',
                    ),
                  ),
                  _buildStepBackButton(
                    onPressed: _going ? null : () => _showSetupStep(1),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Desktop New Session (v7): one glass card that reads as a sentence.
  // Folder → league → teams → wire → IPTC; later parts stay blurred until
  // the part before them is set.
  // ---------------------------------------------------------------------------

  static const double _v7CardWidth = 1180;

  /// The photographer has OK'd the wire (picked one, or "Looks good" on
  /// the remembered one): Options and AI captioning come in.
  bool _wireConfirmed = false;

  static const _v7Move = Duration(milliseconds: 520);

  static final _kV7Word = TextStyle(
    fontFamily: FfTokens.fontFamily,
    fontSize: 11,
    height: 1.2,
    fontWeight: FontWeight.w600,
    color: FfTokens.sessionT3,
  );

  Widget _buildV7SetupPanel() {
    final afterWire = _iptcUnlocked;
    final game = _v7InfoPanel(
      title: 'Game',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildV7FolderRow(),
          _v7Divider(),
          _buildV7Sentence(),
        ],
      ),
    );
    final example = _v7InfoPanel(
      title: 'Example caption',
      note: 'Made up to show the format',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildV7Sentence(wireRow: true),
          _v7Divider(),
          _setupGate(unlocked: afterWire, child: _buildV7CaptionExample()),
        ],
      ),
    );
    final options = _v7InfoPanel(
      title: 'Options',
      fill: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildV7IptcRow(),
          _v7Divider(),
          _buildV7RenameRow(),
        ],
      ),
    );
    // One step at a time: the Game box alone in the middle; the wire comes
    // in under it once the game is set; once the wire is OK'd the boxes
    // move over and Options and AI captioning come in beside them.
    final showExample = _wireUnlocked;
    final showRight = afterWire && _wireConfirmed;
    const gap = 12.0;
    final left = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        game,
        AnimatedSize(
          duration: _v7Move,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: showExample
              ? _v7FadeIn(
                  key: const ValueKey('example'),
                  child: Padding(
                    padding: const EdgeInsets.only(top: gap),
                    child: example,
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: options),
        if (_aiFolderAvailable) ...[
          const SizedBox(height: gap),
          _v7InfoPanel(title: 'AI captioning', child: _buildV7AiRow()),
        ],
      ],
    );
    return AnimatedAlign(
      duration: _v7Move,
      curve: Curves.easeOutCubic,
      alignment: Alignment(0, showRight ? -0.3 : 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: LayoutBuilder(
          builder: (context, box) {
            final total = math.min(box.maxWidth, _v7CardWidth);
            final leftW = (total - gap) * 11 / 20;
            final rightW = total - gap - leftW;
            return MediaQuery.withClampedTextScaling(
              minScaleFactor: kSetupTextScale,
              maxScaleFactor: 3,
              child: AnimatedContainer(
                duration: _v7Move,
                curve: Curves.easeOutCubic,
                width: showRight ? total : leftW,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Laid out at full size and clipped while the box
                    // widens, so nothing squashes on the way.
                    UnconstrainedBox(
                      alignment: Alignment.topLeft,
                      constrainedAxis: Axis.vertical,
                      clipBehavior: Clip.hardEdge,
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: leftW, child: left),
                            if (showRight) ...[
                              const SizedBox(width: gap),
                              SizedBox(
                                width: rightW,
                                child: _v7FadeIn(
                                  key: const ValueKey('right'),
                                  child: right,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildV7Footer(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Fades [child] in the first time it is built.
  Widget _v7FadeIn({required Key key, required Widget child}) {
    return TweenAnimationBuilder<double>(
      key: key,
      tween: Tween(begin: 0, end: 1),
      duration: _v7Move,
      curve: Curves.easeOut,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 8),
          child: child,
        ),
      ),
      child: child,
    );
  }

  /// A panel in the caption workspace's Info layout style: near-black,
  /// rounded, with a 40px header bar (small caps label, divider below).
  Widget _v7InfoPanel({
    required String title,
    required Widget child,
    String? note,
    bool fill = false,
  }) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return FfPanel(
      color: ffAdapt(const Color(0xFF0C0F12)),
      radius: FfTokens.radiusCard,
      elevated: false,
      child: Column(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.divider)),
            ),
            child: Row(
              children: [
                Text(
                  title.toUpperCase(),
                  style: FfTokens.railLabel.copyWith(
                    color: t.text.withValues(alpha: 0.78),
                  ),
                ),
                if (note != null) ...[
                  const SizedBox(width: 10),
                  Text(
                    note,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      color: FfTokens.sessionT3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }

  Widget _v7Divider() =>
      ColoredBox(color: FfTokens.sessionLn, child: const SizedBox(height: 1));

  Widget _v7GhostButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return _Pressable(
      height: 30,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      hoverForeground: true,
      foreground: FfTokens.sessionT2,
      semanticLabel: label,
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PhosphorIcon(icon, size: 14),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildV7FolderRow() {
    final chosen = _folderChosen;
    final title = _pickingFolder
        ? 'Opening…'
        : (chosen ? p.basename(_folderPath!) : 'Choose the game folder');
    final String subtitle;
    if (!chosen) {
      subtitle = 'Or drop it here. It can be empty if photos are still '
          'coming in.';
    } else if (_imageCount == 0) {
      subtitle = 'No photos yet · new ones show up as they land';
    } else {
      final n = _imageCount == 1 ? '1 photo' : '$_imageCount photos';
      subtitle = _scanningIptc ? '$n · reading IPTC…' : n;
    }
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          _buildV7FolderIcon(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          if (chosen)
            _v7GhostButton(
              icon: PhosphorIconsRegular.folderOpen,
              label: 'Change',
              onPressed: _pickingFolder || _going ? null : _pickFolder,
            ),
        ],
      ),
    );
    final Widget body = chosen
        ? Tooltip(
            message: _folderPath!,
            waitDuration: const Duration(milliseconds: 500),
            child: row,
          )
        : _Pressable(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            color: Colors.transparent,
            hoverColor: FfTokens.sessionHv,
            semanticLabel: 'Choose the game folder',
            onPressed: _pickingFolder ? null : _pickFolder,
            child: row,
          );
    return DropTarget(
      onDragEntered: (_) => setState(() => _folderDragOver = true),
      onDragExited: (_) => setState(() => _folderDragOver = false),
      onDragDone: _onFolderDropped,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: _folderDragOver ? FfTokens.sessionOnSoft : Colors.transparent,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: body,
      ),
    );
  }

  Widget _buildV7FolderIcon() {
    final chosen = _folderChosen;
    final icon = PhosphorIcon(
      chosen
          ? PhosphorIconsRegular.folderSimple
          : PhosphorIconsRegular.folderSimplePlus,
      size: 17,
      color: chosen ? FfTokens.sessionT2 : FfTokens.sessionT3,
    );
    return SizedBox(
      width: 40,
      height: 34,
      child: chosen
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: FfTokens.sessionEl,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(child: icon),
            )
          : CustomPaint(
              painter:
                  _DottedRRectPainter(color: FfTokens.sessionT3, radius: 8),
              child: Center(child: icon),
            ),
    );
  }

  /// League and teams; with [wireRow], the Wire and caption template row.
  Widget _buildV7Sentence({bool wireRow = false}) {
    Widget gate(bool on, Widget child) =>
        _setupGate(unlocked: on, child: child);
    Widget team({required bool home}) {
      final id = home ? 1 : 0;
      return SizedBox(
        child: _TeamDropdown(
          menuId: id,
          openMenuId: _openMenuId,
          label: home ? 'Home' : 'Away',
          value: home ? _homeTeam : _awayTeam,
          teams: _sortedTeams(exclude: home ? _awayTeam : _homeTeam),
          enabled: _teamsUnlocked && !_loadingTeams,
          sideFavorite: home ? _favoriteHome : _favoriteAway,
          favoriteNames: _favoriteTeamNames,
          focusNode: home ? _homeFocus : _awayFocus,
          hideLabel: true,
          fieldHeight: 32,
          hintText: home ? 'home team' : 'away team',
          onChanged: home ? _setHomeTeam : _setAwayTeam,
          onToggleFavorite: (t) =>
              unawaited(_toggleFavoriteTeam(t, isHome: home)),
          onMenuOpenChanged: (open) => setState(() {
            _openMenuId = open ? id : (_openMenuId == id ? null : _openMenuId);
          }),
        ),
      );
    }

    final swap = Tooltip(
      message: 'Swap home and away',
      waitDuration: const Duration(milliseconds: 400),
      child: _Pressable(
        height: 32,
        width: 32,
        radius: 8,
        color: Colors.transparent,
        hoverColor: FfTokens.sessionHv,
        semanticLabel: 'Swap home and away',
        onPressed: _teamsUnlocked ? _swapTeams : null,
        child: PhosphorIcon(
          PhosphorIconsRegular.arrowsLeftRight,
          size: 16,
          color: FfTokens.sessionT3,
        ),
      ),
    );

    final options = _wireStepOptions;
    final selected = _selectedStyleToken;
    final currentWire = options.any((o) => o.$1 == selected)
        ? selected
        : (options.isNotEmpty ? options.first.$1 : null);
    final wire = SizedBox(
      child: _SessionSelect(
        value: currentWire,
        hint: _loadingStyles ? 'Loading…' : 'wire',
        semanticLabel: 'Wire',
        enabled: _wireUnlocked && !_loadingStyles && options.isNotEmpty,
        height: 32,
        fontSize: 13,
        leading: PhosphorIcon(
          _wireIconFor(currentWire),
          size: 15,
          color: FfTokens.sessionT3,
        ),
        options: options,
        onChanged: (token) => unawaited(_selectStyle(token)),
      ),
    );

    final template = Align(
      alignment: Alignment.centerLeft,
      child: _v7GhostButton(
        icon: PhosphorIconsRegular.pencilSimple,
        label: 'Edit caption template',
        onPressed: _canOpenCaptionTemplate ? _toggleCaptionTemplateStep : null,
      ),
    );

    final hint = _v7SentenceHint();
    Widget labelled(String label, Widget field, {bool stretch = true}) =>
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              stretch ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
          children: [
            Text(label, style: _kV7Word),
            const SizedBox(height: 5),
            field,
          ],
        );
    const leftColumn = 132.0;

    if (wireRow) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            gate(
              _wireUnlocked,
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Wire', style: _kV7Word),
                  const SizedBox(width: 10),
                  SizedBox(width: leftColumn, child: wire),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: gate(_iptcUnlocked, template)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: leftColumn,
                child: gate(
                  _leagueUnlocked,
                  labelled('League', _buildV5LeagueField()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child:
                    gate(_teamsUnlocked, labelled('Away', team(home: false))),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: gate(_teamsUnlocked, swap),
              ),
              Expanded(
                child: gate(_teamsUnlocked, labelled('Home', team(home: true))),
              ),
            ],
          ),
          if (hint != null) ...[
            const SizedBox(height: 8),
            hint,
          ],
        ],
      ),
    );
  }

  Widget? _v7SentenceHint() {
    var icon = PhosphorIconsRegular.info;
    final String text;
    if (!_folderChosen) {
      text = 'Start with the folder. Each field unlocks once the one above it '
          'is set.';
    } else if (_teamsFromHeadline) {
      icon = PhosphorIconsRegular.sparkle;
      text = 'Teams filled in from the photos\' headline. Click a name to '
          'change it.';
    } else if (_imageCount == 0 && !_bothTeamsChosen) {
      text = 'No photos to read yet, so pick the teams.';
    } else {
      return null;
    }
    return Row(
      children: [
        PhosphorIcon(icon, size: 13, color: FfTokens.sessionT3),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              color: FfTokens.sessionT3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildV7CaptionExample() {
    final game = _buildPreviewGameInfo();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _CaptionPreviewLive(
                  sport: _sport,
                  awayTeam: _awayTeam,
                  homeTeam: _homeTeam,
                  gameInfo: game,
                  previewPlayers: _captionPreviewPlayers,
                  sampleSeed: _captionPreviewSeed,
                  template: _captionTemplateForGame(game) ?? _captionTemplate,
                  gettyNbaeNote: _gettyNoteIsNbae,
                  fontSize: 12.5,
                  maxLines: 5,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Another sample caption',
            waitDuration: const Duration(milliseconds: 400),
            child: _Pressable(
              height: 28,
              width: 28,
              radius: 7,
              color: Colors.transparent,
              hoverColor: FfTokens.sessionHv,
              semanticLabel: 'Another sample caption',
              onPressed: () => setState(() {
                _captionPreviewSeed =
                    (_captionPreviewSeed * 1103515245 + 12345) & 0x7fffffff;
              }),
              child: PhosphorIcon(
                PhosphorIconsRegular.arrowsClockwise,
                size: 14,
                color: FfTokens.sessionT3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildV7IptcRow() {
    final wire = _filingWireLabel;
    final replace = _iptcSource == _IptcSourceMode.apply;
    final missing = _iptcSource == _IptcSourceMode.files
        ? _hasMissingIptcFields
        : _hasIptcFieldWarnings;
    final style = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12,
      height: 1.35,
      color: FfTokens.sessionT3,
    );

    final Widget status;
    if (_folderChosen && _scanningIptc) {
      status = Text('Reading IPTC from the photos…', style: style);
    } else if (missing) {
      final count = _missingCaptionIptc.length + _missingFilingIptc.length;
      status = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: _going ? null : () => unawaited(_openIptcForMissingFields()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsFill.warningCircle,
                size: 14,
                color: FfTokens.sessionWarn,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$count IPTC field${count == 1 ? '' : 's'} missing. '
                  'Click to fill them in.',
                  style: style.copyWith(
                    color: FfTokens.sessionT2,
                    decoration: TextDecoration.underline,
                    decorationColor: FfTokens.sessionT3,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final String text;
      if (replace) {
        text = 'Every photo gets the $wire IPTC template, replacing what is '
            'already in the file.';
      } else {
        text = "My photos have IPTC already applied or I don't need IPTC "
            'written.';
      }
      status = Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }

    void setReplace(bool on) => unawaited(
          _setIptcSource(on ? _IptcSourceMode.apply : _IptcSourceMode.fill),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: PhosphorIcon(
              PhosphorIconsRegular.tag,
              size: 15,
              color: FfTokens.sessionT3,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _v7SwitchLine(
                  label: 'Apply IPTC template',
                  value: replace,
                  onChanged: setReplace,
                ),
                const SizedBox(height: 6),
                status,
              ],
            ),
          ),
          const SizedBox(width: 8),
          _v7GhostButton(
            icon: PhosphorIconsRegular.arrowSquareOut,
            label: 'Review fields',
            onPressed: () => unawaited(_openIptcWindow()),
          ),
        ],
      ),
    );
  }

  Widget _v7SwitchLine({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: _going ? null : () => onChanged(!value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 20,
            child: FittedBox(
              child: Switch(
                value: value,
                onChanged: _going ? null : onChanged,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: FfTokens.sessionTx,
            ),
          ),
        ],
      ),
    );
  }

  /// AI-caption whole folder: on/off here; service, model, limit and
  /// instructions live in its pop-up.
  Future<void> _loadAiConnect() async {
    final connect = (await AiFolderOptions.load()).connect;
    if (mounted && connect != _aiConnect) {
      setState(() => _aiConnect = connect);
    }
  }

  Future<void> _openAiFolderOptions() async {
    await showAiFolderOptionsDialog(
      context,
      onAiModeChanged: widget.onAiModeChanged,
    );
    await _loadAiConnect();
  }

  Widget _buildV7AiRow() {
    final on = _aiFolderOnOpen;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 15,
              color: FfTokens.accentHover,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _v7SwitchLine(
                  label: 'AI-caption whole folder',
                  value: on,
                  onChanged: (next) => unawaited(_setAiFolderOnOpen(next)),
                ),
                const SizedBox(height: 6),
                Text(
                  !on
                      ? 'You caption the photos yourself.'
                      : _aiConnect
                          ? 'Your own AI, connected through Claude, captions '
                              'the folder. Each caption is marked for you to '
                              'check.'
                          : 'FloFile AI captions every photo without a '
                              'caption when the folder opens, marked for you '
                              'to check.',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    height: 1.35,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _v7GhostButton(
            icon: PhosphorIconsRegular.slidersHorizontal,
            label: 'Options',
            onPressed: _going ? null : () => unawaited(_openAiFolderOptions()),
          ),
        ],
      ),
    );
  }

  static const _renameWhenOptions = [
    PreferencesService.renameWhenSave,
    PreferencesService.renameWhenFtp,
    PreferencesService.renameWhenBoth,
  ];

  Future<void> _setRenameWhen(String when) async {
    if (when == _renameWhen) return;
    setState(() => _renameWhen = when);
    await _prefs?.saveRenameWhen(when);
  }

  Widget _v7Segment({
    required List<String> options,
    required int selected,
    required ValueChanged<int> onSelected,
  }) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < options.length; i++)
            Material(
              color: i == selected
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: _going || i == selected ? null : () => onSelected(i),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Text(
                    options[i],
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: i == selected
                          ? FfTokens.sessionTx
                          : FfTokens.sessionT3,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Photo renamer: on/off here; the naming pattern lives in its pop-up.
  Widget _buildV7RenameRow() {
    final on = _fileRenamingEnabled;
    final pattern = _fileRenameTemplate;
    if (on && pattern.isNotEmpty) _maybeRefreshRenameExample();
    final style = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12,
      height: 1.35,
      color: FfTokens.sessionT3,
    );
    final Widget status;
    if (!on) {
      status = Text('Photos keep their file names.', style: style);
    } else if (pattern.isEmpty) {
      status = Text(
        'No naming pattern yet. Set one in Edit name.',
        style: style,
      );
    } else {
      final when = switch (_renameWhen) {
        PreferencesService.renameWhenSave =>
          'Renamed in the folder when first saved.',
        PreferencesService.renameWhenBoth =>
          'Renamed when saved, or on FTP if not saved yet.',
        _ => 'Renamed on FTP upload.',
      };
      final example = _renameExample;
      final mono = TextStyle(
        fontFamily: FfTokens.monoFamily,
        fontSize: 11.5,
        color: FfTokens.sessionT2,
      );
      status = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(when, style: style),
          if (example != null) ...[
            const SizedBox(height: 3),
            Text.rich(
              TextSpan(
                style: style,
                children: [
                  TextSpan(text: example.$1, style: mono),
                  const TextSpan(text: '  →  '),
                  TextSpan(
                    text: example.$2,
                    style: mono.copyWith(color: FfTokens.sessionTx),
                  ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: PhosphorIcon(
              PhosphorIconsRegular.textbox,
              size: 15,
              color: FfTokens.sessionT3,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _v7SwitchLine(
                  label: 'Rename photos',
                  value: on,
                  onChanged: (next) => unawaited(_setFileRenaming(next)),
                ),
                if (on) ...[
                  const SizedBox(height: 8),
                  _v7Segment(
                    options: const ['On save', 'On FTP', 'Both'],
                    selected: _renameWhenOptions.indexOf(_renameWhen),
                    onSelected: (i) =>
                        unawaited(_setRenameWhen(_renameWhenOptions[i])),
                  ),
                ],
                const SizedBox(height: 6),
                status,
              ],
            ),
          ),
          const SizedBox(width: 8),
          _v7GhostButton(
            icon: PhosphorIconsRegular.pencilSimple,
            label: 'Edit name',
            onPressed: _going ? null : () => unawaited(_openFileRename()),
          ),
        ],
      ),
    );
  }

  /// Desktop: the IPTC template in its own glass window — the same fields
  /// and saving as the New Session card.
  /// Missing-field highlight for the IPTC window being opened.
  IptcMissingHighlight? _iptcWindowHighlight;

  Future<void> _openIptcWindow({IptcMissingHighlight? highlight}) async {
    if (!_folderChosen) return;
    _iptcWindowHighlight = highlight;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) {
        final size = MediaQuery.sizeOf(ctx);
        return Center(
          child: SizedBox(
            width: math.min(1200.0, size.width - 64),
            height: math.min(800.0, size.height - 64),
            child: MediaQuery.withClampedTextScaling(
              minScaleFactor: kSetupTextScale,
              maxScaleFactor: 3,
              child: Material(
                type: MaterialType.transparency,
                child: FfPanel(
                  color: FfTokens.sessionPanel,
                  radius: 16,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _iptcWindowTick,
                    builder: (context, _, __) => _buildIptcWindowBody(ctx),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    _iptcWindowHighlight = null;
    if (!mounted) return;
    setState(_recomputeMissingIptcWarnings);
  }

  /// Saves the IPTC window's values as a named template. Saved templates
  /// live in the user's preferences, which sync to their Firebase account.
  Future<void> _saveIptcTemplateFromWindow(BuildContext dialogContext) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final wire = _iptcInlineWire;
    final wireLabel = await prefs.getCaptionWireLabel(wire);
    final locals = await prefs.getLocalIptcTemplates();
    String labelFor(String name) => WireIptcSpecs.iptcTemplateLabel(
          wire,
          wireLabel: wireLabel,
          templateName: name,
        );
    final taken = <String>{
      for (final t in locals)
        if (t.wireStyle == wire) labelFor(t.displayName).toLowerCase(),
    };
    if (!dialogContext.mounted) return;
    final typed = await showSaveIptcTemplateNameDialog(
      dialogContext,
      wireName: WireIptcSpecs.displayWireLabel(wire, wireLabel),
      takenNames: taken,
    );
    if (typed == null || typed.trim().isEmpty || !mounted) return;
    final name = labelFor(typed.trim());
    if (taken.contains(name.toLowerCase())) {
      showTopToastMessage('A template named “$name” already exists.');
      return;
    }
    final entry = IptcTemplateCatalogEntry(
      id: 'local:${DateTime.now().millisecondsSinceEpoch}',
      wireStyle: wire,
      displayName: name,
      preset: IptcTemplateApplyService.normalizeForPreset(
        _inlineIptcDisplayValues,
        includeInAppGenerated: true,
      ),
    );
    await prefs.saveLocalIptcTemplates([...locals, entry]);
    final signedIn = AuthService.instance.currentUser != null;
    showTopToastMessage(
      signedIn
          ? 'Saved “$name” to your account'
          : 'Saved “$name” on this computer. Sign in to keep it in your '
              'account.',
      duration: const Duration(seconds: 3),
    );
  }

  Widget _buildIptcWindowBody(BuildContext dialogContext) {
    final wire = _filingWireLabel;
    final applying = _iptcSource == _IptcSourceMode.apply;
    final missing = _iptcSource == _IptcSourceMode.files
        ? _hasMissingIptcFields
        : _hasIptcFieldWarnings;
    final subtitle = applying
        ? 'Every photo gets these values from the $wire template.'
        : 'Values from the photos. Anything you type fills that field where '
            'it is blank.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.tag,
                size: 17,
                color: FfTokens.sessionT2,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      applying ? '$wire IPTC template' : 'Photo IPTC',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: FfTokens.sessionTx,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (missing)
                      Text.rich(
                        TextSpan(
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12,
                            color: FfTokens.sessionT3,
                          ),
                          children: [
                            TextSpan(
                              text:
                                  '${_missingCaptionIptc.length + _missingFilingIptc.length} '
                                  'fields missing. They are highlighted below.',
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    else
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          color: FfTokens.sessionT3,
                        ),
                      ),
                  ],
                ),
              ),
              _v7GhostButton(
                icon: PhosphorIconsRegular.floppyDisk,
                label: 'Save template',
                onPressed: () =>
                    unawaited(_saveIptcTemplateFromWindow(dialogContext)),
              ),
              const SizedBox(width: 8),
              _GoTimeButton(
                enabled: true,
                loading: false,
                compact: true,
                label: 'Done',
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ],
          ),
        ),
        _v7Divider(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: _buildV5InlineIptcMenu(glass: true),
          ),
        ),
      ],
    );
  }

  Widget _buildV7Footer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 0, 0),
      child: Row(
        children: [
          Expanded(child: _buildV6Status()),
          // The wire's OK comes first, where Go time then appears.
          if (_iptcUnlocked && !_wireConfirmed)
            TealActionButton(
              label: 'Looks good',
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              onPressed: () => setState(() => _wireConfirmed = true),
            ),
          if (_iptcUnlocked && _wireConfirmed)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _GoTimeButton(
                  enabled: _canGo,
                  loading: _going,
                  compact: false,
                  label: 'Go time',
                  shortcut: '⌘↵',
                  onPressed: () => unawaited(_goTimeFromSetup()),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// Step 1 — centered setup panel (v6).
  Widget _buildV6SetupPanel(
    FfTokens t, {
    required bool narrow,
    bool phone = false,
  }) {
    // Phone: scroll content; fixed header + footer (Mobile New Session.html).
    if (phone) {
      return ColoredBox(
        color: FfTokens.sessionBg,
        child: DefaultTextStyle.merge(
          style: const TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildPhoneNewSessionHeader(),
              Expanded(
                child: ListView(
                  controller: _phoneScrollController,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  children: [
                    _buildPhoneGameRow(),
                    const SizedBox(height: 10),
                    _buildPhonePreviousGamesRow(),
                    const SizedBox(height: 22),
                    _buildPhoneWireSection(),
                    const SizedBox(height: 22),
                    _buildPhoneIptcSection(),
                  ],
                ),
              ),
              _buildPhoneFooter(),
            ],
          ),
        ),
      );
    }

    final imagesField = _setupGate(
      unlocked: _imagesUnlocked,
      child: _buildV5ImagesField(compact: !narrow),
    );
    final game = _buildV6SetupRow(
      label: 'Game',
      narrow: narrow,
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildV6GameField(narrow: true),
                const SizedBox(height: 8),
                imagesField,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildV6GameField(narrow: false)),
                const SizedBox(width: 12),
                SizedBox(width: _templateBtnWidth, child: imagesField),
              ],
            ),
    );
    final wire = _buildV6SetupRow(
      label: 'Wire',
      narrow: narrow,
      child: _setupGate(
        unlocked: _wireUnlocked,
        child: _buildV6WireRow(narrow: narrow),
      ),
    );
    final iptc = _buildV6SetupRow(
      label: 'IPTC',
      narrow: narrow,
      showDivider: false,
      expand: true,
      child: _setupGate(
        unlocked: _iptcUnlocked,
        child: _buildV6IptcField(narrow: narrow),
      ),
    );
    final go = _buildV6ActionRow(
      showBack: false,
      onGo: () => unawaited(_goTimeFromSetup()),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            game,
            wire,
            Expanded(child: iptc),
            go,
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Phone New Session (Mobile New Session.html)
  // ---------------------------------------------------------------------------

  static final _kPhoneSectionLabel = TextStyle(
    fontFamily: FfTokens.fontFamily,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.32, // .12em at 11px
    color: FfTokens.sessionT3,
  );

  static final _kPhoneFieldLabel = TextStyle(
    fontFamily: FfTokens.fontFamily,
    fontSize: 10,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.2, // .12em at 10px
    color: FfTokens.sessionT3,
    height: 1.2,
  );

  String _phoneUserInitials() {
    final user = AuthService.instance.currentUser;
    final name = user?.displayName?.trim() ??
        CurrentUserService.currentDisplayName()?.trim() ??
        '';
    if (name.isNotEmpty) {
      final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
      final letters = parts.map((p) => p[0]).take(2).join();
      if (letters.isNotEmpty) return letters.toUpperCase();
    }
    final local = (user?.email ?? '').split('@').first.trim();
    if (local.length >= 2) return local.substring(0, 2).toUpperCase();
    if (local.isNotEmpty) return local.toUpperCase();
    return 'MB';
  }

  /// Friendly photos title — never raw `/var/mobile/…` paths on iOS.
  String _phonePhotosTitle() {
    if (!_folderChosen) return 'Choose photos';
    final path = _folderPath!;
    var base = p.basename(path);
    // Dated game folders → short away @ home (home last).
    final isDatedGame = RegExp(r'^\d{4}-\d{2}-\d{2}\b').hasMatch(base);
    if (isDatedGame) return formatPreviousGameLabel(base);

    final looksSandbox = path.contains('/var/mobile/') ||
        path.contains('/Containers/') ||
        path.contains('/Application/') ||
        path.contains('/data/user/');
    if (looksSandbox || base.isEmpty) {
      final lower = base.toLowerCase();
      if (lower == 'flofile' || lower == 'flo file') {
        base = 'FloFile';
      } else if (lower == 'games') {
        base = 'Games';
      } else if (lower == 'dcim' ||
          lower == 'camera roll' ||
          lower == '100apple') {
        base = 'Camera Roll';
      } else if (looksSandbox) {
        base = 'Photos';
      }
    }
    final date = _phoneFolderDateLabel(path);
    if (date == null) return base;
    return '$base · $date';
  }

  String? _phoneFolderDateLabel(String path) {
    try {
      final mod = Directory(path).statSync().modified.toLocal();
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      return '${months[mod.month - 1]} ${mod.day}';
    } catch (_) {
      return null;
    }
  }

  String get _phoneCaptionTemplateName {
    final token = _selectedStyleToken;
    if (token != null && CaptionStyleCatalog.isCustomMenuToken(token)) {
      return _styleCatalog?.labelFor(token) ?? 'Custom';
    }
    return 'Default';
  }

  String get _phoneIptcHint {
    switch (_iptcSource) {
      case _IptcSourceMode.apply:
        return 'Every photo gets the wire\'s IPTC template.';
      case _IptcSourceMode.fill:
        return 'Keeps each photo\'s IPTC; fills only empty fields from the '
            'template.';
      case _IptcSourceMode.files:
        return 'Reads place and date from each photo\'s own IPTC. FloFile '
            'writes caption, headline, keywords and personality on save.';
    }
  }

  Widget _buildPhoneNewSessionHeader() {
    // Same top chrome pattern as Settings / caption workspace: flush under
    // the Dynamic Island via SafeArea, no extra top gap.
    return MobileSafeHeader(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'New session',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                  color: FfTokens.sessionTx,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            _buildPhoneAvatarPill(),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneAvatarPill() {
    final initials = _phoneUserInitials();
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, previewAsNonAdmin, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: captionV2ForceMobilePreview,
          builder: (context, mobileOn, _) {
            final isAdmin = AdminService.isActuallyAdminSync();
            final adminOn = isAdmin && !previewAsNonAdmin;
            return MenuAnchor(
              alignmentOffset: const Offset(0, 6),
              consumeOutsideTap: true,
              style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll(FfTokens.nocturneSf),
                surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
                elevation: WidgetStatePropertyAll(12),
                padding: WidgetStatePropertyAll(EdgeInsets.all(5)),
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                    side: BorderSide(color: FfTokens.nocturneLn2),
                  ),
                ),
                shadowColor: WidgetStatePropertyAll(Color(0x80000000)),
              ),
              builder: (context, controller, _) {
                return _Pressable(
                  height: 36,
                  radius: 18,
                  padding: const EdgeInsets.fromLTRB(3, 0, 4, 0),
                  color: FfTokens.nocturneSf,
                  hoverColor: FfTokens.sessionHv,
                  semanticLabel: 'Account menu',
                  onPressed: () {
                    if (controller.isOpen) {
                      controller.close();
                    } else {
                      controller.open();
                    }
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 30,
                        height: 30,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: FfTokens.nocturneAccentDeep,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                initials,
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  height: 1,
                                  color: FfTokens.sessionTx,
                                ),
                              ),
                            ),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: FfTokens.gold,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: FfTokens.nocturneSf,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 2),
                      PhosphorIcon(
                        PhosphorIconsRegular.caretDown,
                        size: 16,
                        color: FfTokens.sessionT2,
                      ),
                    ],
                  ),
                );
              },
              menuChildren: [
                if (isAdmin)
                  MenuItemButton(
                    onPressed: () {
                      AdminService.setPreviewAsNonAdmin(adminOn);
                    },
                    child: SizedBox(
                      width: 220,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              adminOn ? 'Admin on' : 'Admin off',
                              style: TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: adminOn
                                    ? FfTokens.gold
                                    : FfTokens.sessionTx,
                              ),
                            ),
                          ),
                          Text(
                            adminOn ? 'On' : 'Off',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color:
                                  adminOn ? FfTokens.gold : FfTokens.sessionT3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (isAdmin && adminOn)
                  MenuItemButton(
                    onPressed: () {
                      captionV2ForceMobilePreview.value = !mobileOn;
                    },
                    child: SizedBox(
                      width: 220,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Layout',
                              style: TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: FfTokens.sessionTx,
                              ),
                            ),
                          ),
                          Text(
                            mobileOn ? 'Phone' : 'Desktop',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: FfTokens.sessionT3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                MenuItemButton(
                  onPressed: () {
                    unawaited(
                      showDialog<void>(
                        context: context,
                        builder: (_) => const PreferencesDialog(),
                      ),
                    );
                  },
                  child: SizedBox(
                    width: 220,
                    child: Text(
                      'Settings',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: FfTokens.sessionTx,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPhoneGameFieldLabel({
    required String text,
    bool favorite = false,
  }) {
    return SizedBox(
      height: 12,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(text, style: _kPhoneFieldLabel),
          ),
          if (favorite) ...[
            const SizedBox(width: 4),
            PhosphorIcon(
              PhosphorIconsFill.star,
              size: 10,
              color: FfTokens.gold,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPhoneGameRow() {
    final awayFav = _awayTeam != null &&
        (_favoriteAway == _awayTeam || _favoriteTeamNames.contains(_awayTeam));
    final homeFav = _homeTeam != null &&
        (_favoriteHome == _homeTeam || _favoriteTeamNames.contains(_homeTeam));

    final league = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildPhoneGameFieldLabel(text: 'LEAGUE'),
        const SizedBox(height: 6),
        _buildPhoneLeagueBox(),
      ],
    );

    final away = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPhoneGameFieldLabel(text: 'AWAY', favorite: awayFav),
        const SizedBox(height: 6),
        _TeamDropdown(
          menuId: 0,
          openMenuId: _openMenuId,
          label: 'Away',
          value: _awayTeam,
          teams: _sortedTeams(exclude: _homeTeam),
          enabled: _teamsUnlocked && !_loadingTeams,
          sideFavorite: _favoriteAway,
          favoriteNames: _favoriteTeamNames,
          focusNode: _awayFocus,
          hideLabel: true,
          abbrOnly: true,
          fieldHeight: 40,
          hintText: _sportChosen ? '—' : '—',
          onChanged: _setAwayTeam,
          onToggleFavorite: (team) =>
              unawaited(_toggleFavoriteTeam(team, isHome: false)),
          onMenuOpenChanged: (open) => setState(() {
            _openMenuId = open ? 0 : (_openMenuId == 0 ? null : _openMenuId);
          }),
        ),
      ],
    );

    final home = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPhoneGameFieldLabel(text: 'HOME', favorite: homeFav),
        const SizedBox(height: 6),
        _TeamDropdown(
          menuId: 1,
          openMenuId: _openMenuId,
          label: 'Home',
          value: _homeTeam,
          teams: _sortedTeams(exclude: _awayTeam),
          enabled: _teamsUnlocked && !_loadingTeams,
          sideFavorite: _favoriteHome,
          favoriteNames: _favoriteTeamNames,
          focusNode: _homeFocus,
          hideLabel: true,
          abbrOnly: true,
          fieldHeight: 40,
          hintText: _sportChosen ? '—' : '—',
          onChanged: _setHomeTeam,
          onToggleFavorite: (team) =>
              unawaited(_toggleFavoriteTeam(team, isHome: true)),
          onMenuOpenChanged: (open) => setState(() {
            _openMenuId = open ? 1 : (_openMenuId == 1 ? null : _openMenuId);
          }),
        ),
      ],
    );

    final swap = Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: _Pressable(
        height: 30,
        width: 30,
        radius: 15,
        padding: EdgeInsets.zero,
        color: FfTokens.nocturneSf,
        hoverColor: FfTokens.sessionHv,
        borderColor: FfTokens.sessionLn2,
        borderWidth: 1,
        semanticLabel: 'Swap home and away',
        onPressed: _teamsUnlocked ? _swapTeams : null,
        child: PhosphorIcon(
          PhosphorIconsRegular.arrowsLeftRight,
          size: 14,
          color: FfTokens.sessionT2,
        ),
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        league,
        const SizedBox(width: 6),
        Expanded(child: _setupGate(unlocked: _teamsUnlocked, child: away)),
        const SizedBox(width: 6),
        swap,
        const SizedBox(width: 6),
        Expanded(child: _setupGate(unlocked: _teamsUnlocked, child: home)),
      ],
    );
  }

  Widget _buildPhoneLeagueBox() {
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, _, __) {
        final label = _sportChosen ? _leagueLabel(_sport!) : 'League';
        return Builder(
          builder: (fieldContext) {
            return _Pressable(
              height: 40,
              radius: 10,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              color: FfTokens.sessionEl,
              hoverColor: FfTokens.sessionHv,
              semanticLabel: 'League',
              onPressed: _leagueUnlocked
                  ? () async {
                      final box = fieldContext.findRenderObject() as RenderBox?;
                      if (box == null || !box.hasSize) return;
                      final origin = box.localToGlobal(Offset.zero);
                      final picked = await showFfMenu<String>(
                        context: fieldContext,
                        anchorGlobal: origin & box.size,
                        width: math.max(box.size.width, 180),
                        colors: FfMenuColors.session,
                        choices: [
                          for (final sport in _sports)
                            FfMenuChoice<String>(
                              value: sport,
                              selected: sport == _sport,
                              child: Text(
                                _leagueLabel(sport),
                                style: const TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      );
                      if (picked?.value == null) return;
                      _selectSport(picked!.value!);
                    }
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(
                    _sportIcon(_sport),
                    size: 15,
                    color: FfTokens.sessionT2,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _sportChosen
                          ? FfTokens.sessionTx
                          : FfTokens.sessionT3,
                    ),
                  ),
                  const SizedBox(width: 4),
                  PhosphorIcon(
                    PhosphorIconsRegular.caretDown,
                    size: 11,
                    color: FfTokens.sessionT3,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPhoneSectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text.toUpperCase(), style: _kPhoneSectionLabel),
    );
  }

  Widget _buildPhoneField({
    required IconData icon,
    required String title,
    String? trailing,
    required IconData caret,
    required VoidCallback? onPressed,
    double height = 44,
  }) {
    return _Pressable(
      height: height,
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: FfTokens.sessionEl,
      hoverColor: FfTokens.sessionHv,
      onPressed: onPressed,
      child: Row(
        children: [
          PhosphorIcon(icon, size: 16, color: FfTokens.sessionT2),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: FfTokens.sessionTx,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(
              trailing,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: FfTokens.sessionT2,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
          const SizedBox(width: 6),
          PhosphorIcon(caret, size: 13, color: FfTokens.sessionT3),
        ],
      ),
    );
  }

  /// Always available under Game — reopen / delete dated FloFile folders.
  Widget _buildPhonePreviousGamesRow() {
    final chosen = _folderChosen && _mobileFolderPinned;
    final title = _pickingFolder
        ? 'Opening…'
        : (chosen ? _phonePhotosTitle() : 'Previous games');
    final photoLabel =
        !chosen ? null : (_imageCount == 1 ? '1 photo' : '$_imageCount photos');
    return _buildPhoneField(
      icon: PhosphorIconsRegular.clockCounterClockwise,
      title: title,
      trailing: photoLabel,
      caret: PhosphorIconsRegular.caretRight,
      height: 40,
      onPressed:
          _pickingFolder ? null : () => unawaited(_openMobilePreviousGames()),
    );
  }

  Widget _buildPhoneWireSection() {
    final options = _wireStepOptions;
    final selected = _selectedStyleToken;
    final current = options.any((o) => o.$1 == selected)
        ? selected
        : (options.isNotEmpty ? options.first.$1 : null);
    final wireLabel = current == null
        ? (_loadingStyles ? 'Loading…' : 'Select wire')
        : options.where((o) => o.$1 == current).map((o) => o.$2).firstOrNull ??
            'Select wire';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPhoneSectionLabel('Wire'),
        _setupGate(
          unlocked: _wireUnlocked,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Builder(
                builder: (fieldContext) {
                  return _Pressable(
                    height: 50,
                    radius: 12,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    color: FfTokens.sessionEl,
                    hoverColor: FfTokens.sessionHv,
                    semanticLabel: 'Wire',
                    onPressed: !_loadingStyles && options.isNotEmpty
                        ? () async {
                            final box =
                                fieldContext.findRenderObject() as RenderBox?;
                            if (box == null || !box.hasSize) return;
                            final origin = box.localToGlobal(Offset.zero);
                            final picked = await showFfMenu<String>(
                              context: fieldContext,
                              anchorGlobal: origin & box.size,
                              width: box.size.width,
                              colors: FfMenuColors.session,
                              choices: [
                                for (final o in options)
                                  FfMenuChoice<String>(
                                    value: o.$1,
                                    selected: o.$1 == current,
                                    child: Text(
                                      o.$2,
                                      style: const TextStyle(
                                        fontFamily: FfTokens.fontFamily,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                            if (picked?.value == null) return;
                            unawaited(_selectStyle(picked!.value!));
                          }
                        : null,
                    child: Row(
                      children: [
                        PhosphorIcon(
                          _wireIconFor(current),
                          size: 18,
                          color: FfTokens.sessionT2,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            wireLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: current != null
                                  ? FfTokens.sessionTx
                                  : FfTokens.sessionT3,
                            ),
                          ),
                        ),
                        PhosphorIcon(
                          PhosphorIconsRegular.caretDown,
                          size: 14,
                          color: FfTokens.sessionT3,
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _buildPhoneField(
                icon: PhosphorIconsRegular.textAa,
                title: 'Caption template',
                trailing: _phoneCaptionTemplateName,
                caret: PhosphorIconsRegular.caretRight,
                onPressed:
                    _canOpenCaptionTemplate ? _toggleCaptionTemplateStep : null,
              ),
              const SizedBox(height: 8),
              _buildPhoneCaptionExample(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPhoneCaptionExample() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'EXAMPLE',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
              color: FfTokens.sessionT3,
            ),
          ),
          const SizedBox(height: 4),
          Builder(
            builder: (context) {
              final game = _buildPreviewGameInfo();
              return _CaptionPreviewLive(
                sport: _sport,
                awayTeam: _awayTeam,
                homeTeam: _homeTeam,
                gameInfo: game,
                previewPlayers: _captionPreviewPlayers,
                sampleSeed: _captionPreviewSeed,
                template: _captionTemplateForGame(game) ?? _captionTemplate,
                gettyNbaeNote: _gettyNoteIsNbae,
                fontSize: 13,
                maxLines: 3,
                phoneExample: true,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneIptcSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPhoneSectionLabel('IPTC'),
        _setupGate(
          unlocked: _iptcUnlocked,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PhoneIptcSegmented(
                value: _iptcSource,
                onChanged: (next) => unawaited(_setIptcSource(next)),
              ),
              const SizedBox(height: 8),
              Text(
                _phoneIptcHint,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  height: 16 / 12,
                  color: FfTokens.sessionT2,
                ),
              ),
              const SizedBox(height: 8),
              _buildPhoneInlineIptc(),
            ],
          ),
        ),
      ],
    );
  }

  /// Phone New Session IPTC cards — no outer chrome (Mobile IPTC.html).
  Widget _buildPhoneInlineIptc() {
    if (!_folderChosen) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Choose photos to see IPTC fields.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12,
            color: FfTokens.sessionT3,
          ),
        ),
      );
    }
    if (_scanningIptc) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final source = _iptcSource;
    final fromFiles = source == _IptcSourceMode.files;
    final onTemplate = !fromFiles;
    final applyMode = source == _IptcSourceMode.apply;
    final styleLabel = _styleCatalog == null
        ? 'IPTC template'
        : _styleCatalog!.labelFor(
            _selectedStyleToken ?? _styleCatalog!.activeToken,
          );
    return IptcTemplateEditor(
      key: ValueKey(
        'phone-iptc-${_iptcInlineWire.name}-'
        '${applyMode ? 'apply' : 'keep'}',
      ),
      wire: _iptcInlineWire,
      templates: const [],
      selectedTemplateId: '',
      values: _inlineIptcDisplayValues,
      foundInFilesKeys: _iptcKeysFoundInFiles,
      templateUpdateKeys:
          source == _IptcSourceMode.fill ? _iptcFillUpdateKeys : const {},
      revision: _iptcInlineRevision,
      fieldsEnabled: true,
      onTemplateSelected: (_) {},
      onValueChanged: _onInlineIptcValueChanged,
      onLoadTemplate: applyMode ? _loadExternalIptcTemplate : null,
      onClearTemplate: fromFiles ? null : _clearInlineIptcTemplate,
      onSaveTemplate: null,
      loadEnabled: applyMode && !_loadingExternalIptc,
      clearEnabled: onTemplate,
      loadingTemplate: _loadingExternalIptc,
      embedded: true,
      phoneLayout: true,
      showTemplateControls: false,
      templatePageHeader: false,
      title: fromFiles ? 'From files' : 'TEMPLATE PAGE',
      subtitle: null,
      captionTemplate: _captionTemplate,
      captionStyleLabel: styleLabel,
      initialMissingHighlight: null,
      phoneSessionController: _phoneIptcSession,
      onCancel: () {},
      onDone: () {},
    );
  }

  void _jumpPhoneToMissingIptc() {
    if (_iptcSource == _IptcSourceMode.files) {
      unawaited(_setIptcSource(_IptcSourceMode.fill, refresh: false));
    }
    _phoneIptcSession.focusFirstMissing(_preferredMissingHighlight);
  }

  Widget _buildPhoneFooter() {
    final missingCount = _missingCaptionIptc.length + _missingFilingIptc.length;
    final setupReady = _setupStep == 1 &&
        _sportChosen &&
        _awayFilled &&
        _homeFilled &&
        _folderChosen &&
        _wireChosen;
    final showMissing = setupReady && _hasMissingIptcFields;
    final showAllSet = setupReady && !_hasMissingIptcFields;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;

    Widget status;
    if (showMissing) {
      final fieldWord = missingCount == 1 ? 'field' : 'fields';
      status = _Pressable(
        height: 28,
        radius: 8,
        padding: EdgeInsets.zero,
        color: Colors.transparent,
        hoverColor: Colors.transparent,
        onPressed: _jumpPhoneToMissingIptc,
        child: Row(
          children: [
            PhosphorIcon(
              PhosphorIconsFill.warningCircle,
              size: 16,
              color: FfTokens.gold,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$missingCount IPTC $fieldWord missing for $_filingWireLabel',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.left,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: FfTokens.gold,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            PhosphorIcon(
              PhosphorIconsRegular.caretRight,
              size: 14,
              color: FfTokens.sessionT3,
            ),
          ],
        ),
      );
    } else if (showAllSet) {
      status = Row(
        children: [
          PhosphorIcon(
            PhosphorIconsFill.checkCircle,
            size: 16,
            color: FfTokens.sessionOk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'All $_filingWireLabel IPTC fields set',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: FfTokens.sessionOk,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
    } else {
      status = _buildV6Status();
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: FfTokens.sessionLn),
        ),
      ),
      padding: EdgeInsets.fromLTRB(12, 8, 12, 10 + bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          status,
          const SizedBox(height: 10),
          _GoTimeButton(
            enabled: _canGo,
            loading: _going,
            compact: false,
            fullWidth: true,
            height: 52,
            label: 'Go time',
            shortcut: '',
            showShortcut: false,
            onPressed: () => unawaited(_goTimeFromSetup()),
          ),
        ],
      ),
    );
  }

  Widget _buildV6SetupRow({
    required String label,
    required Widget child,
    required bool narrow,
    bool showDivider = true,
    bool expand = false,
  }) {
    final body = narrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label, style: _kSectionLabel),
              const SizedBox(height: 4),
              if (expand) Expanded(child: child) else child,
            ],
          )
        : Row(
            crossAxisAlignment:
                expand ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                height: expand ? null : 34,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: EdgeInsets.only(top: expand ? 8 : 8),
                    child: Text(label, style: _kSectionLabel),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: child),
            ],
          );
    return Container(
      padding: EdgeInsets.fromLTRB(8, expand ? 6 : 8, 8, expand ? 4 : 8),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: FfTokens.sessionLn),
              ),
            )
          : null,
      child: expand ? SizedBox.expand(child: body) : body,
    );
  }

  Widget _buildV6TemplateButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool active = false,
    bool fullWidth = false,
  }) {
    return SizedBox(
      width: fullWidth ? null : _templateBtnWidth,
      child: _Pressable(
        height: 34,
        radius: 8,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        color: active ? FfTokens.nocturneAccentSoft : Colors.transparent,
        hoverColor: FfTokens.sessionHv,
        hoverForeground: true,
        foreground: active ? FfTokens.sessionTx : FfTokens.sessionT2,
        borderColor: active ? FfTokens.nocturneAccentEdge : FfTokens.sessionLn,
        borderWidth: 1,
        semanticLabel: label,
        semanticSelected: active,
        onPressed: onPressed,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PhosphorIcon(icon, size: 14),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildV6WireRow({required bool narrow}) {
    final options = _wireStepOptions;
    final selected = _selectedStyleToken;
    final current = options.any((o) => o.$1 == selected)
        ? selected
        : (options.isNotEmpty ? options.first.$1 : null);
    final wireField = _SessionSelect(
      value: current,
      hint: _loadingStyles ? 'Loading…' : 'Select wire',
      semanticLabel: 'Wire',
      enabled: !_loadingStyles && options.isNotEmpty,
      height: 34,
      fontSize: 13,
      leading: PhosphorIcon(
        _wireIconFor(current),
        size: 15,
        color: FfTokens.sessionT3,
      ),
      options: options,
      onChanged: (token) => unawaited(_selectStyle(token)),
    );
    final captionBtn = _buildV6TemplateButton(
      icon: PhosphorIconsRegular.textAa,
      label: 'Caption template',
      active: _setupStep == 2,
      fullWidth: true,
      onPressed: _canOpenCaptionTemplate ? _toggleCaptionTemplateStep : null,
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          wireField,
          const SizedBox(height: 6),
          captionBtn,
          const SizedBox(height: 6),
          _buildV6WireCaptionPreview(),
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: _templateBtnWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                wireField,
                const SizedBox(height: 6),
                captionBtn,
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: _buildV6WireCaptionPreview(fillHeight: true)),
        ],
      ),
    );
  }

  Widget _buildV6WireCaptionPreview({bool fillHeight = false}) {
    final game = _buildPreviewGameInfo();
    final previewText = _CaptionPreviewLive(
      sport: _sport,
      awayTeam: _awayTeam,
      homeTeam: _homeTeam,
      gameInfo: game,
      previewPlayers: _captionPreviewPlayers,
      sampleSeed: _captionPreviewSeed,
      template: _captionTemplateForGame(game) ?? _captionTemplate,
      gettyNbaeNote: _gettyNoteIsNbae,
      fontSize: 12,
      maxLines: fillHeight ? 4 : 2,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.topLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Caption Example (Randomly generated)',
            style: _kSectionLabel,
          ),
          const SizedBox(height: 3),
          if (fillHeight) Expanded(child: previewText) else previewText,
        ],
      ),
    );
  }

  Widget _buildV6GameField({required bool narrow}) {
    final league = SizedBox(
      width: narrow ? null : 112,
      child: _buildV5LeagueField(),
    );
    final away = _TeamDropdown(
      menuId: 0,
      openMenuId: _openMenuId,
      label: 'Away',
      value: _awayTeam,
      teams: _sortedTeams(exclude: _homeTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteAway,
      favoriteNames: _favoriteTeamNames,
      focusNode: _awayFocus,
      hideLabel: true,
      fieldHeight: 34,
      hintText: _sportChosen ? 'Select team' : 'Pick a league first',
      onChanged: _setAwayTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: false)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 0 : (_openMenuId == 0 ? null : _openMenuId);
      }),
    );
    final home = _TeamDropdown(
      menuId: 1,
      openMenuId: _openMenuId,
      label: 'Home',
      value: _homeTeam,
      teams: _sortedTeams(exclude: _awayTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteHome,
      favoriteNames: _favoriteTeamNames,
      focusNode: _homeFocus,
      hideLabel: true,
      fieldHeight: 34,
      hintText: _sportChosen ? 'Select team' : 'Pick a league first',
      onChanged: _setHomeTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: true)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 1 : (_openMenuId == 1 ? null : _openMenuId);
      }),
    );
    final swap = _Pressable(
      height: 32,
      width: 32,
      radius: 8,
      padding: EdgeInsets.zero,
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      semanticLabel: 'Swap home and away',
      onPressed: _teamsUnlocked ? _swapTeams : null,
      child: PhosphorIcon(
        PhosphorIconsRegular.arrowsLeftRight,
        size: 16,
        color: FfTokens.sessionT3,
      ),
    );
    final teams = _setupGate(
      unlocked: _teamsUnlocked,
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                away,
                const SizedBox(height: 6),
                Center(child: Transform.rotate(angle: 1.5708, child: swap)),
                const SizedBox(height: 6),
                home,
              ],
            )
          : Row(
              children: [
                Expanded(child: away),
                const SizedBox(width: 6),
                swap,
                const SizedBox(width: 6),
                Expanded(child: home),
              ],
            ),
    );

    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          league,
          const SizedBox(height: 6),
          teams,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            league,
            const SizedBox(width: 6),
            Expanded(child: teams),
          ],
        ),
        const SizedBox(height: 4),
        _setupGate(
          unlocked: _teamsUnlocked,
          child: Row(
            children: [
              SizedBox(width: 112),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Away',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ),
              SizedBox(width: 38),
              Expanded(
                child: Text(
                  'Home',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildV6IptcField({required bool narrow, bool phone = false}) {
    final applyMode = _iptcSource == _IptcSourceMode.apply;
    final menu = _buildV5InlineIptcMenu(phone: phone);
    return Column(
      mainAxisSize: phone ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _V5Segmented<_IptcSourceMode>(
          value: _iptcSource,
          small: true,
          selectedColor:
              applyMode ? FfTokens.sessionHot : FfTokens.nocturneAccentSoft,
          selectedBorder:
              applyMode ? FfTokens.nocturneAc : FfTokens.nocturneAccentEdge,
          onChanged: (next) => unawaited(_setIptcSource(next)),
          options: const [
            (_IptcSourceMode.apply, 'Apply IPTC Template'),
            (_IptcSourceMode.fill, 'Fill Partial Gaps in IPTC'),
            (_IptcSourceMode.files, 'Use Existing IPTC in Files'),
          ],
        ),
        const SizedBox(height: 6),
        _buildV6IptcNote(),
        const SizedBox(height: 6),
        if (phone) menu else Expanded(child: menu),
      ],
    );
  }

  Widget _buildV6IptcNote() {
    final warn = _iptcSource == _IptcSourceMode.files
        ? _hasMissingIptcFields
        : _hasIptcFieldWarnings;
    if (!warn) return const SizedBox.shrink();

    final iconColor = _iptcSource == _IptcSourceMode.apply
        ? FfTokens.nocturneAc
        : (_missingCaptionIptc.isNotEmpty
            ? _captionWarnColor
            : _filingWarnColor);
    final applyMode = _iptcSource == _IptcSourceMode.apply;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: applyMode ? FfTokens.sessionHot : FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(8),
        border: applyMode ? Border.all(color: FfTokens.nocturneAc) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhosphorIcon(
            PhosphorIconsFill.warningCircle,
            size: 14,
            color: iconColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  height: 1.3,
                  color: FfTokens.sessionT2,
                ),
                children: [
                  TextSpan(
                    text: 'Fields missing: ',
                    style: TextStyle(
                      color: FfTokens.sessionTx,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  ..._missingIptcNameSpans(),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildV6ActionRow({
    required bool showBack,
    required VoidCallback onGo,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: FfTokens.sessionLn)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          8,
          8,
          8,
          4 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        child: Row(
          children: [
            Expanded(child: _buildV6Status()),
            if (showBack) ...[
              _buildStepBackButton(
                onPressed: _going ? null : () => _showSetupStep(1),
              ),
              const SizedBox(width: 8),
            ],
            if (_aiFolderAvailable) ...[
              _buildAiFolderSwitch(),
              const SizedBox(width: 12),
            ],
            _GoTimeButton(
              enabled: _canGo,
              loading: _going,
              compact: false,
              label: 'Go time',
              shortcut: '⌘↵',
              onPressed: onGo,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildV6Status() {
    final missingCount = _missingCaptionIptc.length + _missingFilingIptc.length;
    if (_setupStep == 1) {
      if (_folderFirst && !_folderChosen) {
        return _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Choose the game folder to start',
        );
      }
      if (!_sportChosen) {
        return _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Pick a league to continue',
        );
      }
      if (!_awayFilled || !_homeFilled) {
        return _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Pick both teams to continue',
        );
      }
      if (!_folderChosen) {
        return _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Choose an images folder',
        );
      }
      if (!_wireChosen) {
        return _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Choose Getty, Imagn, AP, or CP',
        );
      }
      if (_hasMissingIptcFields && !_folderFirst) {
        return _FooterStatus(
          icon: PhosphorIconsFill.warningCircle,
          iconColor: FfTokens.sessionWarn,
          linkLabel: '$missingCount IPTC fields missing for $_filingWireLabel',
          onLink: () => unawaited(_openIptcForMissingFields()),
        );
      }
      return _FooterStatus(
        icon: PhosphorIconsFill.checkCircle,
        iconColor: FfTokens.sessionOk,
        text: 'Ready',
      );
    }
    if (_iptcSource == _IptcSourceMode.files) {
      if (_hasMissingIptcFields) {
        return _FooterStatus(
          icon: PhosphorIconsFill.warningCircle,
          iconColor: FfTokens.sessionWarn,
          linkLabel:
              '$missingCount IPTC fields missing — type one to fill gaps',
          onLink: () => unawaited(_openIptcForMissingFields()),
        );
      }
      return _FooterStatus(
        icon: PhosphorIconsRegular.fileMagnifyingGlass,
        iconColor: FfTokens.sessionT3,
        text: 'Underlined values are read from each file',
      );
    }
    if (_hasIptcFieldWarnings) {
      return _FooterStatus(
        icon: PhosphorIconsFill.warningCircle,
        iconColor: FfTokens.sessionWarn,
        linkLabel:
            'IPTC warning — $missingCount fields missing to file to $_filingWireLabel',
        onLink: () => unawaited(_openIptcForMissingFields()),
      );
    }
    return _FooterStatus(
      icon: PhosphorIconsFill.checkCircle,
      iconColor: FfTokens.sessionOk,
      text: 'IPTC template complete',
    );
  }

  Widget _buildStepBackButton({required VoidCallback? onPressed}) {
    return _Pressable(
      height: 38,
      radius: 9,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: Colors.transparent,
      hoverColor: onPressed == null ? Colors.transparent : FfTokens.sessionHv,
      hoverForeground: onPressed != null,
      foreground: onPressed == null
          ? FfTokens.sessionT3.withValues(alpha: 0.35)
          : FfTokens.sessionT2,
      onPressed: onPressed,
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PhosphorIcon(PhosphorIconsRegular.arrowLeft, size: 15),
          SizedBox(width: 8),
          Text(
            'Back',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(width: 8),
          _KbdHint('Esc'),
        ],
      ),
    );
  }

  Widget _buildV5SetupRow({
    required String label,
    required Widget child,
    bool showDivider = true,
    double topPadding = 14,
    double bottomPadding = 14,
  }) {
    return Container(
      padding: EdgeInsets.fromLTRB(10, topPadding, 10, bottomPadding),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: FfTokens.sessionLn),
              ),
            )
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = constraints.maxWidth < 520;
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: _kSectionLabel),
                const SizedBox(height: 6),
                child,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                height: 40,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(label, style: _kSectionLabel),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(child: child),
            ],
          );
        },
      ),
    );
  }

  Widget _buildV4FieldHeader({
    required String label,
    Widget? trailing,
  }) {
    // Fixed height so Images / League / Teams boxes stay aligned even when
    // a column has no trailing control (e.g. Images has no Change link).
    return SizedBox(
      height: 24,
      child: Row(
        children: [
          Text(label, style: _kSectionLabel),
          const Spacer(),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildV4LinkButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return _Pressable(
      height: 24,
      radius: 6,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      hoverForeground: true,
      foreground: FfTokens.sessionT3,
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PhosphorIcon(icon, size: 14),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildV5ImagesField({bool compact = false}) {
    final chosen = _folderChosen;
    final buttonLabel = _pickingFolder
        ? 'Opening…'
        : (chosen ? 'Change folder' : 'Choose a folder…');
    final path = chosen ? _folderPath! : '';
    final photoLabel =
        chosen ? (_imageCount == 1 ? '1 photo' : '$_imageCount photos') : '';
    final button = _Pressable(
      height: 34,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: _folderDragOver ? FfTokens.sessionOnSoft : FfTokens.sessionEl,
      hoverColor: FfTokens.sessionHv,
      borderColor: _folderDragOver ? FfTokens.sessionOn : Colors.transparent,
      borderWidth: _folderDragOver ? 1 : 0,
      onPressed: _pickingFolder ? null : _pickFolder,
      child: Row(
        children: [
          PhosphorIcon(
            chosen
                ? PhosphorIconsRegular.folder
                : PhosphorIconsRegular.folderSimpleDashed,
            size: 15,
            color: FfTokens.sessionT3,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              buttonLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: chosen ? FontWeight.w600 : FontWeight.w500,
                color: chosen ? FfTokens.sessionTx : FfTokens.sessionT3,
              ),
            ),
          ),
        ],
      ),
    );
    final Widget body;
    if (compact) {
      // Sits beside Game: button aligns with teams, caption with Away/Home.
      final caption = chosen
          ? (photoLabel.isEmpty ? p.basename(path) : photoLabel)
          : 'Images';
      body = Tooltip(
        message: chosen ? path : 'Choose an images folder',
        waitDuration: const Duration(milliseconds: 400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            button,
            const SizedBox(height: 4),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: FfTokens.sessionT3,
              ),
            ),
          ],
        ),
      );
    } else {
      body = Row(
        children: [
          SizedBox(width: _templateBtnWidth, child: button),
          if (chosen) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: FfTokens.sessionT2,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              photoLabel,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: FfTokens.sessionT3,
              ),
            ),
          ],
        ],
      );
    }
    return DropTarget(
      onDragEntered: (_) => setState(() => _folderDragOver = true),
      onDragExited: (_) => setState(() => _folderDragOver = false),
      onDragDone: _onFolderDropped,
      child: body,
    );
  }

  Future<void> _persistInlineIptcTemplate() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final wire = _iptcInlineWire;
    // One source of truth with the on-screen model for the active mode.
    // Apply: template only. Fill: full display (files + typed gap fills) so
    // ingest never falls back to a stale Apply-template for untouched fields.
    final toWrite = _iptcTemplateForWrite;
    final preset = IptcTemplateApplyService.normalizeForPreset(
      toWrite,
      includeInAppGenerated: true,
    );
    if (_iptcSource == _IptcSourceMode.fill) {
      // Ingest reads selected_metadata_preset. Do not overwrite the saved
      // Apply wire preset with file-derived Fill values.
      final sp = await SharedPreferences.getInstance();
      if (preset.isEmpty) {
        await sp.remove('selected_metadata_preset');
      } else {
        await sp.setString('selected_metadata_preset', json.encode(preset));
      }
    } else if (_iptcSource == _IptcSourceMode.apply) {
      await prefs.saveIptcWirePreset(wire, preset: preset, sport: _sport);
      await prefs.syncActiveMetadataPresetFromWire(wire, sport: _sport);
    }
    if (!mounted) return;
    setState(() {
      // Caption example uses values that will actually land on files.
      _iptcPanelForPreview = Map<String, String>.from(_inlineIptcDisplayValues);
    });
  }

  void _onInlineIptcValueChanged(String storageKey, String value) {
    // Existing IPTC + typing a gap → promote to Fill Partial Gaps in the
    // same setState so focus stays (editor key treats files/fill as one).
    final promotingFromFiles = _iptcSource == _IptcSourceMode.files;
    if (promotingFromFiles) _iptcSourceManual = true;
    // Do not bump [_iptcInlineRevision] here — that remounts every field
    // (ValueKey includes revision) and drops focus after the first character.
    setState(() {
      if (promotingFromFiles) {
        _iptcMode = IptcApplyMode.onImport;
        _iptcAppliedElsewhere = false;
        _iptcFillGapsOnly = true;
        _iptcStatus = 'Fill gaps';
      }
      final next = Map<String, String>.from(_iptcValuesFromTemplate);
      final typed = Set<String>.from(_iptcTemplateTypedKeys);
      final trimmed = value.trim();
      final preset = IptcTemplateApplyService.toPresetKey(storageKey);
      final panel = IptcTemplateApplyService.toPanelKey(preset);
      if (trimmed.isEmpty) {
        next.remove(storageKey);
        next.remove(preset);
        next.remove(panel);
        typed.remove(storageKey);
        typed.remove(preset);
        typed.remove(panel);
      } else {
        next[storageKey] = value;
        // Keep Venue aliases in lockstep so Fill display→normalize cannot
        // keep a stale Location beside an edited Stadium (or vice versa).
        if (preset == 'Stadium') {
          next['Stadium'] = value;
          next['Location'] = value;
        }
        typed.add(storageKey);
        typed.add(preset);
        typed.add(panel);
      }
      _iptcValuesFromTemplate = next;
      _iptcTemplateTypedKeys = typed;
      _recomputeMissingIptcWarnings();
    });
    if (promotingFromFiles) {
      unawaited(_persistIptcFillGapsPreference());
    }
    unawaited(_persistInlineIptcTemplate());
  }

  Future<void> _persistIptcFillGapsPreference() async {
    await _prefs?.saveIptcApplyMode(IptcApplyMode.onImport);
    await _prefs?.saveIptcAppliedElsewhere(false);
    await _prefs?.saveIptcFillGapsOnly(true);
  }

  void _clearInlineIptcTemplate() {
    if (_iptcSource == _IptcSourceMode.files) return;
    setState(() {
      _iptcValuesFromTemplate = const {};
      _iptcTemplateTypedKeys = {};
      _iptcInlineRevision++;
      _recomputeMissingIptcWarnings();
    });
    unawaited(_persistInlineIptcTemplate());
  }

  Map<String, String> _withDefaultUrgency(Map<String, String> values) {
    final next = Map<String, String>.from(values);
    final current = IptcTemplateApplyService.lookupValue(next, 'Urgency');
    if (current == null || current.trim().isEmpty) {
      next['Urgency'] = '5';
    }
    return next;
  }

  Future<void> _loadExternalIptcTemplate() async {
    if (_loadingExternalIptc || _iptcSource != _IptcSourceMode.apply) return;
    String? lastDir;
    try {
      final prefs = await SharedPreferences.getInstance();
      lastDir = prefs.getString('last_template_folder');
    } catch (_) {}
    final filePath = await NativeFilePicker.pickFile(
      allowedExtensions: const ['txt', 'xmp', 'jpg', 'jpeg'],
      initialDirectory: lastDir,
    );
    if (filePath == null || !mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'last_template_folder',
        File(filePath).parent.path,
      );
    } catch (_) {}

    setState(() => _loadingExternalIptc = true);
    try {
      final result = await IptcTemplateImportService.importFromPath(filePath);
      if (!mounted) return;
      if (result == null || result.isEmpty) {
        ScaffoldMessenger.of(context).showTopSnackBar(
          const SnackBar(content: Text('No IPTC fields found in that file.')),
        );
        return;
      }
      setState(() {
        _iptcValuesFromTemplate = _withDefaultUrgency(
          IptcTemplateApplyService.panelValuesFromImportedTemplate(
            result.values,
            _iptcInlineWire,
          ),
        );
        _iptcTemplateTypedKeys = {};
        _iptcInlineRevision++;
        _recomputeMissingIptcWarnings();
      });
      await _persistInlineIptcTemplate();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(content: Text('Could not load template: $e')),
      );
    } finally {
      if (mounted) setState(() => _loadingExternalIptc = false);
    }
  }

  /// True when [files] already has a non-empty value for [key] (any alias).
  bool _iptcFileHasValue(Map<String, String> files, String key) {
    final v = IptcTemplateApplyService.lookupValue(files, key);
    if (v == null) return false;
    final trimmed = v.trim();
    return trimmed.isNotEmpty &&
        !IptcTemplateApplyService.isInAppGeneratedPlaceholder(trimmed);
  }

  bool _iptcKeyInSet(Set<String> keys, String key) {
    if (keys.contains(key)) return true;
    final preset = IptcTemplateApplyService.toPresetKey(key);
    return keys.contains(preset) ||
        keys.contains(IptcTemplateApplyService.toPanelKey(preset));
  }

  /// Template keys that will write into empty file slots on ingest (teal).
  Set<String> get _iptcFillUpdateKeys {
    final keys = <String>{..._iptcTemplateTypedKeys};
    final files = _iptcValuesFromFiles;
    for (final e in _iptcValuesFromTemplate.entries) {
      final trimmed = e.value.trim();
      if (trimmed.isEmpty) continue;
      if (IptcTemplateApplyService.isInAppGeneratedPlaceholder(trimmed)) {
        continue;
      }
      if (!_iptcFileHasValue(files, e.key)) {
        keys.add(e.key);
      }
    }
    return keys;
  }

  /// Template map persisted for ingest / [IptcTemplateApplyService.applyToImage].
  /// Apply: the template pad. Fill: the full on-screen model (one source of
  /// truth with what the user sees); fill-empty leaves per-file filled slots.
  Map<String, String> get _iptcTemplateForWrite {
    switch (_iptcSource) {
      case _IptcSourceMode.fill:
        return Map<String, String>.from(_inlineIptcDisplayValues);
      case _IptcSourceMode.apply:
      case _IptcSourceMode.files:
        return Map<String, String>.from(_iptcValuesFromTemplate);
    }
  }

  /// Values shown in the inline IPTC builder.
  ///
  /// Apply: template only — blank template slots stay blank (they are cleared
  /// on write). Fill: file values kept, template fills blanks. Files: files.
  Map<String, String> get _inlineIptcDisplayValues {
    final files = _iptcValuesFromFiles;
    final template = _iptcValuesFromTemplate;
    switch (_iptcSource) {
      case _IptcSourceMode.files:
        return files;
      case _IptcSourceMode.fill:
        // Keep file values; template only fills blanks. Typed keys always win
        // so filling a yellow gap clears the warning immediately.
        final out = Map<String, String>.from(files);
        for (final e in template.entries) {
          final trimmed = e.value.trim();
          if (trimmed.isEmpty) continue;
          if (IptcTemplateApplyService.isInAppGeneratedPlaceholder(trimmed)) {
            continue;
          }
          final typed = _iptcKeyInSet(_iptcTemplateTypedKeys, e.key);
          if (typed || !_iptcFileHasValue(out, e.key)) {
            out[e.key] = e.value;
          }
        }
        return out;
      case _IptcSourceMode.apply:
        // Show exactly what will be written after the replace wipe — never
        // leak file-only values that would be cleared and not rewritten.
        return Map<String, String>.from(template);
    }
  }

  Widget _iptcEditorFor({
    required Map<String, String> values,
    required _IptcSourceMode source,
    required bool fromFiles,
    required bool onTemplate,
    required bool applyMode,
    required String styleLabel,
    required String title,
    required String subtitle,
    required bool phone,
    bool glass = false,
  }) {
    return IptcTemplateEditor(
      // Remount on wire / Apply vs keep — not on files↔fill
      // promote (typing a gap must keep focus).
      // Don't remount when missing-warning lists shrink either.
      key: ValueKey(
        'inline-iptc-${_iptcInlineWire.name}-'
        '${applyMode ? 'apply' : 'keep'}',
      ),
      wire: _iptcInlineWire,
      templates: const [],
      selectedTemplateId: '',
      values: values,
      foundInFilesKeys: _iptcKeysFoundInFiles,
      // Fill Partial Gaps: teal on fields that will write on ingest.
      templateUpdateKeys:
          source == _IptcSourceMode.fill ? _iptcFillUpdateKeys : const {},
      revision: _iptcInlineRevision,
      // Existing IPTC stays editable so typing a gap promotes to Fill.
      fieldsEnabled: true,
      onTemplateSelected: (_) {},
      onValueChanged: _onInlineIptcValueChanged,
      onLoadTemplate: applyMode ? _loadExternalIptcTemplate : null,
      onClearTemplate: fromFiles ? null : _clearInlineIptcTemplate,
      onSaveTemplate: null,
      loadEnabled: applyMode && !_loadingExternalIptc,
      clearEnabled: onTemplate,
      loadingTemplate: _loadingExternalIptc,
      embedded: true,
      phoneLayout: phone,
      glass: glass,
      showTemplateControls: false,
      templatePageHeader: applyMode,
      title: title,
      subtitle: subtitle,
      captionTemplate: _captionTemplate,
      captionStyleLabel: styleLabel,
      // Only the warning link asks for highlight mode: it dims the
      // other fields and jumps to the first blank one.
      initialMissingHighlight: glass ? _iptcWindowHighlight : null,
      onCancel: () {},
      onDone: () {},
    );
  }

  Widget _buildV5InlineIptcMenu({bool phone = false, bool glass = false}) {
    final source = _iptcSource;
    final fromFiles = source == _IptcSourceMode.files;
    final onTemplate = !fromFiles;
    final values = _inlineIptcDisplayValues;
    final scanning = _folderChosen && _scanningIptc;
    final styleLabel = _styleCatalog == null
        ? 'IPTC template'
        : _styleCatalog!.labelFor(
            _selectedStyleToken ?? _styleCatalog!.activeToken,
          );
    final applyMode = source == _IptcSourceMode.apply;
    final title = fromFiles ? 'From files' : 'TEMPLATE PAGE';
    final subtitle = fromFiles
        ? (_hasMissingIptcFields
            ? 'Values from folder photos — type a missing field to fill gaps'
            : 'Values from folder photos')
        : (source == _IptcSourceMode.fill
            ? 'This template fills empty IPTC fields on incoming files'
            : 'This template will overwrite all IPTC on incoming files');

    if (glass && _folderChosen && !scanning) {
      return _iptcEditorFor(
        values: values,
        source: source,
        fromFiles: fromFiles,
        onTemplate: onTemplate,
        applyMode: applyMode,
        styleLabel: styleLabel,
        title: title,
        subtitle: subtitle,
        phone: phone,
        glass: true,
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: applyMode
            ? FfTokens.sessionHot
            : onTemplate
                ? FfTokens.nocturneAccentSoft
                : FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: applyMode
              ? FfTokens.nocturneAc
              : onTemplate
                  ? FfTokens.nocturneAccentEdge
                  : FfTokens.sessionLn,
          width: onTemplate || applyMode ? 1.1 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: !_folderChosen
          ? Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 20),
              child: Text(
                'Choose a folder to see IPTC fields.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  color: FfTokens.sessionT3,
                ),
              ),
            )
          : scanning
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : _iptcEditorFor(
                  values: values,
                  source: source,
                  fromFiles: fromFiles,
                  onTemplate: onTemplate,
                  applyMode: applyMode,
                  styleLabel: styleLabel,
                  title: title,
                  subtitle: subtitle,
                  phone: phone,
                ),
    );
  }

  Widget _buildV5IptcSourceField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _V5Segmented<_IptcSourceMode>(
          value: _iptcSource,
          onChanged: (next) => unawaited(_setIptcSource(next)),
          options: const [
            (_IptcSourceMode.apply, 'Apply IPTC Template'),
            (_IptcSourceMode.fill, 'Fill Partial Gaps in IPTC'),
            (_IptcSourceMode.files, 'Use Existing IPTC in Files'),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(child: _buildV5InlineIptcMenu()),
      ],
    );
  }

  Widget _buildV5LeagueField() {
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, _, __) {
        return _SessionSelect(
          value: _sport,
          hint: 'Select league',
          semanticLabel: 'League',
          enabled: _leagueUnlocked,
          height: 34,
          fontSize: 13,
          leading: PhosphorIcon(
            _sportIcon(_sport),
            size: 15,
            color: FfTokens.sessionT3,
          ),
          options: [
            for (final sport in _sports) (sport, _leagueLabel(sport)),
          ],
          onChanged: _selectSport,
        );
      },
    );
  }

  Widget _buildV5TeamsField({required bool stack}) {
    final away = _TeamDropdown(
      menuId: 0,
      openMenuId: _openMenuId,
      label: 'Away',
      value: _awayTeam,
      teams: _sortedTeams(exclude: _homeTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteAway,
      favoriteNames: _favoriteTeamNames,
      focusNode: _awayFocus,
      hideLabel: true,
      fieldHeight: 40,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select team' : 'Pick a league first'),
      onChanged: _setAwayTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: false)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 0 : (_openMenuId == 0 ? null : _openMenuId);
      }),
    );
    final home = _TeamDropdown(
      menuId: 1,
      openMenuId: _openMenuId,
      label: 'Home',
      value: _homeTeam,
      teams: _sortedTeams(exclude: _awayTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteHome,
      favoriteNames: _favoriteTeamNames,
      focusNode: _homeFocus,
      hideLabel: true,
      fieldHeight: 40,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select team' : 'Pick a league first'),
      onChanged: _setHomeTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: true)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 1 : (_openMenuId == 1 ? null : _openMenuId);
      }),
    );
    final swap = _Pressable(
      height: 32,
      width: 32,
      radius: 8,
      padding: EdgeInsets.zero,
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      semanticLabel: 'Swap home and away',
      onPressed: _teamsUnlocked ? _swapTeams : null,
      child: PhosphorIcon(
        PhosphorIconsRegular.arrowsLeftRight,
        size: 16,
        color: FfTokens.sessionT3,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stack)
          Column(
            children: [
              away,
              const SizedBox(height: 6),
              Transform.rotate(angle: 1.5708, child: swap),
              const SizedBox(height: 6),
              home,
            ],
          )
        else
          Row(
            children: [
              Expanded(child: away),
              const SizedBox(width: 6),
              swap,
              const SizedBox(width: 6),
              Expanded(child: home),
            ],
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              'Away',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                color: FfTokens.sessionT3,
              ),
            ),
            Spacer(),
            Text(
              'Home',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                color: FfTokens.sessionT3,
              ),
            ),
          ],
        ),
        if (_loadingTeams && availableTeamsEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Loading team list…',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              color: FfTokens.sessionT3,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildV5SummaryStrip() {
    final folderName = _folderChosen ? p.basename(_folderPath!) : 'No folder';
    final countLabel = _imageCount == 1 ? '1' : '$_imageCount';
    final srcLabel = switch (_iptcSource) {
      _IptcSourceMode.apply => 'Apply template',
      _IptcSourceMode.fill => 'Fill gaps',
      _IptcSourceMode.files => 'Existing in files',
    };
    final iptcDot =
        _hasMissingIptcFields ? FfTokens.sessionWarn : FfTokens.sessionOk;
    final awayAbbr = mlbTeamAbbreviation(_awayTeam ?? '');
    final homeAbbr = mlbTeamAbbreviation(_homeTeam ?? '');
    final venue = (_previewHomeVenue ?? '').trim();

    Widget chip({
      required String focus,
      required Widget child,
      int step = 1,
    }) {
      return _Pressable(
        height: 32,
        radius: 8,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        color: Colors.transparent,
        hoverColor: FfTokens.sessionHv,
        onPressed: () => _showSetupStep(step, focus: focus),
        child: child,
      );
    }

    Widget divider() => Container(
          width: 1,
          height: 18,
          color: FfTokens.sessionLn,
        );

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          chip(
            focus: 'wire',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  PhosphorIconsRegular.newspaper,
                  size: 15,
                  color: FfTokens.sessionT3,
                ),
                const SizedBox(width: 7),
                Text(
                  _selectedWireLabel,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
              ],
            ),
          ),
          divider(),
          chip(
            focus: 'folder',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  PhosphorIconsRegular.folder,
                  size: 15,
                  color: FfTokens.sessionT3,
                ),
                const SizedBox(width: 7),
                Text(
                  folderName,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  countLabel,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          divider(),
          chip(
            focus: 'src',
            // IPTC lives on step 1 in v6.
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: iptcDot,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  'IPTC',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  srcLabel,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          divider(),
          chip(
            focus: 'league',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  _sportIcon(_sport),
                  size: 15,
                  color: FfTokens.sessionT3,
                ),
                const SizedBox(width: 7),
                Text(
                  _sportChosen ? _leagueLabel(_sport!) : 'League',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
              ],
            ),
          ),
          divider(),
          chip(
            focus: 'away',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  awayAbbr.isEmpty ? '—' : awayAbbr,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'at',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.sessionT3,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  homeAbbr.isEmpty ? '—' : homeAbbr,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                if (venue.isNotEmpty) ...[
                  const SizedBox(width: 7),
                  Text(
                    venue,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.sessionT3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          _Pressable(
            height: 32,
            radius: 8,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: Colors.transparent,
            hoverColor: FfTokens.sessionHv,
            hoverForeground: true,
            foreground: FfTokens.sessionT2,
            onPressed: () => _showSetupStep(1),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(PhosphorIconsRegular.pencilSimple, size: 14),
                SizedBox(width: 6),
                Text(
                  'Edit setup',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(width: 6),
                _KbdHint('Esc'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Legacy v4 images field kept for older step builders still in this file.
  Widget _buildV4ImagesField() {
    final chosen = _folderChosen;
    final title = chosen ? p.basename(_folderPath!) : 'Drop a folder here';
    final subtitle = chosen
        ? (_imageCount == 1 ? '1 photo' : '$_imageCount photos')
        : 'Choose a folder';
    final captionWarn = FfTokens.danger;
    final filingWarn = _filingWarnColor;
    final showIptcTip = chosen && !_pickingFolder && !_scanningIptc;
    final iptcNeedsAdd = showIptcTip && _hasIptcFieldWarnings;
    final iptcComplete = showIptcTip && _iptcComplete;
    return DropTarget(
      onDragEntered: (_) => setState(() => _folderDragOver = true),
      onDragExited: (_) => setState(() => _folderDragOver = false),
      onDragDone: _onFolderDropped,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildV4FieldHeader(label: 'Images'),
          const SizedBox(height: 6),
          _Pressable(
            height: 38,
            radius: 9,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color:
                _folderDragOver ? FfTokens.sessionOnSoft : FfTokens.sessionEl,
            hoverColor: FfTokens.sessionHv,
            borderColor:
                _folderDragOver ? FfTokens.sessionOn : Colors.transparent,
            borderWidth: _folderDragOver ? 1 : 0,
            onPressed: _pickingFolder ? null : _pickFolder,
            child: Row(
              children: [
                PhosphorIcon(
                  chosen
                      ? PhosphorIconsRegular.folder
                      : PhosphorIconsRegular.folderSimpleDashed,
                  size: 16,
                  color: FfTokens.sessionT3,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: chosen ? FfTokens.sessionTx : FfTokens.sessionT3,
                    ),
                  ),
                ),
                if (_iptcAppliedElsewhere && showIptcTip) ...[
                  const SizedBox(width: 8),
                  Text(
                    'Applied elsewhere',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      height: 1.1,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.sessionT2,
                    ),
                  ),
                ] else if (iptcNeedsAdd) ...[
                  const SizedBox(width: 8),
                  _MissingFieldsLink(
                    label: 'Missing fields',
                    color: _missingCaptionIptc.isNotEmpty
                        ? captionWarn
                        : filingWarn,
                    onTap: () => unawaited(_openIptcForMissingFields()),
                  ),
                ] else if (iptcComplete) ...[
                  const SizedBox(width: 8),
                  Text(
                    'Enough existing IPTC',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      height: 1.1,
                      color: FfTokens.sessionOk,
                    ),
                  ),
                ] else if (chosen && _scanningIptc) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
                ],
                const SizedBox(width: 8),
                Text(
                  _pickingFolder ? 'Opening…' : subtitle,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _buildImagesIptcStrip(),
        ],
      ),
    );
  }

  Widget _buildImagesIptcStrip() {
    final enabled = _folderChosen;
    final complete = _iptcComplete;
    final scanning = enabled && _scanningIptc;
    final needsAdd = enabled && !scanning && _hasIptcFieldWarnings;
    final captionWarn = FfTokens.danger;
    final filingWarn = _filingWarnColor;
    final elsewhere = _iptcAppliedElsewhere;

    final Widget statusIcon;
    if (!enabled) {
      statusIcon = PhosphorIcon(
        PhosphorIconsRegular.tag,
        size: 15,
        color: FfTokens.sessionT3,
      );
    } else if (scanning) {
      statusIcon = const SizedBox(
        width: 15,
        height: 15,
        child: CircularProgressIndicator(strokeWidth: 1.5),
      );
    } else if (elsewhere || complete) {
      statusIcon = PhosphorIcon(
        elsewhere
            ? PhosphorIconsRegular.arrowSquareOut
            : PhosphorIconsFill.checkCircle,
        size: 15,
        color: elsewhere ? FfTokens.sessionT2 : FfTokens.sessionOk,
      );
    } else {
      statusIcon = PhosphorIcon(
        PhosphorIconsFill.warningCircle,
        size: 15,
        color: _missingCaptionIptc.isNotEmpty ? captionWarn : filingWarn,
      );
    }

    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: complete && !elsewhere
              ? FfTokens.nocturneAccentRow
              : FfTokens.sessionEl,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: complete && !elsewhere
                ? FfTokens.nocturneAccentEdge
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            statusIcon,
            const SizedBox(width: 7),
            Text(
              'IPTC',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.1,
                color: FfTokens.sessionTx,
              ),
            ),
            const Spacer(),
            Tooltip(
              message:
                  'IPTC will be applied outside FloFile — start without writing IPTC',
              waitDuration: const Duration(milliseconds: 350),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Applied elsewhere',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: enabled
                          ? (elsewhere
                              ? FfTokens.sessionTx
                              : FfTokens.sessionT2)
                          : FfTokens.sessionT3,
                    ),
                  ),
                  const SizedBox(width: 6),
                  _SessionSwitch(
                    value: elsewhere,
                    onChanged: enabled
                        ? (next) => unawaited(_setIptcAppliedElsewhere(next))
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Apply on ingest',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: enabled && !elsewhere
                    ? FfTokens.sessionT2
                    : FfTokens.sessionT3,
              ),
            ),
            const SizedBox(width: 6),
            Tooltip(
              message:
                  'Write the IPTC template onto photos when the session opens',
              waitDuration: const Duration(milliseconds: 350),
              child: _SessionSwitch(
                value: !elsewhere && _iptcMode.appliesOnLoad,
                onChanged: enabled && !elsewhere
                    ? (next) => unawaited(_setApplyIptcOnIngest(next))
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            _SessionOptionAction(
              label: 'Edit',
              icon: PhosphorIconsRegular.pencilSimple,
              onPressed: enabled
                  ? () => unawaited(
                        needsAdd ? _openIptcForMissingFields() : _openIptc(),
                      )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildV4LeagueField() {
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, _, __) {
        final showApi =
            AdminService.isCurrentUserAdminSync() && _sport != 'soccer';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildV4FieldHeader(
              label: 'League',
              trailing: showApi
                  ? _buildV4LinkButton(
                      icon: PhosphorIconsRegular.plug,
                      label: (!_tank01Supported || _useOfficialLeagueApis)
                          ? 'Official'
                          : 'Tank01',
                      onPressed: !_sportChosen || !_tank01Supported
                          ? null
                          : () => _setUseOfficialLeagueApis(
                                !_useOfficialLeagueApis,
                              ),
                    )
                  : (_sport == 'soccer'
                      ? Text(
                          'ESPN MLS',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: FfTokens.sessionT3,
                          ),
                        )
                      : null),
            ),
            const SizedBox(height: 6),
            _SessionSelect(
              value: _sport,
              hint: _leagueUnlocked ? 'Select league' : 'Pick a folder first',
              enabled: _leagueUnlocked,
              height: 38,
              fontSize: 13,
              leading: PhosphorIcon(
                _sportIcon(_sport),
                size: 16,
                color: FfTokens.sessionT3,
              ),
              options: [
                for (final sport in _sports) (sport, _leagueLabel(sport)),
              ],
              onChanged: _selectSport,
            ),
          ],
        );
      },
    );
  }

  Widget _buildV4TeamsField({required bool stack}) {
    final away = _TeamDropdown(
      menuId: 0,
      openMenuId: _openMenuId,
      label: 'Away',
      value: _awayTeam,
      teams: _sortedTeams(exclude: _homeTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteAway,
      favoriteNames: _favoriteTeamNames,
      focusNode: _awayFocus,
      hideLabel: true,
      fieldHeight: 38,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select away team' : 'Pick a league first'),
      onChanged: _setAwayTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: false)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 0 : (_openMenuId == 0 ? null : _openMenuId);
      }),
    );
    final home = _TeamDropdown(
      menuId: 1,
      openMenuId: _openMenuId,
      label: 'Home',
      value: _homeTeam,
      teams: _sortedTeams(exclude: _awayTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteHome,
      favoriteNames: _favoriteTeamNames,
      focusNode: _homeFocus,
      hideLabel: true,
      fieldHeight: 38,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select home team' : 'Pick a league first'),
      onChanged: _setHomeTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: true)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 1 : (_openMenuId == 1 ? null : _openMenuId);
      }),
    );
    final pastedCount = (_awayRoster?.length ?? 0) + (_homeRoster?.length ?? 0);
    final customRosters = _buildV4LinkButton(
      icon: PhosphorIconsRegular.clipboardText,
      label: _usingCustomRosters && pastedCount > 0
          ? 'Custom rosters ($pastedCount)'
          : 'Custom rosters',
      onPressed: _sportChosen ? _pasteRoster : null,
    );
    final swap = _Pressable(
      height: 38,
      radius: 8,
      padding: EdgeInsets.zero,
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      onPressed: _teamsUnlocked ? _swapTeams : null,
      child: SizedBox(
        width: 30,
        child: PhosphorIcon(
          PhosphorIconsRegular.arrowsLeftRight,
          size: 15,
          color: FfTokens.sessionT3,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildV4FieldHeader(
          label: 'Away  ·  Home',
          trailing: customRosters,
        ),
        const SizedBox(height: 6),
        if (stack)
          Column(
            children: [
              away,
              const SizedBox(height: 6),
              home,
            ],
          )
        else
          Row(
            children: [
              Expanded(child: away),
              swap,
              Expanded(child: home),
            ],
          ),
        if (_loadingTeams && availableTeamsEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Loading team list…',
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              color: FfTokens.sessionT3,
            ),
          ),
        ],
      ],
    );
  }

  /// v4: Caption card — wire segments + colour code + shuffle over structure.
  Widget _buildV4CaptionCard({required bool showAdminSave}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildV4CaptionHeader(showAdminSave: showAdminSave),
          const SizedBox(height: 12),
          Expanded(
            child: _buildEmbeddedCaptionBuilder(showAdminSave: false),
          ),
        ],
      ),
    );
  }

  Widget _buildV4CaptionHeader({required bool showAdminSave}) {
    final catalog = _styleCatalog;
    // Core wires + Custom / saved styles so users can pick their own editable
    // structures (admin wires stay read-only unless the user is admin).
    final tokens = <String>[
      if (catalog != null)
        for (final option in catalog.options) option.token,
    ];
    final current = tokens.contains(_selectedStyleToken)
        ? _selectedStyleToken
        : (tokens.isNotEmpty ? tokens.first : null);
    final colorOn =
        _captionBuilderKey.currentState?.structurePreviewColorCode ?? false;
    final structureDirty =
        _captionBuilderKey.currentState?.structureEditorDirty ?? false;
    final requiresSaveAsNew =
        _captionBuilderKey.currentState?.requiresSaveAsNewStyle ?? false;
    final showSave = showAdminSave && structureDirty;
    final showSaveAsNew = !showAdminSave && structureDirty && requiresSaveAsNew;

    return Row(
      children: [
        Text(
          'Caption',
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: FfTokens.sessionTx,
          ),
        ),
        const SizedBox(width: 10),
        if (tokens.isNotEmpty)
          SizedBox(
            width: 128,
            child: _SessionSelect(
              value: current ?? tokens.first,
              hint: 'Wire',
              height: 30,
              fontSize: 13,
              options: [
                for (final token in tokens) (token, catalog!.labelFor(token)),
              ],
              onChanged: (token) => unawaited(_selectStyle(token)),
            ),
          ),
        if (showSaveAsNew) ...[
          const SizedBox(width: 6),
          Tooltip(
            message:
                'Save your adjusted layout as a new user caption structure. '
                'The admin wire stays unchanged.',
            waitDuration: const Duration(milliseconds: 350),
            child: _Pressable(
              height: 30,
              radius: 8,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              color: Colors.transparent,
              hoverColor: FfTokens.sessionHv,
              hoverForeground: true,
              foreground: FfTokens.accentHover,
              onPressed: () {
                _captionBuilderKey.currentState?.saveAsNewCaptionStructure();
                setState(() {});
              },
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(PhosphorIconsRegular.floppyDisk, size: 13),
                  SizedBox(width: 5),
                  Text(
                    'Save as…',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const Spacer(),
        if (showSave)
          _Pressable(
            height: 32,
            radius: 8,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: Colors.transparent,
            hoverColor: FfTokens.sessionHv,
            hoverForeground: true,
            foreground: FfTokens.accentHover,
            onPressed: _savingCaptionDefault
                ? null
                : () => unawaited(_saveCaptionStyleAsFirebaseDefault()),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PhosphorIcon(PhosphorIconsRegular.floppyDisk, size: 15),
                const SizedBox(width: 6),
                Text(
                  _savingCaptionDefault ? 'Saving…' : 'Save as default',
                  style: const TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        if (showSave) const SizedBox(width: 4),
        Tooltip(
          message: 'Colour code',
          waitDuration: const Duration(milliseconds: 350),
          child: _Pressable(
            height: 32,
            width: 32,
            radius: 8,
            padding: EdgeInsets.zero,
            color: colorOn ? FfTokens.nocturneAccentSoft : Colors.transparent,
            borderColor:
                colorOn ? FfTokens.nocturneAccentEdge : Colors.transparent,
            borderWidth: colorOn ? 1 : 0,
            hoverColor: FfTokens.sessionHv,
            hoverForeground: true,
            foreground: colorOn ? FfTokens.sessionTx : FfTokens.sessionT2,
            onPressed: () {
              _captionBuilderKey.currentState
                  ?.toggleStructurePreviewColorCode();
              setState(() {});
            },
            child: const PhosphorIcon(PhosphorIconsRegular.palette, size: 15),
          ),
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: 'Shuffle sample',
          waitDuration: const Duration(milliseconds: 350),
          child: _Pressable(
            height: 32,
            width: 32,
            radius: 8,
            padding: EdgeInsets.zero,
            color: Colors.transparent,
            hoverColor: FfTokens.sessionHv,
            hoverForeground: true,
            foreground: FfTokens.sessionT2,
            onPressed: () {
              _captionBuilderKey.currentState?.shuffleCaptionSample();
              setState(() {});
            },
            child: const PhosphorIcon(PhosphorIconsRegular.shuffle, size: 15),
          ),
        ),
      ],
    );
  }

  Widget _buildFolderStep(
    FfTokens t, {
    required bool compact,
  }) {
    final chosen = _folderChosen;
    final title = chosen ? p.basename(_folderPath!) : 'Drop a folder here';
    final subtitle = chosen
        ? (_imageCount == 1 ? '1 image' : '$_imageCount images')
        : 'or choose one from your computer';
    return DropTarget(
      onDragEntered: (_) => setState(() => _folderDragOver = true),
      onDragExited: (_) => setState(() => _folderDragOver = false),
      onDragDone: _onFolderDropped,
      child: _StepCard(
        number: 1,
        title: 'Images folder',
        complete: chosen,
        compact: compact,
        highlighted: _folderDragOver,
        child: _FolderDropRow(
          empty: !chosen,
          emphasized: _folderDragOver,
          compact: compact,
          icon: chosen
              ? PhosphorIconsRegular.folderSimple
              : PhosphorIconsRegular.folderSimpleDashed,
          title: title,
          subtitle: subtitle,
          buttonLabel: _pickingFolder
              ? 'Opening…'
              : (chosen ? 'Change' : 'Choose folder'),
          onPressed: _pickingFolder ? null : _pickFolder,
        ),
      ),
    );
  }

  Widget _buildSportStep(
    FfTokens t, {
    required bool compact,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: AdminService.previewAsNonAdmin,
      builder: (context, _, __) {
        final soccerNote = _sport == 'soccer'
            ? Text(
                'Always use ESPN MLS rosters for soccer',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  color: FfTokens.sessionT3,
                ),
              )
            : null;
        // Tank01 vs official league APIs — admin accounts only.
        final apiChoice = AdminService.isCurrentUserAdminSync() &&
                soccerNote == null
            ? _AttachedChoice(
                expand: true,
                enabled: _sportChosen && _tank01Supported,
                selected: (!_tank01Supported || _useOfficialLeagueApis) ? 1 : 0,
                options: const ['Tank01 APIs', 'Official league APIs'],
                onSelected: (index) => _setUseOfficialLeagueApis(index == 1),
              )
            : null;
        return _StepCard(
          number: 2,
          title: 'League',
          // Saved/favorite league may already be set, but don't show a check
          // until this step is unlocked (folder chosen).
          complete: _leagueUnlocked && _sportChosen,
          compact: compact,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SessionSelect(
                value: _sport,
                hint: _leagueUnlocked ? 'Select league' : 'Pick a folder first',
                enabled: _leagueUnlocked,
                leading: PhosphorIcon(
                  _sportIcon(_sport),
                  size: 16,
                  color: FfTokens.sessionT3,
                ),
                options: [
                  for (final sport in _sports) (sport, _leagueLabel(sport)),
                ],
                onChanged: _selectSport,
              ),
              if (apiChoice != null) ...[
                SizedBox(height: compact ? 6 : 8),
                apiChoice,
              ],
              if (soccerNote != null) ...[
                SizedBox(height: compact ? 6 : 8),
                soccerNote,
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTeamsStepCard(
    FfTokens t, {
    required bool stack,
    required bool compact,
  }) {
    final away = _TeamDropdown(
      menuId: 0,
      openMenuId: _openMenuId,
      label: 'Away',
      value: _awayTeam,
      teams: _sortedTeams(exclude: _homeTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteAway,
      favoriteNames: _favoriteTeamNames,
      focusNode: _awayFocus,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select away team' : 'Pick a league first'),
      onChanged: _setAwayTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: false)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 0 : (_openMenuId == 0 ? null : _openMenuId);
      }),
    );
    final home = _TeamDropdown(
      menuId: 1,
      openMenuId: _openMenuId,
      label: 'Home',
      value: _homeTeam,
      teams: _sortedTeams(exclude: _awayTeam),
      enabled: _teamsUnlocked && !_loadingTeams,
      sideFavorite: _favoriteHome,
      favoriteNames: _favoriteTeamNames,
      focusNode: _homeFocus,
      hintText: !_folderChosen
          ? 'Pick a folder first'
          : (_sportChosen ? 'Select home team' : 'Pick a league first'),
      onChanged: _setHomeTeam,
      onToggleFavorite: (team) =>
          unawaited(_toggleFavoriteTeam(team, isHome: true)),
      onMenuOpenChanged: (open) => setState(() {
        _openMenuId = open ? 1 : (_openMenuId == 1 ? null : _openMenuId);
      }),
    );

    final swap = _Pressable(
      height: 32,
      radius: 8,
      padding: EdgeInsets.zero,
      color: Colors.transparent,
      hoverColor: FfTokens.sessionHv,
      onPressed: _teamsUnlocked ? _swapTeams : null,
      child: SizedBox(
        width: 28,
        child: PhosphorIcon(
          PhosphorIconsRegular.arrowsLeftRight,
          size: 14,
          color: FfTokens.sessionT3,
        ),
      ),
    );

    final pastedCount = (_awayRoster?.length ?? 0) + (_homeRoster?.length ?? 0);
    final customRosters = _Pressable(
      height: 32,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      color: _usingCustomRosters ? FfTokens.sessionOnSoft : FfTokens.sessionEl,
      hoverColor: FfTokens.sessionHv,
      borderColor:
          _usingCustomRosters ? FfTokens.sessionOnRing : Colors.transparent,
      borderWidth: _usingCustomRosters ? 1 : 0,
      foreground: _sportChosen
          ? (_usingCustomRosters ? FfTokens.sessionOn : FfTokens.sessionT2)
          : FfTokens.sessionT3,
      hoverForeground: _sportChosen,
      onPressed: _sportChosen ? _pasteRoster : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PhosphorIcon(
            PhosphorIconsRegular.clipboardText,
            size: 15,
          ),
          const SizedBox(width: 6),
          Text(
            _usingCustomRosters && pastedCount > 0
                ? 'Custom rosters ($pastedCount)'
                : 'Custom rosters',
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    return _StepCard(
      number: 3,
      title: 'Teams',
      complete: _teamsUnlocked && _bothTeamsChosen,
      compact: compact,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stack)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                away,
                SizedBox(height: compact ? 4 : 8),
                home,
                SizedBox(height: compact ? 4 : 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: customRosters,
                ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: away),
                swap,
                Expanded(child: home),
                const SizedBox(width: 8),
                customRosters,
              ],
            ),
          if (_loadingTeams && availableTeamsEmpty) ...[
            SizedBox(height: compact ? 4 : 8),
            Text(
              'Loading team list…',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                color: FfTokens.sessionT3,
              ),
            ),
          ],
          if (_offline && _sportChosen) ...[
            SizedBox(height: compact ? 4 : 8),
            Text(
              'Offline list',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                color: FfTokens.sessionT3,
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool get availableTeamsEmpty => _teams.isEmpty;

  Future<void> _setNbae(bool next) async {
    setState(() => _gettyNoteIsNbae = next);
    final prefs = _prefs ?? await PreferencesService.getInstance();
    await prefs.saveGettyNoteIsNbae(next);
  }

  String _tokenForWire(WireStyle wire) {
    switch (wire) {
      case WireStyle.getty:
      case WireStyle.gettyInternational:
        return CaptionStyleCatalog.tokGetty;
      case WireStyle.imagn:
        return CaptionStyleCatalog.tokImagn;
      case WireStyle.ap:
        return CaptionStyleCatalog.tokAp;
      case WireStyle.cp:
        return CaptionStyleCatalog.tokCp;
      case WireStyle.custom:
        return CaptionStyleCatalog.tokCustom;
    }
  }

  void _onEmbeddedCaptionDraft(WireStyle wire, CaptionTemplate template) {
    if (!mounted) return;
    final savedToken =
        (template.id.startsWith('saved_') || template.id.startsWith('saved:'))
            ? 'saved:${template.id.replaceFirst(RegExp(r'^saved[_:]'), '')}'
            : null;
    setState(() {
      _captionTemplate = template;
      if (savedToken != null) {
        _selectedStyleToken = savedToken;
      } else if (template.isUserAuthoredCaptionStyle) {
        _selectedStyleToken = CaptionStyleCatalog.tokCustom;
      } else {
        _selectedStyleToken = _tokenForWire(wire);
      }
    });
    // Never persist structure edits onto admin built-ins for regular users —
    // those stay published originals. Custom / named styles save normally.
    final canPersistStructure = AdminService.isCurrentUserAdminSync() ||
        template.isUserAuthoredCaptionStyle;
    if (!canPersistStructure) return;
    unawaited(() async {
      final prefs = _prefs ?? await PreferencesService.getInstance();
      await prefs.saveCaptionTemplate(template);
      // New named styles need the wire picker catalog refreshed.
      if (savedToken != null) {
        final catalog = await CaptionStyleCatalog.load(prefs, sport: _sport);
        if (mounted) {
          setState(() {
            _styleCatalog = catalog;
            _selectedStyleToken = savedToken;
          });
        }
      }
      await _refreshIptcCaptionWarning();
    }());
  }

  Widget _buildCaptionStyleTrailingActions() {
    return Tooltip(
      message: 'Shuffle sample',
      waitDuration: const Duration(milliseconds: 350),
      child: _Pressable(
        height: 24,
        radius: 6,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        color: Colors.transparent,
        hoverColor: FfTokens.sessionHv,
        hoverForeground: true,
        foreground: FfTokens.sessionT2,
        onPressed: () =>
            _captionBuilderKey.currentState?.shuffleCaptionSample(),
        child: PhosphorIcon(
          PhosphorIconsRegular.shuffle,
          size: 13,
          color: FfTokens.sessionT2,
        ),
      ),
    );
  }

  /// Admin: publish the current Structure (notes, free-text add-ons, etc.)
  /// as the Firebase wire master for all users.
  Future<void> _saveCaptionStyleAsFirebaseDefault() async {
    if (!AdminService.isCurrentUserAdminSync()) return;
    if (!_postTeamsUnlocked) return;
    final wire = _captionTemplate?.wireStyle ?? WireStyle.getty;
    // Confirm copy: Getty USA / International both read as "Getty".
    final wireLabel =
        (wire == WireStyle.getty || wire == WireStyle.gettyInternational)
            ? 'Getty'
            : WireIptcSpecs.factoryWireLabel(wire);
    final sport = (_sport ?? '').trim();
    final sportLabel =
        sport.isEmpty ? '' : sport[0].toUpperCase() + sport.substring(1);

    final scope = sportLabel.isEmpty ? wireLabel : '$wireLabel - $sportLabel';
    final ok = await showAppConfirmDialog(
      context: context,
      title: 'Save as default?',
      message: 'Are you sure you want to make this the default for $scope?',
      confirmLabel: 'Save',
    );
    if (ok != true || !mounted) return;

    final okAdmin = await showAppConfirmDialog(
      context: context,
      title: 'Publishing as admin',
      message:
          'You are signed in as an admin. This writes Firebase app originals '
          'that affect all users — not your personal Preferences.',
      confirmLabel: 'Publish as admin',
    );
    if (okAdmin != true || !mounted) return;

    setState(() => _savingCaptionDefault = true);
    try {
      await _flushCaptionBuilder?.call();
      await _captionBuilderKey.currentState?.flushDraft();
      if (!mounted) return;

      final state = _captionBuilderKey.currentState;
      final template = state?.currentTemplate ?? _captionTemplate;
      if (template == null) {
        throw StateError('No caption template to publish');
      }
      final publishWire = state?.currentWire ?? template.wireStyle;

      await AppDefaultsFirestoreService.publishCaptionWireDefault(
        publishWire,
        template,
        gameIdentifierForSport: template.gameIdentifierText,
        gameIdentifierSport: sport.isEmpty ? null : sport,
        // Startup save is sport-scoped — basketball must not overwrite hockey.
        structureSport: sport.isEmpty ? null : sport,
      );

      final prefs = _prefs ?? await PreferencesService.getInstance();
      final catalog = await CaptionStyleCatalog.load(prefs, sport: _sport);
      if (!mounted) return;
      setState(() {
        _styleCatalog = catalog;
        _captionTemplate = template.copyWith(wireStyle: publishWire);
        _selectedStyleToken = _tokenForWire(publishWire);
      });
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text(
            sportLabel.isEmpty
                ? 'Saved the $wireLabel Structure to Firebase.'
                : 'Saved the $wireLabel Structure for $sportLabel to Firebase.',
          ),
          backgroundColor: FfTokens.sessionOk,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showTopSnackBar(
        SnackBar(
          content: Text('Failed to save caption default: $e'),
          backgroundColor: FfTokens.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _savingCaptionDefault = false);
    }
  }

  /// Wire picker on the Caption style title row (saves vertical space).
  Widget? _buildCaptionStyleHeaderWirePicker({required bool compact}) {
    final catalog = _styleCatalog;
    if (_loadingStyles || catalog == null) return null;
    final tokens = <String>[
      for (final option in catalog.options) option.token,
    ];
    if (tokens.isEmpty) return null;
    final current = tokens.contains(_selectedStyleToken)
        ? _selectedStyleToken!
        : tokens.first;
    return SizedBox(
      width: compact ? 132 : 148,
      child: _SessionSelect(
        value: current,
        hint: 'Select wire…',
        fontWeight: FontWeight.w400,
        height: 24,
        fontSize: 12,
        options: [
          for (final token in tokens) (token, catalog.labelFor(token)),
        ],
        onChanged: (token) => unawaited(_selectStyle(token)),
      ),
    );
  }

  /// Same nocturne caption layout builder used in Admin Mode (embedded).
  Widget _buildEmbeddedCaptionBuilder({bool showAdminSave = false}) {
    // Don't mount the builder (or its caption preview) until this step
    // is reachable — a saved style may already be selected.
    if (!_postTeamsUnlocked) {
      return const SizedBox.expand();
    }
    if (_loadingStyles) {
      return Center(
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: FfTokens.sessionT3,
          ),
        ),
      );
    }
    if (_captionTemplate == null && _styleCatalog == null) {
      return const SizedBox.shrink();
    }
    final dialog = CaptionLayoutBuilderDialog(
      key: _captionBuilderKey,
      embedded: true,
      adminMode: false,
      // Admins can edit published wire structures here and Save as default.
      // Regular users can adjust wires too, but Save as… creates their own
      // named structure — admin masters are never overwritten.
      allowEditCoreStyles: AdminService.isCurrentUserAdminSync(),
      initialSport: _sport,
      initialTemplate: _captionTemplate,
      preferFileIptcValues: _iptcSource == _IptcSourceMode.files,
      previewHomeTeam: _homeFilled ? _homeTeam : null,
      previewAwayTeam: _awayFilled ? _awayTeam : null,
      previewGameInfo: _buildPreviewGameInfo(),
      previewPlayers: _captionPreviewPlayers.isEmpty
          ? null
          : List<CaptionPreviewPlayer>.from(_captionPreviewPlayers),
      previewDateFromFolder: _folderChosen ? _previewDateFromFolder : null,
      onRegisterFlush: (flush) => _flushCaptionBuilder = flush,
      onDraftChanged: _onEmbeddedCaptionDraft,
      onWireChanged: (wire) {
        if (!mounted) return;
        setState(() => _selectedStyleToken = _tokenForWire(wire));
        unawaited(_maybeOpenIptcAfterWirePick());
      },
      onSessionStructureChipTap: (focusField) {
        unawaited(
          _openIptc(
            populateFromFolder: true,
            // Don't flip "Already in files" back to write-on-ingest.
            enableWriting: _iptcSource != _IptcSourceMode.files,
            focusField: focusField,
          ),
        );
      },
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: ColoredBox(
        color: FfTokens.sessionEl,
        child: showAdminSave
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: dialog),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _Pressable(
                        height: 28,
                        radius: 8,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        color: FfTokens.gold,
                        hoverColor: FfTokens.favoritesLight,
                        borderColor: FfTokens.sessionWarnRing,
                        borderWidth: 1,
                        foreground: FfTokens.nocturneBg,
                        onPressed: _savingCaptionDefault
                            ? null
                            : () => unawaited(
                                  _saveCaptionStyleAsFirebaseDefault(),
                                ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const PhosphorIcon(
                              PhosphorIconsRegular.cloudArrowUp,
                              size: 14,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _savingCaptionDefault
                                  ? 'Saving…'
                                  : 'Save as default',
                              style: const TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : SizedBox.expand(child: dialog),
      ),
    );
  }

  Widget _buildSessionStep(
    FfTokens t, {
    required bool compact,
  }) {
    final cards = <Widget>[
      _SessionOptionTile(
        icon: PhosphorIconsRegular.uploadSimple,
        title: 'FTP',
        description: 'Show the FTP button',
        value: _ftpModeEnabled,
        onChanged: (next) => unawaited(_setFtpMode(next)),
        onEdit: _openFtpSettings,
      ),
      _SessionOptionTile(
        icon: PhosphorIconsRegular.textbox,
        title: 'File renaming',
        description: 'Rename on FTP upload',
        value: _fileRenamingEnabled,
        onChanged: (next) => unawaited(_setFileRenaming(next)),
        onEdit: (_) => unawaited(_openFileRename()),
      ),
      _SessionOptionTile(
        icon: PhosphorIconsRegular.lightning,
        title: 'Firebar',
        description: 'Pin quick-caption bar',
        value: !_hideFirebar,
        onChanged: (next) => unawaited(_setFirebarShown(next)),
      ),
      if (JerseyOcrChannel.supported)
        _SessionOptionTile(
          icon: PhosphorIconsRegular.scan,
          title: 'Text recognition',
          description: 'Read jersey numbers',
          value: _jerseyOcrEnabled,
          onChanged: (next) => unawaited(_setJerseyOcr(next)),
        ),
      _SessionOptionTile(
        icon: PhosphorIconsRegular.hash,
        title: 'Serial numbers',
        description: 'Byline from serials',
        value: _serialBylinesEnabled,
        onChanged: (next) => unawaited(_setSerialBylines(next)),
        onEdit: (_) => unawaited(_openSerialNumbers()),
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Session options', style: _kSectionLabel),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 1000
                  ? 5
                  : constraints.maxWidth >= 900
                      ? 3
                      : 2;
              final gap = 8.0;
              final width = constraints.maxWidth;
              final tileW = (width - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final card in cards)
                    SizedBox(
                      width: tileW,
                      height: 44,
                      child: card,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildV5Footer(FfTokens t) {
    final missingCount = _missingCaptionIptc.length + _missingFilingIptc.length;
    final Widget status;
    if (_setupStep == 1) {
      if (!_wireChosen) {
        status = _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Choose Getty, Imagn, AP, or CP',
        );
      } else if (!_folderChosen) {
        status = _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Filing to $_selectedWireLabel — choose an images folder',
        );
      } else if (!_sportChosen) {
        status = _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Pick a league to continue',
        );
      } else if (!_awayFilled || !_homeFilled) {
        status = _FooterStatus(
          icon: PhosphorIconsRegular.info,
          iconColor: FfTokens.sessionT3,
          text: 'Pick both teams to continue',
        );
      } else {
        status = _FooterStatus(
          icon: PhosphorIconsFill.checkCircle,
          iconColor: FfTokens.sessionOk,
          text: 'Filing to $_selectedWireLabel',
        );
      }
    } else if (_setupStep == 2) {
      if (_hasMissingIptcFields) {
        status = _FooterStatus(
          icon: PhosphorIconsFill.warningCircle,
          iconColor: FfTokens.sessionWarn,
          linkLabel: '$missingCount IPTC fields missing for $_filingWireLabel',
          onLink: () => unawaited(_openIptcForMissingFields()),
        );
      } else {
        status = _FooterStatus(
          icon: PhosphorIconsFill.checkCircle,
          iconColor: FfTokens.sessionOk,
          text: 'Ready',
        );
      }
    } else if (_iptcSource == _IptcSourceMode.files) {
      if (_hasMissingIptcFields) {
        status = _FooterStatus(
          icon: PhosphorIconsFill.warningCircle,
          iconColor: FfTokens.sessionWarn,
          linkLabel:
              '$missingCount IPTC fields missing — type one to fill gaps',
          onLink: () => unawaited(_openIptcForMissingFields()),
        );
      } else {
        status = _FooterStatus(
          icon: PhosphorIconsRegular.fileMagnifyingGlass,
          iconColor: FfTokens.sessionT3,
          text: 'Underlined values are read from each file',
        );
      }
    } else if (_hasIptcFieldWarnings) {
      status = _FooterStatus(
        icon: PhosphorIconsFill.warningCircle,
        iconColor: FfTokens.sessionWarn,
        linkLabel:
            'IPTC warning — $missingCount fields missing to file to $_filingWireLabel',
        onLink: () => unawaited(_openIptcForMissingFields()),
      );
    } else {
      status = _FooterStatus(
        icon: PhosphorIconsFill.checkCircle,
        iconColor: FfTokens.sessionOk,
        text: 'IPTC template complete',
      );
    }

    // Back lives on each stage panel. Footer: status (+ Go time on step 3).
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    if (_setupStep != 3) {
      return Container(
        padding: EdgeInsets.fromLTRB(24, 10, 24, 10 + bottomInset),
        decoration: BoxDecoration(
          color: FfTokens.sessionPanel,
          border: Border(top: BorderSide(color: FfTokens.sessionLn)),
        ),
        child: status,
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(24, 10, 24, 10 + bottomInset),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        border: Border(top: BorderSide(color: FfTokens.sessionLn)),
      ),
      child: Row(
        children: [
          Expanded(child: status),
          _GoTimeButton(
            enabled: _canGo,
            loading: _going,
            compact: false,
            label: 'Go time',
            shortcut: '⌘↵',
            onPressed: _goTime,
          ),
        ],
      ),
    );
  }

  static String _leagueLabel(String s) {
    switch (s.toLowerCase()) {
      case 'hockey':
        return 'NHL';
      case 'basketball':
        return 'NBA';
      case 'wnba':
        return 'WNBA';
      case 'baseball':
        return 'MLB';
      case 'soccer':
        return 'MLS';
      case 'football':
        return 'NFL';
      default:
        return s[0].toUpperCase() + s.substring(1);
    }
  }

  static List<String> _fallbackTeams(String sport) {
    switch (sport.toLowerCase()) {
      case 'hockey':
        return const [
          'Anaheim Ducks',
          'Arizona Coyotes',
          'Boston Bruins',
          'Buffalo Sabres',
          'Calgary Flames',
          'Carolina Hurricanes',
          'Chicago Blackhawks',
          'Colorado Avalanche',
          'Columbus Blue Jackets',
          'Dallas Stars',
          'Detroit Red Wings',
          'Edmonton Oilers',
          'Florida Panthers',
          'Los Angeles Kings',
          'Minnesota Wild',
          'Montreal Canadiens',
          'Nashville Predators',
          'New Jersey Devils',
          'New York Islanders',
          'New York Rangers',
          'Ottawa Senators',
          'Philadelphia Flyers',
          'Pittsburgh Penguins',
          'San Jose Sharks',
          'Seattle Kraken',
          'St. Louis Blues',
          'Tampa Bay Lightning',
          'Toronto Maple Leafs',
          'Vancouver Canucks',
          'Vegas Golden Knights',
          'Washington Capitals',
          'Winnipeg Jets',
        ];
      case 'basketball':
        return const [
          'Atlanta Hawks',
          'Boston Celtics',
          'Brooklyn Nets',
          'Charlotte Hornets',
          'Chicago Bulls',
          'Cleveland Cavaliers',
          'Dallas Mavericks',
          'Denver Nuggets',
          'Detroit Pistons',
          'Golden State Warriors',
          'Houston Rockets',
          'Indiana Pacers',
          'Los Angeles Clippers',
          'Los Angeles Lakers',
          'Memphis Grizzlies',
          'Miami Heat',
          'Milwaukee Bucks',
          'Minnesota Timberwolves',
          'New Orleans Pelicans',
          'New York Knicks',
          'Oklahoma City Thunder',
          'Orlando Magic',
          'Philadelphia 76ers',
          'Phoenix Suns',
          'Portland Trail Blazers',
          'Sacramento Kings',
          'San Antonio Spurs',
          'Toronto Raptors',
          'Utah Jazz',
          'Washington Wizards',
        ];
      case 'wnba':
        return const [
          'Atlanta Dream',
          'Chicago Sky',
          'Connecticut Sun',
          'Dallas Wings',
          'Golden State Valkyries',
          'Indiana Fever',
          'Las Vegas Aces',
          'Los Angeles Sparks',
          'Minnesota Lynx',
          'New York Liberty',
          'Phoenix Mercury',
          'Portland Fire',
          'Seattle Storm',
          'Toronto Tempo',
          'Washington Mystics',
        ];
      case 'soccer':
        return const [
          'Atlanta United FC',
          'Austin FC',
          'CF Montréal',
          'Charlotte FC',
          'Chicago Fire FC',
          'Colorado Rapids',
          'Columbus Crew',
          'D.C. United',
          'FC Cincinnati',
          'FC Dallas',
          'Houston Dynamo FC',
          'Inter Miami CF',
          'LA Galaxy',
          'LAFC',
          'Minnesota United FC',
          'Nashville SC',
          'New England Revolution',
          'New York City FC',
          'Orlando City SC',
          'Philadelphia Union',
          'Portland Timbers',
          'Real Salt Lake',
          'Red Bull New York',
          'San Diego FC',
          'San Jose Earthquakes',
          'Seattle Sounders FC',
          'Sporting Kansas City',
          'St. Louis CITY SC',
          'Toronto FC',
          'Vancouver Whitecaps',
        ];
      default:
        return const [
          'Arizona Diamondbacks',
          'Atlanta Braves',
          'Baltimore Orioles',
          'Boston Red Sox',
          'Chicago Cubs',
          'Chicago White Sox',
          'Cincinnati Reds',
          'Cleveland Guardians',
          'Colorado Rockies',
          'Detroit Tigers',
          'Houston Astros',
          'Kansas City Royals',
          'Los Angeles Angels',
          'Los Angeles Dodgers',
          'Miami Marlins',
          'Milwaukee Brewers',
          'Minnesota Twins',
          'New York Mets',
          'New York Yankees',
          'Oakland Athletics',
          'Philadelphia Phillies',
          'Pittsburgh Pirates',
          'San Diego Padres',
          'San Francisco Giants',
          'Seattle Mariners',
          'St. Louis Cardinals',
          'Tampa Bay Rays',
          'Texas Rangers',
          'Toronto Blue Jays',
          'Washington Nationals',
        ];
    }
  }
}

// ---------------------------------------------------------------------------
// Live caption preview (sport-correct league / period; placeholder styling)
// ---------------------------------------------------------------------------

class _CaptionPreviewLive extends StatelessWidget {
  const _CaptionPreviewLive({
    required this.sport,
    required this.awayTeam,
    required this.homeTeam,
    required this.gameInfo,
    required this.previewPlayers,
    required this.sampleSeed,
    required this.template,
    required this.gettyNbaeNote,
    required this.fontSize,
    this.maxLines = 6,
    this.phoneExample = false,
  });

  final String? sport;
  final String? awayTeam;
  final String? homeTeam;
  final GameInfo gameInfo;
  final List<CaptionPreviewPlayer> previewPlayers;
  final int sampleSeed;
  final CaptionTemplate? template;
  final bool gettyNbaeNote;
  final double fontSize;
  final int maxLines;

  /// Phone New Session example card: tertiary body, bold team names.
  final bool phoneExample;

  static const _awayPlaceholder = 'Away team';
  static const _homePlaceholder = 'Home team';
  static const _periodPlaceholder = 'period';
  static const _leaguePlaceholder = 'league';

  @override
  Widget build(BuildContext context) {
    final tpl = template ?? CaptionTemplate.getty();
    final sportKey = (sport ?? '').toLowerCase().trim();
    final hasSport = sportKey.isNotEmpty;

    final away = (awayTeam != null && awayTeam!.isNotEmpty)
        ? awayTeam!
        : _awayPlaceholder;
    final home = (homeTeam != null && homeTeam!.isNotEmpty)
        ? homeTeam!
        : _homePlaceholder;
    final awayFilled = away != _awayPlaceholder;
    final homeFilled = home != _homePlaceholder;

    final timing = hasSport
        ? CaptionFormulaRenderer.previewTimePhraseForSport(sportKey)
        : 'in the $_periodPlaceholder';

    final game = gameInfo;
    final agency = _agencyFor(tpl.wireStyle);
    // Structure free-text only — do not inject a hidden league phrase.
    final previewTemplate = tpl.stripGameIdentifierForWireMaster();

    final String body;
    if (previewPlayers.isNotEmpty) {
      body = CaptionFormulaRenderer.randomSinglePlayerCaption(
        previewTemplate,
        seed: sampleSeed,
        previewPlayers: previewPlayers,
        sport: hasSport ? sportKey : null,
      );
    } else if (awayFilled || homeFilled) {
      body = 'Loading ${awayFilled ? away : home} roster…';
    } else {
      body = '$away player against the $home $timing';
    }

    // Prefer a full formula render when we have a template; fall back to body.
    String caption;
    try {
      caption = CaptionFormulaRenderer.render(
        template: previewTemplate,
        game: game,
        sampleAgency: agency,
        captionOverride: body,
        sport: hasSport ? sportKey : null,
        applyGettyNoteVariant: true,
        gettyNbaeNote: gettyNbaeNote,
      );
    } catch (_) {
      final loc = [
        if (game.city.trim().isNotEmpty) game.city.trim(),
        if (game.region.trim().isNotEmpty) game.region.trim(),
        if (game.countryCode.trim().isNotEmpty) game.countryCode.trim(),
      ].join(', ');
      final venue =
          game.venue.trim().isNotEmpty ? game.venue.trim() : 'Sports Stadium';
      final when = game.gameDate != null ? _weekday(game.gameDate!) : '';
      caption = '$loc. $body at $venue${when.isEmpty ? '' : ' $when'}. '
          '${game.photographerName}/${CaptionFormulaRenderer.defaultAgencyLabel(agency)}';
    }

    // If sport is unset, ensure period/league placeholders appear.
    if (!hasSport) {
      caption = caption
          .replaceAll(
            RegExp(
              r'\b(during the third period|during the third inning|during the fourth quarter|during the second half)\b',
              caseSensitive: false,
            ),
            'during the $_periodPlaceholder',
          )
          .replaceAll(
            RegExp(
              r'\b(NHL|MLB|NBA|WNBA|MLS)\b',
            ),
            _leaguePlaceholder,
          );
    }

    final filled = <String>[
      if (awayFilled) away,
      if (homeFilled) home,
    ];
    final missing = <String>[
      if (!awayFilled) _awayPlaceholder,
      if (!homeFilled) _homePlaceholder,
      if (!hasSport) _periodPlaceholder,
      if (!hasSport) _leaguePlaceholder,
    ];

    final bodyColor = phoneExample ? FfTokens.sessionT2 : FfTokens.sessionTx;
    return Text.rich(
      TextSpan(
        children: _spanCaption(
          caption,
          filled: filled,
          missing: missing,
          text: bodyColor,
          hot: phoneExample ? Colors.transparent : FfTokens.sessionHot,
          missingColor: FfTokens.sessionT3,
          rule: FfTokens.sessionLn2,
          filledColor: phoneExample ? FfTokens.sessionTx : null,
        ),
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: fontSize,
        height: phoneExample ? 19 / 13 : 1.35,
        color: bodyColor,
      ),
    );
  }

  static CreditSampleAgency _agencyFor(WireStyle wire) {
    switch (wire) {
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

  static String _weekday(DateTime d) {
    const names = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return names[d.weekday - 1];
  }

  static List<InlineSpan> _spanCaption(
    String caption, {
    required List<String> filled,
    required List<String> missing,
    required Color text,
    required Color hot,
    required Color missingColor,
    required Color rule,
    Color? filledColor,
  }) {
    final markers = <_Mark>[];
    for (final f in filled) {
      if (f.isEmpty) continue;
      var start = 0;
      while (true) {
        final i = caption.indexOf(f, start);
        if (i < 0) break;
        markers.add(_Mark(i, i + f.length, filled: true));
        start = i + f.length;
      }
    }
    for (final m in missing) {
      if (m.isEmpty) continue;
      var start = 0;
      while (true) {
        final i = caption.indexOf(m, start);
        if (i < 0) break;
        markers.add(_Mark(i, i + m.length, filled: false));
        start = i + m.length;
      }
    }
    markers.sort((a, b) => a.start.compareTo(b.start));

    // Drop overlaps (keep earlier / longer).
    final kept = <_Mark>[];
    var cursor = 0;
    for (final m in markers) {
      if (m.start < cursor) continue;
      kept.add(m);
      cursor = m.end;
    }

    final spans = <InlineSpan>[];
    var i = 0;
    for (final m in kept) {
      if (m.start > i) {
        spans.add(TextSpan(
          text: caption.substring(i, m.start),
          style: TextStyle(color: text),
        ));
      }
      spans.add(TextSpan(
        text: caption.substring(m.start, m.end),
        style: m.filled
            ? TextStyle(
                color: filledColor ?? text,
                fontWeight: FontWeight.w600,
                backgroundColor: hot.a == 0 ? null : hot,
              )
            : TextStyle(
                color: missingColor,
                fontWeight: FontWeight.w400,
                decoration: TextDecoration.underline,
                decorationColor: rule,
                decorationThickness: 1,
              ),
      ));
      i = m.end;
    }
    if (i < caption.length) {
      spans.add(TextSpan(
        text: caption.substring(i),
        style: TextStyle(color: text),
      ));
    }
    return spans;
  }
}

/// Phone New Session IPTC 3-way control (Template · Fill gaps · Existing).
class _PhoneIptcSegmented extends StatelessWidget {
  const _PhoneIptcSegmented({
    required this.value,
    required this.onChanged,
  });

  final _IptcSourceMode value;
  final ValueChanged<_IptcSourceMode> onChanged;

  static const _options = <(_IptcSourceMode, String)>[
    (_IptcSourceMode.apply, 'Template'),
    (_IptcSourceMode.fill, 'Fill gaps'),
    (_IptcSourceMode.files, 'Existing'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (final option in _options)
            Expanded(
              child: _Pressable(
                height: 36,
                radius: 8,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                color: option.$1 == value
                    ? FfTokens.nocturneAccentSoft
                    : Colors.transparent,
                borderColor: option.$1 == value
                    ? FfTokens.nocturneAc
                    : Colors.transparent,
                borderWidth: option.$1 == value ? 1 : 0,
                hoverColor: FfTokens.sessionHv,
                hoverForeground: option.$1 != value,
                foreground: option.$1 == value
                    ? FfTokens.sessionTx
                    : FfTokens.sessionT2,
                semanticLabel: option.$2,
                semanticSelected: option.$1 == value,
                onPressed: () => onChanged(option.$1),
                child: Center(
                  child: Text(
                    option.$2,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: const TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Mark {
  const _Mark(this.start, this.end, {required this.filled});
  final int start;
  final int end;
  final bool filled;
}

final _kSectionLabel = TextStyle(
  fontFamily: FfTokens.fontFamily,
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.88,
  color: FfTokens.sessionT3,
);

final _kBody = TextStyle(
  fontFamily: FfTokens.fontFamily,
  color: FfTokens.sessionTx,
);

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.number,
    required this.title,
    required this.complete,
    this.child,
    this.trailing,
    this.headerControl,
    this.expandHeader = false,
    this.inline = false,
    this.highlighted = false,
    this.compact = false,
    this.expand = false,
  });

  final int number;
  final String title;
  final bool complete;
  final Widget? child;
  final Widget? trailing;
  final Widget? headerControl;
  final bool expandHeader;
  final bool inline;
  final bool highlighted;
  final bool compact;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final denseHeader = expandHeader;
    final titleStyle = _kBody.copyWith(
      fontSize: denseHeader ? 12 : (compact ? 13 : 14),
      fontWeight: FontWeight.w600,
    );
    final padV = denseHeader ? (compact ? 4.0 : 6.0) : (compact ? 8.0 : 12.0);
    final padH = compact ? 12.0 : 14.0;
    final headerH = denseHeader ? 24.0 : (inline ? 32.0 : 22.0);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: headerH,
          child: Row(
            children: [
              _StepBadge(
                number: number,
                complete: complete,
                compact: denseHeader,
              ),
              SizedBox(width: denseHeader ? 6 : 8),
              if (inline || expandHeader || headerControl != null)
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                )
              else
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                ),
              if (inline) ...[
                const SizedBox(width: 12),
                Expanded(child: child ?? const SizedBox.shrink()),
              ],
              if (expandHeader && headerControl != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: headerControl,
                    ),
                  ),
                ),
              ] else if (headerControl != null) ...[
                const SizedBox(width: 10),
                headerControl!,
                if (!inline) const Spacer(),
              ],
              if (trailing != null) ...[
                SizedBox(width: denseHeader ? 4 : 8),
                trailing!,
              ],
            ],
          ),
        ),
        if (!inline && child != null) ...[
          SizedBox(height: denseHeader ? 4 : (compact ? 6 : 10)),
          if (expand) Expanded(child: child!) else child!,
        ],
      ],
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: double.infinity,
      height: expand ? double.infinity : null,
      padding: EdgeInsets.fromLTRB(
        padH,
        inline ? 6 : padV,
        padH,
        inline ? 6 : padV,
      ),
      decoration: BoxDecoration(
        color: highlighted ? FfTokens.sessionEl : FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(compact ? 12 : 14),
        border: Border.all(
          color: highlighted ? FfTokens.sessionOn : Colors.transparent,
        ),
      ),
      child: body,
    );
  }
}

class _StepBadge extends StatelessWidget {
  const _StepBadge({
    required this.number,
    required this.complete,
    this.compact = false,
  });

  final int number;
  final bool complete;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? 18.0 : 22.0;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: complete ? FfTokens.sessionOkSoft : Colors.transparent,
        border: complete
            ? null
            : Border.all(color: FfTokens.sessionLn2, width: compact ? 1 : 1.5),
      ),
      child: complete
          ? PhosphorIcon(
              PhosphorIconsBold.check,
              size: compact ? 11 : 13,
              color: FfTokens.sessionOk,
            )
          : Text(
              '$number',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: compact ? 10 : 11,
                fontWeight: FontWeight.w700,
                color: FfTokens.sessionT3,
                height: 1,
              ),
            ),
    );
  }
}

class _SideCard extends StatelessWidget {
  const _SideCard({
    required this.child,
    this.expand = false,
    this.compact = false,
  });

  final Widget child;
  final bool expand;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final pad = compact ? 12.0 : 14.0;
    return Container(
      width: double.infinity,
      height: expand ? double.infinity : null,
      padding:
          EdgeInsets.fromLTRB(pad, compact ? 10 : 12, pad, compact ? 12 : 14),
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(compact ? 12 : 14),
      ),
      child: child,
    );
  }
}

class _FolderDropRow extends StatelessWidget {
  const _FolderDropRow({
    required this.empty,
    required this.emphasized,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.buttonLabel,
    required this.onPressed,
    this.compact = false,
  });

  final bool empty;
  final bool emphasized;
  final IconData icon;
  final String title;
  final String subtitle;
  final String buttonLabel;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final height = compact ? 36.0 : 40.0;
    final row = Row(
      children: [
        PhosphorIcon(icon, size: compact ? 18 : 20, color: FfTokens.sessionT3),
        SizedBox(width: compact ? 10 : 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.sessionTx,
                  height: 1.1,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  color: FfTokens.sessionT3,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _Pressable(
          height: compact ? 26 : 30,
          radius: 6,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          color: FfTokens.sessionPanel,
          hoverColor: FfTokens.sessionHv,
          semanticLabel: buttonLabel,
          onPressed: onPressed,
          child: Text(
            buttonLabel,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color:
                  onPressed == null ? FfTokens.sessionT3 : FfTokens.sessionTx,
            ),
          ),
        ),
      ],
    );
    final child = Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
      child: row,
    );
    if (empty) {
      return Semantics(
        label: 'Images folder',
        child: SizedBox(
          height: height,
          child: CustomPaint(
            painter: _DottedRRectPainter(
              color: emphasized ? FfTokens.sessionOn : FfTokens.sessionLn2,
              radius: 9,
            ),
            child: child,
          ),
        ),
      );
    }
    return Semantics(
      label: 'Images folder',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: height,
        decoration: BoxDecoration(
          color: FfTokens.sessionEl,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: emphasized ? FfTokens.sessionOn : FfTokens.sessionLn2,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _DropSlot extends StatelessWidget {
  const _DropSlot({
    required this.child,
    required this.emphasized,
  });

  final Widget child;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DottedRRectPainter(
        color: emphasized ? FfTokens.sessionAc : FfTokens.sessionT3,
        radius: 8,
      ),
      child: Container(
        height: 32,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: child,
      ),
    );
  }
}

class _DottedRRectPainter extends CustomPainter {
  const _DottedRRectPainter({
    required this.color,
    required this.radius,
  });

  final Color color;
  final double radius;

  static const double _dash = 3;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(radius),
        ),
      );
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
  bool shouldRepaint(covariant _DottedRRectPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}

class _SessionSelect extends StatelessWidget {
  const _SessionSelect({
    required this.value,
    required this.hint,
    required this.options,
    required this.onChanged,
    this.leading,
    this.trailing,
    this.fontWeight = FontWeight.w600,
    this.enabled = true,
    this.height = 32,
    this.fontSize = 13,
    this.semanticLabel,
  });

  final String? value;
  final String hint;
  final List<(String, String)> options;
  final ValueChanged<String> onChanged;
  final Widget? leading;
  final Widget? trailing;
  final FontWeight fontWeight;
  final bool enabled;
  final double height;
  final double fontSize;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final current = value;
    final label = current == null
        ? hint
        : options
            .where((option) => option.$1 == current)
            .map((option) => option.$2)
            .firstOrNull;
    final hasValue = label != null && current != null;
    final resolvedLabel = semanticLabel == null
        ? (hasValue ? label! : hint)
        : (hasValue ? '$semanticLabel, $label' : semanticLabel!);
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: _Pressable(
        height: height,
        radius: 9,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
        color: FfTokens.sessionEl,
        hoverColor: enabled ? FfTokens.sessionHv : FfTokens.sessionEl,
        semanticLabel: resolvedLabel,
        onPressed: enabled ? () => _open(context) : null,
        child: Row(
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                hasValue ? label : hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.left,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: fontSize,
                  fontWeight: hasValue ? fontWeight : FontWeight.w500,
                  color: hasValue ? FfTokens.sessionTx : FfTokens.sessionT3,
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 10),
              Flexible(child: trailing!),
            ],
            const SizedBox(width: 8),
            PhosphorIcon(
              PhosphorIconsRegular.caretDown,
              size: 14,
              color: FfTokens.sessionT3,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    if (!enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final picked = await showFfMenu<String>(
      context: context,
      anchorGlobal: origin & box.size,
      width: box.size.width < 180 ? 180 : box.size.width,
      colors: FfMenuColors.session,
      choices: [
        for (final option in options)
          FfMenuChoice<String>(
            value: option.$1,
            selected: option.$1 == value,
            child: Text(
              option.$2,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: fontWeight,
              ),
            ),
          ),
      ],
    );
    if (picked == null) return;
    final next = picked.value;
    if (next == null || next == value) return;
    onChanged(next);
  }
}

class _SessionSwitch extends StatelessWidget {
  const _SessionSwitch({
    required this.value,
    required this.onChanged,
    this.alignment = Alignment.centerRight,
    Color? activeColor,
  }) : _activeColor = activeColor;

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Alignment alignment;
  final Color? _activeColor;
  Color get activeColor => _activeColor ?? FfTokens.sessionOn;

  @override
  Widget build(BuildContext context) {
    // Scale visually, but also clamp layout size so option cards stay compact.
    return SizedBox(
      width: 30,
      height: 18,
      child: Transform.scale(
        scale: 0.64,
        alignment: alignment,
        child: Switch(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          thumbIcon: const WidgetStatePropertyAll(
            Icon(Icons.circle, size: 0, color: Colors.transparent),
          ),
          thumbColor: const WidgetStatePropertyAll(Colors.white),
          trackColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return activeColor;
            }
            // Darker than sessionEl / option card fills so the off state reads.
            return FfTokens.sessionBg;
          }),
          trackOutlineColor: WidgetStatePropertyAll(FfTokens.sessionLn2),
        ),
      ),
    );
  }
}

class _SessionOptionCard extends StatelessWidget {
  const _SessionOptionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.compact = false,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? actionLabel;
  final IconData? actionIcon;
  final void Function(BuildContext anchor)? onAction;
  final bool compact;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final showAction = actionLabel != null && onAction != null && value;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? () => onChanged(!value) : null,
          borderRadius: BorderRadius.circular(8),
          hoverColor: enabled ? FfTokens.sessionHv : Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              color: value ? FfTokens.nocturneAccentRow : FfTokens.nocturneSf,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: value ? FfTokens.nocturneAccentEdge : Colors.transparent,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 9,
                vertical: compact ? 4 : 5,
              ),
              child: Row(
                children: [
                  PhosphorIcon(
                    icon,
                    size: 14,
                    color: value ? FfTokens.accentHover : FfTokens.sessionT3,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                            color: FfTokens.sessionTx,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 11,
                            height: 1.15,
                            color: FfTokens.sessionT3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showAction) ...[
                    const SizedBox(width: 4),
                    Builder(
                      builder: (context) {
                        return _SessionOptionAction(
                          label: actionLabel!,
                          icon: actionIcon,
                          onPressed: enabled ? () => onAction!(context) : null,
                        );
                      },
                    ),
                  ],
                  const SizedBox(width: 4),
                  _SessionSwitch(
                    value: value,
                    onChanged: enabled ? onChanged : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionOptionAction extends StatefulWidget {
  const _SessionOptionAction({
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  State<_SessionOptionAction> createState() => _SessionOptionActionState();
}

class _SessionOptionActionState extends State<_SessionOptionAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final color = !enabled
        ? FfTokens.sessionT3
        : (_hover ? FfTokens.sessionTx : FfTokens.sessionT2);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hover = true) : null,
      onExit: enabled ? (_) => setState(() => _hover = false) : null,
      child: GestureDetector(
        onTap: widget.onPressed,
        behavior: HitTestBehavior.opaque,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon == PhosphorIconsRegular.pencilSimple) ...[
                PhosphorIcon(widget.icon!, size: 11, color: color),
                const SizedBox(width: 3),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
              if (widget.icon == PhosphorIconsRegular.caretDown) ...[
                const SizedBox(width: 2),
                PhosphorIcon(widget.icon!, size: 11, color: color),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AttachedChoice extends StatelessWidget {
  const _AttachedChoice({
    required this.options,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
    this.expand = true,
  });

  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelected;
  final bool enabled;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (var i = 0; i < options.length; i++) _choiceSegment(i),
        ],
      ),
    );
  }

  Widget _choiceSegment(int i) {
    final label = Text(
      options[i],
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
    final button = _Pressable(
      height: 26,
      radius: 0,
      padding:
          expand ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 8),
      borderRadius: BorderRadius.horizontal(
        left: i == 0 ? const Radius.circular(8) : Radius.zero,
        right: i == options.length - 1 ? const Radius.circular(8) : Radius.zero,
      ),
      borderColor: i == selected ? FfTokens.sessionLn2 : Colors.transparent,
      borderWidth: i == selected ? 1 : 0,
      color: i == selected ? FfTokens.sessionHv : FfTokens.sessionEl,
      hoverColor: i == selected ? FfTokens.sessionHv : FfTokens.sessionEl,
      hoverForeground: enabled && i != selected,
      foreground: i == selected ? FfTokens.sessionTx : FfTokens.sessionT2,
      onPressed: !enabled || i == selected ? null : () => onSelected(i),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (i == selected) ...[
            const PhosphorIcon(PhosphorIconsBold.check, size: 14),
            const SizedBox(width: 6),
          ],
          if (expand) Flexible(child: label) else label,
        ],
      ),
    );
    if (!expand) return button;
    return Expanded(child: button);
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.trailing,
    this.warning = false,
    this.padded = false,
    this.divider = false,
  });

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final Widget? trailing;
  final bool warning;
  final bool padded;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padded ? const EdgeInsets.symmetric(vertical: 10) : null,
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: FfTokens.sessionLn)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                    color: enabled ? FfTokens.sessionTx : FfTokens.sessionT3,
                  ),
                ),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    height: 1.3,
                    color: warning ? FfTokens.danger : FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
          const SizedBox(width: 12),
          _Switch36(
            value: value,
            enabled: enabled,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _Switch36 extends StatelessWidget {
  const _Switch36({
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: enabled ? () => onChanged(!value) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 36,
            height: 22,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? FfTokens.sessionOn : FfTokens.nocturneHv,
              borderRadius: BorderRadius.circular(99),
            ),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? FfTokens.nocturneBg : FfTokens.sessionT3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TeamDropdown extends StatefulWidget {
  const _TeamDropdown({
    required this.menuId,
    required this.openMenuId,
    required this.label,
    required this.value,
    required this.teams,
    required this.enabled,
    required this.sideFavorite,
    required this.favoriteNames,
    required this.hintText,
    required this.onChanged,
    required this.onToggleFavorite,
    required this.onMenuOpenChanged,
    required this.focusNode,
    this.hideLabel = false,
    this.fieldHeight = 32,
    this.abbrOnly = false,
  });

  final int menuId;
  final int? openMenuId;
  final String label;
  final String? value;
  final List<String> teams;
  final bool enabled;
  final String? sideFavorite;
  final Set<String> favoriteNames;
  final String hintText;
  final ValueChanged<String?> onChanged;
  final ValueChanged<String> onToggleFavorite;
  final ValueChanged<bool> onMenuOpenChanged;
  final FocusNode focusNode;
  final bool hideLabel;
  final double fieldHeight;

  /// Phone New Session: centered abbr + caret pinned right (no chip/name).
  final bool abbrOnly;

  @override
  State<_TeamDropdown> createState() => _TeamDropdownState();
}

class _TeamDropdownState extends State<_TeamDropdown> {
  final _link = LayerLink();
  OverlayEntry? _entry;
  bool _open = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _searchQuery = '';

  /// Row order at open time. Starring must not reshuffle the open menu —
  /// the jump to Favorites looks like a glitch.
  List<String> _menuFavorites = const [];
  List<String> _menuRest = const [];

  void _captureMenuOrder() {
    _menuFavorites = widget.teams.where(widget.favoriteNames.contains).toList();
    _menuRest =
        widget.teams.where((t) => !widget.favoriteNames.contains(t)).toList();
  }

  List<String> _filterTeams(List<String> teams) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return teams;
    return teams
        .where((name) =>
            name.toLowerCase().contains(q) ||
            mlbTeamAbbreviation(name).toLowerCase().contains(q))
        .toList();
  }

  /// Return selects when the search narrows to exactly one team.
  void _selectSingleSearchMatch() {
    final matches = <String>[
      ..._filterTeams(_menuFavorites),
      ..._filterTeams(_menuRest),
    ];
    final unique = <String>[];
    final seen = <String>{};
    for (final name in matches) {
      if (seen.add(name)) unique.add(name);
    }
    if (unique.length != 1) return;
    widget.onChanged(unique.first);
    _remove(notify: true);
  }

  @override
  void didUpdateWidget(covariant _TeamDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry == null) return;
    final shouldClose = _open && widget.openMenuId != widget.menuId;
    final favoritesChanged = !_sameStrings(
      oldWidget.favoriteNames,
      widget.favoriteNames,
    );
    if (_open && favoritesChanged) {
      // Keep Favorites section in sync when stars change; don't reshuffle All.
      _menuFavorites =
          widget.teams.where(widget.favoriteNames.contains).toList();
      _menuRest =
          widget.teams.where((t) => !widget.favoriteNames.contains(t)).toList();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _entry == null) return;
      if (shouldClose) {
        _remove(notify: false);
      } else {
        _entry?.markNeedsBuild();
      }
    });
  }

  static bool _sameStrings(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    for (final s in a) {
      if (!b.contains(s)) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _remove(notify: false);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!widget.enabled) return;
    if (_open) {
      _remove(notify: true);
    } else {
      _show();
    }
  }

  void _show() {
    _captureMenuOrder();
    _searchController.clear();
    _searchQuery = '';
    final box = context.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 240;
    _entry = OverlayEntry(
      builder: (context) {
        // Grow the menu down to near the window bottom so many teams show at
        // once, capped so it never runs off-screen.
        final screenH = MediaQuery.sizeOf(context).height;
        final anchorBottom = box != null && box.attached
            ? box.localToGlobal(Offset(0, box.size.height)).dy
            : 0.0;
        final available = screenH - anchorBottom - 4 - 16;
        final menuMaxHeight = available.clamp(340.0, 640.0);
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => _remove(notify: true),
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.topLeft,
              offset: const Offset(0, 4),
              child: SizedBox(
                width: width,
                child: _menu(maxHeight: menuMaxHeight),
              ),
            ),
          ],
        );
      },
    );
    Overlay.of(context).insert(_entry!);
    _open = true;
    widget.onMenuOpenChanged(true);
    _focusSearch();
  }

  void _focusSearch() {
    void tryFocus() {
      if (!mounted || !_open) return;
      if (!_searchFocus.canRequestFocus) return;
      _searchFocus.requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      tryFocus();
      // Overlay + translucent dismiss layer can steal first focus; retry once.
      WidgetsBinding.instance.addPostFrameCallback((_) => tryFocus());
    });
  }

  void _remove({required bool notify}) {
    _entry?.remove();
    _entry = null;
    final wasOpen = _open;
    _open = false;
    _menuFavorites = const [];
    _menuRest = const [];
    _searchController.clear();
    _searchQuery = '';
    if (notify && wasOpen) widget.onMenuOpenChanged(false);
  }

  Widget _menu({double maxHeight = 340}) {
    final favorites = _filterTeams(_menuFavorites);
    final rest = _filterTeams(_menuRest);
    // Search (~40) + list must fit inside FfMenuSurface's maxHeight.
    // Default surface 300 left the Column overflowing by ~22px.
    return FfMenuSurface(
      maxHeight: maxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: FfTokens.sessionEl,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: FfTokens.sessionLn),
              ),
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocus,
                autofocus: true,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  color: FfTokens.sessionTx,
                ),
                cursorColor: FfTokens.nocturneAc,
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                ),
                onChanged: (value) {
                  _searchQuery = value;
                  _entry?.markNeedsBuild();
                },
                onSubmitted: (_) => _selectSingleSearchMatch(),
              ),
            ),
          ),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              shrinkWrap: true,
              primary: false,
              children: [
                if (favorites.isNotEmpty) ...[
                  const _MenuHeader('Favorites'),
                  for (final name in favorites) _menuRow(name),
                ],
                if (rest.isNotEmpty) ...[
                  for (final name in rest) _menuRow(name),
                ],
                if (favorites.isEmpty && rest.isEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Text(
                      'No teams yet',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13,
                        color: FfTokens.sessionT3,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuRow(String name) {
    final favorite =
        widget.favoriteNames.contains(name) || widget.sideFavorite == name;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () {
            widget.onChanged(name);
            _remove(notify: true);
          },
          hoverColor: FfTokens.nocturneHv,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: EdgeInsets.fromLTRB(widget.abbrOnly ? 10 : 16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.abbrOnly ? mlbTeamAbbreviation(name) : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: FfTokens.sessionTx,
                      fontFeatures: widget.abbrOnly
                          ? const [FontFeature.tabularFigures()]
                          : null,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => widget.onToggleFavorite(name),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: PhosphorIcon(
                      favorite
                          ? PhosphorIconsFill.star
                          : PhosphorIconsRegular.star,
                      size: 14,
                      color: favorite ? FfTokens.gold : FfTokens.sessionT3,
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

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    final hasValue = value != null && value.isNotEmpty;
    final favorited = hasValue &&
        (widget.sideFavorite == value || widget.favoriteNames.contains(value));
    final Widget fieldChild;
    if (widget.abbrOnly) {
      fieldChild = Stack(
        alignment: Alignment.center,
        children: [
          Text(
            hasValue ? mlbTeamAbbreviation(value) : '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: hasValue ? FfTokens.sessionTx : FfTokens.sessionT3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Positioned(
            right: 10,
            child: PhosphorIcon(
              PhosphorIconsRegular.caretDown,
              size: 12,
              color: FfTokens.sessionT3,
            ),
          ),
        ],
      );
    } else {
      fieldChild = Row(
        children: [
          Expanded(
            child: Text(
              hasValue ? value : widget.hintText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                fontWeight: hasValue ? FontWeight.w700 : FontWeight.w500,
                color: hasValue ? FfTokens.sessionTx : FfTokens.sessionT3,
              ),
            ),
          ),
          if (favorited) ...[
            PhosphorIcon(
              PhosphorIconsFill.star,
              size: 14,
              color: FfTokens.sessionWarn,
            ),
            const SizedBox(width: 6),
          ],
          PhosphorIcon(
            PhosphorIconsRegular.caretDown,
            size: 12,
            color: FfTokens.sessionT3,
          ),
        ],
      );
    }
    final field = CompositedTransformTarget(
      link: _link,
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: (node, event) {
          if (_open &&
              event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _remove(notify: true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _Pressable(
          height: widget.fieldHeight,
          radius: widget.abbrOnly ? 12 : 9,
          padding: widget.abbrOnly
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(12, 0, 8, 0),
          color: FfTokens.sessionEl,
          hoverColor: FfTokens.sessionHv,
          semanticLabel: hasValue
              ? '${widget.label} team, $value'
              : '${widget.label} team',
          onPressed: widget.enabled ? _toggle : null,
          child: fieldChild,
        ),
      ),
    );
    if (widget.hideLabel) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.label.toUpperCase(),
          style: _kSectionLabel,
        ),
        const SizedBox(height: 2),
        field,
      ],
    );
  }
}

class _MenuHeader extends StatelessWidget {
  const _MenuHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: FfTokens.sessionT3,
        ),
      ),
    );
  }
}

class _PasteRosterButton extends StatelessWidget {
  const _PasteRosterButton({
    required this.enabled,
    required this.pastedCount,
    required this.onPressed,
  });

  final bool enabled;
  final int pastedCount;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final pasted = pastedCount > 0;
    return _Pressable(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      color: FfTokens.nocturneSunken,
      hoverColor: enabled ? FfTokens.nocturneHv : FfTokens.nocturneSunken,
      onPressed: onPressed,
      child: Row(
        children: [
          PhosphorIcon(
            PhosphorIconsRegular.clipboardText,
            size: 18,
            color: enabled ? FfTokens.sessionT2 : FfTokens.sessionT3,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Paste rosters',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: enabled ? FfTokens.sessionTx : FfTokens.sessionT3,
                  ),
                ),
                Text(
                  pasted
                      ? '$pastedCount players pasted'
                      : 'From a webpage or other source',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    color: pasted ? FfTokens.sessionOk : FfTokens.sessionT3,
                  ),
                ),
              ],
            ),
          ),
          PhosphorIcon(
            PhosphorIconsRegular.caretRight,
            size: 14,
            color: FfTokens.sessionT3,
          ),
        ],
      ),
    );
  }
}

class _GoTimeButton extends StatefulWidget {
  const _GoTimeButton({
    required this.enabled,
    required this.loading,
    required this.onPressed,
    this.compact = false,
    this.fullWidth = false,
    this.height,
    this.label = 'Go time',
    this.shortcut = '↵',
    this.showShortcut = true,
  });

  final bool enabled;
  final bool loading;
  final VoidCallback onPressed;
  final bool compact;
  final bool fullWidth;
  final double? height;
  final String label;
  final String shortcut;
  final bool showShortcut;

  @override
  State<_GoTimeButton> createState() => _GoTimeButtonState();
}

class _GoTimeButtonState extends State<_GoTimeButton> {
  bool _hover = false;
  bool _pressed = false;

  /// Same teal ramp as TealActionButton / primary ElevatedGreyButton.
  static final _rest = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      ffAdapt(const Color(0xFF243848)),
      ffAdapt(const Color(0xFF15242E)),
      ffAdapt(const Color(0xFF0E181F)),
    ],
    stops: [0.0, 0.45, 1.0],
  );
  static final _hoverGrad = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      ffAdapt(const Color(0xFF2E4658)),
      ffAdapt(const Color(0xFF1A2E3A)),
      ffAdapt(const Color(0xFF121F28)),
    ],
    stops: [0.0, 0.45, 1.0],
  );
  static final _down = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      ffAdapt(const Color(0xFF1A2A36)),
      ffAdapt(const Color(0xFF0C141A)),
      ffAdapt(const Color(0xFF080E12)),
    ],
    stops: [0.0, 0.45, 1.0],
  );

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !widget.loading;
    final active = widget.enabled;
    final fg = active
        ? ffAdapt(Colors.white)
        : ffAdapt(Colors.white).withValues(alpha: 0.4);
    final buttonHeight = widget.height ?? (widget.compact ? 32 : 36);
    final gradient = !active
        ? null
        : _pressed
            ? _down
            : _hover
                ? _hoverGrad
                : _rest;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled ? widget.onPressed : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: widget.fullWidth ? double.infinity : null,
            height: buttonHeight,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active
                  ? null
                  : ffAdapt(const Color(0xFF15242E)).withValues(alpha: 0.55),
              gradient: gradient,
              borderRadius: BorderRadius.circular(
                widget.fullWidth ? 12 : FfTokens.radiusChip,
              ),
              border: Border.all(
                color: !active
                    ? FfTokens.nocturneLn
                    : (_hover
                        ? ffAdapt(Colors.white).withValues(alpha: 0.92)
                        : FfTokens.nocturneAc.withValues(alpha: 0.95)),
              ),
              boxShadow: active
                  ? FfTokens.accentButtonGlow(
                      _hover ? ffAdapt(Colors.white) : FfTokens.nocturneAc,
                    )
                  : null,
            ),
            child: Row(
              mainAxisSize:
                  widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  widget.loading ? 'Starting…' : widget.label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: widget.fullWidth ? 15 : 13,
                    fontWeight:
                        widget.fullWidth ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: widget.fullWidth ? 0 : -0.2,
                    color: fg,
                  ),
                ),
                if (!widget.loading &&
                    widget.showShortcut &&
                    widget.shortcut.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  _KbdHint(widget.shortcut, onDark: true),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MissingFieldsLink extends StatelessWidget {
  const _MissingFieldsLink({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Open IPTC and highlight missing fields',
      waitDuration: const Duration(milliseconds: 350),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: color,
              decoration: TextDecoration.underline,
              decorationColor: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _Pressable extends StatefulWidget {
  const _Pressable({
    required this.child,
    required this.onPressed,
    required this.color,
    required this.hoverColor,
    this.radius = 9,
    this.borderRadius,
    this.height,
    this.width,
    this.padding = EdgeInsets.zero,
    this.borderColor = Colors.transparent,
    this.borderWidth = 0,
    this.hoverForeground = false,
    Color? foreground,
    this.semanticLabel,
    this.semanticSelected,
  }) : _foreground = foreground;

  final Widget child;
  final VoidCallback? onPressed;
  final Color color;
  final Color hoverColor;
  final double radius;
  final BorderRadius? borderRadius;
  final double? height;
  final double? width;
  final EdgeInsets padding;
  final Color borderColor;
  final double borderWidth;
  final bool hoverForeground;
  final Color? _foreground;
  Color get foreground => _foreground ?? FfTokens.sessionTx;
  final String? semanticLabel;
  final bool? semanticSelected;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final hovering = _hover && enabled;
    final body = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: widget.width,
          height: widget.height,
          padding: widget.padding,
          // Only align when width is explicit. A non-null alignment makes
          // Container expand to max width, which un-right-justified actions.
          alignment: widget.width != null ? Alignment.center : null,
          decoration: BoxDecoration(
            color: hovering && !widget.hoverForeground
                ? widget.hoverColor
                : widget.color,
            borderRadius:
                widget.borderRadius ?? BorderRadius.circular(widget.radius),
            border: Border.all(
              color: widget.borderColor,
              width: widget.borderWidth,
            ),
          ),
          child: IconTheme(
            data: IconThemeData(
              color: hovering && widget.hoverForeground
                  ? FfTokens.sessionTx
                  : widget.foreground,
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: hovering && widget.hoverForeground
                    ? FfTokens.sessionTx
                    : widget.foreground,
              ),
              child: widget.width == null && widget.height != null
                  ? Center(widthFactor: 1, child: widget.child)
                  : widget.child,
            ),
          ),
        ),
      ),
    );
    final label = widget.semanticLabel;
    if (label == null) return body;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.semanticSelected,
      label: label,
      child: body,
    );
  }
}

class _KbdHint extends StatelessWidget {
  const _KbdHint(this.label, {this.onDark = false});

  final String label;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: onDark
            ? Colors.black.withValues(alpha: 0.28)
            : ffAdapt(const Color(0x14E8EEF4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1.2,
          color: onDark ? ffAdapt(Colors.white) : FfTokens.sessionT2,
        ),
      ),
    );
  }
}

class _FooterStatus extends StatelessWidget {
  const _FooterStatus({
    required this.icon,
    required this.iconColor,
    this.text,
    this.linkLabel,
    this.onLink,
  });

  final IconData icon;
  final Color iconColor;
  final String? text;
  final String? linkLabel;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        PhosphorIcon(icon, size: 16, color: iconColor),
        const SizedBox(width: 8),
        Expanded(
          child: linkLabel != null
              ? _MissingFieldsLink(
                  label: linkLabel!,
                  color: FfTokens.sessionT2,
                  onTap: onLink ?? () {},
                )
              : Text(
                  text ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    color: FfTokens.sessionT2,
                  ),
                ),
        ),
      ],
    );
  }
}

class _V5IptcNote extends StatelessWidget {
  const _V5IptcNote({
    required this.icon,
    required this.iconColor,
    required this.child,
    this.action,
  });

  final IconData icon;
  final Color iconColor;
  final Widget child;
  final VoidCallback? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: PhosphorIcon(icon, size: 16, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(child: child),
          if (action != null) ...[
            const SizedBox(width: 10),
            _Pressable(
              height: 19,
              radius: 4,
              padding: EdgeInsets.zero,
              color: Colors.transparent,
              hoverColor: Colors.transparent,
              hoverForeground: true,
              foreground: FfTokens.accentHover,
              onPressed: action,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(PhosphorIconsRegular.pencilSimple, size: 13),
                  SizedBox(width: 5),
                  Text(
                    'Edit template',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _V5Segmented<T> extends StatelessWidget {
  const _V5Segmented({
    required this.value,
    required this.options,
    required this.onChanged,
    this.small = false,
    this.selectedColor,
    this.selectedBorder,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final bool small;
  final Color? selectedColor;
  final Color? selectedBorder;

  @override
  Widget build(BuildContext context) {
    final activeColor = selectedColor ?? FfTokens.nocturneAccentSoft;
    final activeBorder = selectedBorder ?? FfTokens.nocturneAccentEdge;
    return Focus(
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final i = options.indexWhere((o) => o.$1 == value);
        if (i < 0) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          onChanged(options[(i + 1) % options.length].$1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          onChanged(options[(i - 1 + options.length) % options.length].$1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: FfTokens.sessionBg,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            for (final option in options)
              Expanded(
                child: _Pressable(
                  height: small ? 28 : 36,
                  radius: 7,
                  padding: EdgeInsets.symmetric(horizontal: small ? 10 : 12),
                  color: option.$1 == value ? activeColor : Colors.transparent,
                  borderColor:
                      option.$1 == value ? activeBorder : Colors.transparent,
                  borderWidth: option.$1 == value ? 1 : 0,
                  hoverColor: FfTokens.sessionHv,
                  hoverForeground: option.$1 != value,
                  foreground: option.$1 == value
                      ? FfTokens.sessionTx
                      : FfTokens.sessionT3,
                  semanticLabel: option.$2,
                  semanticSelected: option.$1 == value,
                  onPressed: () => onChanged(option.$1),
                  child: Center(
                    child: Text(
                      option.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: small ? 12 : 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SessionOptionTile extends StatelessWidget {
  const _SessionOptionTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.onEdit,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final void Function(BuildContext anchor)? onEdit;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: description,
      waitDuration: const Duration(milliseconds: 350),
      child: Focus(
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.space ||
              event.logicalKey == LogicalKeyboardKey.enter) {
            onChanged(!value);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _Pressable(
          height: 44,
          radius: 10,
          padding: const EdgeInsets.fromLTRB(12, 0, 10, 0),
          color: FfTokens.nocturneSf,
          hoverColor: FfTokens.sessionHv,
          onPressed: () => onChanged(!value),
          child: Row(
            children: [
              PhosphorIcon(
                icon,
                size: 17,
                color: value ? FfTokens.accentHover : FfTokens.sessionT3,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
              ),
              if (onEdit != null && value) ...[
                Builder(
                  builder: (ctx) {
                    return _Pressable(
                      height: 24,
                      radius: 6,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      color: Colors.transparent,
                      hoverColor: FfTokens.sessionHv,
                      hoverForeground: true,
                      foreground: FfTokens.sessionT2,
                      onPressed: () => onEdit!(ctx),
                      child: const PhosphorIcon(
                        PhosphorIconsRegular.pencilSimple,
                        size: 13,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 4),
              ],
              _SessionSwitch(
                value: value,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
