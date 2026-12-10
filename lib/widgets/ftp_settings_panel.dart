import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../services/camera_serial_service.dart';
import '../services/ftp_rename_template.dart';
import '../services/ftpclient_service.dart';
import '../services/number_sequence_service.dart';
import '../services/preferences_service.dart';
import '../theme/ff_tokens.dart';
import '../utils/native_file_picker.dart';
import 'app_compact_checkbox.dart';
import 'app_styled_dialogs.dart';
import 'camera_serial_dialog.dart';
import 'number_sequence_dialog.dart';
import 'preferences_shared.dart';

/// Standalone FTP Server Settings panel. Can be shown in a dialog or embedded
/// (e.g. in Preferences > FTP).
///
/// Layout matches Downloads/FTP Profiles.html: left profile list, connection
/// fields, rename variables + sequence preview, footer status/actions.
class FtpSettingsPanel extends StatefulWidget {
  /// When true, panel is embedded (e.g. in Preferences); no Cancel/X at bottom.
  final bool embedded;

  /// When in dialog mode, called when user taps Close or Cancel.
  final VoidCallback? onClose;

  /// Called whenever profiles or current profile are saved (so parent can refresh).
  final VoidCallback? onProfilesChanged;

  const FtpSettingsPanel({
    super.key,
    this.embedded = false,
    this.onClose,
    this.onProfilesChanged,
  });

  @override
  State<FtpSettingsPanel> createState() => FtpSettingsPanelState();
}

class FtpSettingsPanelState extends State<FtpSettingsPanel> {
  late PreferencesService _prefs;
  Map<String, Map<String, dynamic>> _profiles = {};
  String? _currentProfile;
  String? _defaultProfile;
  bool _creatingNew = false;
  bool _passiveMode = true;
  FtpTls _tls = FtpTls.auto;
  bool _testing = false;
  String? _statusMessage;
  bool _statusError = false;
  bool _statusNeutral = true;
  bool _showPassword = false;

  final _nameController = TextEditingController();
  final _hostController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _portController = TextEditingController(text: '21');
  final _remotePathController = TextEditingController();
  final _renameController = _RenameTemplateController();
  final _initialsController = TextEditingController();
  final _duplicateFolderController = TextEditingController();
  final _renameFocus = FocusNode();
  bool _serialBylines = false;

  /// App-wide "rename files on FTP upload" switch (same preference as the
  /// start screen / Preferences toggle). Off → files go up with their
  /// original names and the rename pattern is ignored.
  bool _renameEnabled = true;
  String _dateFormat = FtpRenameDateFormats.defaultFormat;
  String _timeFormat = FtpRenameTimeFormats.defaultFormat;

  String get _newProfileLabel {
    final typed = _nameController.text.trim();
    return typed.isEmpty ? 'New profile' : typed;
  }

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onNameChanged);
    _hostController.addListener(_onHostChanged);
    _renameController.addListener(_onRenameChanged);
    _initialsController.addListener(_onRenameChanged);
    _loadProfiles();
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _hostController.removeListener(_onHostChanged);
    _renameController.removeListener(_onRenameChanged);
    _initialsController.removeListener(_onRenameChanged);
    _nameController.dispose();
    _hostController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _portController.dispose();
    _remotePathController.dispose();
    _renameController.dispose();
    _initialsController.dispose();
    _duplicateFolderController.dispose();
    _renameFocus.dispose();
    super.dispose();
  }

  void _onNameChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onHostChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onRenameChanged() {
    if (!mounted) return;
    final dateFrom =
        FtpRenameDateFormats.formatInTemplate(_renameController.text);
    final timeFrom =
        FtpRenameTimeFormats.formatInTemplate(_renameController.text);
    setState(() {
      if (dateFrom != null) _dateFormat = dateFrom;
      if (timeFrom != null) _timeFormat = timeFrom;
    });
  }

  Future<void> _loadProfiles() async {
    _prefs = await PreferencesService.getInstance();
    final profiles = await _prefs.getFtpProfiles();
    final current = await _prefs.getCurrentFtpProfile();
    final serialOn = await _prefs.getSerialNumberBylines();
    final initials = await _prefs.getRenameInitials();
    final renameOn = await _prefs.getFileRenamingEnabled();
    await NumberSequenceService.instance.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _profiles = Map.from(profiles);
      _defaultProfile =
          current != null && profiles.containsKey(current) ? current : null;
      _currentProfile =
          _defaultProfile != null && profiles.containsKey(_defaultProfile)
              ? _defaultProfile
              : (profiles.isNotEmpty ? profiles.keys.first : null);
      _creatingNew = _currentProfile == null;
      _serialBylines = serialOn;
      _renameEnabled = renameOn;
      _initialsController.text = initials;
      _applyProfile(_currentProfile);
      _statusNeutral = true;
      _statusMessage = null;
    });
  }

  void _applyProfile(String? name) {
    final p = name == null ? null : _profiles[name];
    _nameController.text = name ?? '';
    _hostController.text = p?['host']?.toString() ?? '';
    _usernameController.text = p?['username']?.toString() ?? '';
    _passwordController.text = p?['password']?.toString() ?? '';
    _portController.text = (p?['port'] ?? 21).toString();
    _remotePathController.text = p?['remotePath']?.toString() ?? '';
    _renameController.text = p?['renameAs']?.toString() ?? '';
    _dateFormat =
        FtpRenameDateFormats.formatInTemplate(_renameController.text) ??
            FtpRenameDateFormats.defaultFormat;
    _timeFormat =
        FtpRenameTimeFormats.formatInTemplate(_renameController.text) ??
            FtpRenameTimeFormats.defaultFormat;
    _duplicateFolderController.text = p?['duplicateFolder']?.toString() ?? '';
    _passiveMode = p?['passiveMode'] as bool? ?? true;
    // New profiles try FTPS; older ones keep plain FTP until changed here.
    _tls = p == null ? FtpTls.auto : FtpTls.fromProfile(p['tls']);
    _savedFields = _fieldSnapshot();
    final test = p?['lastTestOk'];
    if (test is bool) {
      _statusNeutral = false;
      _statusError = !test;
      _statusMessage = _savedStatusTextForProfile(p!);
    } else {
      _statusNeutral = true;
      _statusError = false;
      _statusMessage = null;
    }
  }

  Map<String, String> _savedFields = {
    'name': '',
    'host': '',
    'username': '',
    'password': '',
    'port': '21',
    'remotePath': '',
    'passive': '1',
    'tls': FtpTls.auto.storageValue,
    'rename': '',
    'duplicate': '',
    'initials': '',
  };

  Map<String, String> _fieldSnapshot() => {
        'name': _nameController.text.trim(),
        'host': _hostController.text.trim(),
        'username': _usernameController.text.trim(),
        'password': _passwordController.text,
        'port': _portController.text.trim(),
        'remotePath': _remotePathController.text.trim(),
        'passive': _passiveMode ? '1' : '0',
        'tls': _tls.storageValue,
        'rename': _renameController.text.trim(),
        'duplicate': _duplicateFolderController.text.trim(),
        'initials': _initialsController.text.trim(),
      };

  bool get hasUnsavedChanges {
    final now = _fieldSnapshot();
    for (final entry in now.entries) {
      if (_savedFields[entry.key] != entry.value) return true;
    }
    return false;
  }

  Future<bool> save() => _save();

  Future<void> _persist() async {
    await _prefs.saveFtpProfiles(_profiles);
    await _prefs.saveCurrentFtpProfile(_defaultProfile);
    widget.onProfilesChanged?.call();
  }

  Future<void> _setRenameEnabled(bool enabled) async {
    if (enabled == _renameEnabled) return;
    setState(() => _renameEnabled = enabled);
    await _prefs.saveFileRenamingEnabled(enabled);
    widget.onProfilesChanged?.call();
  }

  /// Returns true when the caller may leave this form.
  Future<bool> confirmLeave() async {
    if (!hasUnsavedChanges) return true;
    final choice = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        return Dialog(
          backgroundColor: FfTokens.sessionPanel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: FfTokens.sessionLn),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Save FTP changes?',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: FfTokens.sessionTx,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'This profile has changes that aren’t saved yet. '
                    'FTP profiles are saved locally on this device. Host, '
                    'username, password, and paths are never synced to your '
                    'FloFile account.',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      height: 1.35,
                      color: FfTokens.sessionT2,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _SessionBtn(
                        label: 'Don’t save',
                        onTap: () => Navigator.pop(ctx, false),
                      ),
                      const SizedBox(width: 8),
                      _SessionBtn(
                        label: 'Save',
                        primary: true,
                        onTap: () => Navigator.pop(ctx, true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || choice == null) return false;
    if (choice == false) return true;
    return save();
  }

  Future<void> _selectProfile(String name) async {
    if (!_creatingNew && name == _currentProfile) return;
    if (!await confirmLeave()) return;
    if (!mounted) return;
    setState(() {
      _creatingNew = false;
      _currentProfile = name;
      _applyProfile(name);
    });
  }

  Future<void> _startNewProfile() async {
    if (!await confirmLeave()) return;
    if (!mounted) return;
    setState(() {
      _creatingNew = true;
      _currentProfile = null;
      _applyProfile(null);
      _nameController.clear();
      _statusNeutral = true;
      _statusMessage = null;
    });
  }

  Future<void> _duplicateProfile() async {
    if (_creatingNew) return;
    final name = _currentProfile;
    if (name == null) return;
    if (!await confirmLeave()) return;
    if (!mounted) return;
    final base = _profiles[name];
    if (base == null) return;
    var copyName = '$name copy';
    var i = 2;
    while (_profiles.containsKey(copyName)) {
      copyName = '$name copy $i';
      i++;
    }
    setState(() {
      _profiles = {
        ..._profiles,
        copyName: Map<String, dynamic>.from(base)..remove('lastTestOk'),
      };
      _creatingNew = false;
      _currentProfile = copyName;
      _applyProfile(copyName);
      _statusNeutral = true;
      _statusMessage = null;
    });
    await _persist();
  }

  /// A name for a profile the user left unnamed: the host, made unique
  /// against the other saved profiles.
  String _defaultNameFor(String host, String? previous) {
    final base = host.isEmpty ? 'FTP profile' : host;
    bool taken(String n) => n != previous && _profiles.containsKey(n);
    if (!taken(base)) return base;
    var i = 2;
    while (taken('$base $i')) {
      i++;
    }
    return '$base $i';
  }

  Future<bool> _save() async {
    final host = _hostController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final missing = [
      if (host.isEmpty) 'host',
      if (username.isEmpty) 'username',
      if (password.isEmpty) 'password',
    ];
    if (missing.isNotEmpty) {
      final list = missing.length == 1
          ? missing.first
          : '${missing.sublist(0, missing.length - 1).join(', ')} and '
              '${missing.last}';
      setState(() {
        _statusNeutral = false;
        _statusError = true;
        _statusMessage = 'Enter a $list to save this profile.';
      });
      return false;
    }
    var name = _nameController.text.trim();
    if (name.isEmpty) {
      // The name field is easy to miss on a new profile: name it after the
      // host rather than refusing to save a profile that connects.
      name = _defaultNameFor(host, _creatingNew ? null : _currentProfile);
      _nameController.text = name;
    }
    final previous = _creatingNew ? null : _currentProfile;
    final existing = previous != null ? _profiles[previous] : null;
    final data = <String, dynamic>{
      'host': host,
      'username': username,
      'password': password,
      'port': int.tryParse(_portController.text.trim()) ?? 21,
      'remotePath': _remotePathController.text.trim(),
      'passiveMode': _passiveMode,
      'tls': _tls.storageValue,
      'renameAs': _renameEnabled
          ? FtpRenameTemplate.ensureSequenceToken(_renameController.text)
          : _renameController.text.trim(),
      'duplicateFolder': _duplicateFolderController.text.trim(),
      if (_formTest != null && _formTest!.key == _formTestKey) ...{
        'lastTestOk': _formTest!.ok,
        'lastTestAt': _formTest!.at,
      } else if (existing?['lastTestOk'] is bool) ...{
        'lastTestOk': existing!['lastTestOk'],
        if (existing['lastTestAt'] != null)
          'lastTestAt': existing['lastTestAt'],
      },
    };
    await _prefs.saveRenameInitials(_initialsController.text);
    setState(() {
      _renameController.text = data['renameAs'] as String;
      final next = Map<String, Map<String, dynamic>>.from(_profiles);
      if (previous != null && previous != name) {
        next.remove(previous);
      }
      next[name] = data;
      _profiles = next;
      _currentProfile = name;
      _creatingNew = false;
      _defaultProfile ??= name;
      _statusNeutral = false;
      _statusError = false;
      _statusMessage = 'Saved “$name".';
    });
    await _persist();
    _savedFields = _fieldSnapshot();
    if (mounted && _prefs.ftpPasswordsOutsideKeychain.value.contains(name)) {
      setState(() {
        _statusError = true;
        _statusMessage = 'Saved “$name”, but the password couldn’t be put in '
            'the Keychain. It’s in the app’s settings file for now; the app '
            'will try again next launch.';
      });
    }
    return true;
  }

  Future<void> _delete() async {
    final name = _currentProfile;
    if (name == null) return;
    if (_profiles.length < 2 && !_creatingNew) {
      // Allow deleting the last profile — leave empty / new state.
    }
    final ok = await showAppConfirmDialog(
      context: context,
      title: 'Delete profile?',
      message: 'Are you sure you want to delete “$name”?',
      cancelLabel: 'Cancel',
      confirmLabel: 'Delete',
    );
    if (ok != true || !mounted) return;
    setState(() {
      _profiles.remove(name);
      if (_defaultProfile == name) {
        _defaultProfile = _profiles.isEmpty ? null : _profiles.keys.first;
      }
      _currentProfile = _profiles.isEmpty ? null : _profiles.keys.first;
      _creatingNew = _currentProfile == null;
      _applyProfile(_currentProfile);
      _statusNeutral = false;
      _statusError = false;
      _statusMessage = 'Deleted “$name”.';
    });
    await _persist();
  }

  Future<void> _browseDuplicateFolder() async {
    final current = _duplicateFolderController.text.trim();
    final picked = await NativeFilePicker.pickDirectory(
      initialDirectory: current.isEmpty ? null : current,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() => _duplicateFolderController.text = picked);
  }

  /// Result of the last test of the form as typed, kept so a profile that is
  /// tested and then saved doesn't read "Not tested yet".
  ({String key, bool ok, int at})? _formTest;

  String get _formTestKey => [
        _hostController.text.trim(),
        _usernameController.text.trim(),
        _portController.text.trim(),
        _remotePathController.text.trim(),
        _passiveMode,
        _tls.storageValue,
      ].join('|');

  Future<void> _testConnection() async {
    final host = _hostController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (host.isEmpty || username.isEmpty || password.isEmpty) {
      setState(() {
        _statusNeutral = false;
        _statusError = true;
        _statusMessage = 'Host, username, and password are required to test.';
      });
      return;
    }
    setState(() {
      _testing = true;
      _statusNeutral = false;
      _statusError = false;
      _statusMessage = 'Connecting…';
    });
    final result = await FtpClientService.testConnection(
      host: host,
      username: username,
      password: password,
      port: int.tryParse(_portController.text.trim()) ?? 21,
      remotePath: _remotePathController.text.trim(),
      passiveMode: _passiveMode,
      tls: _tls,
    );
    if (!mounted) return;
    final name = _creatingNew ? null : _currentProfile;
    _formTest = (
      key: _formTestKey,
      ok: result.success,
      at: DateTime.now().millisecondsSinceEpoch,
    );
    setState(() {
      _testing = false;
      _statusNeutral = false;
      _statusError = !result.success;
      _statusMessage = result.success ? 'Connected' : _ftpFailureText(result);
      if (name != null && _profiles.containsKey(name)) {
        _profiles = {
          ..._profiles,
          name: {
            ..._profiles[name]!,
            'lastTestOk': result.success,
            'lastTestAt': DateTime.now().millisecondsSinceEpoch,
          },
        };
        _statusMessage = _savedStatusTextForProfile(_profiles[name]!);
      }
    });
    if (name != null) await _persist();
  }

  String _ftpFailureText(FtpUploadResult result) {
    var text = (result.details ?? result.error ?? '').trim();
    const exceptionPrefix = 'Exception: ';
    if (text.startsWith(exceptionPrefix)) {
      text = text.substring(exceptionPrefix.length).trim();
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return 'Didn\u2019t connect';
    return text;
  }

  bool get _renameHasSequence =>
      FtpRenameTemplate.hasSequenceToken(_renameController.text);

  Future<void> _configureRenameSequence() async {
    final saved = await NumberSequenceDialog.show(context);
    if (!mounted) return;
    if (saved != true) return;
    if (!_renameHasSequence) {
      _insertRenameToken(FtpRenameTokens.n);
    }
    setState(() {});
  }

  Future<void> _openCameraSerials() async {
    final camera = CameraSerialService.instance;
    await camera.initialize();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => CameraSerialDialog(cameraService: camera),
    );
    if (!mounted) return;
    setState(() {});
  }

  void _insertRenameToken(String token) {
    final brace = token == FtpRenameTokens.date
        ? FtpRenameDateFormats.brace(_dateFormat)
        : token == FtpRenameTokens.time
            ? FtpRenameTimeFormats.brace(_timeFormat)
            : FtpRenameTokens.brace(token);
    final value = _renameController.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final next = value.text.replaceRange(
      start.clamp(0, value.text.length),
      end.clamp(0, value.text.length),
      brace,
    );
    final offset = start.clamp(0, value.text.length) + brace.length;
    _renameController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: offset),
    );
    _renameFocus.requestFocus();
  }

  void _cycleDateFormat() {
    final next = FtpRenameDateFormats.next(_dateFormat);
    final text = _renameController.text;
    setState(() {
      _dateFormat = next;
      if (FtpRenameDateFormats.hasDateToken(text)) {
        final updated = FtpRenameDateFormats.applyFormat(text, next);
        _renameController.value = TextEditingValue(
          text: updated,
          selection: TextSelection.collapsed(offset: updated.length),
        );
      }
    });
  }

  void _cycleTimeFormat() {
    final next = FtpRenameTimeFormats.next(_timeFormat);
    final text = _renameController.text;
    setState(() {
      _timeFormat = next;
      if (FtpRenameTimeFormats.hasTimeToken(text)) {
        final updated = FtpRenameTimeFormats.applyFormat(text, next);
        _renameController.value = TextEditingValue(
          text: updated,
          selection: TextSelection.collapsed(offset: updated.length),
        );
      }
    });
  }

  Future<void> _makeDefault() async {
    final name = _creatingNew ? null : _currentProfile;
    if (name == null || !_profiles.containsKey(name)) return;
    setState(() {
      _defaultProfile = name;
      _statusNeutral = false;
      _statusError = false;
      _statusMessage = 'Default profile set to "$name".';
    });
    await _persist();
  }

  bool get _renameHasInitials =>
      FtpRenameTemplate.hasInitialsToken(_renameController.text);

  String? get _renameRequirementMessage {
    if (!_renameHasSequence) return 'Required · add {n} to the pattern';
    if (!_renameHasInitials) return 'Required · add {initials} to the pattern';
    return null;
  }

  bool _isDefaultProfile(String? name) =>
      name != null && !_creatingNew && _defaultProfile == name;

  String? _savedStatusTextForProfile(Map<String, dynamic> profile) {
    final ok = profile['lastTestOk'];
    final rawAt = profile['lastTestAt'];
    if (ok is! bool) return null;
    if (!ok) {
      return 'Didn’t connect';
    }
    final at = _coerceDateTime(rawAt);
    if (at == null) return 'Connected';
    return 'Connected · ${_lastTestedLabel(at)}';
  }

  DateTime? _coerceDateTime(dynamic raw) {
    if (raw is int && raw > 0) {
      return DateTime.fromMillisecondsSinceEpoch(raw);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final millis = int.tryParse(raw.trim());
      if (millis != null && millis > 0) {
        return DateTime.fromMillisecondsSinceEpoch(millis);
      }
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  String _lastTestedLabel(DateTime at) {
    final now = DateTime.now();
    final time = DateFormat('h:mm a').format(at);
    final sameDay =
        now.year == at.year && now.month == at.month && now.day == at.day;
    if (sameDay) return 'tested today $time';
    return 'tested ${DateFormat('MMM d').format(at)} $time';
  }

  ({Color color, String title, String? detail}) _footerStatus() {
    if (_testing) {
      return (
        color: FfTokens.sessionT3,
        title: 'Connecting…',
        detail: null,
      );
    }
    final profile = !_creatingNew && _currentProfile != null
        ? _profiles[_currentProfile]
        : null;
    final savedAt =
        profile == null ? null : _coerceDateTime(profile['lastTestAt']);
    if (_statusNeutral || _statusMessage == null || _statusMessage!.isEmpty) {
      if (profile == null || profile['lastTestOk'] is! bool) {
        return (
          color: FfTokens.sessionT3,
          title: 'Not tested yet',
          detail: null,
        );
      }
    }
    if (_statusError) {
      final message = _statusMessage ?? 'Didn’t connect';
      if (message.startsWith('Didn’t connect')) {
        final detail = message == 'Didn’t connect' ? null : message;
        return (
          color: FfTokens.danger,
          title: 'Didn’t connect',
          detail: detail,
        );
      }
      return (
        color: FfTokens.danger,
        title: 'Didn’t connect',
        detail: message,
      );
    }
    if (_statusMessage != null && _statusMessage!.startsWith('Saved')) {
      return (
        color: FfTokens.sessionOk,
        title: 'Saved',
        detail: _statusMessage,
      );
    }
    if (_statusMessage != null &&
        _statusMessage!.startsWith('Default profile set')) {
      return (
        color: FfTokens.sessionOk,
        title: 'Default set',
        detail: _statusMessage,
      );
    }
    if (savedAt != null) {
      return (
        color: FfTokens.sessionOk,
        title: 'Connected',
        detail: _lastTestedLabel(savedAt),
      );
    }
    return (
      color: FfTokens.sessionOk,
      title: 'Connected',
      detail: null,
    );
  }

  String get _sequenceDigitsLabel =>
      '${NumberSequenceService.instance.digitsOrDefault} digits';

  String get _renamePreview {
    final seq = NumberSequenceService.instance;
    return FtpRenameTemplate.preview(
      _renameController.text,
      awayTeam: 'LAK',
      homeTeam: 'TOR',
      photographer: 'Mark Blinch',
      initials: _initialsController.text,
      sequence: seq.nextOrDefault,
      sequenceWidth: seq.digitsOrDefault,
    );
  }

  String? _profileStatus(String name) {
    final ok = _profiles[name]?['lastTestOk'];
    if (ok is bool) return ok ? 'ok' : 'bad';
    return null;
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.88,
        color: FfTokens.sessionT3,
      ),
    );
  }

  Widget _fieldLabel(String text, {String? opt, bool required = false}) {
    return Row(
      children: [
        Text(
          text,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: FfTokens.sessionT2,
          ),
        ),
        if (required) ...[
          const SizedBox(width: 6),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: FfTokens.sessionT3,
              shape: BoxShape.circle,
            ),
          ),
        ],
        if (opt != null) ...[
          const Spacer(),
          Text(
            opt,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: FfTokens.sessionT3,
            ),
          ),
        ],
      ],
    );
  }

  Widget _twoUp(
      {required Widget left, required Widget right, double rightWidth = 0}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack = constraints.maxWidth < 420;
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              left,
              const SizedBox(height: 10),
              right,
            ],
          );
        }
        if (rightWidth > 0) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 10),
              SizedBox(width: rightWidth, child: right),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 10),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _buildSidebar() {
    final names = _profiles.keys.toList();
    return Container(
      width: 220,
      color: FfTokens.sessionBg,
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: _sectionLabel('Profiles'),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (_creatingNew)
                  _ProfileRow(
                    name: _newProfileLabel,
                    selected: true,
                    status: null,
                    isDefault: false,
                    onTap: () {},
                  ),
                for (final name in names)
                  _ProfileRow(
                    name: name,
                    selected: !_creatingNew && name == _currentProfile,
                    status: _profileStatus(name),
                    isDefault: !_creatingNew &&
                        name == _currentProfile &&
                        names.length == 1,
                    onTap: () => _selectProfile(name),
                  ),
                const SizedBox(height: 4),
                _AddProfileButton(onTap: _startNewProfile),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    const gap = 10.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final phone = constraints.maxWidth < 420;
        final labeledName = constraints.maxWidth < 640;
        final profileActions = !_creatingNew && _currentProfile != null
            ? [
                _IconTextBtn(
                  icon: PhosphorIconsRegular.copy,
                  label: 'Duplicate',
                  onTap: _duplicateProfile,
                ),
                _IconTextBtn(
                  icon: PhosphorIconsRegular.trash,
                  label: 'Delete',
                  danger: true,
                  onTap: _testing ? null : _delete,
                ),
              ]
            : const <Widget>[];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            phone ? 12 : 20,
            16,
            phone ? 12 : 20,
            18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (labeledName)
                AppDialogFfStyle(
                  enabled: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppDialogLabeledTextField(
                        label: 'Profile name',
                        controller: _nameController,
                        required: true,
                        autofocus: _creatingNew,
                        bottomGap: 0,
                        onChanged: (_) => setState(() {}),
                      ),
                      if (profileActions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(children: profileActions),
                      ],
                    ],
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameController,
                        autofocus: _creatingNew,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: FfTokens.sessionTx,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: 'Profile name',
                          hintStyle: TextStyle(color: FfTokens.sessionT3),
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    ...profileActions,
                  ],
                ),
              const SizedBox(height: 16),
              AppDialogFfStyle(
                enabled: true,
                child: Column(
                  children: [
                    _twoUp(
                      rightWidth: 92,
                      left: AppDialogLabeledTextField(
                        label: 'Host',
                        controller: _hostController,
                        required: true,
                        bottomGap: gap,
                      ),
                      right: AppDialogLabeledTextField(
                        label: 'Port',
                        controller: _portController,
                        keyboardType: TextInputType.number,
                        bottomGap: gap,
                      ),
                    ),
                    _twoUp(
                      left: AppDialogLabeledTextField(
                        label: 'Username',
                        controller: _usernameController,
                        required: true,
                        bottomGap: gap,
                      ),
                      right: AppDialogLabeledTextField(
                        label: 'Password',
                        controller: _passwordController,
                        obscureText: true,
                        required: true,
                        bottomGap: gap,
                      ),
                    ),
                    if (labeledName)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppDialogLabeledTextField(
                            label: 'Remote path',
                            controller: _remotePathController,
                            bottomGap: gap,
                          ),
                          _PassiveCheckbox(
                            value: _passiveMode,
                            onChanged: (v) => setState(() => _passiveMode = v),
                          ),
                          SizedBox(height: gap),
                          _EncryptionField(
                            value: _tls,
                            onChanged: (v) => setState(() => _tls = v),
                          ),
                        ],
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: AppDialogLabeledTextField(
                              label: 'Remote path',
                              controller: _remotePathController,
                              bottomGap: 0,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: kAppDialogControlHeight,
                              child: _PassiveToggle(
                                value: _passiveMode,
                                onChanged: (v) =>
                                    setState(() => _passiveMode = v),
                              ),
                            ),
                          ),
                        ],
                      ),
                    if (!labeledName) ...[
                      SizedBox(height: gap),
                      _EncryptionField(
                        value: _tls,
                        onChanged: (v) => setState(() => _tls = v),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: FfTokens.sessionLn),
              const SizedBox(height: 16),
              _sectionLabel('Upload options'),
              const SizedBox(height: 10),
              _fieldLabel('Copy file to', opt: 'Optional'),
              const SizedBox(height: 5),
              Row(
                children: [
                  Expanded(
                    child: AppDialogFfStyle(
                      enabled: true,
                      child: AppDialogControlShell(
                        child: TextField(
                          controller: _duplicateFolderController,
                          style: TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 12.5,
                            color: FfTokens.sessionTx,
                          ),
                          decoration: appDialogBareFieldDecoration().copyWith(
                            prefixIcon: Padding(
                              padding: EdgeInsets.only(right: 4),
                              child: PhosphorIcon(
                                PhosphorIconsRegular.folderSimple,
                                size: 15,
                                color: FfTokens.sessionT3,
                              ),
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 20,
                              minHeight: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SessionBtn(
                    label: 'Browse…',
                    onTap: _browseDuplicateFolder,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _RenameToggleRow(
                value: _renameEnabled,
                onChanged: (v) => unawaited(_setRenameEnabled(v)),
              ),
              if (_renameEnabled) ...[
                const SizedBox(height: 10),
                _fieldLabel(
                  'Rename pattern',
                  opt: 'Initials + sequence required',
                ),
                const SizedBox(height: 5),
                _RenameSequenceRow(
                  preview: FtpRenameTemplate.formatSequence(
                    NumberSequenceService.instance.nextOrDefault,
                    width: NumberSequenceService.instance.digitsOrDefault,
                  ),
                  included: _renameHasSequence,
                  onConfigure: () => unawaited(_configureRenameSequence()),
                  onAdd: _renameHasSequence
                      ? null
                      : () => _insertRenameToken(FtpRenameTokens.n),
                ),
                const SizedBox(height: 8),
                Text(
                  'Optional variables',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionT2,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final token in FtpRenameTokens.chipTokens)
                      if (token == FtpRenameTokens.date)
                        _DateFormatChip(
                          format: _dateFormat,
                          sample: FtpRenameDateFormats.formatDate(
                            DateTime.now(),
                            _dateFormat,
                          ),
                          onInsert: () =>
                              _insertRenameToken(FtpRenameTokens.date),
                          onCycle: _cycleDateFormat,
                        )
                      else
                        _TokenChip(
                          label: FtpRenameTokens.brace(token),
                          onTap: () => _insertRenameToken(token),
                        ),
                  ],
                ),
                const SizedBox(height: 10),
                _RenameInitialsConfig(
                  serialBylines: _serialBylines,
                  controller: _initialsController,
                  onOpenCameraSerials: () => unawaited(_openCameraSerials()),
                ),
                const SizedBox(height: 6),
                AppDialogFfStyle(
                  enabled: true,
                  child: AppDialogControlShell(
                    child: TextField(
                      controller: _renameController,
                      focusNode: _renameFocus,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 12.5,
                        color: FfTokens.sessionTx,
                      ),
                      decoration: appDialogBareFieldDecoration(),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _renamePreview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'JetBrains Mono',
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildFooter() {
    final Color statusColor;
    final IconData statusIcon;
    final String statusText;
    if (_testing) {
      statusColor = FfTokens.sessionT3;
      statusIcon = PhosphorIconsRegular.circleNotch;
      statusText = 'Connecting…';
    } else if (_statusMessage != null && !_statusNeutral) {
      statusColor = _statusError ? FfTokens.danger : FfTokens.sessionOk;
      statusIcon = _statusError
          ? PhosphorIconsFill.warningCircle
          : PhosphorIconsFill.checkCircle;
      statusText = _statusMessage!;
    } else {
      statusColor = FfTokens.sessionT3;
      statusIcon = PhosphorIconsRegular.plugs;
      statusText = '';
    }

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SessionBtn(
          icon: PhosphorIconsRegular.plugsConnected,
          label: _testing ? 'Testing…' : 'Test',
          onTap: _testing ? null : _testConnection,
        ),
        if (!widget.embedded) ...[
          const SizedBox(width: 8),
          _SessionBtn(
            label: 'Cancel',
            ghost: true,
            onTap: () async {
              if (!await confirmLeave()) return;
              widget.onClose?.call();
            },
          ),
        ],
        const SizedBox(width: 8),
        _SessionBtn(
          label: 'Save',
          primary: true,
          onTap: _testing ? null : () => _save(),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: FfTokens.sessionLn)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stack = constraints.maxWidth < 640;
          final status = statusText.isEmpty
              ? const SizedBox.shrink()
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: PhosphorIcon(
                        statusIcon,
                        size: 15,
                        color: statusColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        statusText,
                        maxLines: _statusError ? 4 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          height: 1.3,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                );
          if (stack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status,
                if (statusText.isNotEmpty) const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: status),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildDesktopHeader() {
    return PreferencesPageHeader(
      title: 'FTP profiles',
      description: 'Where your photos go when you send.',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          PhosphorIcon(
            PhosphorIconsRegular.lockSimple,
            size: 13,
            color: FfTokens.sessionT3,
          ),
          SizedBox(width: 6),
          Padding(
            padding: EdgeInsets.only(bottom: 1),
            child: Text(
              'Saved on this Mac only. Never synced to your account.',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11.5,
                color: FfTokens.sessionT3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopPane() {
    final names = _profiles.keys.toList();
    final showMakeDefault = !_creatingNew &&
        _currentProfile != null &&
        !_isDefaultProfile(_currentProfile);
    return PreferencesCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 200,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    child: Text(
                      'PROFILES',
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.4,
                        color: FfTokens.sessionT3,
                      ),
                    ),
                  ),
                  if (_creatingNew)
                    _ProfileRow(
                      name: _newProfileLabel,
                      selected: true,
                      status: null,
                      isDefault: false,
                      onTap: () {},
                    ),
                  for (final name in names)
                    _ProfileRow(
                      name: name,
                      selected: !_creatingNew && name == _currentProfile,
                      status: _profileStatus(name),
                      isDefault: _isDefaultProfile(name),
                      onTap: () => _selectProfile(name),
                    ),
                  const SizedBox(height: 4),
                  _AddProfileButton(onTap: _startNewProfile),
                  const Spacer(),
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: FfTokens.sessionLn),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _LegendRow(
                            color: FfTokens.sessionOk,
                            label: 'Last test connected'),
                        SizedBox(height: 5),
                        _LegendRow(
                            color: FfTokens.danger, label: 'Last test failed'),
                        SizedBox(height: 5),
                        _LegendRow(
                            color: FfTokens.sessionT3, label: 'Not tested'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          VerticalDivider(width: 1, color: FfTokens.sessionLn),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {},
                          child: Row(
                            children: [
                              Flexible(
                                child: TextField(
                                  controller: _nameController,
                                  autofocus: _creatingNew,
                                  onChanged: (_) => setState(() {}),
                                  style: TextStyle(
                                    fontFamily: FfTokens.fontFamily,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: FfTokens.sessionTx,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: 'Profile name',
                                    hintStyle:
                                        TextStyle(color: FfTokens.sessionT3),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              PhosphorIcon(
                                PhosphorIconsRegular.pencilSimple,
                                size: 13,
                                color: FfTokens.sessionT3,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (showMakeDefault) ...[
                        PreferencesTextLink(
                          label: 'Make default',
                          icon: PhosphorIconsRegular.star,
                          onPressed: _makeDefault,
                        ),
                        const SizedBox(width: 14),
                      ],
                      PreferencesTextLink(
                        label: 'Duplicate',
                        icon: PhosphorIconsRegular.copy,
                        enabled: !_creatingNew,
                        onPressed: _creatingNew ? null : _duplicateProfile,
                      ),
                      const SizedBox(width: 14),
                      PreferencesTextLink(
                        label: 'Delete',
                        icon: PhosphorIconsRegular.trash,
                        enabled: !_creatingNew && !_testing,
                        onPressed:
                            (!_creatingNew && !_testing) ? _delete : null,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _DesktopGroup(
                          label: 'Connection',
                          child: Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _DesktopField(
                                      label: 'Host',
                                      controller: _hostController,
                                      required: true,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 84,
                                    child: _DesktopField(
                                      label: 'Port',
                                      controller: _portController,
                                      keyboardType: TextInputType.number,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 170,
                                    child: _DesktopToggleField(
                                      label: 'Passive mode',
                                      value: _passiveMode,
                                      onChanged: (v) =>
                                          setState(() => _passiveMode = v),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _DesktopField(
                                      label: 'Username',
                                      controller: _usernameController,
                                      required: true,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _DesktopField(
                                      label: 'Password',
                                      controller: _passwordController,
                                      required: true,
                                      obscureText: !_showPassword,
                                      trailingIcon: _showPassword
                                          ? PhosphorIconsRegular.eyeSlash
                                          : PhosphorIconsRegular.eye,
                                      onTrailingTap: () => setState(
                                        () => _showPassword = !_showPassword,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _DesktopField(
                                      label: 'Remote path',
                                      controller: _remotePathController,
                                      optional: true,
                                      hintText: '/',
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _EncryptionField(
                                value: _tls,
                                onChanged: (v) => setState(() => _tls = v),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _DesktopGroup(
                          label: 'After upload',
                          child: Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _DesktopField(
                                      label: 'Copy file to',
                                      controller: _duplicateFolderController,
                                      optional: true,
                                      mono: true,
                                      leadingIcon:
                                          PhosphorIconsRegular.folderSimple,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 18),
                                    child: PreferencesButton(
                                      label: 'Browse…',
                                      height: 32,
                                      onPressed: _browseDuplicateFolder,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              _RenameToggleRow(
                                value: _renameEnabled,
                                onChanged: (v) =>
                                    unawaited(_setRenameEnabled(v)),
                              ),
                              if (_renameEnabled) ...[
                                const SizedBox(height: 10),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: _DesktopField(
                                        label: 'Rename pattern',
                                        labelNote: 'Needs {n} and {initials}',
                                        controller: _renameController,
                                        mono: true,
                                        focusNode: _renameFocus,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    SizedBox(
                                      width: 120,
                                      child: _DesktopDropdownField(
                                        label: 'Sequence digits',
                                        value: _sequenceDigitsLabel,
                                        onTap: () => unawaited(
                                          _configureRenameSequence(),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    SizedBox(
                                      width: 110,
                                      child: _DesktopField(
                                        label: 'Your initials',
                                        controller: _initialsController,
                                        mono: true,
                                        labelAction: _serialBylines
                                            ? PreferencesTextLink(
                                                label: 'Cameras',
                                                onPressed: () => unawaited(
                                                  _openCameraSerials(),
                                                ),
                                              )
                                            : null,
                                        labelTooltip:
                                            'Used for {initials}. Leave blank to use the first letter of every name in Creator.',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: [
                                    Padding(
                                      padding: EdgeInsets.only(right: 3),
                                      child: Text(
                                        'Insert',
                                        style: TextStyle(
                                          fontFamily: FfTokens.fontFamily,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: FfTokens.sessionT3,
                                        ),
                                      ),
                                    ),
                                    _InsertTokenChip(
                                      label: '{n}',
                                      selected: _renameHasSequence,
                                      requiredToken: true,
                                      onTap: () => _insertRenameToken(
                                        FtpRenameTokens.n,
                                      ),
                                    ),
                                    _InsertTokenChip(
                                      label: '{initials}',
                                      selected: _renameHasInitials,
                                      requiredToken: true,
                                      onTap: () => _insertRenameToken(
                                        FtpRenameTokens.initials,
                                      ),
                                    ),
                                    _InsertFormatChip(
                                      label: '{date}',
                                      sample: _dateFormat,
                                      selected:
                                          FtpRenameDateFormats.hasDateToken(
                                        _renameController.text,
                                      ),
                                      onTap: () => _insertRenameToken(
                                        FtpRenameTokens.date,
                                      ),
                                      onFormatTap: _cycleDateFormat,
                                    ),
                                    _InsertFormatChip(
                                      label: '{time}',
                                      sample: _timeFormat,
                                      selected:
                                          FtpRenameTimeFormats.hasTimeToken(
                                        _renameController.text,
                                      ),
                                      onTap: () => _insertRenameToken(
                                        FtpRenameTokens.time,
                                      ),
                                      onFormatTap: _cycleTimeFormat,
                                    ),
                                    for (final token in const [
                                      FtpRenameTokens.away,
                                      FtpRenameTokens.home,
                                      FtpRenameTokens.original,
                                      FtpRenameTokens.photographer,
                                    ])
                                      _InsertTokenChip(
                                        label: FtpRenameTokens.brace(token),
                                        selected:
                                            _renameController.text.contains(
                                          FtpRenameTokens.brace(token),
                                        ),
                                        onTap: () => _insertRenameToken(token),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Builder(
                                  builder: (context) {
                                    final requirement =
                                        _renameRequirementMessage;
                                    if (requirement != null) {
                                      return Align(
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          requirement,
                                          style: TextStyle(
                                            fontFamily: FfTokens.fontFamily,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: FfTokens.danger,
                                          ),
                                        ),
                                      );
                                    }
                                    return Row(
                                      children: [
                                        Text(
                                          'Next file',
                                          style: TextStyle(
                                            fontFamily: FfTokens.fontFamily,
                                            fontSize: 12,
                                            color: FfTokens.sessionT2,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _renamePreview,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: 'JetBrains Mono',
                                              fontSize: 12.5,
                                              color: FfTokens.sessionTx,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '· sequence at ${FtpRenameTemplate.formatSequence(NumberSequenceService.instance.nextOrDefault, width: NumberSequenceService.instance.digitsOrDefault)}',
                                          style: TextStyle(
                                            fontFamily: FfTokens.fontFamily,
                                            fontSize: 12,
                                            color: FfTokens.sessionT3,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _buildDesktopFooter(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopFooter() {
    final status = _footerStatus();
    return Container(
      height: 56,
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: FfTokens.sessionLn)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: status.color,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: status.color.withValues(alpha: 0.15),
                        blurRadius: 0,
                        spreadRadius: 3,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 12.5,
                        color: FfTokens.sessionT2,
                      ),
                      children: [
                        TextSpan(
                          text: status.title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: status.color == FfTokens.sessionT3
                                ? FfTokens.sessionT3
                                : FfTokens.sessionTx,
                          ),
                        ),
                        if (status.detail != null && status.detail!.isNotEmpty)
                          TextSpan(text: ' · ${status.detail}'),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (!widget.embedded && _creatingNew) ...[
            PreferencesButton(
              label: 'Cancel',
              outline: true,
              height: 34,
              onPressed: () async {
                if (!await confirmLeave()) return;
                widget.onClose?.call();
              },
            ),
            const SizedBox(width: 8),
          ],
          PreferencesButton(
            label: _testing ? 'Testing…' : 'Test',
            icon: PhosphorIconsRegular.plugsConnected,
            height: 34,
            onPressed: _testing ? null : _testConnection,
          ),
          const SizedBox(width: 8),
          PreferencesButton(
            label: 'Save',
            primary: true,
            height: 34,
            onPressed: _testing ? null : _save,
          ),
        ],
      ),
    );
  }

  Widget _buildMobileProfilePicker() {
    final names = _profiles.keys.toList();
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        children: [
          if (_creatingNew)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _MobileProfileChip(
                label: _newProfileLabel,
                selected: true,
                onTap: () {},
              ),
            ),
          for (final name in names)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _MobileProfileChip(
                label: name,
                selected: !_creatingNew && name == _currentProfile,
                onTap: () => _selectProfile(name),
              ),
            ),
          _MobileProfileChip(
            label: 'Add',
            selected: false,
            onTap: _startNewProfile,
            accent: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final phone = constraints.maxWidth < 640;
        if (!phone) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDesktopHeader(),
                const SizedBox(height: 16),
                Expanded(child: _buildDesktopPane()),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: phone ? 44 : 52,
              child: Padding(
                padding: EdgeInsets.fromLTRB(phone ? 12 : 18, 0, 10, 0),
                child: Row(
                  children: [
                    PhosphorIcon(
                      PhosphorIconsRegular.cloudArrowUp,
                      size: 18,
                      color: FfTokens.accentHover,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'FTP profiles',
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: FfTokens.sessionTx,
                        ),
                      ),
                    ),
                    if (!widget.embedded)
                      _CloseIconButton(
                        onTap: () async {
                          if (!await confirmLeave()) return;
                          widget.onClose?.call();
                        },
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: FfTokens.sessionLn),
            Padding(
              padding: EdgeInsets.fromLTRB(
                phone ? 12 : 18,
                10,
                phone ? 12 : 18,
                10,
              ),
              child: const _FtpDeviceOnlyNotice(),
            ),
            Divider(height: 1, color: FfTokens.sessionLn),
            if (phone) ...[
              _buildMobileProfilePicker(),
              Divider(height: 1, color: FfTokens.sessionLn),
              Expanded(child: _buildBody()),
            ] else
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSidebar(),
                    VerticalDivider(width: 1, color: FfTokens.sessionLn),
                    Expanded(child: _buildBody()),
                  ],
                ),
              ),
            _buildFooter(),
          ],
        );
      },
    );
  }
}

class _FtpDeviceOnlyNotice extends StatelessWidget {
  const _FtpDeviceOnlyNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: FfTokens.sessionBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: FfTokens.sessionLn),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: 1),
            child: PhosphorIcon(
              PhosphorIconsRegular.lock,
              size: 15,
              color: FfTokens.sessionT2,
            ),
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'FTP profiles are saved locally on this device. Host, username, '
              'password, and paths are never synced to your FloFile account.',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 12,
                height: 1.4,
                color: FfTokens.sessionT2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileProfileChip extends StatelessWidget {
  const _MobileProfileChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? FfTokens.sessionOnSoft
        : (accent ? FfTokens.sessionBg : FfTokens.sessionHv);
    final fg = selected ? FfTokens.sessionTx : FfTokens.sessionT2;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? FfTokens.accentHover : FfTokens.sessionLn,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(
          label,
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 11,
            color: FfTokens.sessionT3,
          ),
        ),
      ],
    );
  }
}

class _DesktopGroup extends StatelessWidget {
  const _DesktopGroup({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              label.toUpperCase(),
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
                color: FfTokens.sessionT3,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child:
                  Divider(height: 1, thickness: 1, color: FfTokens.sessionLn),
            ),
          ],
        ),
        const SizedBox(height: 9),
        child,
      ],
    );
  }
}

class _DesktopField extends StatelessWidget {
  const _DesktopField({
    required this.label,
    required this.controller,
    this.required = false,
    this.optional = false,
    this.hintText,
    this.keyboardType,
    this.obscureText = false,
    this.mono = false,
    this.leadingIcon,
    this.trailingIcon,
    this.onTrailingTap,
    this.labelNote,
    this.labelAction,
    this.labelTooltip,
    this.focusNode,
  });

  final String label;
  final TextEditingController controller;
  final bool required;
  final bool optional;
  final String? hintText;
  final TextInputType? keyboardType;
  final bool obscureText;
  final bool mono;
  final IconData? leadingIcon;
  final IconData? trailingIcon;
  final VoidCallback? onTrailingTap;
  final String? labelNote;
  final Widget? labelAction;
  final String? labelTooltip;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: mono ? 'JetBrains Mono' : FfTokens.fontFamily,
      fontSize: mono ? 12.5 : 13,
      fontWeight: FontWeight.w500,
      color: FfTokens.sessionTx,
    );
    final hint = TextStyle(
      fontFamily: mono ? 'JetBrains Mono' : FfTokens.fontFamily,
      fontSize: mono ? 12.5 : 13,
      color: FfTokens.sessionT3,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 18,
          child: Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.sessionT2,
                ),
              ),
              if (required)
                Text(
                  ' *',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: FfTokens.danger,
                  ),
                ),
              if (labelTooltip != null) ...[
                const SizedBox(width: 4),
                Tooltip(
                  message: labelTooltip!,
                  child: PhosphorIcon(
                    PhosphorIconsRegular.info,
                    size: 12,
                    color: FfTokens.sessionT3,
                  ),
                ),
              ],
              const Spacer(),
              if (labelAction != null) labelAction!,
              if (labelNote != null)
                Text(
                  labelNote!,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    color: FfTokens.sessionT3,
                  ),
                ),
              if (optional)
                Text(
                  'Optional',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    color: FfTokens.sessionT3,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        AppDialogFfStyle(
          enabled: true,
          child: AppDialogControlShell(
            height: 32,
            child: Row(
              children: [
                if (leadingIcon != null) ...[
                  PhosphorIcon(
                    leadingIcon!,
                    size: 14,
                    color: FfTokens.sessionT3,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    keyboardType: keyboardType,
                    obscureText: obscureText,
                    style: style,
                    decoration: appDialogBareFieldDecoration(hintText: hintText)
                        .copyWith(hintStyle: hint),
                  ),
                ),
                if (trailingIcon != null) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: onTrailingTap,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: PhosphorIcon(
                        trailingIcon!,
                        size: 14,
                        color: FfTokens.sessionT3,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopDropdownField extends StatelessWidget {
  const _DesktopDropdownField({
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 18,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: FfTokens.sessionT2,
            ),
          ),
        ),
        const SizedBox(height: 4),
        AppDialogFfStyle(
          enabled: true,
          child: AppDialogControlShell(
            height: 32,
            onTap: onTap,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: FfTokens.sessionTx,
                    ),
                  ),
                ),
                PhosphorIcon(
                  PhosphorIconsBold.caretDown,
                  size: 11,
                  color: FfTokens.sessionT3,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// FTPS setting: Off / If available / Required, with a one-line explainer.
class _EncryptionField extends StatelessWidget {
  const _EncryptionField({required this.value, required this.onChanged});

  final FtpTls value;
  final ValueChanged<FtpTls> onChanged;

  static String labelFor(FtpTls tls) => switch (tls) {
        FtpTls.off => 'Off',
        FtpTls.auto => 'If available',
        FtpTls.require => 'Required',
      };

  static String hintFor(FtpTls tls) => switch (tls) {
        FtpTls.off =>
          'Your password is sent unencrypted. Anyone on the same Wi-Fi '
              'could read it.',
        FtpTls.auto => 'Encrypts your login (FTPS) when the server supports '
            'it, and falls back to plain FTP when it doesn\u2019t.',
        FtpTls.require => 'Only connects if the login can be encrypted '
            '(FTPS). Use this when you know the server supports it.',
      };

  Future<void> _pick(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(const Offset(0, 54), ancestor: overlay);
    final picked = await showMenu<FtpTls>(
      context: context,
      position: RelativeRect.fromRect(
        topLeft & Size(box.size.width, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final option in FtpTls.values)
          CheckedPopupMenuItem<FtpTls>(
            value: option,
            checked: option == value,
            child: Text(labelFor(option)),
          ),
      ],
    );
    if (picked != null && picked != value) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 170,
          child: Builder(
            builder: (fieldContext) => _DesktopDropdownField(
              label: 'Encryption',
              value: labelFor(value),
              onTap: () => unawaited(_pick(fieldContext)),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 22),
            child: Text(
              hintFor(value),
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 11.5,
                height: 1.35,
                color: value == FtpTls.off
                    ? FfTokens.sessionT2
                    : FfTokens.sessionT3,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Rename uploaded files" switch with a one-line explanation of each state.
class _RenameToggleRow extends StatelessWidget {
  const _RenameToggleRow({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Rename uploaded files',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.sessionTx,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value
                    ? 'Files are renamed with your initials and a sequence '
                        'number so uploads never overwrite each other.'
                    : 'Files upload with their original camera names.',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 12,
                  height: 1.3,
                  color: FfTokens.sessionT2,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        PreferencesToggle(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _DesktopToggleField extends StatelessWidget {
  const _DesktopToggleField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        const SizedBox(height: 4),
        AppDialogFfStyle(
          enabled: true,
          child: AppDialogControlShell(
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: FfTokens.sessionTx,
                    ),
                  ),
                ),
                PreferencesToggle(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _InsertTokenChip extends StatelessWidget {
  const _InsertTokenChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.requiredToken = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool requiredToken;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? FfTokens.nocturneAccentSoft : FfTokens.nocturneSf,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? FfTokens.nocturneAccentEdge : FfTokens.sessionLn,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 11.5,
                color: selected ? const Color(0xFFCFE2EE) : FfTokens.sessionT2,
              ),
            ),
            if (requiredToken) ...[
              const SizedBox(width: 5),
              Text(
                'req',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: FfTokens.sessionWarn,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InsertFormatChip extends StatelessWidget {
  const _InsertFormatChip({
    required this.label,
    required this.sample,
    required this.selected,
    required this.onTap,
    required this.onFormatTap,
  });

  final String label;
  final String sample;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onFormatTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      decoration: BoxDecoration(
        color: selected ? FfTokens.nocturneAccentSoft : FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: selected ? FfTokens.nocturneAccentEdge : FfTokens.sessionLn,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.only(left: 8, right: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 11.5,
                      color: selected
                          ? const Color(0xFFCFE2EE)
                          : FfTokens.sessionT2,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    sample,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10.5,
                      color: FfTokens.sessionT3,
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: onFormatTap,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: EdgeInsets.fromLTRB(2, 0, 7, 0),
              child: PhosphorIcon(
                PhosphorIconsBold.caretDown,
                size: 10,
                color: FfTokens.sessionT3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileRow extends StatefulWidget {
  const _ProfileRow({
    required this.name,
    required this.selected,
    required this.status,
    required this.isDefault,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final String? status;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  State<_ProfileRow> createState() => _ProfileRowState();
}

class _ProfileRowState extends State<_ProfileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final bg = selected
        ? FfTokens.nocturneAccentRow
        : (_hover ? FfTokens.sessionHv : Colors.transparent);
    final Color dot;
    if (widget.status == 'ok') {
      dot = FfTokens.sessionOk;
    } else if (widget.status == 'bad') {
      dot = FfTokens.danger;
    } else {
      dot = FfTokens.sessionT3;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(9),
              border: selected
                  ? Border.all(color: FfTokens.nocturneAccentEdge)
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: selected || _hover
                          ? FfTokens.sessionTx
                          : FfTokens.sessionT2,
                    ),
                  ),
                ),
                if (widget.isDefault)
                  Text(
                    'DEFAULT',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: FfTokens.sessionWarn,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddProfileButton extends StatefulWidget {
  const _AddProfileButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_AddProfileButton> createState() => _AddProfileButtonState();
}

class _AddProfileButtonState extends State<_AddProfileButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hover ? FfTokens.sessionHv : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              PhosphorIcon(
                PhosphorIconsRegular.plus,
                size: 15,
                color: _hover ? FfTokens.sessionTx : FfTokens.sessionT2,
              ),
              const SizedBox(width: 8),
              Text(
                'New profile',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _hover ? FfTokens.sessionTx : FfTokens.sessionT2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateFormatChip extends StatefulWidget {
  const _DateFormatChip({
    required this.format,
    required this.sample,
    required this.onInsert,
    required this.onCycle,
  });

  final String format;
  final String sample;
  final VoidCallback onInsert;
  final VoidCallback onCycle;

  @override
  State<_DateFormatChip> createState() => _DateFormatChipState();
}

class _DateFormatChipState extends State<_DateFormatChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        height: 22,
        padding: const EdgeInsets.only(left: 7, right: 2),
        decoration: BoxDecoration(
          color: _hover ? FfTokens.sessionOnSoft : FfTokens.nocturneSf,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: FfTokens.sessionLn),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: widget.onInsert,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '{date}',
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        height: 1,
                        color: _hover ? FfTokens.sessionTx : FfTokens.sessionT2,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      widget.sample,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        height: 1,
                        color: FfTokens.sessionT3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 2),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: widget.onCycle,
                behavior: HitTestBehavior.opaque,
                child: Tooltip(
                  message: 'Date format · ${widget.format}',
                  waitDuration: const Duration(milliseconds: 400),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: PhosphorIcon(
                      PhosphorIconsRegular.arrowsClockwise,
                      size: 12,
                      color: _hover ? FfTokens.sessionTx : FfTokens.sessionT2,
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

class _RenameInitialsConfig extends StatelessWidget {
  const _RenameInitialsConfig({
    required this.serialBylines,
    required this.controller,
    required this.onOpenCameraSerials,
  });

  final bool serialBylines;
  final TextEditingController controller;
  final VoidCallback onOpenCameraSerials;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Your initials',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: FfTokens.sessionT2,
                ),
              ),
            ),
            if (serialBylines)
              _SessionBtn(
                label: 'Cameras',
                onTap: onOpenCameraSerials,
              ),
          ],
        ),
        const SizedBox(height: 5),
        AppDialogFfStyle(
          enabled: true,
          child: AppDialogControlShell(
            child: TextField(
              controller: controller,
              textCapitalization: TextCapitalization.characters,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12.5,
                color: FfTokens.sessionTx,
              ),
              decoration: appDialogBareFieldDecoration(),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Used for {initials}. Leave blank to use the first letter of every '
          'name in Creator.',
          style: TextStyle(
            fontFamily: FfTokens.fontFamily,
            fontSize: 11,
            height: 1.35,
            color: FfTokens.sessionT3,
          ),
        ),
      ],
    );
  }
}

class _RenameSequenceRow extends StatelessWidget {
  const _RenameSequenceRow({
    required this.preview,
    required this.included,
    required this.onConfigure,
    required this.onAdd,
  });

  final String preview;
  final bool included;
  final VoidCallback onConfigure;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: FfTokens.nocturneSf,
        borderRadius: BorderRadius.circular(FfTokens.radiusChip),
        border: Border.all(
          color: included
              ? FfTokens.sessionOn.withValues(alpha: 0.55)
              : FfTokens.sessionLn,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sequence  {n}',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: FfTokens.sessionTx,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  included
                      ? 'Required · next $preview'
                      : 'Required · add {n} to the pattern',
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 11,
                    color: included ? FfTokens.sessionT2 : FfTokens.danger,
                  ),
                ),
              ],
            ),
          ),
          if (!included && onAdd != null) ...[
            _SessionBtn(
              label: 'Add {n}',
              onTap: onAdd!,
            ),
            const SizedBox(width: 6),
          ],
          _SessionBtn(
            label: 'Digits',
            primary: included,
            onTap: onConfigure,
          ),
        ],
      ),
    );
  }
}

class _TokenChip extends StatefulWidget {
  const _TokenChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_TokenChip> createState() => _TokenChipState();
}

class _TokenChipState extends State<_TokenChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? FfTokens.sessionOnSoft : FfTokens.nocturneSf,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: FfTokens.sessionLn),
          ),
          child: Text(
            widget.label,
            softWrap: false,
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 11,
              fontWeight: FontWeight.w500,
              height: 1,
              color: _hover ? FfTokens.sessionTx : FfTokens.sessionT2,
            ),
          ),
        ),
      ),
    );
  }
}

class _PassiveCheckbox extends StatelessWidget {
  const _PassiveCheckbox({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = appDialogTokens(context) ?? FfTokens.dark;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            AppCompactCheckbox(
              value: value,
              onChanged: onChanged,
              size: 16,
              iconSize: 11,
              minTapTargetSize: 28,
              accentColor: t.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Passive mode',
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PassiveToggle extends StatefulWidget {
  const _PassiveToggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<_PassiveToggle> createState() => _PassiveToggleState();
}

class _PassiveToggleState extends State<_PassiveToggle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = appDialogTokens(context) ?? FfTokens.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () => widget.onChanged(!widget.value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: kAppDialogControlHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: _hover ? t.hover : t.sunken,
            borderRadius: BorderRadius.circular(FfTokens.radiusChip),
            border: Border.all(color: t.divider),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Passive mode',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    color: t.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 34,
                height: 20,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: widget.value ? t.accent : t.hover,
                  borderRadius: BorderRadius.circular(10),
                  border: widget.value ? null : Border.all(color: t.divider),
                ),
                alignment:
                    widget.value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.value ? Colors.white : t.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconTextBtn extends StatefulWidget {
  const _IconTextBtn({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  State<_IconTextBtn> createState() => _IconTextBtnState();
}

class _IconTextBtnState extends State<_IconTextBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final Color fg;
    if (!enabled) {
      fg = FfTokens.sessionT3;
    } else if (widget.danger && _hover) {
      fg = FfTokens.danger;
    } else if (_hover) {
      fg = FfTokens.sessionTx;
    } else {
      fg = FfTokens.sessionT3;
    }

    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: !enabled
                  ? Colors.transparent
                  : widget.danger && _hover
                      ? FfTokens.dangerBg
                      : _hover
                          ? FfTokens.sessionHv
                          : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(widget.icon, size: 14, color: fg),
                const SizedBox(width: 6),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontFamily: FfTokens.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseIconButton extends StatefulWidget {
  const _CloseIconButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CloseIconButton> createState() => _CloseIconButtonState();
}

class _CloseIconButtonState extends State<_CloseIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Close',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? FfTokens.sessionHv : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: PhosphorIcon(
              PhosphorIconsRegular.x,
              size: 16,
              color: _hover ? FfTokens.sessionTx : FfTokens.sessionT3,
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionBtn extends StatefulWidget {
  const _SessionBtn({
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
    this.danger = false,
    this.ghost = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool primary;
  final bool danger;
  final bool ghost;

  @override
  State<_SessionBtn> createState() => _SessionBtnState();
}

class _SessionBtnState extends State<_SessionBtn> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final primary = widget.primary && enabled;

    final Color? bg;
    final Color fg;
    final Color border;
    Gradient? gradient;
    List<BoxShadow>? glow;

    if (!enabled) {
      bg = FfTokens.sessionEl;
      fg = FfTokens.sessionT3;
      border = Colors.transparent;
    } else if (widget.danger) {
      bg = _hover ? FfTokens.dangerBg : Colors.transparent;
      fg = FfTokens.danger;
      border = FfTokens.dangerBorder;
    } else if (widget.primary) {
      bg = null;
      fg = Colors.white;
      border = _hover
          ? Colors.white.withValues(alpha: 0.92)
          : FfTokens.nocturneAc.withValues(alpha: 0.95);
      gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: _pressed
            ? const [
                Color(0xFF1A2A36),
                Color(0xFF0C141A),
                Color(0xFF080E12),
              ]
            : _hover
                ? const [
                    Color(0xFF2E4658),
                    Color(0xFF1A2E3A),
                    Color(0xFF121F28),
                  ]
                : const [
                    Color(0xFF243848),
                    Color(0xFF15242E),
                    Color(0xFF0E181F),
                  ],
        stops: const [0.0, 0.45, 1.0],
      );
      glow = FfTokens.accentButtonGlow(
        _hover ? Colors.white : FfTokens.nocturneAc,
      );
    } else if (widget.ghost) {
      bg = _hover ? FfTokens.sessionHv : Colors.transparent;
      fg = _hover ? FfTokens.sessionTx : FfTokens.sessionT2;
      border = Colors.transparent;
    } else {
      bg = _hover ? FfTokens.sessionHv : FfTokens.sessionEl;
      fg = FfTokens.sessionTx;
      border = Colors.transparent;
    }

    return MouseRegion(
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
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 36,
          padding: EdgeInsets.symmetric(horizontal: primary ? 20 : 14),
          decoration: BoxDecoration(
            color: bg,
            gradient: gradient,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: border),
            boxShadow: glow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                PhosphorIcon(widget.icon!, size: 15, color: fg),
                const SizedBox(width: 8),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  fontFamily: FfTokens.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RenameTemplateController extends TextEditingController {
  static final RegExp _tokenRe = RegExp(r'\{[^{}]+\}');

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ??
        TextStyle(
          fontFamily: 'JetBrains Mono',
          fontSize: 12.5,
          color: FfTokens.sessionTx,
        );
    final tokenStyle = baseStyle.copyWith(color: const Color(0xFF9FC3D8));
    final children = <InlineSpan>[];
    var index = 0;
    for (final match in _tokenRe.allMatches(text)) {
      if (match.start > index) {
        children.add(TextSpan(text: text.substring(index, match.start)));
      }
      children.add(
        TextSpan(
          text: text.substring(match.start, match.end),
          style: tokenStyle,
        ),
      );
      index = match.end;
    }
    if (index < text.length) {
      children.add(TextSpan(text: text.substring(index)));
    }
    return TextSpan(style: baseStyle, children: children);
  }
}
