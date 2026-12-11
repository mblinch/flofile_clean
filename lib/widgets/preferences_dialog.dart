import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dropdown_flutter/custom_dropdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/caption_v2/caption_v2_flag.dart';
import '../services/training_print_service.dart';
import '../services/admin_service.dart';
import '../services/claude_verb_picker.dart';
import '../services/ai_captioner.dart';
import '../services/claude_connector_server.dart';
import 'package:path_provider/path_provider.dart';
import '../services/auth_service.dart';
import '../services/usage_analytics_service.dart';
import 'my_usage_data_view.dart';
import '../services/camera_serial_service.dart';
import '../services/crash_reporting_service.dart';
import '../services/burst_detection_sound.dart';
import '../services/ftp_complete_sound.dart';
import '../theme/ff_backdrop.dart';
import '../services/preferences_service.dart';
import '../services/bluetooth_remote/bluetooth_remote_host.dart';
import '../theme/ff_tokens.dart';
import '../utils/native_file_picker.dart';
import 'account_billing_panel.dart';
import 'bug_report_dialog.dart';
import 'camera_serial_dialog.dart';
import 'app_styled_dialogs.dart';
import 'caption_layout_builder_dialog.dart';
import 'ftp_settings_panel.dart';
import 'ff_glass_window.dart';
import 'file_rename_dialog.dart';
import 'personal_verb_editor.dart';
import 'preferences_shared.dart';
import 'update_available_dialog.dart';
import '../services/appcast_update_service.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

class PreferencesDialog extends StatefulWidget {
  /// When set, called to open the FTP Settings dialog (e.g. from right-click on FTP button). Shown as an option in the FTP section.
  final VoidCallback? onOpenFtpSettings;

  /// Open on the Verbs tab (e.g. right-click → Edit verb).
  final bool openVerbs;

  /// Verb to select when [openVerbs] is true.
  final String? initialVerbKey;

  /// When true with [openVerbs], start creating a new verb.
  final bool createVerbOnOpen;

  /// Open on the Account tab (subscription, devices, delete).
  final bool openAccount;

  /// Open on the FTP tab.
  final bool openFtp;

  /// Open on the Caption template tab.
  final bool openCaption;

  /// Fired as soon as the verb editor bundle changes.
  final void Function(String sport, Map<String, dynamic> bundle)?
      onVerbCatalogChanged;

  /// Fired after the latest verb bundle is on disk.
  final Future<void> Function(String sport)? onVerbCatalogPersisted;

  const PreferencesDialog({
    super.key,
    this.onOpenFtpSettings,
    this.openVerbs = false,
    this.initialVerbKey,
    this.createVerbOnOpen = false,
    this.openAccount = false,
    this.openFtp = false,
    this.openCaption = false,
    this.onVerbCatalogChanged,
    this.onVerbCatalogPersisted,
  });

  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

enum _PrefsCategory {
  account,
  general,
  appearance,
  workflow,
  sounds,
  remote,
  advanced,
  ftp,
  verbs,
  caption,
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  late PreferencesService _preferencesService;
  final _ftpPanelKey = GlobalKey<FtpSettingsPanelState>();
  final _captionEditorKey = GlobalKey<CaptionLayoutBuilderDialogState>();
  final TextEditingController _photoshopPathController =
      TextEditingController();
  final TextEditingController _resolutionController = TextEditingController();
  final TextEditingController _mlbInningTzController = TextEditingController();
  final TextEditingController _claudeKeyController = TextEditingController();
  bool _claudeKeySaved = false;
  AiProvider _aiProvider = AiProvider.flofile;

  /// Chosen contributors only (see TrainingPrintService).
  bool _trainingContributor = false;
  bool _trainingPrints = true;
  final TextEditingController _aiModelController = TextEditingController();
  final TextEditingController _aiKeyController = TextEditingController();
  bool _aiKeySaved = false;
  bool _claudeConnector = false;
  bool _claudeConnectorSave = false;
  String? _supportDir;
  String _sportForDefault = 'baseball';
  Map<String, dynamic>? _currentPreferences;
  bool _isLoading = true;
  bool _isAdmin = false;
  late _PrefsCategory _selectedCategory;

  /// On phone: false = category list, true = selected category content.
  late bool _mobileInCategory;
  bool _saving = false;

  FfTokens get _t => Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;

  bool get _isPhone => useIsMobile(context);

  String _categoryLabel(_PrefsCategory c) {
    switch (c) {
      case _PrefsCategory.account:
        return 'Account';
      case _PrefsCategory.general:
        return 'General';
      case _PrefsCategory.appearance:
        return 'Appearance';
      case _PrefsCategory.workflow:
        return 'Workflow';
      case _PrefsCategory.sounds:
        return 'Sounds';
      case _PrefsCategory.remote:
        return 'Remote';
      case _PrefsCategory.advanced:
        return 'Advanced';
      case _PrefsCategory.ftp:
        return 'FTP';
      case _PrefsCategory.verbs:
        return 'Verbs';
      case _PrefsCategory.caption:
        return 'Caption';
    }
  }

  IconData _categoryIcon(_PrefsCategory c) {
    switch (c) {
      case _PrefsCategory.account:
        return PhosphorIconsRegular.userCircle;
      case _PrefsCategory.general:
        return PhosphorIconsRegular.slidersHorizontal;
      case _PrefsCategory.appearance:
        return PhosphorIconsRegular.palette;
      case _PrefsCategory.workflow:
        return PhosphorIconsRegular.flowArrow;
      case _PrefsCategory.sounds:
        return PhosphorIconsRegular.speakerHigh;
      case _PrefsCategory.remote:
        return PhosphorIconsRegular.bluetooth;
      case _PrefsCategory.advanced:
        return PhosphorIconsRegular.wrench;
      case _PrefsCategory.ftp:
        return PhosphorIconsRegular.cloudArrowUp;
      case _PrefsCategory.verbs:
        return PhosphorIconsRegular.listBullets;
      case _PrefsCategory.caption:
        return PhosphorIconsRegular.textAa;
    }
  }

  /// Bluetooth remote hosting only exists on desktop.
  bool get _showBluetoothHost =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// Categories in sidebar order, grouped: account · app settings · editors.
  List<List<_PrefsCategory>> get _categoryGroups => [
        const [_PrefsCategory.account],
        [
          _PrefsCategory.general,
          _PrefsCategory.appearance,
          _PrefsCategory.workflow,
          _PrefsCategory.sounds,
          if (_showBluetoothHost) _PrefsCategory.remote,
          _PrefsCategory.advanced,
        ],
        const [
          _PrefsCategory.ftp,
          _PrefsCategory.verbs,
          _PrefsCategory.caption,
        ],
      ];

  @override
  void initState() {
    super.initState();
    if (widget.openVerbs) {
      _selectedCategory = _PrefsCategory.verbs;
    } else if (widget.openAccount) {
      _selectedCategory = _PrefsCategory.account;
    } else if (widget.openFtp) {
      _selectedCategory = _PrefsCategory.ftp;
    } else if (widget.openCaption) {
      _selectedCategory = _PrefsCategory.caption;
    } else {
      _selectedCategory = _PrefsCategory.general;
    }
    _mobileInCategory = widget.openVerbs ||
        widget.openAccount ||
        widget.openFtp ||
        widget.openCaption;
    _initializePreferences();
  }

  @override
  void dispose() {
    _photoshopPathController.dispose();
    _resolutionController.dispose();
    _mlbInningTzController.dispose();
    _claudeKeyController.dispose();
    _aiModelController.dispose();
    _aiKeyController.dispose();
    super.dispose();
  }

  Future<void> _initializePreferences() async {
    _preferencesService = await PreferencesService.getInstance();
    await _loadCurrentPreferences();
  }

  Future<void> _setApplicationPref(
    String key,
    bool value,
    Future<void> Function(bool value) save,
  ) async {
    setState(() {
      final next = Map<String, dynamic>.from(_currentPreferences ?? {});
      next[key] = value;
      _currentPreferences = next;
    });
    await save(value);
  }

  Future<void> _saveResolutionThreshold(String text) async {
    if ((_currentPreferences?['resolutionWarningThreshold'] as int? ?? 3000) <=
        0) {
      return;
    }
    final v = int.tryParse(text.trim());
    if (v == null || v <= 0) return;
    await _preferencesService.saveResolutionWarningThreshold(v);
    await _loadCurrentPreferences();
  }

  Future<void> _loadCurrentPreferences() async {
    setState(() {
      _isLoading = true;
    });

    _currentPreferences = await _preferencesService.exportAllPreferences();
    // Real admin (ignores preview), so the Admin section stays visible
    // to switch the regular-user preview back off.
    final isAdmin = AdminService.isActuallyAdminSync() ||
        await AdminService.isCurrentUserAdmin();
    final claudeKeySaved =
        isAdmin && await ClaudeVerbPicker.readApiKey() != null;
    final ai = await AiCaptionerSettings.load();
    final aiKeySaved =
        isAdmin && await AiCaptionerSettings.readKey(ai.provider) != null;
    final claudeConnector = await _preferencesService.getClaudeConnector();
    final claudeConnectorSave =
        await _preferencesService.getClaudeConnectorSave();
    final supportDir = (await getApplicationSupportDirectory()).path;
    final trainingContributor =
        await TrainingPrintService.instance.isContributor();
    final trainingPrints = await TrainingPrintService.instance.sharingEnabled();
    if (!mounted) return;

    setState(() {
      _trainingContributor = trainingContributor;
      _trainingPrints = trainingPrints;
      _isLoading = false;
      _isAdmin = isAdmin;
      _claudeKeySaved = claudeKeySaved;
      _aiProvider = ai.provider;
      _aiModelController.text = ai.model;
      _aiKeySaved = aiKeySaved;
      _claudeConnector = claudeConnector;
      _claudeConnectorSave = claudeConnectorSave;
      ClaudeConnectorServer.enabled.value = claudeConnector;
      _supportDir = supportDir;
      _photoshopPathController.text =
          _currentPreferences?['photoshopPath']?.toString() ?? '';
      final res =
          _currentPreferences?['resolutionWarningThreshold'] as int? ?? 3000;
      _resolutionController.text = '$res';
      _mlbInningTzController.text =
          _currentPreferences?['mlbInningExifTimezone']?.toString() ??
              PreferencesService.mlbInningExifTimezoneDefault;
      final sport = _currentPreferences?['currentSport']?.toString();
      _sportForDefault = (sport == null || sport.isEmpty) ? '' : sport;
    });
  }

  Future<void> _setTrainingPrints(bool on) async {
    setState(() => _trainingPrints = on);
    await TrainingPrintService.instance.setSharingEnabled(on);
  }

  Future<void> _leaveOrPop() async {
    final ftp = _ftpPanelKey.currentState;
    if (ftp != null && !await ftp.confirmLeave()) return;
    await _captionEditorKey.currentState?.persistEmbeddedEdits();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _selectCategory(_PrefsCategory category) async {
    if (_selectedCategory == _PrefsCategory.ftp &&
        category != _PrefsCategory.ftp) {
      final ftp = _ftpPanelKey.currentState;
      if (ftp != null && !await ftp.confirmLeave()) return;
    }
    if (_selectedCategory == _PrefsCategory.caption &&
        category != _PrefsCategory.caption) {
      await _captionEditorKey.currentState?.persistEmbeddedEdits();
    }
    if (!mounted) return;
    setState(() {
      _selectedCategory = category;
      _mobileInCategory = true;
    });
  }

  Future<void> _mobileBackToList() async {
    if (_selectedCategory == _PrefsCategory.ftp) {
      final ftp = _ftpPanelKey.currentState;
      if (ftp != null && !await ftp.confirmLeave()) return;
    }
    if (_selectedCategory == _PrefsCategory.caption) {
      await _captionEditorKey.currentState?.persistEmbeddedEdits();
    }
    if (!mounted) return;
    setState(() => _mobileInCategory = false);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogFfStyle(
      enabled: true,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (_isPhone && _mobileInCategory) {
            await _mobileBackToList();
            return;
          }
          await _leaveOrPop();
        },
        child: _isPhone ? _buildPhoneShell() : _buildDesktopShell(),
      ),
    );
  }

  Widget _buildPhoneShell() {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: Container(
        width: size.width,
        height: size.height,
        color: _t.bg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: pad.top),
            SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: _mobileInCategory ? 'Back' : 'Close',
                      onPressed: () async {
                        if (_mobileInCategory) {
                          await _mobileBackToList();
                        } else {
                          await _leaveOrPop();
                        }
                      },
                      icon: Icon(
                        _mobileInCategory
                            ? PhosphorIconsRegular.caretLeft
                            : PhosphorIconsRegular.x,
                        color: _t.text,
                        size: 20,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        _mobileInCategory
                            ? _categoryLabel(_selectedCategory)
                            : 'Preferences',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _t.text,
                        ),
                      ),
                    ),
                    if (_mobileInCategory)
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => unawaited(_leaveOrPop()),
                        icon: Icon(
                          PhosphorIconsRegular.x,
                          color: _t.text,
                          size: 20,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: _t.divider),
            Expanded(
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _t.accent,
                      ),
                    )
                  : _mobileInCategory
                      ? _buildPhoneCategoryBody()
                      : _buildPhoneCategoryList(),
            ),
            if (!_isLoading) ...[
              Divider(height: 1, thickness: 1, color: _t.divider),
              _buildSaveFooter(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              ),
            ],
            SizedBox(height: pad.bottom),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneCategoryList() {
    final cats = [for (final g in _categoryGroups) ...g];
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      itemCount: cats.length,
      separatorBuilder: (_, __) => const SizedBox(height: 2),
      itemBuilder: (context, i) {
        final cat = cats[i];
        return Material(
          color: _t.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => unawaited(_selectCategory(cat)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  PhosphorIcon(
                    _categoryIcon(cat),
                    size: 18,
                    color: _t.text,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _categoryLabel(cat),
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: _t.text,
                      ),
                    ),
                  ),
                  PhosphorIcon(
                    PhosphorIconsRegular.caretRight,
                    size: 14,
                    color: _t.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPhoneCategoryBody() {
    switch (_selectedCategory) {
      case _PrefsCategory.verbs:
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: _buildVerbsContent(),
        );
      case _PrefsCategory.caption:
        return _buildCaptionContent();
      case _PrefsCategory.ftp:
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: _buildFtpContent(),
        );
      default:
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
          child: _buildCategoryContent(),
        );
    }
  }

  /// Commits anything not yet on disk (FTP form, caption template) and
  /// closes. Every other setting already saves the moment it changes.
  Future<void> _saveAndClose() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final ftp = _ftpPanelKey.currentState;
      if (ftp != null && ftp.hasUnsavedChanges) {
        final ok = await ftp.save();
        if (!ok) return; // keep the window open so the error stays visible
      }
      await _captionEditorKey.currentState?.persistEmbeddedEdits();
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildSaveFooter({
    EdgeInsets padding = const EdgeInsets.fromLTRB(16, 10, 14, 10),
  }) {
    return GlassWindowSaveFooter(
      note: 'Most settings save as you change them.',
      saving: _saving,
      padding: padding,
      onSave: () => unawaited(_saveAndClose()),
    );
  }

  Widget _buildDesktopShell() {
    const sidebarWidth = 168.0;
    final size = MediaQuery.sizeOf(context);

    return FfGlassWindow(
      title: 'Preferences',
      subtitle: _isLoading ? null : _categoryLabel(_selectedCategory),
      icon: PhosphorIconsRegular.gearSix,
      initialSize: Size(
        math.min(1400.0, size.width * 0.94),
        math.min(720.0, size.height * 0.90),
      ),
      onClose: () => unawaited(_leaveOrPop()),
      footer: _isLoading ? null : _buildSaveFooter(),
      child: _isLoading
          ? Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: _t.accent,
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: sidebarWidth,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.14),
                    border: Border(
                      right: BorderSide(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                  ),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    children: [
                      for (final (i, group) in _categoryGroups.indexed) ...[
                        if (i > 0)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Divider(
                              height: 1,
                              thickness: 1,
                              color: _t.divider,
                            ),
                          ),
                        for (final cat in group)
                          _buildSidebarTile(
                            cat,
                            _categoryLabel(cat),
                            _categoryIcon(cat),
                          ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: switch (_selectedCategory) {
                    _PrefsCategory.verbs => Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: _buildVerbsContent(),
                      ),
                    _PrefsCategory.caption => _buildCaptionContent(),
                    _PrefsCategory.ftp => _buildFtpContent(),
                    _ => SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(32, 26, 32, 32),
                        child: _buildCategoryContent(),
                      ),
                  },
                ),
              ],
            ),
    );
  }

  Widget _buildSidebarTile(
    _PrefsCategory category,
    String label,
    IconData icon,
  ) {
    final selected = _selectedCategory == category;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? _t.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () => unawaited(_selectCategory(category)),
          borderRadius: BorderRadius.circular(8),
          hoverColor: _t.hover,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border(
                left: BorderSide(
                  color: selected ? _t.accent : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              children: [
                PhosphorIcon(
                  icon,
                  size: 15,
                  color: selected ? _t.text : _t.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? _t.text : _t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryContent() {
    switch (_selectedCategory) {
      case _PrefsCategory.account:
        return _buildAccountSection();
      case _PrefsCategory.general:
        return _buildGeneralContent();
      case _PrefsCategory.appearance:
        return _buildAppearanceContent();
      case _PrefsCategory.workflow:
        return _buildWorkflowContent();
      case _PrefsCategory.sounds:
        return _buildSoundsContent();
      case _PrefsCategory.remote:
        return _buildRemoteContent();
      case _PrefsCategory.advanced:
        return _buildAdvancedContent();
      case _PrefsCategory.ftp:
      case _PrefsCategory.verbs:
      case _PrefsCategory.caption:
        return const SizedBox.shrink();
    }
  }

  Widget _buildSoundsContent() {
    final soundsOn = _currentPreferences?['soundsEnabled'] != false;
    final ftpOn = _currentPreferences?['ftpCompleteSoundEnabled'] != false;
    final burstOn = _currentPreferences?['burstDetectionSoundEnabled'] != false;
    final soundPath =
        _currentPreferences?['ftpCompleteSoundPath']?.toString().trim();
    final hasCustomPath = soundPath != null && soundPath.isNotEmpty;
    final customFileExists = hasCustomPath && File(soundPath).existsSync();
    final ftpSoundName =
        hasCustomPath ? _basename(soundPath) : 'Built-in chime';
    final ftpSoundSubtitle = !hasCustomPath
        ? null
        : customFileExists
            ? 'Custom'
            : 'Missing';
    final ftpSoundIcon = !hasCustomPath
        ? PhosphorIconsRegular.bellSimple
        : PhosphorIconsRegular.fileAudio;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Sounds',
          description:
              'Chimes for things that happen while you\'re looking at the photo.',
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'All sounds',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: soundsOn
                    ? PhosphorIconsRegular.speakerHigh
                    : PhosphorIconsRegular.speakerSlash,
                title: 'Play sounds',
                description: soundsOn
                    ? 'Turn off to mute every chime below.'
                    : 'All chimes are muted. Your choices below are kept.',
                isOn: soundsOn,
                onTap: () => unawaited(_setApplicationPref(
                  'soundsEnabled',
                  !soundsOn,
                  _preferencesService.saveSoundsEnabled,
                )),
                trailing: _PrefsToggle(
                  value: soundsOn,
                  onChanged: (_) => unawaited(_setApplicationPref(
                    'soundsEnabled',
                    !soundsOn,
                    _preferencesService.saveSoundsEnabled,
                  )),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Chimes',
          child: Opacity(
            opacity: soundsOn ? 1 : 0.45,
            child: _buildPrefCard(
              rows: [
                _buildPrefRow(
                  icon: PhosphorIconsRegular.cloudCheck,
                  title: 'FTP complete',
                  description: 'When a batch finishes sending.',
                  isOn: ftpOn,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SoundPreviewButton(
                        onPressed: () => FtpCompleteSound.play(preview: true),
                      ),
                      const SizedBox(width: 10),
                      _FtpSoundPicker(
                        path: soundPath,
                        fileExists: customFileExists,
                        label: ftpSoundName,
                        subtitle: ftpSoundSubtitle,
                        icon: ftpSoundIcon,
                        onChooseBuiltIn: () async {
                          await _preferencesService
                              .saveFtpCompleteSoundPath(null);
                          await _loadCurrentPreferences();
                          unawaited(FtpCompleteSound.play(preview: true));
                        },
                        onChooseCustom: () async {
                          final path = await NativeFilePicker.pickFile(
                            allowedExtensions:
                                defaultTargetPlatform == TargetPlatform.macOS
                                    ? const ['public.audio']
                                    : const [
                                        'wav',
                                        'mp3',
                                        'm4a',
                                        'aiff',
                                        'aif',
                                        'caf',
                                        'aac',
                                      ],
                          );
                          if (path == null || path.isEmpty || !mounted) {
                            return;
                          }
                          await _preferencesService
                              .saveFtpCompleteSoundPath(path);
                          await _loadCurrentPreferences();
                          unawaited(FtpCompleteSound.play(preview: true));
                        },
                        onReplayExisting: hasCustomPath && customFileExists
                            ? () {
                                unawaited(FtpCompleteSound.play(preview: true));
                              }
                            : null,
                      ),
                      const SizedBox(width: 10),
                      _PrefsToggle(
                        value: ftpOn,
                        onChanged: (_) => unawaited(_setApplicationPref(
                          'ftpCompleteSoundEnabled',
                          !ftpOn,
                          _preferencesService.saveFtpCompleteSoundEnabled,
                        )),
                      ),
                    ],
                  ),
                ),
                _buildPrefRow(
                  icon: PhosphorIconsRegular.stack,
                  title: 'Burst detection',
                  description: 'When you land on a multi-frame burst.',
                  isOn: burstOn,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SoundPreviewButton(
                        onPressed: () =>
                            BurstDetectionSound.play(preview: true),
                      ),
                      const SizedBox(width: 10),
                      const _BuiltInSoundLabel(label: 'Built-in beep'),
                      const SizedBox(width: 10),
                      _PrefsToggle(
                        value: burstOn,
                        onChanged: (_) => unawaited(_setApplicationPref(
                          'burstDetectionSoundEnabled',
                          !burstOn,
                          _preferencesService.saveBurstDetectionSoundEnabled,
                        )),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGeneralContent() {
    final resolutionThreshold =
        _currentPreferences?['resolutionWarningThreshold'] as int? ?? 3000;
    final resolutionEnabled = resolutionThreshold > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PreferencesPageHeader(
          title: 'General',
          description: 'Defaults for new sessions and saved photos.',
          trailing: AppcastUpdateService.shouldUseDartChecker
              ? _PrefButton(
                  label: 'Check for updates…',
                  onPressed: () => AppUpdateCoordinator.checkNow(context),
                )
              : null,
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Defaults',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.hockey,
                title: 'Default sport',
                description: 'Selected when you start a new session.',
                trailing: _buildSportDropdown(),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.image,
                title: 'Save quality',
                description:
                    'JPEG quality for edited photos (crop, straighten, grade). Caption-only saves keep the original file.',
                trailing: _buildSaveQualityDropdown(),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.warningCircle,
                title: 'Resolution warning',
                description:
                    'Warn when the longest side is under this many pixels.',
                isOn: resolutionEnabled,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildResolutionField(enabled: resolutionEnabled),
                    const SizedBox(width: 10),
                    _PrefsToggle(
                      value: resolutionEnabled,
                      onChanged: (v) async {
                        if (v) {
                          await _preferencesService
                              .saveResolutionWarningThreshold(3000);
                          _resolutionController.text = '3000';
                        } else {
                          await _preferencesService
                              .saveResolutionWarningThreshold(0);
                          _resolutionController.text = '0';
                        }
                        await _loadCurrentPreferences();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceContent() {
    final backgroundStyle = FfBackdropStyle.fromName(
        _currentPreferences?['backgroundStyle'] as String?);
    final themeMode =
        FfThemeMode.fromName(_currentPreferences?['themeMode'] as String?);
    final typewriter =
        _currentPreferences?['captionTypewriter'] as bool? ?? true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Appearance',
          description: 'The look of FloFile.',
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Theme',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.circleHalf,
                title: 'Mode',
                description: !kLightModeAvailable
                    ? 'Dark everywhere. Light mode is coming soon.'
                    : switch (themeMode) {
                        FfThemeMode.dark => 'Dark everywhere.',
                        FfThemeMode.light =>
                          'Light everywhere. Some screens are still being converted.',
                        FfThemeMode.system => 'Follows your Mac\'s appearance.',
                      },
                trailing: _buildThemeModePicker(themeMode),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.paintBucket,
                title: 'Background style',
                description: switch (backgroundStyle) {
                  FfBackdropStyle.noir =>
                    'Dark, washed with each view\'s colour.',
                  FfBackdropStyle.plain => 'Neutral dark behind every view.',
                },
                trailing: _buildBackgroundStyleDropdown(backgroundStyle),
              ),
              if (kLightModeAvailable)
                _buildPrefRow(
                  icon: PhosphorIconsRegular.spinner,
                  title: 'Loading animation',
                  description:
                      'Light mode only. Rocket launch types a caption while photos load.',
                  trailing: _buildLightLoaderDropdown(),
                ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _buildPrefSection(
          label: 'Caption',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.textT,
                title: 'Typewriter effect',
                description: typewriter
                    ? 'New caption text types in letter by letter.'
                    : 'New caption text appears all at once.',
                isOn: typewriter,
                onTap: () => unawaited(_setApplicationPref(
                  'captionTypewriter',
                  !typewriter,
                  _preferencesService.saveCaptionTypewriter,
                )),
                trailing: _PrefsToggle(
                  value: typewriter,
                  onChanged: (_) => unawaited(_setApplicationPref(
                    'captionTypewriter',
                    !typewriter,
                    _preferencesService.saveCaptionTypewriter,
                  )),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Dark / Light / System segmented picker.
  Widget _buildThemeModePicker(FfThemeMode current) {
    Widget soon(String label) => Semantics(
          label: '$label theme, coming soon',
          child: Tooltip(
            message: 'Coming soon',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _t.textSecondary.withValues(alpha: 0.5),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: FfTokens.flatEdge),
                    ),
                    child: Text(
                      'SOON',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: _t.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

    Widget seg(FfThemeMode mode, String label) {
      if (!kLightModeAvailable && mode != FfThemeMode.dark) return soon(label);
      final selected = mode == current;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            setState(() {
              final next = Map<String, dynamic>.from(_currentPreferences ?? {});
              next['themeMode'] = mode.name;
              _currentPreferences = next;
            });
            await _preferencesService.saveThemeMode(mode);
          },
          child: Semantics(
            button: true,
            selected: selected,
            label: '$label theme',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: selected ? _t.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: selected ? FfTokens.flatEdge : Colors.transparent,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? _t.text : _t.textSecondary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: FfTokens.flatFill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FfTokens.flatEdge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(FfThemeMode.dark, 'Dark'),
          seg(FfThemeMode.light, 'Light'),
          if (kLightModeAvailable) seg(FfThemeMode.system, 'System'),
        ],
      ),
    );
  }

  /// Personality / Keywords visibility, shown on the Caption tab.
  Widget _buildCaptionFieldsSection() {
    final showKeywords = _currentPreferences?['showKeywordsField'] == true;
    final showPersonality =
        _currentPreferences?['showPersonalityField'] != false;
    return _buildPrefSection(
      label: 'Caption fields',
      child: _buildPrefCard(
        rows: [
          _buildPrefRow(
            icon: PhosphorIconsRegular.user,
            title: 'Personality',
            description: 'Shown in a column beside the main caption.',
            isOn: showPersonality,
            onTap: () => unawaited(_saveCaptionFieldVisibility(
              isPersonality: true,
              value: !showPersonality,
            )),
            trailing: _PrefsToggle(
              value: showPersonality,
              onChanged: (on) => unawaited(_saveCaptionFieldVisibility(
                isPersonality: true,
                value: on,
              )),
            ),
          ),
          _buildPrefRow(
            icon: PhosphorIconsRegular.tag,
            title: 'Keywords',
            description: 'Shown after Personality.',
            isOn: showKeywords,
            onTap: () => unawaited(_saveCaptionFieldVisibility(
              isPersonality: false,
              value: !showKeywords,
            )),
            trailing: _PrefsToggle(
              value: showKeywords,
              onChanged: (on) => unawaited(_saveCaptionFieldVisibility(
                isPersonality: false,
                value: on,
              )),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkflowContent() {
    final ftpMode = _currentPreferences?['ftpModeEnabled'] != false;
    final serialBylines = _currentPreferences?['serialNumberBylines'] == true;
    final burstOn = _currentPreferences?['burstDetectionEnabled'] == true;
    final jerseyOcr = _currentPreferences?['jerseyOcrEnabled'] == true;
    final firebarOn = _currentPreferences?['hideFirebar'] != true;
    final showJerseyOcr = defaultTargetPlatform == TargetPlatform.macOS;
    final fileRenamingEnabled =
        _currentPreferences?['fileRenamingEnabled'] != false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Workflow',
          description: 'How FloFile behaves while you caption, save and send.',
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Save & send',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.cloudArrowUp,
                title: 'FTP mode',
                description: 'Show FTP controls and send after saving.',
                isOn: ftpMode,
                onTap: () => unawaited(_setApplicationPref(
                  'ftpModeEnabled',
                  !ftpMode,
                  _preferencesService.saveFtpModeEnabled,
                )),
                trailing: _buildWorkflowEditControls(
                  buttonLabel: 'Edit FTP',
                  buttonIcon: PhosphorIconsRegular.slidersHorizontal,
                  onPressed: () =>
                      unawaited(_selectCategory(_PrefsCategory.ftp)),
                  toggle: _PrefsToggle(
                    value: ftpMode,
                    onChanged: (_) => unawaited(_setApplicationPref(
                      'ftpModeEnabled',
                      !ftpMode,
                      _preferencesService.saveFtpModeEnabled,
                    )),
                  ),
                ),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.textbox,
                title: 'File renaming',
                description: 'Rename files on save using your pattern.',
                isOn: fileRenamingEnabled,
                onTap: () => unawaited(_setApplicationPref(
                  'fileRenamingEnabled',
                  !fileRenamingEnabled,
                  _preferencesService.saveFileRenamingEnabled,
                )),
                trailing: _buildWorkflowEditControls(
                  buttonLabel: 'Edit pattern',
                  buttonIcon: PhosphorIconsRegular.pencilSimple,
                  enabled: fileRenamingEnabled,
                  onPressed: fileRenamingEnabled
                      ? () => unawaited(_editRenamePattern())
                      : null,
                  toggle: _PrefsToggle(
                    value: fileRenamingEnabled,
                    onChanged: (_) => unawaited(_setApplicationPref(
                      'fileRenamingEnabled',
                      !fileRenamingEnabled,
                      _preferencesService.saveFileRenamingEnabled,
                    )),
                  ),
                ),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.camera,
                title: 'Serial number bylines',
                description:
                    'Pick the byline from the camera\'s serial number.',
                isOn: serialBylines,
                onTap: () => unawaited(_setApplicationPref(
                  'serialNumberBylines',
                  !serialBylines,
                  _preferencesService.saveSerialNumberBylines,
                )),
                trailing: _buildWorkflowEditControls(
                  buttonLabel: 'Edit list',
                  buttonIcon: PhosphorIconsRegular.pencilSimple,
                  enabled: serialBylines,
                  onPressed: serialBylines
                      ? () => unawaited(_editSerialNumberBylines())
                      : null,
                  toggle: _PrefsToggle(
                    value: serialBylines,
                    onChanged: (_) => unawaited(_setApplicationPref(
                      'serialNumberBylines',
                      !serialBylines,
                      _preferencesService.saveSerialNumberBylines,
                    )),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Assists',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.stack,
                title: 'Burst detection',
                description:
                    'Group frames shot in a burst so one caption covers them.',
                isOn: burstOn,
                onTap: () => unawaited(_setApplicationPref(
                  'burstDetectionEnabled',
                  !burstOn,
                  _preferencesService.saveBurstDetectionEnabled,
                )),
                trailing: _PrefsToggle(
                  value: burstOn,
                  onChanged: (_) => unawaited(_setApplicationPref(
                    'burstDetectionEnabled',
                    !burstOn,
                    _preferencesService.saveBurstDetectionEnabled,
                  )),
                ),
              ),
              if (showJerseyOcr)
                _buildPrefRow(
                  icon: PhosphorIconsRegular.scan,
                  title: 'Text recognition',
                  description:
                      'Read jersey numbers from the photo to suggest players.',
                  isOn: jerseyOcr,
                  onTap: () => unawaited(_setApplicationPref(
                    'jerseyOcrEnabled',
                    !jerseyOcr,
                    _preferencesService.saveJerseyOcrEnabled,
                  )),
                  trailing: _PrefsToggle(
                    value: jerseyOcr,
                    onChanged: (_) => unawaited(_setApplicationPref(
                      'jerseyOcrEnabled',
                      !jerseyOcr,
                      _preferencesService.saveJerseyOcrEnabled,
                    )),
                  ),
                ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.lightning,
                title: 'Firebar',
                description: 'Type-to-caption bar (⌘K).',
                isOn: firebarOn,
                onTap: () => unawaited(_setApplicationPref(
                  'hideFirebar',
                  firebarOn,
                  _preferencesService.saveHideFirebar,
                )),
                trailing: _PrefsToggle(
                  value: firebarOn,
                  onChanged: (_) => unawaited(_setApplicationPref(
                    'hideFirebar',
                    firebarOn,
                    _preferencesService.saveHideFirebar,
                  )),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRemoteContent() {
    final bluetoothRemoteHost =
        _currentPreferences?['bluetoothRemoteHostEnabled'] == true;
    // Default on when unset (matches PreferencesService getter).
    final bigPictureOnRemoteConnect =
        _currentPreferences?['bigPictureOnRemoteConnect'] != false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Remote',
          description: 'Drive FloFile from your phone over Bluetooth.',
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Bluetooth remote',
          child: _buildBluetoothRemoteCard(
            enabled: bluetoothRemoteHost,
            bigPictureOnRemoteConnect: bigPictureOnRemoteConnect,
          ),
        ),
      ],
    );
  }

  Widget _buildAdvancedContent() {
    final sendCrashReports = _currentPreferences?['sendCrashReports'] != false;
    final shareUsageStats = _currentPreferences?['shareUsageStats'] != false;
    final photoshopPath =
        _currentPreferences?['photoshopPath']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Advanced',
          description: 'Other apps, diagnostics and support.',
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Integrations',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.appWindow,
                title: 'Photoshop',
                description: 'Used for “Open in Photoshop”.',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPhotoshopField(photoshopPath),
                    const SizedBox(width: 10),
                    _PrefButton(
                      label: 'Browse…',
                      onPressed: () => unawaited(_browsePhotoshopPath()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Privacy & support',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.bug,
                title: 'Send crash reports',
                description: 'Anonymous crash details help fix bugs faster.',
                isOn: sendCrashReports,
                onTap: () => unawaited(_toggleCrashReports(sendCrashReports)),
                trailing: _PrefsToggle(
                  value: sendCrashReports,
                  onChanged: (_) =>
                      unawaited(_toggleCrashReports(sendCrashReports)),
                ),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.chartBar,
                title: 'Share usage stats',
                description:
                    'Anonymous counts of sessions, captions and FTP sends. Never who you are.',
                isOn: shareUsageStats,
                onTap: () => unawaited(_toggleUsageStats(shareUsageStats)),
                trailing: _PrefsToggle(
                  value: shareUsageStats,
                  onChanged: (_) =>
                      unawaited(_toggleUsageStats(shareUsageStats)),
                ),
              ),
              if (_trainingContributor)
                _buildPrefRow(
                  icon: PhosphorIconsRegular.graduationCap,
                  title: 'Help train verb suggestions',
                  description: 'When you send a photo, FloFile shares its '
                      'verb and a list of numbers describing the picture. '
                      'Never the photo, the caption or player names.',
                  isOn: _trainingPrints,
                  onTap: () => unawaited(_setTrainingPrints(!_trainingPrints)),
                  trailing: _PrefsToggle(
                    value: _trainingPrints,
                    onChanged: (on) => unawaited(_setTrainingPrints(on)),
                  ),
                ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.eye,
                title: 'Your usage data',
                description:
                    'See exactly what this device has sent, or delete it.',
                trailing: _PrefButton(
                  label: 'View…',
                  onPressed: () =>
                      unawaited(MyUsageDataView.showDialogFor(context)),
                ),
              ),
              _buildPrefRow(
                icon: PhosphorIconsRegular.chatCircleText,
                title: 'Report a problem',
                description: 'Send logs and a note to support.',
                trailing: _PrefButton(
                  label: 'Report…',
                  onPressed: () {
                    unawaited(
                      showBugReportDialog(context, screen: 'preferences'),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        if (_isAdmin) ...[
          const SizedBox(height: 26),
          _buildPrefSection(
            label: 'Admin',
            badge: 'Admin only',
            child: _buildPrefCard(
              rows: [
                ValueListenableBuilder<bool>(
                  valueListenable: AdminService.previewAsNonAdmin,
                  builder: (context, previewing, _) => _buildPrefRow(
                    icon: PhosphorIconsRegular.user,
                    title: 'Preview as regular user',
                    description:
                        'Hides admin-only options across the app so you see '
                        'what a regular account sees. Turn off here to get '
                        'them back.',
                    onTap: () => AdminService.setPreviewAsNonAdmin(!previewing),
                    trailing: _PrefsToggle(
                      value: previewing,
                      onChanged: AdminService.setPreviewAsNonAdmin,
                    ),
                  ),
                ),
                _buildPrefRow(
                  icon: PhosphorIconsRegular.plugsConnected,
                  title: 'Claude connector',
                  description:
                      'Lets the Claude desktop app see the open photo and '
                      'pick players and the verb, on the user\'s own Claude '
                      'plan (no API key). Takes effect when Preferences '
                      'closes. Copy setup adds FloFile to Claude.',
                  onTap: () =>
                      unawaited(_setClaudeConnector(!_claudeConnector)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () => unawaited(_copyClaudeSetup()),
                        child: const Text('Copy setup'),
                      ),
                      const SizedBox(width: 6),
                      _PrefsToggle(
                        value: _claudeConnector,
                        onChanged: (on) => unawaited(_setClaudeConnector(on)),
                      ),
                    ],
                  ),
                ),
                _buildPrefRow(
                  icon: PhosphorIconsRegular.lightning,
                  title: 'AI captioning (API key)',
                  description: 'Captions photos inside FloFile, no Claude app '
                      'needed: the AI caption button in the title bar '
                      'sends each uncaptioned photo to the model. FloFile '
                      'uses its own key on the server. The other providers '
                      'are for testing a model with your own key. '
                      '${!_aiProvider.needsKey ? '' : _aiKeySaved ? 'Key saved in the keychain.' : 'No key saved yet.'}',
                  trailing: _buildAiCaptionerFields(),
                ),
                if (_claudeConnector || _aiKeySaved || !_aiProvider.needsKey)
                  _buildPrefRow(
                    icon: PhosphorIconsRegular.floppyDisk,
                    title: 'Let AI save',
                    description:
                        'Claude (connector) and AI captioning may save '
                        'captions into the photo files. Off: they only '
                        'fill in the caption, and you save.',
                    onTap: () => unawaited(
                      _setClaudeConnectorSave(!_claudeConnectorSave),
                    ),
                    trailing: _PrefsToggle(
                      value: _claudeConnectorSave,
                      onChanged: (on) => unawaited(_setClaudeConnectorSave(on)),
                    ),
                  ),
                _buildPrefRow(
                  icon: PhosphorIconsRegular.sparkle,
                  title: 'Claude API key',
                  description: _claudeKeySaved
                      ? 'Saved in the keychain. Suggest mode → Ask Claude picks '
                          'a verb and shows the tokens it cost. Paste a new key '
                          'to replace it, or save empty to remove it.'
                      : 'For the Ask Claude test in Suggest mode. Paste a key '
                          'from console.anthropic.com and press Return. '
                          'Kept in the keychain.',
                  trailing: _buildClaudeKeyField(),
                ),
                _buildPrefRow(
                  icon: PhosphorIconsRegular.baseball,
                  title: 'MLB inning timezone',
                  description:
                      'EXIF time is read as local time in this zone, then matched to MLB play-by-play.',
                  trailing: _buildMlbTimezoneField(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPrefSection({
    required String label,
    String? badge,
    required Widget child,
  }) {
    return PreferencesSection(label: label, badge: badge, child: child);
  }

  Widget _buildPrefCard({required List<Widget> rows}) {
    return PreferencesRowsCard(rows: rows);
  }

  String _basename(String path) {
    if (path.isEmpty) return path;
    return path.split(RegExp(r'[\\/]')).last;
  }

  Widget _buildPrefRow({
    required IconData icon,
    required String title,
    required String description,
    Widget? trailing,
    bool isOn = false,
    VoidCallback? onTap,
  }) {
    return PreferencesRow(
      icon: icon,
      title: title,
      description: description,
      trailing: trailing,
      isActive: isOn,
      onTap: onTap,
    );
  }

  Future<void> _editRenamePattern() async {
    FileRenamePreviewData? preview;
    try {
      final prefs = await SharedPreferences.getInstance();
      final folder = prefs.getString('last_images_folder')?.trim();
      if (folder != null && folder.isNotEmpty) {
        preview = await FileRenameDialog.previewDataFromFolder(folder);
      }
    } catch (_) {}
    if (!mounted) return;
    await FileRenameDialog.show(
      context,
      preview: preview,
    );
    if (!mounted) return;
    await _loadCurrentPreferences();
  }

  Widget _buildWorkflowEditControls({
    required Widget toggle,
    required String buttonLabel,
    required IconData buttonIcon,
    VoidCallback? onPressed,
    bool enabled = true,
  }) {
    return SizedBox(
      width: 172,
      child: Row(
        children: [
          _PrefButton.icon(
            label: buttonLabel,
            icon: buttonIcon,
            enabled: enabled,
            onPressed: onPressed,
          ),
          const Spacer(),
          toggle,
        ],
      ),
    );
  }

  Future<void> _editSerialNumberBylines() async {
    final cameraService = CameraSerialService.instance;
    await cameraService.initialize();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => CameraSerialDialog(
        cameraService: cameraService,
      ),
    );
  }

  Future<void> _saveCaptionFieldVisibility({
    required bool isPersonality,
    required bool value,
  }) async {
    if (isPersonality) {
      await _preferencesService.saveShowPersonalityField(value);
    } else {
      await _preferencesService.saveShowKeywordsField(value);
    }
    await _loadCurrentPreferences();
  }

  Future<void> _toggleCrashReports(bool currentValue) async {
    final next = !currentValue;
    await _setApplicationPref(
      'sendCrashReports',
      next,
      _preferencesService.saveSendCrashReports,
    );
    await CrashReportingService.setEnabled(next);
  }

  Future<void> _toggleUsageStats(bool currentValue) async {
    final next = !currentValue;
    await _setApplicationPref(
      'shareUsageStats',
      next,
      _preferencesService.saveShareUsageStats,
    );
    final user = AuthService.instance.currentUser;
    if (next && user != null && AuthService.instance.isSignedIn) {
      await UsageAnalyticsService.instance.start(user);
    } else if (!next) {
      await UsageAnalyticsService.instance.stop();
    }
  }

  Future<void> _browsePhotoshopPath() async {
    final path = await NativeFilePicker.pickApplication();
    if (path == null || path.isEmpty || !mounted) {
      return;
    }
    _photoshopPathController.text = path;
    await _preferencesService.savePhotoshopPath(path);
    await _loadCurrentPreferences();
  }

  CustomDropdownDecoration _prefDropdownDecoration() {
    return CustomDropdownDecoration(
      closedFillColor: _t.sunken,
      expandedFillColor: _t.surface,
      closedBorder: Border.all(color: Colors.transparent),
      expandedBorder: Border.all(color: _t.accent),
      closedBorderRadius: BorderRadius.circular(8),
      expandedBorderRadius: BorderRadius.circular(8),
      hintStyle: TextStyle(fontSize: 13, color: _t.textSecondary),
      headerStyle: TextStyle(fontSize: 13, color: _t.text),
      listItemStyle: TextStyle(fontSize: 13, color: _t.text),
      listItemDecoration: ListItemDecoration(
        selectedColor: _t.hover,
      ),
    );
  }

  Widget _buildSportDropdown() {
    return SizedBox(
      width: 170,
      child: DropdownFlutter<String>(
        hintText: 'Select sport',
        items: const [
          'None',
          'Baseball',
          'Hockey',
          'Basketball',
          'WNBA',
          'Soccer',
        ],
        initialItem: _sportForDefault.isEmpty
            ? 'None'
            : (_sportForDefault == 'wnba'
                ? 'WNBA'
                : _sportForDefault[0].toUpperCase() +
                    _sportForDefault.substring(1)),
        closedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        expandedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        listItemPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: _prefDropdownDecoration(),
        onChanged: (label) async {
          if (label == null) return;
          final map = {
            'None': '',
            'Baseball': 'baseball',
            'Hockey': 'hockey',
            'Basketball': 'basketball',
            'WNBA': 'wnba',
            'Soccer': 'soccer',
          };
          final v = map[label] ?? '';
          setState(() => _sportForDefault = v);
          try {
            if (v.isEmpty) {
              await _preferencesService.saveCurrentSport('');
            } else {
              await _preferencesService.setCurrentSportAsDefault(v);
            }
            await _loadCurrentPreferences();
          } catch (_) {}
        },
      ),
    );
  }

  static const _backgroundStyleLabels = {
    FfBackdropStyle.noir: 'Colour theme',
    FfBackdropStyle.plain: 'Plain',
  };

  Widget _buildBackgroundStyleDropdown(FfBackdropStyle current) {
    return SizedBox(
      width: 170,
      child: DropdownFlutter<String>(
        key: ValueKey<FfBackdropStyle>(current),
        items: _backgroundStyleLabels.values.toList(),
        initialItem: _backgroundStyleLabels[current],
        closedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        expandedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        listItemPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: _prefDropdownDecoration(),
        onChanged: (label) async {
          final style = _backgroundStyleLabels.entries
              .where((e) => e.value == label)
              .firstOrNull
              ?.key;
          if (style == null) return;
          setState(() {
            final next = Map<String, dynamic>.from(_currentPreferences ?? {});
            next['backgroundStyle'] = style.name;
            _currentPreferences = next;
          });
          await _preferencesService.saveBackgroundStyle(style);
        },
      ),
    );
  }

  Widget _buildLightLoaderDropdown() {
    final current = ffLightLoader.value;
    return SizedBox(
      width: 170,
      child: DropdownFlutter<String>(
        key: ValueKey<FfLightLoader>(current),
        items: [for (final l in FfLightLoader.values) l.label],
        initialItem: current.label,
        closedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        expandedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        listItemPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: _prefDropdownDecoration(),
        onChanged: (label) async {
          final loader =
              FfLightLoader.values.where((l) => l.label == label).firstOrNull;
          if (loader == null) return;
          setState(() {});
          await _preferencesService.saveLightLoader(loader);
        },
      ),
    );
  }

  Widget _buildSaveQualityDropdown() {
    return SizedBox(
      width: 170,
      child: DropdownFlutter<String>(
        key: ValueKey<int>(
          PreferencesService.nearestSaveJpegQualityPreset(
            _currentPreferences?['saveJpegQuality'] as int? ??
                PreferencesService.saveJpegQualityDefault,
          ),
        ),
        items: [
          for (final preset in PreferencesService.saveJpegQualityPresets)
            preset.label,
        ],
        initialItem: PreferencesService.saveJpegQualityLabel(
          PreferencesService.nearestSaveJpegQualityPreset(
            _currentPreferences?['saveJpegQuality'] as int? ??
                PreferencesService.saveJpegQualityDefault,
          ),
        ),
        closedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        expandedHeaderPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        listItemPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: _prefDropdownDecoration(),
        onChanged: (label) async {
          if (label == null) return;
          final match = PreferencesService.saveJpegQualityPresets.where(
            (p) => p.label == label,
          );
          if (match.isEmpty) return;
          await _preferencesService.saveSaveJpegQuality(match.first.quality);
          await _loadCurrentPreferences();
        },
      ),
    );
  }

  Widget _buildResolutionField({required bool enabled}) {
    return SizedBox(
      width: 100,
      child: TextField(
        controller: _resolutionController,
        enabled: enabled,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: enabled ? _t.text : _t.textSecondary,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _t.sunken,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          suffixText: 'px',
          suffixStyle: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12,
            color: _t.textTertiary,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _t.accent),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
        ),
        onSubmitted: _saveResolutionThreshold,
        onEditingComplete: () =>
            _saveResolutionThreshold(_resolutionController.text),
      ),
    );
  }

  Widget _buildPhotoshopField(String photoshopPath) {
    return SizedBox(
      width: 280,
      child: TextField(
        controller: _photoshopPathController,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: photoshopPath.isEmpty ? _t.textTertiary : _t.text,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _t.sunken,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          hintText: 'Not set',
          hintStyle: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 13,
            color: _t.textTertiary,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _t.accent),
          ),
        ),
        onSubmitted: (text) async {
          await _preferencesService
              .savePhotoshopPath(text.isEmpty ? null : text);
          await _loadCurrentPreferences();
        },
      ),
    );
  }

  InputDecoration _aiFieldDecoration({String? hint, Widget? suffix}) =>
      InputDecoration(
        isDense: true,
        filled: true,
        fillColor: _t.sunken,
        hintText: hint,
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _t.accent),
        ),
      );

  Widget _buildAiCaptionerFields() {
    final style = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: _t.text,
    );
    return SizedBox(
      width: 280,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<AiProvider>(
            initialValue: _aiProvider,
            isDense: true,
            isExpanded: true,
            style: style,
            dropdownColor: _t.sunken,
            decoration: _aiFieldDecoration(),
            items: [
              for (final p in AiProvider.values)
                DropdownMenuItem(value: p, child: Text(p.label)),
            ],
            onChanged: (p) {
              if (p != null) unawaited(_setAiProvider(p));
            },
          ),
          if (_aiProvider.needsKey) ...[
            const SizedBox(height: 6),
            TextField(
              controller: _aiModelController,
              autocorrect: false,
              enableSuggestions: false,
              style: style,
              decoration: _aiFieldDecoration(
                hint: _aiProvider.defaultModel,
                suffix: _aiProvider.models.isEmpty
                    ? null
                    : PopupMenuButton<String>(
                        tooltip: 'Models',
                        iconSize: 16,
                        padding: EdgeInsets.zero,
                        icon: Icon(Icons.expand_more_rounded, color: _t.accent),
                        onSelected: (m) {
                          _aiModelController.text = m;
                          unawaited(_saveAiModel());
                        },
                        itemBuilder: (context) => [
                          for (final m in _aiProvider.models)
                            PopupMenuItem(value: m, child: Text(m)),
                        ],
                      ),
              ),
              onSubmitted: (_) => unawaited(_saveAiModel()),
              onTapOutside: (_) => unawaited(_saveAiModel()),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _aiKeyController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              style: style,
              decoration: _aiFieldDecoration(
                hint: _aiKeySaved ? '•••••••• saved' : _aiProvider.keyHint,
                suffix: IconButton(
                  tooltip: 'Save key',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.check_rounded, color: _t.accent),
                  onPressed: () => unawaited(_saveAiKey()),
                ),
              ),
              onSubmitted: (_) => unawaited(_saveAiKey()),
              onTapOutside: (_) {
                if (_aiKeyController.text.trim().isNotEmpty) {
                  unawaited(_saveAiKey());
                }
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _setAiProvider(AiProvider provider) async {
    await AiCaptionerSettings.saveProvider(provider);
    final model = await AiCaptionerSettings.modelFor(provider);
    final saved = await AiCaptionerSettings.readKey(provider) != null;
    if (!mounted) return;
    setState(() {
      _aiProvider = provider;
      _aiModelController.text = model;
      _aiKeyController.clear();
      _aiKeySaved = saved;
    });
  }

  Future<void> _saveAiModel() async {
    await AiCaptionerSettings.saveModel(_aiProvider, _aiModelController.text);
    if (_aiModelController.text.trim().isEmpty && mounted) {
      _aiModelController.text = _aiProvider.defaultModel;
    }
  }

  /// Saves the pasted key; an empty field with a key saved removes it.
  Future<void> _saveAiKey() async {
    final text = _aiKeyController.text;
    if (text.trim().isEmpty && !_aiKeySaved) return;
    final provider = _aiProvider;
    try {
      await AiCaptionerSettings.saveKey(provider, text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('Could not save the key: $e'),
        ));
      }
      return;
    }
    _aiKeyController.clear();
    final saved = await AiCaptionerSettings.readKey(provider) != null;
    if (!mounted) return;
    setState(() {
      _aiKeySaved = saved;
      // Claude's key is shared with the Ask Claude test.
      if (provider == AiProvider.anthropic) _claudeKeySaved = saved;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(saved
          ? '${provider.label} API key saved'
          : '${provider.label} API key removed'),
      duration: const Duration(seconds: 2),
    ));
  }

  Widget _buildClaudeKeyField() {
    return SizedBox(
      width: 280,
      child: TextField(
        controller: _claudeKeyController,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: _t.text,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _t.sunken,
          hintText: _claudeKeySaved ? '•••••••• saved' : 'sk-ant-…',
          suffixIcon: IconButton(
            tooltip: 'Save key',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.check_rounded, color: _t.accent),
            onPressed: () => unawaited(_saveClaudeKey()),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _t.accent),
          ),
        ),
        onSubmitted: (_) => _saveClaudeKey(),
        // Clicking away also saves (Return was easy to miss).
        onTapOutside: (_) {
          if (_claudeKeyController.text.trim().isNotEmpty) {
            unawaited(_saveClaudeKey());
          }
        },
      ),
    );
  }

  Future<void> _setClaudeConnector(bool on) async {
    await _preferencesService.saveClaudeConnector(on);
    ClaudeConnectorServer.enabled.value = on;
    if (mounted) setState(() => _claudeConnector = on);
  }

  Future<void> _setClaudeConnectorSave(bool on) async {
    await _preferencesService.saveClaudeConnectorSave(on);
    if (mounted) setState(() => _claudeConnectorSave = on);
  }

  /// Path Claude launches; the connector program lives in the support dir.
  String get _connectorBinary => '${_supportDir ?? ''}/flofile-mcp';

  Future<void> _copyClaudeSetup() async {
    const encoder = JsonEncoder.withIndent('  ');
    final snippet = encoder.convert({
      'mcpServers': {
        'flofile': {'command': _connectorBinary, 'args': <String>[]},
      },
    });
    await Clipboard.setData(ClipboardData(text: snippet));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
      content: Text(
        'Copied. In Claude: Settings → Developer → Edit Config, add the '
        '"flofile" entry under mcpServers, then restart Claude.',
      ),
      duration: Duration(seconds: 6),
    ));
  }

  Future<void> _saveClaudeKey() async {
    final text = _claudeKeyController.text;
    debugPrint('Prefs: save Claude key tapped (${text.trim().length} chars)');
    if (text.trim().isEmpty && !_claudeKeySaved) return;
    try {
      await ClaudeVerbPicker.saveApiKey(text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('Could not save the key: $e'),
        ));
      }
      return;
    }
    _claudeKeyController.clear();
    final saved = await ClaudeVerbPicker.readApiKey() != null;
    if (!mounted) return;
    setState(() => _claudeKeySaved = saved);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(saved ? 'Claude API key saved' : 'Claude API key removed'),
      duration: const Duration(seconds: 2),
    ));
  }

  Widget _buildMlbTimezoneField() {
    return SizedBox(
      width: 280,
      child: TextField(
        controller: _mlbInningTzController,
        style: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: _t.text,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _t.sunken,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _t.accent),
          ),
        ),
        onSubmitted: (text) async {
          await _preferencesService.setMlbInningExifTimezone(text);
          await _loadCurrentPreferences();
        },
      ),
    );
  }

  Widget _buildBluetoothRemoteCard({
    required bool enabled,
    required bool bigPictureOnRemoteConnect,
  }) {
    return _buildPrefCard(
      rows: [
        _buildPrefRow(
          icon: PhosphorIconsRegular.bluetooth,
          title: 'Accept Bluetooth remote',
          description: 'Let your phone drive this Mac\'s FloFile.',
          isOn: enabled,
          onTap: () => unawaited(_toggleBluetoothRemote(enabled)),
          trailing: _PrefsToggle(
            value: enabled,
            onChanged: (_) => unawaited(_toggleBluetoothRemote(enabled)),
          ),
        ),
        if (enabled)
          ListenableBuilder(
            listenable: BluetoothRemoteHost.instance,
            builder: (context, _) {
              final host = BluetoothRemoteHost.instance;
              final status = _bluetoothStatusView(host);
              final pin = host.pin ?? '----';
              return Container(
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Color(0x12E8EEF4)),
                  ),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Pairing PIN',
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: _t.text,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Enter this once on the phone; it reconnects automatically after that.',
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 12,
                                  height: 16 / 12,
                                  color: _t.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Row(
                          children: [
                            for (var i = 0; i < pin.length; i++)
                              Padding(
                                padding: EdgeInsets.only(left: i == 0 ? 0 : 6),
                                child: Container(
                                  width: 38,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: FfTokens.nocturneEl,
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: FfTokens.nocturneLn2,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    pin[i],
                                    style: TextStyle(
                                      fontFamily: FfTokens.fontFamily,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: _t.text,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.only(top: 12),
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0x12E8EEF4)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: status.dotColor,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: status.dotColor.withValues(
                                          alpha: 0.15,
                                        ),
                                        blurRadius: 0,
                                        spreadRadius: 3,
                                      ),
                                    ],
                                  ),
                                ),
                                RichText(
                                  text: TextSpan(
                                    style: TextStyle(
                                      fontFamily: FfTokens.fontFamily,
                                      fontSize: 12.5,
                                      color: _t.textSecondary,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: status.primaryText,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: _t.text,
                                        ),
                                      ),
                                      if (status.secondaryText.isNotEmpty)
                                        TextSpan(
                                          text: ' ${status.secondaryText}',
                                        ),
                                    ],
                                  ),
                                ),
                                if (status.showRestart)
                                  InkWell(
                                    onTap: () =>
                                        unawaited(_restartBluetoothPairing()),
                                    child: Text(
                                      'Restart',
                                      style: TextStyle(
                                        fontFamily: FfTokens.fontFamily,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: FfTokens.accentHover,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          _PrefButton(
                            label: 'New PIN',
                            onPressed: () => unawaited(host.rotatePairingPin()),
                          ),
                          const SizedBox(width: 8),
                          _PrefButton.icon(
                            // Pairing is already listening most of the time, so
                            // the status line doesn't move: answer the click.
                            label: _pairPhoneAsked
                                ? 'Enter the PIN on your phone'
                                : 'Pair phone',
                            icon: PhosphorIconsRegular.link,
                            primary: true,
                            onPressed: () {
                              unawaited(host.beginPairing());
                              setState(() => _pairPhoneAsked = true);
                              Future<void>.delayed(
                                const Duration(seconds: 6),
                                () {
                                  if (mounted) {
                                    setState(() => _pairPhoneAsked = false);
                                  }
                                },
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        _buildPrefRow(
          icon: PhosphorIconsRegular.frameCorners,
          title: 'Switch to Big Picture on connect',
          description:
              'Enter the review layout while the phone remote is connected, then return when it disconnects.',
          isOn: bigPictureOnRemoteConnect,
          onTap: () => unawaited(_setApplicationPref(
            'bigPictureOnRemoteConnect',
            !bigPictureOnRemoteConnect,
            _preferencesService.saveBigPictureOnRemoteConnect,
          )),
          trailing: _PrefsToggle(
            value: bigPictureOnRemoteConnect,
            onChanged: (_) => unawaited(_setApplicationPref(
              'bigPictureOnRemoteConnect',
              !bigPictureOnRemoteConnect,
              _preferencesService.saveBigPictureOnRemoteConnect,
            )),
          ),
        ),
        _buildPrefRow(
          icon: PhosphorIconsRegular.keyboard,
          title: 'Big Picture keyboard hints',
          description:
              'Tab and Space bar hints above the team bar. Bring them back here after hiding them.',
          trailing: _PrefButton(
            label: 'Show again',
            onPressed: () =>
                unawaited(_preferencesService.resetBigPictureKeyHints()),
          ),
        ),
      ],
    );
  }

  Future<void> _toggleBluetoothRemote(bool enabled) async {
    final next = !enabled;
    await _setApplicationPref(
      'bluetoothRemoteHostEnabled',
      next,
      _preferencesService.saveBluetoothRemoteHostEnabled,
    );
    if (next) {
      await BluetoothRemoteHost.instance.ensurePinLoaded();
    }
  }

  bool _pairPhoneAsked = false;

  Future<void> _restartBluetoothPairing() async {
    final host = BluetoothRemoteHost.instance;
    await host.stopListening();
    await host.startListening();
  }

  _BluetoothStatusView _bluetoothStatusView(BluetoothRemoteHost host) {
    final error = host.lastError?.trim().toLowerCase() ?? '';
    final status = host.status?.trim().toLowerCase() ?? '';

    if (host.isAuthed || status.contains('connected')) {
      final name = host.connectedDeviceDisplayLabel;
      return _BluetoothStatusView(
        dotColor: FfTokens.sessionOk,
        primaryText: '$name connected.',
      );
    }

    if (error.contains('already started') ||
        error.contains('already advertising')) {
      return _BluetoothStatusView(
        dotColor: FfTokens.gold,
        primaryText: 'Already broadcasting.',
        secondaryText: 'FloFile is visible to phones from an earlier start.',
        showRestart: true,
      );
    }

    if (host.isListening || status.contains('advertising')) {
      return _BluetoothStatusView(
        dotColor: FfTokens.sessionOk,
        primaryText: 'Ready to pair.',
      );
    }

    if (error.isNotEmpty) {
      return _BluetoothStatusView(
        dotColor: FfTokens.danger,
        primaryText: 'Bluetooth unavailable:',
        secondaryText: _summarizeBluetoothError(error),
      );
    }

    return _BluetoothStatusView(
      dotColor: FfTokens.nocturneT2,
      primaryText: 'Pair when a caption session is open.',
    );
  }

  String _summarizeBluetoothError(String error) {
    if (error.contains('desktop only')) {
      return 'Desktop pairing is only available on macOS, Windows, and Linux.';
    }
    if (error.contains('turn bluetooth on')) {
      return 'Turn Bluetooth on in System Settings.';
    }
    if (error.contains('allow flofile bluetooth access')) {
      return 'Allow FloFile Bluetooth access in System Settings.';
    }
    if (error.contains('does not support bluetooth peripheral mode') ||
        error.contains('does not support ble peripheral mode')) {
      return 'This computer does not support Bluetooth pairing mode.';
    }
    if (error.contains('bluetooth not ready')) {
      return 'Bluetooth is still starting up.';
    }
    return 'Check Bluetooth power and permissions.';
  }

  Widget _buildCaptionContent() {
    return CaptionLayoutBuilderDialog(
      key: _captionEditorKey,
      embedded: true,
      preferencesFooter: _buildCaptionFieldsSection(),
    );
  }

  Widget _buildVerbsContent() {
    final sport = _sportForDefault.isEmpty ? 'baseball' : _sportForDefault;
    return PersonalVerbEditor(
      key: ValueKey(
        'prefs-verbs-$sport-${widget.initialVerbKey ?? ''}-'
        '${widget.createVerbOnOpen}',
      ),
      prefs: _preferencesService,
      initialSport: sport,
      initialVerbKey: widget.initialVerbKey,
      createOnOpen: widget.createVerbOnOpen,
      onCatalogChanged: widget.onVerbCatalogChanged,
      onCatalogPersisted: widget.onVerbCatalogPersisted,
    );
  }

  Widget _buildAccountSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PreferencesPageHeader(
          title: 'Account',
          description:
              'Your sign-in, subscription and the devices using FloFile.',
        ),
        const SizedBox(height: 26),
        AccountBillingPanel(
          onSignedOut: () {
            if (context.mounted) Navigator.maybePop(context);
          },
        ),
      ],
    );
  }

  Widget _buildFtpContent() {
    return FtpSettingsPanel(
      key: _ftpPanelKey,
      embedded: true,
    );
  }
}

class _BluetoothStatusView {
  const _BluetoothStatusView({
    required this.dotColor,
    required this.primaryText,
    this.secondaryText = '',
    this.showRestart = false,
  });

  final Color dotColor;
  final String primaryText;
  final String secondaryText;
  final bool showRestart;
}

class _PrefButton extends StatelessWidget {
  const _PrefButton({
    required this.label,
    this.onPressed,
  })  : icon = null,
        primary = false,
        enabled = true;

  const _PrefButton.icon({
    required this.label,
    required IconData this.icon,
    this.onPressed,
    this.primary = false,
    this.enabled = true,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return PreferencesButton(
      label: label,
      icon: icon,
      onPressed: onPressed,
      primary: primary,
      enabled: enabled,
    );
  }
}

class _SoundPreviewButton extends StatefulWidget {
  const _SoundPreviewButton({required this.onPressed});

  final FutureOr<void> Function() onPressed;

  @override
  State<_SoundPreviewButton> createState() => _SoundPreviewButtonState();
}

class _SoundPreviewButtonState extends State<_SoundPreviewButton> {
  bool _playing = false;

  Future<void> _handlePressed() async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _handlePressed,
        customBorder: const CircleBorder(),
        child: Ink(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _playing ? FfTokens.nocturneAccentSoft : FfTokens.nocturneHv,
            border: _playing ? Border.all(color: t.accent) : null,
          ),
          child: const Center(
            child: Icon(
              PhosphorIconsFill.play,
              size: 13,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _FtpSoundPicker extends StatelessWidget {
  const _FtpSoundPicker({
    required this.path,
    required this.fileExists,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.onChooseBuiltIn,
    required this.onChooseCustom,
    this.onReplayExisting,
  });

  final String? path;
  final bool fileExists;
  final String label;
  final String? subtitle;
  final IconData icon;
  final Future<void> Function() onChooseBuiltIn;
  final Future<void> Function() onChooseCustom;
  final VoidCallback? onReplayExisting;

  bool get _hasCustomPath => path != null && path!.isNotEmpty;
  bool get _usingBuiltIn => !_hasCustomPath;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final titleColor = fileExists || _usingBuiltIn ? t.text : FfTokens.danger;
    final subtitleColor =
        subtitle == 'Missing' ? FfTokens.danger : t.textTertiary;

    return Tooltip(
      message: _hasCustomPath ? path! : 'Built-in chime',
      waitDuration: const Duration(milliseconds: 350),
      child: PopupMenuButton<_FtpSoundMenuAction>(
        tooltip: '',
        padding: EdgeInsets.zero,
        offset: const Offset(0, 6),
        color: const Color(0xFF1C2530),
        shadowColor: Colors.black.withValues(alpha: 0.55),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0x1AE8EEF4)),
        ),
        itemBuilder: (context) => [
          PopupMenuItem<_FtpSoundMenuAction>(
            value: _FtpSoundMenuAction.builtIn,
            height: 32,
            child: _FtpSoundMenuItem(
              icon: PhosphorIconsRegular.bellSimple,
              label: 'Built-in chime',
              selected: _usingBuiltIn,
            ),
          ),
          if (_hasCustomPath) ...[
            PopupMenuItem<_FtpSoundMenuAction>(
              value: _FtpSoundMenuAction.custom,
              height: 32,
              child: _FtpSoundMenuItem(
                icon: PhosphorIconsRegular.fileAudio,
                label: label,
                selected: !_usingBuiltIn,
              ),
            ),
            const PopupMenuDivider(height: 10),
          ],
          PopupMenuItem<_FtpSoundMenuAction>(
            value: _FtpSoundMenuAction.chooseFile,
            height: 32,
            child: _FtpSoundMenuItem(
              icon: PhosphorIconsRegular.folderOpen,
              label: 'Choose file…',
              selected: false,
            ),
          ),
        ],
        onSelected: (action) async {
          switch (action) {
            case _FtpSoundMenuAction.builtIn:
              await onChooseBuiltIn();
              break;
            case _FtpSoundMenuAction.custom:
              onReplayExisting?.call();
              break;
            case _FtpSoundMenuAction.chooseFile:
              await onChooseCustom();
              break;
          }
        },
        child: Container(
          constraints: const BoxConstraints(minWidth: 200),
          height: 30,
          padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
          decoration: BoxDecoration(
            color: t.sunken,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                icon,
                size: 14,
                color: _usingBuiltIn ? t.textSecondary : t.textSecondary,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(width: 8),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11.5,
                    color: subtitleColor,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              PhosphorIcon(
                PhosphorIconsBold.caretDown,
                size: 11,
                color: t.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _FtpSoundMenuAction { builtIn, custom, chooseFile }

class _FtpSoundMenuItem extends StatelessWidget {
  const _FtpSoundMenuItem({
    required this.icon,
    required this.label,
    required this.selected,
  });

  final IconData icon;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Row(
      children: [
        PhosphorIcon(icon, size: 14, color: t.textSecondary),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: t.text,
            ),
          ),
        ),
        if (selected)
          PhosphorIcon(
            PhosphorIconsBold.check,
            size: 14,
            color: FfTokens.accentHover,
          ),
      ],
    );
  }
}

class _BuiltInSoundLabel extends StatelessWidget {
  const _BuiltInSoundLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Container(
      constraints: const BoxConstraints(minWidth: 200),
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x14E8EEF4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PhosphorIcon(
            PhosphorIconsRegular.bellSimple,
            size: 14,
            color: t.textSecondary,
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact on/off switch for Preferences → Application.
class _PrefsToggle extends StatelessWidget {
  const _PrefsToggle({
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return PreferencesToggle(value: value, onChanged: onChanged);
  }
}
