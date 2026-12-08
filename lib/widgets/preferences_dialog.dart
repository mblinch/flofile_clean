import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dropdown_flutter/custom_dropdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/caption_v2/caption_v2_flag.dart';
import '../services/admin_service.dart';
import '../services/camera_serial_service.dart';
import '../services/crash_reporting_service.dart';
import '../services/burst_detection_sound.dart';
import '../services/ftp_complete_sound.dart';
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
                              style:
                                  FfTokens.panelLabel(color: _t.textTertiary),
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
                                child: _selectedCategory == _PrefsCategory.verbs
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
                                                    const EdgeInsets.fromLTRB(
                                                  0,
                                                  0,
                                                  0,
                                                  0,
                                                ),
                                                child: _buildFtpContent(
                                                  fill: true,
                                                ),
                                              )
                                            : SingleChildScrollView(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                  32,
                                                  26,
                                                  32,
                                                  32,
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
    final burstOn = _currentPreferences?['burstDetectionSoundEnabled'] != false;
    final soundPath =
        _currentPreferences?['ftpCompleteSoundPath']?.toString().trim();
    final hasCustomPath = soundPath != null && soundPath.isNotEmpty;
    final customFileExists = hasCustomPath && File(soundPath!).existsSync();
    final ftpSoundName =
        hasCustomPath ? _basename(soundPath!) : 'Built-in chime';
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
        Text(
          'Sounds',
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: _t.text,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Chimes for things that happen while you\'re looking at the photo.',
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12.5,
            color: _t.textSecondary,
          ),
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

  Widget _buildApplicationContent() {
    final ftpMode = _currentPreferences?['ftpModeEnabled'] != false;
    final bluetoothRemoteHost =
        _currentPreferences?['bluetoothRemoteHostEnabled'] == true;
    // Default on when unset (matches PreferencesService getter).
    final bigPictureOnRemoteConnect =
        _currentPreferences?['bigPictureOnRemoteConnect'] != false;
    final serialBylines = _currentPreferences?['serialNumberBylines'] == true;
    final burstOn = _currentPreferences?['burstDetectionEnabled'] == true;
    final jerseyOcr = _currentPreferences?['jerseyOcrEnabled'] == true;
    final firebarOn = _currentPreferences?['hideFirebar'] != true;
    final plainBackgrounds = _currentPreferences?['plainBackgrounds'] == true;
    final sendCrashReports = _currentPreferences?['sendCrashReports'] != false;
    final showBluetoothHost = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    final showJerseyOcr = defaultTargetPlatform == TargetPlatform.macOS;
    final resolutionThreshold =
        _currentPreferences?['resolutionWarningThreshold'] as int? ?? 3000;
    final resolutionEnabled = resolutionThreshold > 0;
    final fileRenamingEnabled =
        _currentPreferences?['fileRenamingEnabled'] != false;
    final showKeywords = _currentPreferences?['showKeywordsField'] == true;
    final showPersonality =
        _currentPreferences?['showPersonalityField'] != false;
    final photoshopPath =
        _currentPreferences?['photoshopPath']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PreferencesPageHeader(
          title: 'Application',
          description: 'How FloFile behaves while you caption, save and send.',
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
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Workflow',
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
        const SizedBox(height: 26),
        _buildPrefSection(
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
                description:
                    'Shown after Personality. Caption structure is edited under Caption.',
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
        ),
        if (showBluetoothHost) ...[
          const SizedBox(height: 26),
          _buildPrefSection(
            label: 'Bluetooth remote',
            child: _buildBluetoothRemoteCard(
              enabled: bluetoothRemoteHost,
              bigPictureOnRemoteConnect: bigPictureOnRemoteConnect,
            ),
          ),
        ],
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
        if (_isAdmin) ...[
          const SizedBox(height: 26),
          _buildPrefSection(
            label: 'Admin',
            badge: 'Admin only',
            child: _buildPrefCard(
              rows: [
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
        const SizedBox(height: 26),
        _buildPrefSection(
          label: 'Appearance',
          child: _buildPrefCard(
            rows: [
              _buildPrefRow(
                icon: PhosphorIconsRegular.paintBucket,
                title: 'Plain backgrounds',
                description: plainBackgrounds
                    ? 'Neutral dark behind every view.'
                    : 'Turn on to drop the coloured glow behind each view.',
                isOn: plainBackgrounds,
                onTap: () => unawaited(_setApplicationPref(
                  'plainBackgrounds',
                  !plainBackgrounds,
                  _preferencesService.savePlainBackgrounds,
                )),
                trailing: _PrefsToggle(
                  value: plainBackgrounds,
                  onChanged: (_) => unawaited(_setApplicationPref(
                    'plainBackgrounds',
                    !plainBackgrounds,
                    _preferencesService.savePlainBackgrounds,
                  )),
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
                            label: 'Pair phone',
                            icon: PhosphorIconsRegular.link,
                            primary: true,
                            onPressed: () => unawaited(host.beginPairing()),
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
      return const _BluetoothStatusView(
        dotColor: FfTokens.gold,
        primaryText: 'Already broadcasting.',
        secondaryText: 'FloFile is visible to phones from an earlier start.',
        showRestart: true,
      );
    }

    if (host.isListening || status.contains('advertising')) {
      return const _BluetoothStatusView(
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

    return const _BluetoothStatusView(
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

  Widget _buildFtpContent({bool fill = false}) {
    final panel = FtpSettingsPanel(
      key: _ftpPanelKey,
      embedded: true,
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
    this.primary = false,
    this.enabled = true,
  }) : icon = null;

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
        color: const Color(0xFF20262C),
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
          const PhosphorIcon(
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
              _PrefsToggle(
                value: enabled,
                onChanged: (_) => onToggle(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
