import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../services/usage_analytics_service.dart';
import '../theme/ff_tokens.dart';
import 'app_styled_dialogs.dart';

/// Plain-language list of exactly what "Share usage stats" sends, plus the
/// anonymous records this device has written and a button to delete them.
///
/// Used inside [PrivacyChoicesDialog] (collapsed) and from Preferences /
/// mobile Settings via [MyUsageDataView.showDialogFor].
class MyUsageDataView extends StatefulWidget {
  const MyUsageDataView({super.key, this.showStoredData = true});

  /// When false, only the "what's collected" lists are shown (first-launch
  /// dialog, before anything has been recorded).
  final bool showStoredData;

  static Future<void> showDialogFor(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Theme(
        data: Theme.of(ctx).copyWith(
          brightness: Brightness.dark,
          extensions: <ThemeExtension<dynamic>>[tokens],
        ),
        child: AppDialogFfStyle(
          enabled: true,
          child: Dialog(
            backgroundColor: tokens.surface,
            insetPadding: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
              side: BorderSide(color: tokens.divider),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 8, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'YOUR USAGE DATA',
                            style: FfTokens.railLabel.copyWith(
                              color: tokens.text.withValues(alpha: 0.78),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          icon: Icon(Icons.close,
                              size: 18, color: tokens.textSecondary),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(18, 4, 18, 18),
                      child: MyUsageDataView(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  State<MyUsageDataView> createState() => _MyUsageDataViewState();
}

class _MyUsageDataViewState extends State<MyUsageDataView> {
  bool _loading = false;
  bool _deleting = false;
  String? _error;
  bool _loaded = false;
  List<Map<String, dynamic>> _days = const [];
  int _periodDocs = 0;
  List<DocumentReference<Map<String, dynamic>>> _refs = const [];

  bool get _signedIn =>
      Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null;

  @override
  void initState() {
    super.initState();
    if (widget.showStoredData && _signedIn) unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final refs = await UsageAnalyticsService.myDocRefs();
      final snaps = await Future.wait(refs.map((r) => r.get()));
      final days = <Map<String, dynamic>>[];
      var periods = 0;
      final existing = <DocumentReference<Map<String, dynamic>>>[];
      for (final s in snaps) {
        if (!s.exists) continue;
        existing.add(s.reference);
        if (s.reference.parent.id == UsageAnalyticsService.daysCollection) {
          days.add(s.data()!);
        } else {
          periods++;
        }
      }
      days.sort((a, b) =>
          (b['date'] as String? ?? '').compareTo(a['date'] as String? ?? ''));
      if (!mounted) return;
      setState(() {
        _refs = existing;
        _days = days;
        _periodDocs = periods;
        _loaded = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _delete() async {
    final ok = await showAppConfirmDialog(
      context: context,
      title: 'Delete your usage records?',
      message: 'This removes the anonymous usage records this device has '
          'sent and forgets their random IDs. It can’t be undone. To stop '
          'new records, also turn off “Share usage stats”.',
      confirmLabel: 'Delete',
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await UsageAnalyticsService.instance.flush();
      final refs = await UsageAnalyticsService.myDocRefs();
      await Future.wait(refs.map((r) => r.delete()));
      await UsageAnalyticsService.forgetLocalIds();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final body = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12,
      height: 1.4,
      color: t.textSecondary,
    );
    final heading = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: t.text,
    );

    Widget bullet(String s) => Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('•  ', style: body),
              Expanded(child: Text(s, style: body)),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('What “Share usage stats” sends', style: heading),
        const SizedBox(height: 6),
        bullet('For each day you open FloFile: the date, your platform '
            '(Mac, iPhone…) and FloFile version, how many sessions, how many '
            'captions you saved (and how: verb picker, freeform or manual '
            'edit), captions per sport, and FTP sends and failures.'),
        bullet('That you were active this week and this month, and whether '
            'you were also active the week or month before.'),
        bullet('Whether your account was created that day.'),
        const SizedBox(height: 10),
        Text('Anonymous by design', style: heading),
        const SizedBox(height: 6),
        bullet('No name, email, account ID or device ID is sent. Our database '
            'rules reject any record that tries to include one.'),
        bullet('Your device makes up a new random ID every day, week and '
            'month, and keeps it to itself. Nobody, including the FloFile '
            'team, can tell which records are yours, follow you from day to '
            'day, or see how much any one person works.'),
        bullet('We only look at totals across everyone. Small groups (for '
            'example a version only one or two people use) are folded into '
            '“Other”.'),
        const SizedBox(height: 10),
        Text('Never sent', style: heading),
        const SizedBox(height: 6),
        bullet('Photos, caption text, player or team names, file names, '
            'folders, FTP servers or passwords, times of day, or location.'),
        if (widget.showStoredData) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: t.divider),
          const SizedBox(height: 14),
          _storedData(t, body, heading),
        ],
      ],
    );
  }

  Widget _storedData(FfTokens t, TextStyle body, TextStyle heading) {
    if (!_signedIn) {
      return Text(
        'You’re not signed in, so this device isn’t sending usage stats.',
        style: body,
      );
    }
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null) {
      return Text('Couldn’t load your records: $_error', style: body);
    }
    if (!_loaded) return const SizedBox.shrink();
    final cell = body.copyWith(color: t.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Sent from this device (last 90 days)',
                  style: heading),
            ),
            if (_refs.isNotEmpty)
              TextButton(
                onPressed: _deleting ? null : _delete,
                child: Text(_deleting ? 'Deleting…' : 'Delete these records'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (_refs.isEmpty)
          Text('Nothing has been sent from this device.', style: body)
        else ...[
          Text(
            '${_days.length} day record${_days.length == 1 ? '' : 's'} and '
            '$_periodDocs week/month marker${_periodDocs == 1 ? '' : 's'}. '
            'This is the complete list, exactly as stored.',
            style: body,
          ),
          const SizedBox(height: 8),
          Table(
            columnWidths: const {
              0: FlexColumnWidth(1.3),
              1: FlexColumnWidth(),
              2: FlexColumnWidth(),
              3: FlexColumnWidth(),
              4: FlexColumnWidth(),
              5: FlexColumnWidth(),
            },
            children: [
              TableRow(children: [
                for (final h in [
                  'DATE',
                  'PLATFORM',
                  'VERSION',
                  'SESSIONS',
                  'CAPTIONS',
                  'FTP SENDS',
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(h, style: t.microStyle),
                  ),
              ]),
              for (final d in _days)
                TableRow(children: [
                  for (final v in [
                    d['date']?.toString() ?? '',
                    d['platform']?.toString() ?? '',
                    d['appVersion']?.toString() ?? '',
                    '${d['sessions'] ?? 0}',
                    '${d['captions'] ?? 0}',
                    '${d['ftpSends'] ?? 0}',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(v, style: cell),
                    ),
                ]),
            ],
          ),
        ],
      ],
    );
  }
}
