import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dropdown_flutter/custom_dropdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/caption_v2/caption_v2_flag.dart';
import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/camera_serial_service.dart';
import '../services/crash_reporting_service.dart';
import '../services/burst_detection_sound.dart';
import '../services/ftp_complete_sound.dart';
import '../services/preferences_service.dart';
import '../theme/ff_tokens.dart';
import '../utils/native_file_picker.dart';
import 'account_billing_panel.dart';
import 'bug_report_dialog.dart';
import 'camera_serial_dialog.dart';
import 'app_styled_dialogs.dart';
import 'caption_layout_builder_dialog.dart';
import 'ftp_settings_panel.dart';
import 'file_rename_dialog.dart';
import 'personal_verb_editor.dart';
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
  application,
  sounds,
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
  String _sportForDefault = 'baseball';
  Map<String, dynamic>? _currentPreferences;
  bool _isLoading = true;
  bool _isAdmin = false;
  late _PrefsCategory _selectedCategory;
  /// On phone: false = category list, true = selected category content.
  late bool _mobileInCategory;
  Offset _dialogOffset = Offset.zero;

  FfTokens get _t => Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;

  bool get _isPhone => useIsMobile(context);

  String _categoryLabel(_PrefsCategory c) {
    switch (c) {
      case _PrefsCategory.account:
        return 'Account';
      case _PrefsCategory.application:
        return 'Application';
      case _PrefsCategory.sounds:
        return 'Sounds';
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
      case _PrefsCategory.application:
        return PhosphorIconsRegular.slidersHorizontal;
      case _PrefsCategory.sounds:
        return PhosphorIconsRegular.speakerHigh;
      case _PrefsCategory.ftp:
        return PhosphorIconsRegular.cloudArrowUp;
      case _PrefsCategory.verbs:
        return PhosphorIconsRegular.listBullets;
      case _PrefsCategory.caption:
        return PhosphorIconsRegular.textAa;
    }
  }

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
      _selectedCategory = _PrefsCategory.application;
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
    final isAdmin = await AdminService.isCurrentUserAdmin();

    setState(() {
      _isLoading = false;
      _isAdmin = isAdmin;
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

  InputDecoration _fieldDecoration({String? hintText}) {
    final radius = BorderRadius.circular(8);
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: _t.sunken,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      hintText: hintText,
      hintStyle: TextStyle(fontSize: 11, color: _t.textTertiary),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: _t.accent),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
    );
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
                padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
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
                          color: _t.textSecondary,
                          size: 18,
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
            SizedBox(height: pad.bottom),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneCategoryList() {
    const cats = _PrefsCategory.values;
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
          child: _buildFtpContent(fill: true),
        );
      default:
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
          child: _buildCategoryContent(),
        );
    }
  }

  Widget _buildDesktopShell() {
    const sidebarWidth = 168.0;
    const contentPadding = 16.0;
    final size = MediaQuery.sizeOf(context);
    final width = math.min(1400.0, size.width * 0.94);
    final height = math.min(720.0, size.height * 0.90);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: Transform.translate(
        offset: _dialogOffset,
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: _t.bg,
            borderRadius: BorderRadius.circular(FfTokens.radiusCard),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(FfTokens.radiusCard),
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  height: 44,
                  padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (details) {
                            setState(() => _dialogOffset += details.delta);
                          },
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: Text(
                              'PREFERENCES',
                              style: FfTokens.panelLabel(color: _t.textTertiary),
                            ),
                          ),
                        ),
                      ),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => unawaited(_leaveOrPop()),
                          borderRadius: BorderRadius.circular(8),
                          hoverColor: _t.hover,
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: Icon(
                              PhosphorIconsRegular.x,
                              size: 16,
                              color: _t.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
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
                              color: _t.surface,
                              child: ListView(
                                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                                children: [
                                  for (final cat in _PrefsCategory.values)
                                    _buildSidebarTile(
                                      cat,
                                      _categoryLabel(cat),
                                      _categoryIcon(cat),
                                    ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: DecoratedBox(
                                decoration: const BoxDecoration(),
                                child: _selectedCategory ==
                                        _PrefsCategory.verbs
                                    ? Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          12,
                                          16,
                                          12,
                                        ),
                                        child: _buildVerbsContent(),
                                      )
                                    : _selectedCategory ==
                                            _PrefsCategory.caption
                                        ? _buildCaptionContent()
                                        : _selectedCategory ==
                                                _PrefsCategory.ftp
                                            ? Padding(
                                                padding:
                                                    const EdgeInsets.all(
                                                  contentPadding,
                                                ),
                                                child: _buildFtpContent(
                                                  fill: true,
                                                ),
                                              )
                                            : SingleChildScrollView(
                                                padding:
                                                    const EdgeInsets.all(
                                                  contentPadding,
                                                ),
                                                child: _buildCategoryContent(),
                                              ),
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
      case _PrefsCategory.application:
        return _buildApplicationContent();
      case _PrefsCategory.sounds:
        return _buildSoundsContent();
      case _PrefsCategory.ftp:
        return _buildFtpContent();
      case _PrefsCategory.verbs:
      case _PrefsCategory.caption:
        return const SizedBox.shrink();
    }
  }

  Widget _buildSoundsContent() {
    final soundsOn = _currentPreferences?['soundsEnabled'] != false;
    final ftpOn = _currentPreferences?['ftpCompleteSoundEnabled'] != false;
    final burstOn =
        _currentPreferences?['burstDetectionSoundEnabled'] != false;
    final soundPath =
        _currentPreferences?['ftpCompleteSoundPath']?.toString().trim();
    final custom = soundPath != null && soundPath.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'MASTER',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _t.surface,
            borderRadius: BorderRadius.circular(FfTokens.radiusCard),
          ),
          child: _PrefsModeBuffButton(
            icon: soundsOn
                ? PhosphorIconsRegular.speakerHigh
                : PhosphorIconsRegular.speakerSlash,
            label: 'All sounds',
            tooltip:
                'Turn off every app chime. Individual sounds below are ignored while this is off.',
            enabled: soundsOn,
            onToggle: () => _setApplicationPref(
              'soundsEnabled',
              !soundsOn,
              _preferencesService.saveSoundsEnabled,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'CHIMES',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 8),
        Opacity(
          opacity: soundsOn ? 1 : 0.45,
          child: Container(
            decoration: BoxDecoration(
              color: _t.surface,
              borderRadius: BorderRadius.circular(FfTokens.radiusCard),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PrefsModeBuffButton(
                  icon: PhosphorIconsRegular.cloudArrowUp,
                  label: 'FTP complete',
                  tooltip:
                      'Play a chime when an FTP batch finishes successfully.',
                  enabled: ftpOn,
                  onToggle: () => _setApplicationPref(
                    'ftpCompleteSoundEnabled',
                    !ftpOn,
                    _preferencesService.saveFtpCompleteSoundEnabled,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ElevatedGreyButton(
                            label: 'Play',
                            fontSize: 11,
                            onPressed: () {
                              unawaited(
                                FtpCompleteSound.play(preview: true),
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                          ElevatedGreyButton(
                            label: 'Choose',
                            fontSize: 11,
                            onPressed: () async {
                              final path = await NativeFilePicker.pickFile(
                                allowedExtensions:
                                    defaultTargetPlatform ==
                                            TargetPlatform.macOS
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
                              unawaited(
                                FtpCompleteSound.play(preview: true),
                              );
                            },
                          ),
                          if (custom) ...[
                            const SizedBox(width: 8),
                            ElevatedGreyButton(
                              label: 'Built-in',
                              fontSize: 11,
                              onPressed: () async {
                                await _preferencesService
                                    .saveFtpCompleteSoundPath(null);
                                await _loadCurrentPreferences();
                              },
                            ),
                          ],
                        ],
                      ),
                      if (custom) ...[
                        const SizedBox(height: 8),
                        SelectableText(
                          soundPath,
                          style: TextStyle(
                            fontSize: 11,
                            color: _t.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Divider(height: 1, color: _t.divider),
                _PrefsModeBuffButton(
                  icon: PhosphorIconsRegular.stack,
                  label: 'Burst detection',
                  tooltip:
                      'Play a short beep when you land on a multi-frame burst.',
                  enabled: burstOn,
                  onToggle: () => _setApplicationPref(
                    'burstDetectionSoundEnabled',
                    !burstOn,
                    _preferencesService.saveBurstDetectionSoundEnabled,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ElevatedGreyButton(
                      label: 'Play',
                      fontSize: 11,
                      onPressed: () {
                        unawaited(
                          BurstDetectionSound.play(preview: true),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildApplicationContent() {
    final ftpMode = _currentPreferences?['ftpModeEnabled'] != false;
    final serialBylines = _currentPreferences?['serialNumberBylines'] == true;
    final burstOn = _currentPreferences?['burstDetectionEnabled'] == true;
    final jerseyOcr = _currentPreferences?['jerseyOcrEnabled'] == true;
    final firebarOn = _currentPreferences?['hideFirebar'] != true;
    final sendCrashReports =
        _currentPreferences?['sendCrashReports'] != false;
    final showJerseyOcr = defaultTargetPlatform == TargetPlatform.macOS;
    final resolutionThreshold =
        _currentPreferences?['resolutionWarningThreshold'] as int? ?? 3000;
    final resolutionEnabled = resolutionThreshold > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (AppcastUpdateService.shouldUseDartChecker) ...[
          Text(
            'UPDATES',
            style: FfTokens.panelLabel(color: _t.textTertiary),
          ),
          const SizedBox(height: 10),
          ElevatedGreyButton(
            label: 'Check for updates…',
            fontSize: 11,
            onPressed: () => AppUpdateCoordinator.checkNow(context),
          ),
          const SizedBox(height: 20),
          Divider(height: 1, color: _t.divider),
          const SizedBox(height: 20),
        ],
        Text(
          'MODES',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _t.surface,
            borderRadius: BorderRadius.circular(FfTokens.radiusCard),
          ),
          child: Column(
            children: [
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.cloudArrowUp,
              label: 'FTP mode',
              tooltip:
                  'Show FTP transmit buttons and shortcuts. Turn off for caption-only sessions.',
              enabled: ftpMode,
              onToggle: () => _setApplicationPref(
                'ftpModeEnabled',
                !ftpMode,
                _preferencesService.saveFtpModeEnabled,
              ),
            ),
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.textbox,
              label: 'File renaming',
              tooltip:
                  'Rename files on FTP upload using the profile pattern ({date}, {n}, …).',
              enabled: _currentPreferences?['fileRenamingEnabled'] != false,
              onToggle: () => _setApplicationPref(
                'fileRenamingEnabled',
                !(_currentPreferences?['fileRenamingEnabled'] != false),
                _preferencesService.saveFileRenamingEnabled,
              ),
              editLabel: 'Edit rename pattern',
              onEdit: () async {
                FileRenamePreviewData? preview;
                try {
                  final prefs = await SharedPreferences.getInstance();
                  final folder = prefs.getString('last_images_folder')?.trim();
                  if (folder != null && folder.isNotEmpty) {
                    preview =
                        await FileRenameDialog.previewDataFromFolder(folder);
                  }
                } catch (_) {}
                if (!mounted) return;
                await FileRenameDialog.show(
                  context,
                  preview: preview,
                );
                if (!mounted) return;
                await _loadCurrentPreferences();
              },
            ),
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.stack,
              label: 'Burst detection mode',
              tooltip:
                  'When saving, detect rapid bursts forward from the current photo and offer to apply the same caption to those frames.',
              enabled: burstOn,
              onToggle: () => _setApplicationPref(
                'burstDetectionEnabled',
                !burstOn,
                _preferencesService.saveBurstDetectionEnabled,
              ),
            ),
            if (showJerseyOcr)
              _PrefsModeBuffButton(
                icon: PhosphorIconsRegular.scan,
                label: 'Text Recognition',
                tooltip:
                    'Scan jersey numbers and names on the current photo (macOS).',
                enabled: jerseyOcr,
                onToggle: () => _setApplicationPref(
                  'jerseyOcrEnabled',
                  !jerseyOcr,
                  _preferencesService.saveJerseyOcrEnabled,
                ),
              ),
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.camera,
              label: 'Serial number byline mode',
              tooltip:
                  'Write photographer name and bylines according to camera serial numbers.',
              enabled: serialBylines,
              onToggle: () => _setApplicationPref(
                'serialNumberBylines',
                !serialBylines,
                _preferencesService.saveSerialNumberBylines,
              ),
              editLabel: 'Edit serial number list',
              onEdit: () async {
                final cameraService = CameraSerialService.instance;
                await cameraService.initialize();
                if (!context.mounted) return;
                await showDialog<void>(
                  context: context,
                  builder: (context) => CameraSerialDialog(
                    cameraService: cameraService,
                  ),
                );
              },
            ),
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.lightning,
              label: 'Firebar',
              tooltip:
                  'Show the Firebar under the caption for quick player and verb search.',
              enabled: firebarOn,
              onToggle: () => _setApplicationPref(
                'hideFirebar',
                firebarOn,
                _preferencesService.saveHideFirebar,
              ),
            ),
            _PrefsModeBuffButton(
              icon: PhosphorIconsRegular.bug,
              label: 'Send crash reports',
              tooltip:
                  'Send crash, error, and bug reports during beta. Never includes captions, IPTC values, file paths, photos, screenshots, or email.',
              enabled: sendCrashReports,
              onToggle: () async {
                final next = !sendCrashReports;
                await _setApplicationPref(
                  'sendCrashReports',
                  next,
                  _preferencesService.saveSendCrashReports,
                );
                await CrashReportingService.setEnabled(next);
              },
            ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ElevatedGreyButton(
            label: 'Report a problem…',
            fontSize: 11,
            onPressed: () {
              unawaited(
                showBugReportDialog(context, screen: 'preferences'),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(height: 1, thickness: 1, color: _t.divider),
        ),
        _buildInlineRow('Resolution warning',
            child: Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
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
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 100,
                        child: TextField(
                          controller: _resolutionController,
                          enabled: resolutionEnabled,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          style: TextStyle(fontSize: 11, color: _t.text),
                          decoration: _fieldDecoration(hintText: 'e.g. 3000'),
                          onSubmitted: _saveResolutionThreshold,
                          onEditingComplete: () =>
                              _saveResolutionThreshold(_resolutionController.text),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Threshold at which a warning is displayed if your picture is below a certain number of pixels on the longest side. Off or set 0 to disable.',
                    style: TextStyle(fontSize: 11, color: _t.textSecondary),
                  ),
                ],
              ),
            )),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Divider(height: 1, thickness: 1, color: _t.divider),
        ),
        _buildInlineRow(
          'Save quality',
          child: Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: _isPhone ? double.infinity : 220,
                  ),
                  child: DropdownFlutter<String>(
                    key: ValueKey<int>(
                      PreferencesService.nearestSaveJpegQualityPreset(
                        _currentPreferences?['saveJpegQuality'] as int? ??
                            PreferencesService.saveJpegQualityDefault,
                      ),
                    ),
                    items: [
                      for (final preset
                          in PreferencesService.saveJpegQualityPresets)
                        preset.label,
                    ],
                    initialItem: PreferencesService.saveJpegQualityLabel(
                      PreferencesService.nearestSaveJpegQualityPreset(
                        _currentPreferences?['saveJpegQuality'] as int? ??
                            PreferencesService.saveJpegQualityDefault,
                      ),
                    ),
                    closedHeaderPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    expandedHeaderPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    listItemPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: CustomDropdownDecoration(
                      closedFillColor: _t.sunken,
                      expandedFillColor: _t.surface,
                      closedBorder: Border.all(color: Colors.transparent),
                      expandedBorder: Border.all(color: _t.accent),
                      closedBorderRadius: BorderRadius.circular(8),
                      expandedBorderRadius: BorderRadius.circular(8),
                      headerStyle: TextStyle(fontSize: 13, color: _t.text),
                      listItemStyle: TextStyle(fontSize: 13, color: _t.text),
                      listItemDecoration: ListItemDecoration(
                        selectedColor: _t.hover,
                      ),
                    ),
                    onChanged: (label) async {
                      if (label == null) return;
                      final match =
                          PreferencesService.saveJpegQualityPresets.where(
                        (p) => p.label == label,
                      );
                      if (match.isEmpty) return;
                      await _preferencesService
                          .saveSaveJpegQuality(match.first.quality);
                      await _loadCurrentPreferences();
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'JPEG quality when saving an edited photo (crop, straighten, or grade). Caption-only saves keep the original file.',
                  style: TextStyle(fontSize: 11, color: _t.textSecondary),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Divider(height: 1, thickness: 1, color: _t.divider),
        ),
        _buildInlineRow('Photoshop Path',
            child: Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: _isPhone ? double.infinity : 320,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _photoshopPathController,
                            style: TextStyle(fontSize: 11, color: _t.text),
                            decoration: _fieldDecoration(
                              hintText: 'Path to Photoshop.app',
                            ),
                            onSubmitted: (text) async {
                              await _preferencesService.savePhotoshopPath(
                                  text.isEmpty ? null : text);
                              await _loadCurrentPreferences();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedGreyButton(
                          label: 'Browse',
                          fontSize: 11,
                          onPressed: () async {
                            final path =
                                await NativeFilePicker.pickApplication();
                            if (path == null || path.isEmpty || !mounted) {
                              return;
                            }
                            _photoshopPathController.text = path;
                            await _preferencesService.savePhotoshopPath(path);
                            await _loadCurrentPreferences();
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Path to your Photoshop application.',
                    style: TextStyle(fontSize: 11, color: _t.textSecondary),
                  ),
                ],
              ),
            )),
        if (_isAdmin) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, thickness: 1, color: _t.divider),
          ),
          _buildInlineRow(
            'MLB inning (EXIF timezone)',
            adminOnly: true,
            child: Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: _isPhone ? double.infinity : 320,
                  ),
                  child: TextField(
                    controller: _mlbInningTzController,
                    style: TextStyle(fontSize: 11, color: _t.text),
                    decoration: _fieldDecoration(
                      hintText: 'e.g. America/New_York',
                    ),
                    onSubmitted: (text) async {
                      await _preferencesService.setMlbInningExifTimezone(text);
                      await _loadCurrentPreferences();
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Used only when the MLB inning-from-photo-time feature is on for '
                  'your account: EXIF time is read as local time in this zone, then '
                  'matched to MLB play-by-play (UTC). Examples: America/New_York, '
                  'America/Los_Angeles.',
                  style: TextStyle(fontSize: 11, color: _t.textSecondary),
                ),
              ],
            ),
          ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Divider(height: 1, thickness: 1, color: _t.divider),
        ),
        _buildInlineRow(
          'Caption fields',
          child: Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildCaptionFieldVisibilityRow(
                  label: 'Keywords',
                  isOn: _currentPreferences?['showKeywordsField'] == true,
                  onChanged: (on) async {
                    await _preferencesService.saveShowKeywordsField(on);
                    await _loadCurrentPreferences();
                  },
                ),
                const SizedBox(height: 10),
                _buildCaptionFieldVisibilityRow(
                  label: 'Personality',
                  isOn: _currentPreferences?['showPersonalityField'] != false,
                  onChanged: (on) async {
                    await _preferencesService.saveShowPersonalityField(on);
                    await _loadCurrentPreferences();
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Show or hide optional Personality and Keywords beside the main caption. '
                  'They stack in a column to the right; Keywords is the field after Personality. '
                  'Caption structure is edited under Caption.',
                  style: TextStyle(fontSize: 11, color: _t.textSecondary),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Divider(height: 1, thickness: 1, color: _t.divider),
        ),
        _buildInlineRow('Sport Default',
            child: Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: _isPhone ? double.infinity : 220,
                    ),
                    child: DropdownFlutter<String>(
                      hintText: 'Select sport',
                      items: const [
                        'None',
                        'Baseball',
                        'Hockey',
                        'Basketball',
                        'WNBA',
                        'Soccer'
                      ],
                      initialItem: _sportForDefault.isEmpty
                          ? 'None'
                          : (_sportForDefault == 'wnba'
                              ? 'WNBA'
                              : _sportForDefault[0].toUpperCase() +
                                  _sportForDefault.substring(1)),
                      closedHeaderPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      expandedHeaderPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      listItemPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: CustomDropdownDecoration(
                        closedFillColor: _t.sunken,
                        expandedFillColor: _t.surface,
                        closedBorder: Border.all(color: Colors.transparent),
                        expandedBorder: Border.all(color: _t.accent),
                        closedBorderRadius: BorderRadius.circular(8),
                        expandedBorderRadius: BorderRadius.circular(8),
                        hintStyle:
                            TextStyle(fontSize: 13, color: _t.textSecondary),
                        headerStyle: TextStyle(fontSize: 13, color: _t.text),
                        listItemStyle: TextStyle(fontSize: 13, color: _t.text),
                        listItemDecoration: ListItemDecoration(
                          selectedColor: _t.hover,
                        ),
                      ),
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
                            await _preferencesService
                                .setCurrentSportAsDefault(v);
                          }
                          await _loadCurrentPreferences();
                        } catch (_) {}
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Select which sport is defaulted when you open the app.',
                    style: TextStyle(fontSize: 11, color: _t.textSecondary),
                  ),
                ],
              ),
            )),
      ],
    );
  }

  Widget _buildCaptionFieldVisibilityRow({
    required String label,
    required bool isOn,
    required Future<void> Function(bool on) onChanged,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(!isOn),
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: _t.text),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _PrefsToggle(
          value: isOn,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _unwrapFlexChild(Widget child) {
    if (child is Expanded) return child.child;
    if (child is Flexible) return child.child;
    return child;
  }

  Widget _buildInlineRow(
    String label, {
    required Widget child,
    bool adminOnly = false,
  }) {
    final labelCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: _t.text,
          ),
        ),
        if (adminOnly) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: FfTokens.gold,
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Text(
              'Admin only',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w600,
                color: FfTokens.inkOnGold,
                height: 1.1,
              ),
            ),
          ),
        ],
      ],
    );
    if (_isPhone) {
      return Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            labelCol,
            const SizedBox(height: 8),
            _unwrapFlexChild(child),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 160,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: labelCol,
            ),
          ),
          const SizedBox(width: 16),
          child,
        ],
      ),
    );
  }

  Widget _buildCaptionContent() {
    return CaptionLayoutBuilderDialog(
      key: _captionEditorKey,
      embedded: true,
    );
  }

  Widget _buildVerbsContent() {
    final sport =
        _sportForDefault.isEmpty ? 'baseball' : _sportForDefault;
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
    final signedIn = AuthService.instance.isSignedIn;
    final user = AuthService.instance.currentUser;
    final email = user?.email?.trim();
    final label = !signedIn
        ? 'Not signed in'
        : ((email != null && email.isNotEmpty)
            ? email
            : (user?.uid ?? 'Signed in'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SIGNED IN',
          style: FfTokens.panelLabel(color: _t.textTertiary),
        ),
        const SizedBox(height: 10),
        if (!AuthService.instance.isFirebaseReady)
          Text(
            'Sign-in is not available on this build.',
            style: TextStyle(fontSize: 11, color: _t.textSecondary),
          )
        else if (!signedIn) ...[
          Text(
            'Sign in to sync settings, manage your subscription, and register this device.',
            style: TextStyle(fontSize: 11, color: _t.textSecondary),
          ),
          const SizedBox(height: 12),
          ElevatedGreyButton(
            label: 'Sign in with Google',
            fontSize: 11,
            onPressed: () async {
              try {
                await AuthService.instance.signInWithGoogle();
              } catch (_) {}
              if (mounted) setState(() {});
            },
          ),
        ] else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Signed in as',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: _t.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: _t.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ElevatedGreyButton(
                label: 'Sign out',
                fontSize: 11,
                isDanger: true,
                onPressed: () async {
                  await AuthService.instance.signOut();
                  if (!context.mounted) return;
                  Navigator.maybePop(context);
                },
              ),
            ],
          ),
          const SizedBox(height: 22),
          AccountBillingPanel(
            onSignedOut: () {
              if (context.mounted) Navigator.maybePop(context);
            },
          ),
        ],
      ],
    );
  }

  Widget _buildFtpContent({bool fill = false}) {
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        color: FfTokens.sessionPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FfTokens.sessionLn),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FtpSettingsPanel(
          key: _ftpPanelKey,
          embedded: true,
        ),
      ),
    );
    if (fill) {
      return panel;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 520, child: panel),
      ],
    );
  }

  // Build a traditional list row (no box, no icon): label and value with optional tap
  Widget _buildModernPreferenceItem(
    String label,
    String value, {
    VoidCallback? onTap,
  }) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: _t.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 11,
                    color: _t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            PhosphorIcon(PhosphorIconsRegular.caretRight,
              size: 14,
              color: _t.textSecondary,
            ),
        ],
      ),
    );

    final withDivider = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Divider(height: 1, thickness: 1, color: _t.divider),
      ],
    );

    if (onTap != null) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: withDivider,
      );
    }

    return withDivider;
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
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!value),
          child: Text(
            value ? 'On' : 'Off',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: value ? t.accent : t.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 40,
          height: 24,
          child: FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.center,
            child: Switch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: t.accent,
              activeThumbColor: Colors.white,
              inactiveTrackColor: t.sunken,
              inactiveThumbColor: Colors.white,
              trackOutlineColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return t.accent;
                }
                return t.divider;
              }),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    );
  }
}

/// Mode buff toggle used in Preferences → Application.
class _PrefsModeBuffButton extends StatelessWidget {
  const _PrefsModeBuffButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.enabled,
    required this.onToggle,
    this.editLabel,
    this.onEdit,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool enabled;
  final VoidCallback onToggle;
  final String? editLabel;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              PhosphorIcon(
                icon,
                size: 16,
                color: enabled ? t.text : t.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: t.text,
                  ),
                ),
              ),
              if (editLabel != null && onEdit != null) ...[
                const SizedBox(width: 8),
                Material(
                  color: t.sunken,
                  borderRadius: BorderRadius.circular(6),
                  child: InkWell(
                    onTap: onEdit,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: t.divider),
                      ),
                      child: Text(
                        editLabel!,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: t.text,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Switch(
                value: enabled,
                onChanged: (_) => onToggle(),
                activeTrackColor: t.accent,
                activeThumbColor: Colors.white,
                inactiveTrackColor: t.sunken,
                inactiveThumbColor: Colors.white,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
