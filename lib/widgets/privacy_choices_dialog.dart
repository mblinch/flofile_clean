import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../services/auth_service.dart';
import '../services/crash_reporting_service.dart';
import '../services/preferences_service.dart';
import '../services/usage_analytics_service.dart';
import '../theme/ff_tokens.dart';
import 'app_styled_dialogs.dart';
import 'ff_glass_window.dart';
import 'my_usage_data_view.dart';

/// One-time privacy choices shown after sign-in (or skip) on each device:
/// crash reports + usage stats, both pre-ticked, confirmed with Continue.
///
/// Usage stats are not recorded until this is confirmed
/// ([UsageAnalyticsService] checks [PreferencesService.getPrivacyChoiceConfirmed]).
/// Users can change either later in Preferences › Privacy & support
/// (desktop) or Settings (phone).
class PrivacyChoicesDialog extends StatefulWidget {
  const PrivacyChoicesDialog({
    super.key,
    required this.initialCrashReports,
    required this.initialUsageStats,
  });

  final bool initialCrashReports;
  final bool initialUsageStats;

  /// Shows the dialog if this device hasn't confirmed yet. Safe to call on
  /// every launch.
  static Future<void> showIfNeeded(BuildContext context) async {
    final prefs = await PreferencesService.getInstance();
    if (await prefs.getPrivacyChoiceConfirmed()) return;
    final crash = await prefs.getSendCrashReports();
    final usage = await prefs.getShareUsageStats();
    if (!context.mounted) return;
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => Theme(
        data: Theme.of(context).copyWith(
          brightness: Brightness.dark,
          extensions: <ThemeExtension<dynamic>>[tokens],
        ),
        child: AppDialogFfStyle(
          enabled: true,
          child: PrivacyChoicesDialog(
            initialCrashReports: crash,
            initialUsageStats: usage,
          ),
        ),
      ),
    );
  }

  @override
  State<PrivacyChoicesDialog> createState() => _PrivacyChoicesDialogState();
}

class _PrivacyChoicesDialogState extends State<PrivacyChoicesDialog> {
  late bool _crash = widget.initialCrashReports;
  late bool _usage = widget.initialUsageStats;
  bool _saving = false;
  bool _showDetails = false;

  Future<void> _continue() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final prefs = await PreferencesService.getInstance();
      await prefs.saveSendCrashReports(_crash);
      await prefs.saveShareUsageStats(_usage);
      await prefs.savePrivacyChoiceConfirmed(true);
      await CrashReportingService.setEnabled(_crash);
      final user = AuthService.instance.currentUser;
      if (_usage && user != null && AuthService.instance.isSignedIn) {
        await UsageAnalyticsService.instance.start(user);
      } else if (!_usage) {
        await UsageAnalyticsService.instance.stop();
      }
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  List<Widget> _bodyChildren(FfTokens t, TextStyle body) {
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(
          'Choose what FloFile can send us. We never collect your '
          'photos, caption text or file names.',
          style: body,
        ),
      ),
      _choice(
        t,
        icon: PhosphorIconsRegular.bug,
        title: 'Send crash reports',
        description: 'Error details and device info when something breaks, '
            'so we can fix it.',
        value: _crash,
        onChanged: (v) => setState(() => _crash = v),
      ),
      _choice(
        t,
        icon: PhosphorIconsRegular.chartBar,
        title: 'Share usage stats',
        description: 'Anonymous daily counts of sessions, captions and FTP '
            'sends. Never linked to your name, email or account.',
        value: _usage,
        onChanged: (v) => setState(() => _usage = v),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _showDetails = !_showDetails),
            icon: Icon(
              _showDetails ? Icons.expand_less : Icons.expand_more,
              size: 16,
            ),
            label: const Text('See exactly what’s shared'),
          ),
        ),
      ),
      if (_showDetails)
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: const MyUsageDataView(showStoredData: false),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Text(
          'You can change these anytime in Settings (Preferences on Mac). '
          'Details: flofilecaptions.com/privacy',
          style: body.copyWith(fontSize: 11, color: t.textTertiary),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final body = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13,
      height: 1.35,
      color: t.textSecondary,
    );
    if (MediaQuery.sizeOf(context).width >= 600) {
      return FfGlassWindow(
        compact: true,
        title: 'Help improve FloFile',
        icon: PhosphorIconsRegular.shieldCheck,
        initialSize: const Size(440, 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _bodyChildren(t, body),
          ),
        ),
        footer: GlassWindowSaveFooter(
          saving: _saving,
          onSave: _continue,
        ),
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: t.surface,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
            side: BorderSide(color: t.divider),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: t.surface,
                  border: Border(bottom: BorderSide(color: t.divider)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'HELP IMPROVE FLOFILE',
                        style: FfTokens.railLabel.copyWith(
                          color: t.text.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                    PhosphorIcon(
                      PhosphorIconsRegular.shieldCheck,
                      size: 16,
                      color: t.textTertiary,
                    ),
                  ],
                ),
              ),
              ..._bodyChildren(t, body),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ElevatedGreyButton(
                      label: _saving ? 'Saving…' : 'Continue',
                      fontSize: 11,
                      isPrimary: true,
                      onPressed: _saving ? null : _continue,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choice(
    FfTokens t, {
    required IconData icon,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: PhosphorIcon(icon, size: 18, color: t.textSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      height: 1.3,
                      color: t.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Switch.adaptive(
              value: value,
              activeTrackColor: t.accent,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}
