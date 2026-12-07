import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../services/crash_reporting_service.dart';
import '../theme/ff_tokens.dart';
import 'app_styled_dialogs.dart';
import 'top_toast.dart';

/// Opens the privacy-safe bug report dialog.
///
/// Sends scrubbed user text + non-PII diagnostics via Sentry. Never includes
/// captions, IPTC values, paths, photos, email, or screenshots.
Future<void> showBugReportDialog(
  BuildContext context, {
  String? screen,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (ctx) => BugReportDialog(screen: screen),
  );
}

class BugReportDialog extends StatefulWidget {
  const BugReportDialog({super.key, this.screen});

  final String? screen;

  @override
  State<BugReportDialog> createState() => _BugReportDialogState();
}

class _BugReportDialogState extends State<BugReportDialog> {
  final _controller = TextEditingController();
  bool _sending = false;
  String? _status;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _status = null;
    });

    final result = await CrashReportingService.submitBugReport(
      message: _controller.text,
      screen: widget.screen,
    );

    if (!mounted) return;

    switch (result) {
      case BugReportResult.sent:
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.pop(context);
        messenger?.showTopSnackBar(
          const SnackBar(content: Text('Thanks — report sent.')),
        );
        return;
      case BugReportResult.empty:
        setState(() {
          _sending = false;
          _status = 'Describe what went wrong.';
        });
      case BugReportResult.disabled:
        setState(() {
          _sending = false;
          _status =
              'Turn on Settings → Application → Send crash reports to send.';
        });
      case BugReportResult.unavailable:
        setState(() {
          _sending = false;
          _status = 'Reporting isn’t available in this build.';
        });
      case BugReportResult.failed:
        setState(() {
          _sending = false;
          _status = 'Couldn’t send. Try again in a moment.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final screenW = MediaQuery.sizeOf(context).width;
    final dialogW = math.min(480.0, screenW * 0.92);
    final disclosure = CrashReportingService.diagnosticsDisclosure;

    return AppDialogFfStyle(
      enabled: true,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: 320, maxWidth: dialogW),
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
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Report a problem',
                              style: tokens.labelStyle.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _sending
                                  ? null
                                  : () => Navigator.pop(context),
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: PhosphorIcon(
                                  PhosphorIconsRegular.x,
                                  size: 16,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                      child: Text(
                        'What happened? Don’t paste captions, file paths, or personal info — those are stripped if included by mistake.',
                        style: tokens.bodyStyle.copyWith(
                          fontSize: 12.5,
                          height: 1.4,
                          color: tokens.text.withValues(alpha: 0.88),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: TextField(
                        controller: _controller,
                        enabled: !_sending,
                        maxLines: 5,
                        minLines: 4,
                        style: tokens.bodyStyle.copyWith(fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: tokens.bg,
                          contentPadding: const EdgeInsets.all(12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: tokens.inputBorder),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: tokens.inputBorder),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: tokens.accent),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.bg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: tokens.divider),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Also sent (no private content)',
                                style: tokens.labelStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final line in disclosure)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: Text(
                                    line,
                                    style: tokens.metaStyle.copyWith(
                                      fontSize: 11,
                                      height: 1.35,
                                      color: tokens.text.withValues(alpha: 0.8),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 6),
                              Text(
                                'Never sent: captions, IPTC values, file paths, photos, screenshots, or email.',
                                style: tokens.metaStyle.copyWith(
                                  fontSize: 11,
                                  height: 1.35,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_status != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: Text(
                          _status!,
                          style: tokens.metaStyle.copyWith(
                            fontSize: 12,
                            color: FfTokens.danger,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          ElevatedGreyButton(
                            label: 'Cancel',
                            fontSize: 11,
                            onPressed:
                                _sending ? null : () => Navigator.pop(context),
                          ),
                          const SizedBox(width: 8),
                          ElevatedGreyButton(
                            label: _sending ? 'Sending…' : 'Send report',
                            fontSize: 11,
                            isPrimary: true,
                            onPressed: _sending ? null : _submit,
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
  }
}
