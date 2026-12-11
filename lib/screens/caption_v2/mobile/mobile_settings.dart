import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/admin_service.dart';
import '../../../utils/app_version.dart';
import '../../../services/auth_service.dart';
import '../../../services/crash_reporting_service.dart';
import '../../../services/preferences_service.dart';
import '../../../services/usage_analytics_service.dart';
import '../../../widgets/app_styled_dialogs.dart';
import '../../../widgets/bug_report_dialog.dart';
import '../../../widgets/my_usage_data_view.dart';
import '../../../widgets/preferences_dialog.dart';
import '../caption_v2_flag.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_bluetooth_remote.dart';
import 'mobile_design.dart';
import 'mobile_phone_frame.dart';

/// Phone settings — layout from `design/mobile/screens/Settings.dc.html`.
class MobileSettingsPage extends StatefulWidget {
  const MobileSettingsPage({
    super.key,
    this.controller,
    this.onLeaveSession,
    this.onNewSession,
    this.onGameInfo,
    this.onToggleMobileLayout,
    this.onEditRosters,
  });

  final CaptionV2Controller? controller;
  final VoidCallback? onLeaveSession;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;
  final VoidCallback? onToggleMobileLayout;
  final VoidCallback? onEditRosters;

  static Future<void> open(
    BuildContext context, {
    CaptionV2Controller? controller,
    VoidCallback? onLeaveSession,
    VoidCallback? onNewSession,
    VoidCallback? onGameInfo,
    VoidCallback? onToggleMobileLayout,
    VoidCallback? onEditRosters,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileSettingsPage(
          controller: controller,
          onLeaveSession: onLeaveSession,
          onNewSession: onNewSession,
          onGameInfo: onGameInfo,
          onToggleMobileLayout: onToggleMobileLayout,
          onEditRosters: onEditRosters,
        ),
      ),
    );
  }

  @override
  State<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends State<MobileSettingsPage> {
  PreferencesService? _prefs;
  bool _ftp = true;
  bool _rename = false;
  bool _burst = true;
  bool _ocr = false;
  bool _serial = false;
  bool _hideFirebar = true;
  bool _crash = true;
  bool _usageStats = true;
  int _lowRes = 3000;
  int _saveQuality = PreferencesService.saveJpegQualityDefault;
  late final TextEditingController _lowResCtrl;

  @override
  void initState() {
    super.initState();
    _lowResCtrl = TextEditingController(text: '$_lowRes');
    _load();
  }

  @override
  void dispose() {
    _lowResCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await PreferencesService.getInstance();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
    });
    final ftp = await prefs.getFtpModeEnabled();
    final rename = await prefs.getFileRenamingEnabled();
    final burst = await prefs.getBurstDetectionEnabled();
    final ocr = await prefs.getJerseyOcrEnabled();
    final serial = await prefs.getSerialNumberBylines();
    final hide = await prefs.getHideFirebar();
    final crash = await prefs.getSendCrashReports();
    final usageStats = await prefs.getShareUsageStats();
    final low = await prefs.getResolutionWarningThreshold();
    final saveQuality = await prefs.getSaveJpegQuality();
    if (!mounted) return;
    setState(() {
      _ftp = ftp;
      _rename = rename;
      _burst = burst;
      _ocr = ocr;
      _serial = serial;
      _hideFirebar = hide;
      _crash = crash;
      _usageStats = usageStats;
      _lowRes = low;
      _lowResCtrl.text = '$low';
      _saveQuality = saveQuality;
    });
  }

  Future<void> _reloadController() async {
    await widget.controller?.reloadApplicationModes();
  }

  @override
  Widget build(BuildContext context) {
    final email = AuthService.instance.currentUser?.email ?? '';
    final body = ColoredBox(
      color: MobileDesign.bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MobileSafeHeader(
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back to captioning',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(
                    PhosphorIconsRegular.caretLeft,
                    color: MobileDesign.text,
                  ),
                ),
                const Expanded(
                  child: Text(
                    'Settings',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: MobileDesign.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
              children: [
                if (widget.controller != null) ...[
                  _section('SESSION', [
                    _sessionMatchupRow(widget.controller!),
                    if (widget.onGameInfo != null)
                      _link('Game info', 'Search', () {
                        widget.onGameInfo!();
                      }),
                    if (widget.onNewSession != null)
                      _link('New session', 'Start', () async {
                        final startNew = await showAppConfirmDialog(
                          context: context,
                          title: 'New session',
                          message:
                              'Leave this caption session and start a new one?',
                          cancelLabel: 'Cancel',
                          confirmLabel: 'New session',
                        );
                        if (startNew == true && mounted) {
                          Navigator.of(context).pop();
                          widget.onNewSession!();
                        }
                      }),
                    if (widget.onLeaveSession != null)
                      _link('Back to sessions', 'Leave', () {
                        Navigator.of(context).pop();
                        widget.onLeaveSession!();
                      }),
                    if (AdminService.isActuallyAdminSync())
                      ValueListenableBuilder<bool>(
                        valueListenable: AdminService.previewAsNonAdmin,
                        builder: (context, preview, _) {
                          final adminOn = !preview;
                          return _toggle('Admin mode', adminOn, (v) {
                            AdminService.setPreviewAsNonAdmin(!v);
                          });
                        },
                      ),
                    if (AdminService.isActuallyAdminSync() &&
                        !kCaptionV2MobileDefine &&
                        !kIsWeb &&
                        (defaultTargetPlatform == TargetPlatform.macOS ||
                            defaultTargetPlatform == TargetPlatform.windows ||
                            defaultTargetPlatform == TargetPlatform.linux))
                      ValueListenableBuilder<bool>(
                        valueListenable: captionV2ForceMobilePreview,
                        builder: (context, forced, _) {
                          return _toggle('Phone layout preview', forced, (v) {
                            if (widget.onToggleMobileLayout != null &&
                                v != captionV2ForceMobilePreview.value) {
                              widget.onToggleMobileLayout!();
                            } else {
                              captionV2ForceMobilePreview.value = v;
                            }
                          });
                        },
                      ),
                  ]),
                  const SizedBox(height: 18),
                ],
                _section('ACCOUNT', [
                  SizedBox(
                    height: 50,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Signed in',
                                  style: TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: 15,
                                    color: MobileDesign.text,
                                  ),
                                ),
                                Text(
                                  email.isEmpty ? '—' : email,
                                  style: const TextStyle(
                                    fontFamily: MobileDesign.font,
                                    fontSize: 12,
                                    color: MobileDesign.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () async {
                              await AuthService.instance.signOut();
                              if (mounted) {
                                Navigator.of(context).maybePop();
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: MobileDesign.text,
                              side: const BorderSide(
                                color: MobileDesign.otherBorder,
                              ),
                              minimumSize: const Size(0, 34),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: const Text(
                              'Sign out',
                              style: TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    title: const Text(
                      'Account & billing',
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 15,
                        color: MobileDesign.text,
                      ),
                    ),
                    subtitle: const Text(
                      'Devices, delete account',
                      style: TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 12,
                        color: MobileDesign.textSecondary,
                      ),
                    ),
                    trailing: const Icon(
                      PhosphorIconsRegular.caretRight,
                      color: MobileDesign.textSecondary,
                      size: 16,
                    ),
                    onTap: () {
                      showDialog<void>(
                        context: context,
                        builder: (_) => const PreferencesDialog(
                          openAccount: true,
                        ),
                      );
                    },
                  ),
                ]),
                const SizedBox(height: 18),
                _section('REMOTE', [
                  _link('Bluetooth Remote', 'Open', () {
                    MobileBluetoothRemotePage.open(context);
                  }),
                ]),
                const SizedBox(height: 18),
                _section('MODES', [
                  _toggle('FTP mode', _ftp, (v) async {
                    setState(() => _ftp = v);
                    await _prefs?.saveFtpModeEnabled(v);
                    await _reloadController();
                  }),
                  _toggle('File renaming', _rename, (v) async {
                    setState(() => _rename = v);
                    await _prefs?.saveFileRenamingEnabled(v);
                    await _reloadController();
                  }),
                  _toggle('Burst detection', _burst, (v) async {
                    setState(() => _burst = v);
                    await _prefs?.saveBurstDetectionEnabled(v);
                    await _reloadController();
                  }),
                  _toggle('Text recognition', _ocr, (v) async {
                    setState(() => _ocr = v);
                    await _prefs?.saveJerseyOcrEnabled(v);
                    await _reloadController();
                  }),
                  _toggle('Serial number byline', _serial, (v) async {
                    setState(() => _serial = v);
                    await _prefs?.saveSerialNumberBylines(v);
                    await _reloadController();
                  }),
                  _toggle('Firebar', !_hideFirebar, (v) async {
                    setState(() => _hideFirebar = !v);
                    await _prefs?.saveHideFirebar(!v);
                    await _reloadController();
                  }),
                  _toggle('Send crash reports', _crash, (v) async {
                    setState(() => _crash = v);
                    await _prefs?.saveSendCrashReports(v);
                    await CrashReportingService.setEnabled(v);
                  }),
                  _toggle('Share usage stats (anonymous)', _usageStats,
                      (v) async {
                    setState(() => _usageStats = v);
                    await _prefs?.saveShareUsageStats(v);
                    final user = AuthService.instance.currentUser;
                    if (v && user != null && AuthService.instance.isSignedIn) {
                      await UsageAnalyticsService.instance.start(user);
                    } else if (!v) {
                      await UsageAnalyticsService.instance.stop();
                    }
                  }),
                  _link('Your usage data', 'View', () {
                    MyUsageDataView.showDialogFor(context);
                  }),
                  _link('Report a problem', 'Send', () {
                    showBugReportDialog(context, screen: 'mobile_settings');
                  }),
                ]),
                const SizedBox(height: 18),
                _section('SET UP', [
                  _link('FTP profiles', 'Open', () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => const PreferencesDialog(openFtp: true),
                    );
                  }),
                  _link(
                    'Actions (verbs)',
                    widget.controller?.sport.isNotEmpty == true
                        ? widget.controller!.sport[0].toUpperCase() +
                            widget.controller!.sport.substring(1)
                        : '—',
                    () {
                      showDialog<void>(
                        context: context,
                        builder: (_) =>
                            const PreferencesDialog(openVerbs: true),
                      );
                    },
                  ),
                  _link(
                    'Caption template',
                    widget.controller?.isGettyWire == true ? 'Getty' : 'Wire',
                    () {
                      showDialog<void>(
                        context: context,
                        builder: (_) =>
                            const PreferencesDialog(openCaption: true),
                      );
                    },
                  ),
                  if (widget.onEditRosters != null)
                    _link('Rosters', 'Open', () {
                      widget.onEditRosters!();
                    }),
                ]),
                const SizedBox(height: 18),
                _section('SAVE', [
                  PopupMenuButton<int>(
                    tooltip: 'Save quality',
                    initialValue:
                        PreferencesService.nearestSaveJpegQualityPreset(
                      _saveQuality,
                    ),
                    onSelected: (quality) async {
                      setState(() => _saveQuality = quality);
                      await _prefs?.saveSaveJpegQuality(quality);
                    },
                    itemBuilder: (context) => [
                      for (final preset
                          in PreferencesService.saveJpegQualityPresets)
                        PopupMenuItem<int>(
                          value: preset.quality,
                          child: Text(
                            '${preset.label} (${preset.quality})',
                            style: const TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: 14,
                              color: MobileDesign.text,
                            ),
                          ),
                        ),
                    ],
                    color: MobileDesign.surface,
                    child: SizedBox(
                      height: 50,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Save quality',
                                style: TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 15,
                                  color: MobileDesign.text,
                                ),
                              ),
                            ),
                            Text(
                              PreferencesService.saveJpegQualityLabel(
                                PreferencesService.nearestSaveJpegQualityPreset(
                                  _saveQuality,
                                ),
                              ),
                              style: const TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: MobileDesign.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              PhosphorIconsRegular.caretDown,
                              size: 14,
                              color: MobileDesign.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ]),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    'JPEG quality when saving an edited photo. Caption-only saves keep the original file.',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 12,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 6),
                  child: Text(
                    'WARNINGS',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.08 * 11,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: MobileDesign.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: MobileDesign.surfaceBorder),
                  ),
                  child: SizedBox(
                    height: 50,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Low-resolution warning',
                              style: TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 15,
                                color: MobileDesign.text,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            height: 32,
                            child: TextField(
                              controller: _lowResCtrl,
                              textAlign: TextAlign.center,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 14,
                                color: MobileDesign.text,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: MobileDesign.input,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide.none,
                                ),
                                contentPadding: EdgeInsets.zero,
                              ),
                              onSubmitted: (raw) async {
                                final n = int.tryParse(raw.trim()) ?? 0;
                                setState(() => _lowRes = n);
                                await _prefs?.saveResolutionWarningThreshold(n);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    'Flags photos smaller than this on the long side, in pixels. 0 turns it off.',
                    style: TextStyle(
                      fontFamily: MobileDesign.font,
                      fontSize: 12,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                FutureBuilder<AppVersion>(
                  future: AppVersion.load(),
                  builder: (context, snap) {
                    final v = snap.data;
                    return _section('ABOUT', [
                      _info('Version', v?.version ?? '…'),
                      _info(
                        'Build',
                        v == null ? '…' : (v.build.isEmpty ? '—' : v.build),
                      ),
                      _info('Platform', AppVersion.platformLabel),
                    ]);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (captionV2ForceMobilePreview.value || kCaptionV2MobileDefine) {
      return Scaffold(
        backgroundColor: MobileDesign.bg,
        body: MobilePhoneFrame(child: body),
      );
    }
    // A Scaffold gives the page Material text defaults (no yellow debug
    // underlines) and a place for snackbars.
    return Scaffold(backgroundColor: MobileDesign.bg, body: body);
  }

  Widget _sessionMatchupRow(CaptionV2Controller c) {
    final away = c.awayAbbr.trim();
    final home = c.homeAbbr.trim();
    final matchup = away.isNotEmpty && home.isNotEmpty
        ? '$away @ $home'
        : (home.isNotEmpty ? home : away);
    final date = c.currentGameInfoForCaption().gameDate;
    final months = const [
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
    final dateBit = date == null
        ? ''
        : '${months[date.month - 1]} ${date.day}, ${date.year}';
    final detail = [
      if (matchup.isNotEmpty) matchup,
      if (dateBit.isNotEmpty) dateBit,
    ].join(' · ');
    return SizedBox(
      height: 50,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            detail.isEmpty ? 'No game selected' : detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 15,
              color: MobileDesign.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            title,
            style: const TextStyle(
              fontFamily: MobileDesign.font,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.08 * 11,
              color: MobileDesign.textSecondary,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: MobileDesign.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: MobileDesign.surfaceBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: MobileDesign.surfaceBorder,
                    ),
                  rows[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _toggle(
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return SizedBox(
      height: 50,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 15,
                  color: MobileDesign.text,
                ),
              ),
            ),
            Checkbox(
              value: value,
              onChanged: (v) => onChanged(v ?? false),
              activeColor: MobileDesign.statusCaptioned,
              side: const BorderSide(color: MobileDesign.otherBorder),
            ),
          ],
        ),
      ),
    );
  }

  Widget _info(String label, String value) {
    return SizedBox(
      height: 50,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 15,
                  color: MobileDesign.text,
                ),
              ),
            ),
            SelectableText(
              value,
              style: const TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 13,
                color: MobileDesign.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _link(String label, String detail, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 50,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontFamily: MobileDesign.font,
                    fontSize: 15,
                    color: MobileDesign.text,
                  ),
                ),
              ),
              Text(
                detail,
                style: const TextStyle(
                  fontFamily: MobileDesign.font,
                  fontSize: 13,
                  color: MobileDesign.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                PhosphorIconsRegular.caretRight,
                size: 14,
                color: MobileDesign.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
